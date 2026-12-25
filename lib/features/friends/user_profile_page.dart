import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/models/list_entry.dart';
import '../../core/models/user_info.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/friend_taste_analyzer.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/vn_card_grid.dart';
import '../../widgets/vndb_icons.dart';
import '../../widgets/silent_pull_to_refresh.dart';
import 'friends_page.dart';

/// Rich profile view for any VNDB user (`/user/:id`):
/// - Follow / unfollow & local nickname
/// - Public VN collection with dynamic label tabs & multi-column support
/// - Recent activity (currently playing + recent updates)
/// - Client-side taste profile, rating distribution, compatibility & picks
class UserProfilePage extends ConsumerStatefulWidget {
  const UserProfilePage({super.key, required this.userId});

  final String userId;

  @override
  ConsumerState<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends ConsumerState<UserProfilePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  String get _uid => widget.userId.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshProfile() async {
    if (ref.read(friendServiceProvider).isFollowing(_uid)) {
      await ref
          .read(friendServiceProvider.notifier)
          .syncFriend(_uid, force: true);
    }
    if (!mounted) return;
    ref.invalidate(userRecordProvider(_uid));
    ref.invalidate(otherUserLabelsProvider(_uid));
    ref.invalidate(otherUserSnapshotProvider(_uid));
  }

