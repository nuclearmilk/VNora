import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/translation_service.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Native VNDB user reviews tab (`/v<id>/reviews`) placed after the Staff tab
/// on the VN detail page when enabled in settings.
class VnReviewsTab extends ConsumerStatefulWidget {
  const VnReviewsTab({super.key, required this.vnId});

  final String vnId;

  @override
  ConsumerState<VnReviewsTab> createState() => _VnReviewsTabState();
}

class _VnReviewsTabState extends ConsumerState<VnReviewsTab>
    with AutomaticKeepAliveClientMixin {
  static const int _maxAutoTranslateConcurrency = 2;

  ReviewLengthFilter _filter = ReviewLengthFilter.all;
  final Set<String> _revealedSpoilers = {};
  final Map<String, MachineTranslationResult> _translatedExcerpts = {};
  final Set<String> _showingTranslatedIds = {};
  final Set<String> _translatingIds = {};
  final Set<String> _failedIds = {};
  final Set<String> _autoTriggeredKeys = {};
  final Queue<({VnReviewItem review, String key})> _autoQueue = Queue();
  int _activeAutoTranslations = 0;
  bool _drainScheduled = false;
  final CancelToken _cancelToken = CancelToken();

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _autoQueue.clear();
    _cancelToken.cancel('disposed');
    super.dispose();
  }

  String _reviewKey(VnReviewItem review) => review.reviewId.isNotEmpty
      ? review.reviewId
      : '${review.userId}_${review.date}';

  void _enqueueAutoTranslate(VnReviewItem review, String key) {
    if (_autoTriggeredKeys.contains(key)) return;
    _autoTriggeredKeys.add(key);
    _autoQueue.add((review: review, key: key));
    if (_drainScheduled) return;
    _drainScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _drainScheduled = false;
      _drainAutoQueue();
    });
  }

  void _drainAutoQueue() {
    if (!mounted || _cancelToken.isCancelled) {
      _autoQueue.clear();
      return;
    }
    if (!ref.read(autoTranslateEnabledProvider)) {
      _autoQueue.clear();
      return;
    }
    while (_activeAutoTranslations < _maxAutoTranslateConcurrency &&
        _autoQueue.isNotEmpty) {
      final task = _autoQueue.removeFirst();
      if (_translatedExcerpts.containsKey(task.key) ||
          _translatingIds.contains(task.key) ||
          task.review.excerpt.trim().isEmpty) {
        continue;
      }
      _activeAutoTranslations++;
      _translateReview(task.review, task.key).whenComplete(() {
        _activeAutoTranslations--;
        if (mounted && !_cancelToken.isCancelled) {
          _drainAutoQueue();
        }
      });
    }
  }

  Future<void> _translateReview(VnReviewItem review, String key) async {
    if (_translatingIds.contains(key) || review.excerpt.trim().isEmpty) return;
    setState(() {
      _failedIds.remove(key);
      _translatingIds.add(key);
    });
    try {
      final translated =
          await ref.read(translationServiceProvider).translateWithMeta(
                review.excerpt,
                sourceLang: 'en',
                targetLang: 'zh',
                cancelToken: _cancelToken,
              );
      if (!mounted || _cancelToken.isCancelled) return;
      if (!translated.succeeded) {
        setState(() {
          _translatingIds.remove(key);
          _failedIds.add(key);
        });
        return;
      }
      setState(() {
        _translatedExcerpts[key] = translated;
        _showingTranslatedIds.add(key);
        _translatingIds.remove(key);
      });
    } catch (_) {
      if (!mounted || _cancelToken.isCancelled) return;
      setState(() {
        _translatingIds.remove(key);
        _failedIds.add(key);
      });
    }
  }

  Future<void> _toggleTranslate(VnReviewItem review) async {
    final key = _reviewKey(review);
    _autoTriggeredKeys.add(key);
    if (_showingTranslatedIds.contains(key)) {
      setState(() => _showingTranslatedIds.remove(key));
      return;
    }
    if (_translatedExcerpts.containsKey(key)) {
      setState(() {
        _failedIds.remove(key);
        _showingTranslatedIds.add(key);
      });
      return;
    }
    await _translateReview(review, key);
  }

  void _openFullReview(VnReviewItem item) {
    if (item.reviewId.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FullReviewSheet(
        item: item,
        translationService: ref.read(translationServiceProvider),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final autoTranslate = ref.watch(autoTranslateEnabledProvider);
    final query = (vnId: widget.vnId, filter: _filter);
    final reviewsAsync = ref.watch(vnReviewsProvider(query));
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        // Filter strip (All / Short / Medium / Long) + Web fallback icon
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final f in ReviewLengthFilter.values) ...[
                        GlassChip(
                          label: _filterChipLabel(
                            f,
                            reviewsAsync.valueOrNull,
                          ),
                          selected: _filter == f,
                          fontSize: 12,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          onTap: () => setState(() => _filter = f),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.public_rounded,
                  size: 19,
                  color: scheme.onSurfaceVariant,
                ),
                tooltip: '在网页查看全部评论',
                onPressed: () => openWebView(
                  context,
                  'https://vndb.org/${widget.vnId}/reviews#review',
                  title: '用户评论',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncValueWidget<VnReviewsPageData>(
            value: reviewsAsync,
            errorRetry: () => ref.invalidate(vnReviewsProvider(query)),
            data: (page) {
              if (page.reviews.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.rate_review_outlined,
                          size: 46,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _filter == ReviewLengthFilter.all
                              ? '该作品暂无用户评论'
                              : '该篇幅分类下暂无评论',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ],
                    ),
                  ),
                );
              }

              return SilentPullToRefresh(
                onRefresh: () async {
                  ref.invalidate(vnReviewsProvider(query));
                  await ref.read(vnReviewsProvider(query).future);
                },
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                  itemCount: page.reviews.length,
                  itemBuilder: (context, i) => _buildReviewCard(
                    context,
                    page.reviews[i],
                    autoTranslate: autoTranslate,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _filterChipLabel(ReviewLengthFilter f, VnReviewsPageData? page) {
    if (page == null) return f.label;
    final count = page.countFor(f);
    return '${f.label} ($count)';
  }

  Widget _buildReviewCard(
    BuildContext context,
    VnReviewItem review, {
    required bool autoTranslate,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final key = _reviewKey(review);
    final isHiddenSpoiler =
        review.hasSpoilers && !_revealedSpoilers.contains(key);
    if (autoTranslate &&
        !isHiddenSpoiler &&
        review.excerpt.trim().isNotEmpty &&
        !_autoTriggeredKeys.contains(key) &&
        !_translatedExcerpts.containsKey(key) &&
        !_translatingIds.contains(key)) {
      _enqueueAutoTranslate(review, key);
    }
    final translated =
        _showingTranslatedIds.contains(key) ? _translatedExcerpts[key] : null;
    final isTranslating = _translatingIds.contains(key);

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      borderRadius: 20,
      enableBlur: false,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          // Header: length pill, author, date, release, score
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  review.localizedLength,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: review.userId.isNotEmpty
                      ? () => context.push('/user/${review.userId}')
                      : null,
                  child: Text(
                    review.username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (review.scoreText != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '★ ${review.scoreText}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                review.date,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              if (review.releaseId != null)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => context.push('/release/${review.releaseId}'),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: glass.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      review.releaseId!,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ),
              if (review.hasSpoilers)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '含剧透',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),

          // Body or spoiler shield
          if (isHiddenSpoiler)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _revealedSpoilers.add(key)),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.visibility_off_outlined,
                      size: 16,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '该评论包含剧透，点击查看',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            Text(
              translated?.text ?? review.excerpt,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    height: 1.55,
                  ),
            ),
            if (translated != null && translated.sourceLabel != null) ...[
              const SizedBox(height: 4),
              Text(
                '由 ${translated.sourceLabel}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ] else if (_failedIds.contains(key)) ...[
              const SizedBox(height: 4),
              Text(
                '翻译失败，请检查网络或稍后重试',
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.error,
                ),
              ),
            ],
          ],

          const SizedBox(height: 10),
          // Footer: points, comments, translate, read more
          Row(
            children: [
              Icon(
                Icons.thumb_up_alt_outlined,
                size: 13.5,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                '${review.points}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(width: 12),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: review.reviewId.isNotEmpty
                    ? () => openWebView(
                          context,
                          'https://vndb.org/${review.reviewId}#threadstart',
                          title: '评论讨论',
                        )
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 13.5,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${review.commentCount} 讨论',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontSize: 11.5,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              if (!isHiddenSpoiler && review.excerpt.isNotEmpty)
                TranslatePillButton(
                  compact: true,
                  translating: isTranslating,
                  showingTranslated: translated != null,
                  onTap: () => _toggleTranslate(review),
                ),
              if (review.isTruncated && review.reviewId.isNotEmpty) ...[
                const SizedBox(width: 4),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  onPressed: () => _openFullReview(review),
                  child: const Text(
                    '阅读全文',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
      ),
    );
  }
}

class _FullReviewSheet extends ConsumerStatefulWidget {
  const _FullReviewSheet({
    required this.item,
    required this.translationService,
  });

  final VnReviewItem item;
  final TranslationService translationService;

  @override
  ConsumerState<_FullReviewSheet> createState() => _FullReviewSheetState();
}

class _FullReviewSheetState extends ConsumerState<_FullReviewSheet> {
  MachineTranslationResult? _translated;
  bool _showTranslated = false;
  bool _translating = false;
  bool _autoAttempted = false;
  String? _error;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel('closed');
    super.dispose();
  }

  Future<void> _translate(String body) async {
    if (body.trim().isEmpty || _translating) return;
    _cancelToken?.cancel('replaced');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _error = null;
      _translating = true;
    });
    try {
      final result = await widget.translationService.translateWithMeta(
        body,
        sourceLang: 'en',
        targetLang: 'zh',
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      if (!result.succeeded) {
        setState(() {
          _error = '翻译失败，请检查网络或稍后重试';
          _translating = false;
        });
        return;
      }
      setState(() {
        _translated = result;
        _showTranslated = true;
        _translating = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '翻译失败，请检查网络或稍后重试';
        _translating = false;
      });
    }
  }

  Future<void> _toggleTranslate(String body) async {
    _autoAttempted = true;
    if (_showTranslated) {
      setState(() => _showTranslated = false);
      return;
    }
    if (_translated != null) {
      setState(() {
        _error = null;
        _showTranslated = true;
      });
      return;
    }
    await _translate(body);
  }

  @override
  Widget build(BuildContext context) {
    final autoTranslate = ref.watch(autoTranslateEnabledProvider);
    final fullAsync = ref.watch(vnFullReviewProvider(widget.item.reviewId));
    final fullBody = fullAsync.valueOrNull?.body;
    if (autoTranslate &&
        !_autoAttempted &&
        !_translating &&
        _translated == null &&
        fullBody != null &&
        fullBody.trim().isNotEmpty) {
      _autoAttempted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!ref.read(autoTranslateEnabledProvider)) return;
        if (_translated != null || _translating) return;
        _translate(fullBody);
      });
    }
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return DraggableScrollableSheet(
      initialChildSize: 0.82,
      minChildSize: 0.45,
      maxChildSize: 0.96,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.item.username} 的${widget.item.localizedLength}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.item.date}'
                            '${widget.item.scoreText != null ? ' · ★ ${widget.item.scoreText}' : ''}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (fullAsync.valueOrNull != null)
                      TranslatePillButton(
                        translating: _translating,
                        showingTranslated: _showTranslated,
                        onTap: () => _toggleTranslate(
                          fullAsync.valueOrNull!.body,
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.public_rounded, size: 20),
                      tooltip: '在网页查看',
                      onPressed: () {
                        Navigator.of(context).pop();
                        openWebView(
                          context,
                          'https://vndb.org/${widget.item.reviewId}',
                          title: '评论全文',
                        );
                      },
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: glass.hairlineDivider),
              Expanded(
                child: AsyncValueWidget<VnFullReview?>(
                  value: fullAsync,
                  errorRetry: () => ref
                      .invalidate(vnFullReviewProvider(widget.item.reviewId)),
                  data: (full) {
                    final translated = _showTranslated ? _translated : null;
                    final text = translated?.text ??
                        full?.body ??
                        widget.item.excerpt;
                    return ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 32),
                      children: [
                        if (full?.lastUpdated != null) ...[
                          Text(
                            '最后更新于 ${full!.lastUpdated}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontSize: 11),
                          ),
                          const SizedBox(height: 10),
                        ],
                        SelectableText(
                          text,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontSize: 14,
                                    height: 1.65,
                                  ),
                        ),
                        if (translated != null &&
                            translated.sourceLabel != null) ...[
                          const SizedBox(height: 12),
                          Divider(height: 1, color: glass.hairlineDivider),
                          const SizedBox(height: 8),
                          Text(
                            '— 由 ${translated.sourceLabel}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontStyle: FontStyle.italic),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
