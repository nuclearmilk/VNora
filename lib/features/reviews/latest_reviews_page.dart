import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/translation_service.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Native browser for VNDB's site-wide latest user reviews (`/w?t=review`).
///
/// Mirrors the web page's sorting (`最新发布` / `最近回复`, asc/desc) and
/// pagination while adding native full-review reading, one-tap / automatic
/// translation, and direct navigation to native VN and user detail pages.
class LatestReviewsPage extends ConsumerStatefulWidget {
  const LatestReviewsPage({super.key});

  @override
  ConsumerState<LatestReviewsPage> createState() => _LatestReviewsPageState();
}

class _LatestReviewsPageState extends ConsumerState<LatestReviewsPage> {
  final _scrollController = ScrollController();
  LatestReviewSortField _sort = LatestReviewSortField.date;
  bool _descending = true;
  int _page = 1;
  int _totalPages = 1;
  int _epoch = 0;
  bool _hasNext = true;
  bool _loading = false;
  bool _fetched = false;
  Object? _error;
  CancelToken? _cancelToken;
  final List<SiteReviewEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasNext || _error != null) return;
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 300) {
      _fetch();
    }
  }

  Future<void> _fetch({bool reset = false}) async {
    if (_loading && !reset) return;
    if (reset) _cancelToken?.cancel('reset');
    final epoch = reset ? ++_epoch : _epoch;
    final token = CancelToken();
    _cancelToken = token;
    final targetPage = reset ? 1 : _page;
    setState(() {
      if (reset) {
        _entries.clear();
        _page = 1;
        _totalPages = 1;
        _hasNext = true;
      }
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(vndbWebDataServiceProvider).fetchLatestReviews(
            page: targetPage,
            sort: _sort,
            descending: _descending,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _entries.addAll(result.entries);
        _hasNext = result.hasNext;
        _totalPages = result.totalPages;
        _page = targetPage + 1;
        _fetched = true;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (mounted && epoch == _epoch) {
        setState(() => _error = e);
      }
    } catch (e) {
      if (mounted && epoch == _epoch) {
        setState(() => _error = e);
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  void _selectSort(LatestReviewSortField next) {
    if (_sort == next) {
      _descending = !_descending;
    } else {
      _sort = next;
      _descending = true;
    }
    _fetch(reset: true);
  }

  void _openFullReview(SiteReviewEntry entry) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SiteFullReviewSheet(
        entry: entry,
        translationService: ref.read(translationServiceProvider),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final showFooter = _hasNext || _error != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('最新评测'),
        actions: [
          IconButton(
            icon: const Icon(Icons.public_rounded, size: 20),
            tooltip: '在网页查看',
            onPressed: () =>
                openWebView(context, AppLinks.reviews, title: '最新评测'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(
              children: [
                for (final field in LatestReviewSortField.values) ...[
                  GlassChip(
                    label: field.label,
                    selected: _sort == field,
                    showCheckmark: true,
                    onTap: () => _selectSort(field),
                  ),
                  const SizedBox(width: 6),
                ],
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    _descending = !_descending;
                    _fetch(reset: true);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: glass.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _descending
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 14,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          _descending ? '最新优先' : '最早优先',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _error != null && _entries.isEmpty && !_loading
                ? VndbErrorView(
                    error: _error!,
                    onRetry: () => _fetch(reset: true),
                  )
                : _fetched && _entries.isEmpty && !_loading
                    ? const Center(child: Text('暂无评测'))
                    : SilentPullToRefresh(
                        onRefresh: () => _fetch(reset: true),
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: EdgeInsets.fromLTRB(
                            12,
                            4,
                            12,
                            bottomInset + 24,
                          ),
                          itemCount: _entries.length + (showFooter ? 1 : 0),
                          itemBuilder: (context, i) {
                            if (i >= _entries.length) {
                              if (_error != null) {
                                return Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Center(
                                    child: TextButton.icon(
                                      onPressed: () => _fetch(),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('加载失败 · 点击重试'),
                                    ),
                                  ),
                                );
                              }
                              return Padding(
                                padding: const EdgeInsets.all(16),
                                child: Center(
                                  child: _loading
                                      ? const CircularProgressIndicator()
                                      : Text(
                                          '第 ${_page - 1} / $_totalPages 页',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                ),
                              );
                            }
                            return _buildReviewRow(context, _entries[i]);
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildReviewRow(BuildContext context, SiteReviewEntry entry) {
    final titleMode = ref.watch(
      themeNotifierProvider.select((s) => s.titleDisplay),
    );
    final primaryTitle = TitleResolver.resolveSimple(
      entry.vnTitle,
      entry.vnOriginalTitle,
      titleMode,
    );
    final secondaryTitle = TitleResolver.secondarySimple(
      entry.vnTitle,
      entry.vnOriginalTitle,
      titleMode,
    );
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      borderRadius: 20,
      enableBlur: false,
      onTap: () => _openFullReview(entry),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  entry.localizedLength,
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
                  onTap: entry.userId.isNotEmpty
                      ? () => context.push('/user/${entry.userId}')
                      : null,
                  child: Text(
                    entry.username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (entry.voteText != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '★ ${entry.voteText}',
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
          const SizedBox(height: 8),
          Text(
            primaryTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
          ),
          if (secondaryTitle != null) ...[
            const SizedBox(height: 2),
            Text(
              secondaryTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                entry.date,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              const SizedBox(width: 12),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => openWebView(
                  context,
                  'https://vndb.org/${entry.reviewId}#threadstart',
                  title: '评测讨论',
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${entry.commentCount} 讨论',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                          ),
                    ),
                  ],
                ),
              ),
              if (entry.lastCommentUser != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '· ${entry.lastCommentUser}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                        ),
                  ),
                ),
              ] else
                const Spacer(),
              Text(
                '阅读全文 ›',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SiteFullReviewSheet extends ConsumerStatefulWidget {
  const _SiteFullReviewSheet({
    required this.entry,
    required this.translationService,
  });

  final SiteReviewEntry entry;
  final TranslationService translationService;

  @override
  ConsumerState<_SiteFullReviewSheet> createState() =>
      _SiteFullReviewSheetState();
}

class _SiteFullReviewSheetState extends ConsumerState<_SiteFullReviewSheet> {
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
    final fullAsync = ref.watch(vnFullReviewProvider(widget.entry.reviewId));
    final full = fullAsync.valueOrNull;
    final fullBody = full?.body;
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

    final titleMode = ref.watch(
      themeNotifierProvider.select((s) => s.titleDisplay),
    );
    final displayVnTitle = TitleResolver.resolveSimple(
      widget.entry.vnTitle,
      widget.entry.vnOriginalTitle,
      titleMode,
    );
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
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
                            displayVnTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.entry.username} · ${widget.entry.localizedLength} · ${widget.entry.date}'
                            '${widget.entry.voteText != null ? ' · ★ ${widget.entry.voteText}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (full != null)
                      TranslatePillButton(
                        translating: _translating,
                        showingTranslated: _showTranslated,
                        onTap: () => _toggleTranslate(full.body),
                      ),
                    IconButton(
                      icon: const Icon(Icons.public_rounded, size: 20),
                      tooltip: '在网页查看 / 参与讨论',
                      onPressed: () {
                        Navigator.of(context).pop();
                        openWebView(
                          context,
                          'https://vndb.org/${widget.entry.reviewId}',
                          title: '评测全文',
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (full?.vnId != null || widget.entry.userId.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (full?.vnId != null)
                        ActionChip(
                          avatar: const Icon(Icons.menu_book_rounded, size: 15),
                          label: const Text('查看作品详情',
                              style: TextStyle(fontSize: 12)),
                          onPressed: () {
                            Navigator.of(context).pop();
                            context.push('/vn/${full!.vnId}');
                          },
                        ),
                      if (widget.entry.userId.isNotEmpty)
                        ActionChip(
                          avatar: const Icon(Icons.person_outline_rounded,
                              size: 15),
                          label: Text(
                            widget.entry.username,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            context.push('/user/${widget.entry.userId}');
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
                      .invalidate(vnFullReviewProvider(widget.entry.reviewId)),
                  data: (review) {
                    if (review == null) {
                      return const Center(child: Text('无法加载该评测正文'));
                    }
                    final translated = _showTranslated ? _translated : null;
                    final text = translated?.text ?? review.body;
                    return ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 32),
                      children: [
                        if (review.lastUpdated != null) ...[
                          Text(
                            '最后更新于 ${review.lastUpdated}',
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