  @override
  Widget build(BuildContext context) {
    final authUserId =
        ref.watch(authNotifierProvider.select((s) => s.user?.id));
    final isSelf = authUserId != null && authUserId.toLowerCase() == _uid;
    final friendSlice = ref.watch(
      friendServiceProvider
          .select((s) => (s.findFriend(_uid), s.syncingFriendIds.contains(_uid))),
    );
    final followed = friendSlice.$1;
    final isSyncing = friendSlice.$2;
    final userAsync = ref.watch(userRecordProvider(_uid));
    final user = userAsync.valueOrNull;

    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    final resolvedUsername = (user?.username.isNotEmpty == true)
        ? user!.username
        : (followed?.username.isNotEmpty == true ? followed!.username : _uid);
    final displayName =
        followed?.hasAlias == true ? followed!.displayName : resolvedUsername;
    final lengthVotes = user?.lengthvotes ?? followed?.lengthvotes;
    final lengthMinutes = user?.lengthvotesSum ?? followed?.lengthvotesSum;
    final playtimeText = formatPlaytimeMinutes(lengthMinutes);

    return Scaffold(
      appBar: AppBar(
        title: Text(displayName),
        actions: [
          if (isSyncing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: Icon(Icons.refresh_rounded, color: scheme.onSurface),
              tooltip: '刷新数据',
              onPressed: _refreshProfile,
            ),
          IconButton(
            icon: Icon(Icons.public_rounded, color: scheme.onSurface),
            tooltip: '在网页查看',
            onPressed: () => openUserProfile(context, _uid),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // Header summary card
          GlassCard(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: glass.pillBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _uid,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (followed?.hasAlias == true) ...[
                  const SizedBox(height: 2),
                  Text(
                    '@$resolvedUsername',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (playtimeText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '公开游玩时长 $playtimeText'
                    '${lengthVotes != null && lengthVotes > 0 ? ' ($lengthVotes 部)' : ''}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                        ),
                  ),
                ],
                if (!isSelf) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (followed == null)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(
                              Icons.person_add_alt_1_rounded,
                              size: 16),
                          label: const Text('关注好友'),
                          onPressed: () async {
                            final record = user ??
                                UserRecord(
                                  id: _uid,
                                  username: resolvedUsername,
                                );
                            await ref
                                .read(friendServiceProvider.notifier)
                                .follow(record);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已关注 $resolvedUsername'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                        )
                      else ...[
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('已关注'),
                          onPressed: () async {
                            await ref
                                .read(friendServiceProvider.notifier)
                                .unfollow(_uid);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已取消关注 $displayName'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(Icons.edit_outlined, size: 15),
                          label: Text(followed.hasAlias ? '改备注' : '备注'),
                          onPressed: () => showFriendAliasDialog(
                            context,
                            ref,
                            followed,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          // 3-tab selector
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SlidingPillTabStrip(
              items: const [
                SlidingPillTabItem(label: '书单', icon: Icons.bookmarks_rounded),
                SlidingPillTabItem(label: '近期', icon: Icons.schedule_rounded),
                SlidingPillTabItem(label: '品味', icon: Icons.insights_rounded),
              ],
              selectedIndex: _tabController.index,
              positionAnimation: _tabController.animation,
              onSelected: _tabController.animateTo,
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _UserCollectionTab(userId: _uid),
                _UserRecentTab(userId: _uid),
                _UserTasteTab(userId: _uid, isSelf: isSelf),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SortOption {
  const _SortOption(this.value, this.label);
  final String value;
  final String label;
}

const _collectionSorts = <_SortOption>[
  _SortOption('lastmod', '最近更新'),
  _SortOption('vote', 'TA 的评分'),
  _SortOption('voted', '评分时间'),
  _SortOption('added', '加入时间'),
  _SortOption('rating', '全站评分'),
  _SortOption('title', '标题'),
];

/// Tab 1: Paginated public VN list of an arbitrary VNDB user with dynamic label
/// filters and sorting.
class _UserCollectionTab extends ConsumerStatefulWidget {
  const _UserCollectionTab({required this.userId});
  final String userId;

  @override
  ConsumerState<_UserCollectionTab> createState() => _UserCollectionTabState();
}

class _UserCollectionTabState extends ConsumerState<_UserCollectionTab>
    with AutomaticKeepAliveClientMixin {
  final _scrollController = ScrollController();
  int? _selectedLabelId;
  String _sort = 'lastmod';
  bool _reverse = true;

  final List<UlistEntry> _items = [];
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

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
    if (_loading || !_hasMore || _error != null) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 320) {
      _fetch(reset: false);
    }
  }

  Future<void> _fetch({required bool reset}) async {
    if (_loading && !reset) return;
    if (reset) {
      _cancelToken?.cancel('reset');
      _epoch++;
    }
    final epoch = _epoch;
    final token = CancelToken();
    _cancelToken = token;
    final targetPage = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _page = 1;
        _hasMore = true;
      }
    });
    final requiresVoted = _sort == 'vote' || _sort == 'voted';
    final extraFilters = (requiresVoted &&
            _selectedLabelId != AppConstants.labelVoted)
        ? ['label', '=', AppConstants.labelVoted]
        : null;
    try {
      final res = await ref.read(listEndpointProvider).getList(
            widget.userId,
            labelId: _selectedLabelId,
            sort: _sort,
            reverse: _reverse,
            page: targetPage,
            results: 40,
            extraFilters: extraFilters,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(res.results);
        _page = targetPage;
        _hasMore = res.more;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final labelsAsync = ref.watch(otherUserLabelsProvider(widget.userId));
    final labels = labelsAsync.valueOrNull ?? const <UlistLabelDef>[];
    final visibleLabels = labels.where((l) => l.id != 0).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final columns = ref.watch(
      themeNotifierProvider.select((s) => s.effectiveVnCardColumns),
    );
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        // Dynamic public label chips
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              GlassChip(
                label: '全部',
                selected: _selectedLabelId == null,
                onTap: () {
                  if (_selectedLabelId == null) return;
                  _selectedLabelId = null;
                  _fetch(reset: true);
                },
              ),
              for (final l in visibleLabels) ...[
                const SizedBox(width: 7),
                GlassChip(
                  label:
                      '${translateListLabel(l.id, l.label)} (${l.count})',
                  selected: _selectedLabelId == l.id,
                  onTap: () {
                    if (_selectedLabelId == l.id) return;
                    _selectedLabelId = l.id;
                    _fetch(reset: true);
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        // Sort controls
        SizedBox(
          height: 34,
          child: Row(
            children: [
              Expanded(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 12, right: 4),
                  itemCount: _collectionSorts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, i) {
                    final s = _collectionSorts[i];
                    final selected = _sort == s.value;
                    return GlassChip(
                      label: s.label,
                      fontSize: 11.5,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      selected: selected,
                      onTap: () {
                        if (selected) {
                          _reverse = !_reverse;
                        } else {
                          _sort = s.value;
                          _reverse = s.value != 'title';
                        }
                        _fetch(reset: true);
                      },
                    );
                  },
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _reverse ? '当前倒序，点击切换正序' : '当前正序，点击切换倒序',
                icon: Icon(
                  _reverse
                      ? Icons.arrow_downward_rounded
                      : Icons.arrow_upward_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
                onPressed: () {
                  _reverse = !_reverse;
                  _fetch(reset: true);
                },
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
        const SizedBox(height: 4),
        // Paginated list
        Expanded(
          child: SilentPullToRefresh(
            onRefresh: () => _fetch(reset: true),
            child: _buildListBody(columns, bottomInset, visibleLabels),
          ),
        ),
      ],
    );
  }

  Widget _buildListBody(
    int columns,
    double bottomInset,
    List<UlistLabelDef> visibleLabels,
  ) {
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return ListView(
        children: [
          const SizedBox(height: 48),
          VndbErrorView(error: _error!, onRetry: () => _fetch(reset: true)),
        ],
      );
    }
    if (_items.isEmpty) {
      final allZero = visibleLabels.every((l) => l.count == 0);
      final requiresVoted = _sort == 'vote' || _sort == 'voted';
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
        children: [
          Icon(
            allZero ? Icons.lock_outline_rounded : Icons.inbox_outlined,
            size: 46,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            requiresVoted
                ? '该分类下暂无已评分作品'
                : (_selectedLabelId == null
                    ? '该用户未公开列表或暂无作品记录'
                    : '该分类下暂无公开作品'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (_selectedLabelId == null && !requiresVoted) ...[
            const SizedBox(height: 6),
            Text(
              'VNDB 中被设为 Private 的列表标签仅本人可见。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      );
    }

    return VnCardGridList(
      controller: _scrollController,
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(top: 4, bottom: bottomInset + 32),
      itemCount: _items.length,
      columns: columns,
      hasMore: _hasMore,
      errorText: _error != null ? '加载更多失败，请重试' : null,
      onRetryMore: () => _fetch(reset: false),
      itemBuilder: (context, i) => _FriendCollectionTile(
        entry: _items[i],
        compactGrid: columns > 1,
        showVoteDate: _sort == 'voted',
      ),
    );
  }
}

class _FriendCollectionTile extends ConsumerWidget {
  const _FriendCollectionTile({
    required this.entry,
    this.compactGrid = false,
    this.showVoteDate = false,
  });

  final UlistEntry entry;
  final bool compactGrid;
  final bool showVoteDate;

  static String _formatUnixDate(int? unixSeconds) {
    if (unixSeconds == null || unixSeconds <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
    final y = dt.year.toString();
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vn = entry.vn;
    final prefs = ref.watch(
      themeNotifierProvider.select((s) => (
            s.titleDisplay,
            s.hideListLangPlat,
            s.showListReleaseDateAfterIcons,
            s.effectiveCoverScale,
          )),
    );
    final titleMode = prefs.$1;
    final hideLangPlat = prefs.$2;
    final showInlineRelease = prefs.$3;
    final coverScale = prefs.$4;
    final coverW = 56.0 * coverScale;
    final releasedText = vn?.released?.trim() ?? '';
    final renderInlineRelease =
        hideLangPlat && showInlineRelease && releasedText.isNotEmpty;
    final title = vn == null ? entry.id : TitleResolver.resolve(vn, titleMode);
    final labels = entry.labels
        .where((l) => l.id != 0 && l.id != AppConstants.labelVoted)
        .toList();
    final voteDateStr = showVoteDate ? _formatUnixDate(entry.voted) : '';
    final playDates = [
      if (voteDateStr.isNotEmpty) '评分 $voteDateStr',
      if (entry.started != null && entry.started!.trim().isNotEmpty)
        '开始 ${entry.started!.trim()}',
      if (entry.finished != null && entry.finished!.trim().isNotEmpty)
        '完成 ${entry.finished!.trim()}',
    ].join(' · ');

    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fallbackBg = scheme.surfaceContainerHighest.withValues(alpha: 0.5);

    Widget buildBody(double? maxWidth) {
      final useVertical = compactGrid && maxWidth != null && maxWidth < 230;
      final effectiveW = maxWidth == null
          ? coverW
          : (useVertical
              ? coverW.clamp(48.0, maxWidth)
              : (coverW > maxWidth * 0.42 ? maxWidth * 0.42 : coverW));
      final effectiveH = effectiveW * (80.0 / 56.0);
      final effectiveRadius = (14.0 * (effectiveW / 56.0)).clamp(10.0, 22.0);
      final effectiveCacheW = (effectiveW * 3).round().clamp(112, 560);

      final coverWidget = vn?.image?.thumbnail != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(effectiveRadius),
              child: CachedNetworkImage(
                imageUrl: vn!.image!.thumbnail!,
                width: effectiveW,
                height: effectiveH,
                memCacheWidth: effectiveCacheW,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  width: effectiveW,
                  height: effectiveH,
                  color: fallbackBg,
                ),
                errorWidget: (_, __, ___) => Container(
                  width: effectiveW,
                  height: effectiveH,
                  color: fallbackBg,
                  child: const Icon(Icons.broken_image_outlined, size: 20),
                ),
              ),
            )
          : ClipRRect(
              borderRadius: BorderRadius.circular(effectiveRadius),
              child: Container(
                width: effectiveW,
                height: effectiveH,
                color: fallbackBg,
                child: const Icon(Icons.book_outlined),
              ),
            );

      final info = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: useVertical ? 13 : 14,
                    height: 1.25,
                  ),
                ),
              ),
              if (entry.vote != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: glass.pillBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (labels.isNotEmpty || renderInlineRelease) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final l in labels)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: glass.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      translateListLabel(l.id, l.label),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                if (renderInlineRelease)
                  Text(
                    releasedText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 10.5,
                        ),
                  ),
              ],
            ),
          ],
          if (playDates.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              playDates,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                  ),
            ),
          ],
          if (!useVertical &&
              entry.notes != null &&
              entry.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              entry.notes!.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                  ),
            ),
          ],
        ],
      );

      if (useVertical) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: coverWidget),
            const SizedBox(height: 8),
            info,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          coverWidget,
          const SizedBox(width: 12),
          Expanded(child: info),
        ],
      );
    }

    return GlassCard(
      margin: compactGrid
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 5)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: EdgeInsets.all(compactGrid ? 10 : 12),
      borderRadius: compactGrid ? 18 : 22,
      enableBlur: false,
      onTap: () => context.push('/vn/${entry.id}'),
      child: compactGrid
          ? LayoutBuilder(
              builder: (_, constraints) => buildBody(constraints.maxWidth),
            )
          : buildBody(null),
    );
  }
}

/// Tab 2: Shows what this user is currently playing and their most recent list updates.
class _UserRecentTab extends ConsumerStatefulWidget {
  const _UserRecentTab({required this.userId});
  final String userId;

  @override
  ConsumerState<_UserRecentTab> createState() => _UserRecentTabState();
}

class _UserRecentTabState extends ConsumerState<_UserRecentTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final snapshotAsync = ref.watch(otherUserSnapshotProvider(widget.userId));
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return AsyncValueWidget<List<UlistEntry>>(
      value: snapshotAsync,
      errorRetry: () => ref.invalidate(otherUserSnapshotProvider(widget.userId)),
      data: (entries) {
        if (entries.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '暂无公开动态（用户可能未公开列表）',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          );
        }

        final playing = entries
            .where((e) => e.labels.any((l) => l.id == AppConstants.labelPlaying))
            .toList()
          ..sort(
            (a, b) =>
                effectiveEntryTimestamp(b).compareTo(effectiveEntryTimestamp(a)),
          );

        final recent = List<UlistEntry>.from(entries)
          ..sort(
            (a, b) =>
                effectiveEntryTimestamp(b).compareTo(effectiveEntryTimestamp(a)),
          );
        final topRecent = recent.take(50).toList(growable: false);

        return CustomScrollView(
          key: PageStorageKey('user_recent_${widget.userId}'),
          slivers: [
            if (playing.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(
                        title: '当前正在玩',
                        icon: Icons.play_circle_outline_rounded,
                        padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
                      ),
                      GlassGroupCard(
                        children: [
                          for (final entry in playing)
                            ListTile(
                              dense: true,
                              leading: VndbIcons.listImage(
                                AppConstants.labelPlaying,
                                size: 18,
                              ),
                              title: Text(
                                entry.vn != null
                                    ? TitleResolver.resolve(entry.vn!, titleMode)
                                    : entry.id,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: entry.started != null &&
                                      entry.started!.trim().isNotEmpty
                                  ? Text('开始于 ${entry.started!.trim()}')
                                  : null,
                              trailing: entry.vote != null
                                  ? Text(
                                      '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: scheme.primary,
                                      ),
                                    )
                                  : const Icon(Icons.chevron_right_rounded,
                                      size: 18),
                              onTap: () => context.push('/vn/${entry.id}'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 0),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: '最近更新动态',
                  icon: Icons.history_rounded,
                  padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + 32),
              sliver: SliverList.builder(
                itemCount: topRecent.length,
                itemBuilder: (context, i) {
                  final entry = topRecent[i];
                  return GlassCard(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    borderRadius: 18,
                    enableBlur: false,
                    onTap: () => context.push('/vn/${entry.id}'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: glass.pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                activityKindLabel(inferActivityKind(entry)),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            if (entry.vote != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                            const Spacer(),
                            Text(
                              formatRelativeUnixTime(
                                effectiveEntryTimestamp(entry),
                              ),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          entry.vn != null
                              ? TitleResolver.resolve(entry.vn!, titleMode)
                              : entry.id,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (entry.notes != null &&
                            entry.notes!.trim().isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            '“${entry.notes!.trim()}”',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Tab 3: Friend taste profile (vote histogram + top picks) & client-side
/// taste compatibility + recommendations against the current user's list.
class _UserTasteTab extends ConsumerStatefulWidget {
  const _UserTasteTab({required this.userId, required this.isSelf});
  final String userId;
  final bool isSelf;

  @override
  ConsumerState<_UserTasteTab> createState() => _UserTasteTabState();
}

class _UserTasteTabState extends ConsumerState<_UserTasteTab>
    with AutomaticKeepAliveClientMixin {
  bool _showAllShared = false;
  bool _showAllRecs = false;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tasteAsync = ref.watch(
      friendTasteSummaryProvider((userId: widget.userId, isSelf: widget.isSelf)),
    );
    final mySlice = widget.isSelf
        ? (false, false)
        : ref.watch(
            myTasteEntriesProvider.select(
              (a) => (a.isLoading, a.valueOrNull?.isNotEmpty == true),
            ),
          );
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return AsyncValueWidget<FriendTasteSummary>(
      value: tasteAsync,
      errorRetry: () => ref.invalidate(otherUserSnapshotProvider(widget.userId)),
      data: (taste) {
        if (taste.totalPublicEntries == 0) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '该用户暂无公开作品数据，无法生成品味画像。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          );
        }

        final maxBucket = taste.voteBuckets.values.fold<int>(
          1,
          (a, b) => a > b ? a : b,
        );

        String resolveEntryTitle(UlistEntry e) =>
            e.vn != null ? TitleResolver.resolve(e.vn!, titleMode) : e.id;

        final recs = _showAllRecs
            ? taste.recommendations
            : taste.recommendations.take(8).toList(growable: false);
        final sharedVisible = _showAllShared
            ? taste.sharedEntries
            : taste.sharedEntries.take(8).toList(growable: false);

        return CustomScrollView(
          key: PageStorageKey('user_taste_${widget.userId}'),
          slivers: [
            // 1. Friend's rating profile & distribution
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              sliver: SliverToBoxAdapter(
                child: GlassCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.bar_chart_rounded,
                              size: 18, color: scheme.primary),
                          const SizedBox(width: 6),
                          const Text(
                            'TA 的评分画像',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _statMetric(
                            context,
                            '${taste.totalPublicEntries}',
                            '公开作品',
                          ),
                          _statMetric(
                            context,
                            '${taste.votedCount}',
                            '已评分',
                          ),
                          _statMetric(
                            context,
                            taste.averageVote != null
                                ? taste.averageVote!.toStringAsFixed(2)
                                : '-',
                            '平均分',
                          ),
                        ],
                      ),
                      if (taste.votedCount > 0) ...[
                        const SizedBox(height: 14),
                        for (var score = 10; score >= 1; score--)
                          _histogramRow(
                            context,
                            score: score,
                            count: taste.voteBuckets[score] ?? 0,
                            maxCount: maxBucket,
                            primary: scheme.primary,
                            trackColor: glass.pillBg,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),

            // 2. Taste compatibility summary card + virtualized shared comparisons
            if (!widget.isSelf) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                sliver: SliverToBoxAdapter(
                  child: _buildCompatibilityHeaderCard(
                    context,
                    taste: taste,
                    myEntriesLoading: mySlice.$1,
                    myHasEntries: mySlice.$2,
                  ),
                ),
              ),
              if (mySlice.$2 && sharedVisible.isNotEmpty) ...[
                const SliverPadding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 0),
                  sliver: SliverToBoxAdapter(
                    child: SectionHeader(
                      title: '共同作品评分对比',
                      icon: Icons.compare_arrows_rounded,
                      padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: SliverList.builder(
                    itemCount: sharedVisible.length,
                    itemBuilder: (context, i) {
                      final s = sharedVisible[i];
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        borderRadius: 16,
                        enableBlur: false,
                        onTap: () => context.push('/vn/${s.vnId}'),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                resolveEntryTitle(s.friendEntry),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '你 ${s.myEntry.vote != null ? (s.myEntry.vote! / 10).toStringAsFixed(1) : '-'}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontSize: 11.5),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'TA ${s.friendEntry.vote != null ? (s.friendEntry.vote! / 10).toStringAsFixed(1) : '-'}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (taste.sharedEntries.length > 8)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _showAllShared = !_showAllShared),
                          child: Text(
                            _showAllShared
                                ? '收起'
                                : '查看全部 ${taste.sharedEntries.length} 部共同作品',
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ],

            // 3. High-score recommendations for current user (>= 8.5 & unplayed)
            if (!widget.isSelf && recs.isNotEmpty) ...[
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(
                    title: 'TA 的高分种草 (≥ 8.5 · 你未收录)',
                    icon: Icons.auto_awesome_rounded,
                    padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverList.builder(
                  itemCount: recs.length,
                  itemBuilder: (context, i) {
                    final entry = recs[i];
                    return GlassCard(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      borderRadius: 16,
                      enableBlur: false,
                      onTap: () => context.push('/vn/${entry.id}'),
                      child: Row(
                        children: [
                          _miniCover(entry, scheme),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  resolveEntryTitle(entry),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (entry.notes != null &&
                                    entry.notes!.trim().isNotEmpty)
                                  Text(
                                    entry.notes!.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  )
                                else if (entry.vn?.rating != null)
                                  Text(
                                    '全站 ${(entry.vn!.rating! / 10).toStringAsFixed(1)}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: glass.pillBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (taste.recommendations.length > 8)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            setState(() => _showAllRecs = !_showAllRecs),
                        child: Text(
                          _showAllRecs
                              ? '收起'
                              : '展开全部 ${taste.recommendations.length} 部',
                        ),
                      ),
                    ),
                  ),
                ),
            ],

            // 4. Friend's top-rated favorites (always useful, even for guests)
            if (taste.topPicks.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(
                        title: 'TA 的高分代表作 (≥ 8.5)',
                        icon: Icons.workspace_premium_rounded,
                        padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
                      ),
                      GlassGroupCard(
                        children: [
                          for (final entry in taste.topPicks.take(8))
                            ListTile(
                              dense: true,
                              leading: _miniCover(entry, scheme),
                              title: Text(
                                resolveEntryTitle(entry),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: entry.notes != null &&
                                      entry.notes!.trim().isNotEmpty
                                  ? Text(
                                      entry.notes!.trim(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    )
                                  : null,
                              trailing: Text(
                                '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                              onTap: () => context.push('/vn/${entry.id}'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomInset + 32)),
          ],
        );
      },
    );
  }

  Widget _buildCompatibilityHeaderCard(
    BuildContext context, {
    required FriendTasteSummary taste,
    required bool myEntriesLoading,
    required bool myHasEntries,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    if (myEntriesLoading && !myHasEntries) {
      return const GlassCard(
        padding: EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Text('正在加载你的列表以计算口味匹配度…'),
          ],
        ),
      );
    }

    if (!myHasEntries) {
      return GlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.favorite_outline_rounded,
                    size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                const Text(
                  '与你的口味对比',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '登录 VNDB 或在本地列表中记录你的评分后，即可自动计算你们的口味相似度与共同作品对比。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    final pct = taste.compatibilityPercent;

    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ScallopedBadge(
                size: 58,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      pct != null ? '$pct%' : '--',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: scheme.onPrimary,
                        height: 1.1,
                      ),
                    ),
                    Text(
                      '契合度',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimary.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '与你的口味匹配',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '共同收录 ${taste.sharedEntries.length} 部 · 共同评分 ${taste.sharedVoted.length} 部',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (taste.diffSummaryText != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        taste.diffSummaryText!,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ] else if (pct == null) ...[
                      const SizedBox(height: 3),
                      Text(
                        '需至少 ${FriendTasteAnalyzer.minSharedVotesForCompatibility} 部共同评分作品才能计算契合度',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (pct != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: pct / 100.0,
                minHeight: 7,
                backgroundColor: glass.pillBg,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statMetric(BuildContext context, String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                ),
          ),
        ],
      ),
    );
  }

  Widget _histogramRow(
    BuildContext context, {
    required int score,
    required int count,
    required int maxCount,
    required Color primary,
    required Color trackColor,
  }) {
    final ratio = maxCount > 0 ? (count / maxCount).clamp(0.0, 1.0) : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '$score',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Stack(
                children: [
                  Container(height: 8, color: trackColor),
                  FractionallySizedBox(
                    widthFactor: ratio,
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(
                        color: primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 28,
            child: Text(
              '$count',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniCover(UlistEntry entry, ColorScheme scheme) {
    final thumb = entry.vn?.image?.thumbnail;
    final bg = scheme.surfaceContainerHighest.withValues(alpha: 0.5);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: thumb != null
          ? CachedNetworkImage(
              imageUrl: thumb,
              width: 34,
              height: 48,
              memCacheWidth: 100,
              fit: BoxFit.cover,
              placeholder: (_, __) => Container(width: 34, height: 48, color: bg),
              errorWidget: (_, __, ___) => Container(
                width: 34,
                height: 48,
                color: bg,
                child: const Icon(Icons.book_outlined, size: 15),
              ),
            )
          : Container(
              width: 34,
              height: 48,
              color: bg,
              child: const Icon(Icons.book_outlined, size: 15),
            ),
    );
  }
}
