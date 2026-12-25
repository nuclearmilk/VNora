import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/models/list_entry.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/friend_taste_analyzer.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/vndb_icons.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Opens a dialog to set or clear a local nickname (alias) for a followed friend.
Future<void> showFriendAliasDialog(
  BuildContext context,
  WidgetRef ref,
  FollowedFriend friend,
) async {
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => _FriendAliasDialog(friend: friend),
  );
  if (result == null) return;
  await ref.read(friendServiceProvider.notifier).setAlias(friend.id, result);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        result.trim().isEmpty ? '已恢复显示原用户名' : '已将备注设为「${result.trim()}」',
      ),
      duration: const Duration(seconds: 2),
    ),
  );
}

class _FriendAliasDialog extends StatefulWidget {
  const _FriendAliasDialog({required this.friend});
  final FollowedFriend friend;

  @override
  State<_FriendAliasDialog> createState() => _FriendAliasDialogState();
}

class _FriendAliasDialogState extends State<_FriendAliasDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.friend.alias ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('修改备注 · ${widget.friend.username}'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 32,
        decoration: const InputDecoration(
          hintText: '输入本地备注名（留空则恢复原用户名）',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        if (widget.friend.hasAlias)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('清除备注'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// Lightweight friends hub with two tabs: followed friends roster & unified
/// chronological activity feed.
class FriendsPage extends ConsumerStatefulWidget {
  const FriendsPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends ConsumerState<FriendsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );

    // Respect 15-minute cooldown; silently refreshes if stale.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(friendServiceProvider.notifier).syncAll(force: false);
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll({bool showToast = true}) async {
    final count =
        await ref.read(friendServiceProvider.notifier).syncAll(force: true);
    if (!mounted || !showToast) return;
    final hasFriends = ref.read(friendServiceProvider).friends.isNotEmpty;
    if (!hasFriends) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(count > 0 ? '已更新 $count 位好友动态' : '刷新失败，请稍后重试'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final headerSlice = ref.watch(
      friendServiceProvider.select((s) => (s.friends.length, s.isSyncingAll)),
    );
    final friendCount = headerSlice.$1;
    final isSyncingAll = headerSlice.$2;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('好友关注'),
        actions: [
          if (friendCount > 0)
            isSyncingAll
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    icon: Icon(Icons.refresh_rounded, color: scheme.onSurface),
                    tooltip: '刷新好友动态',
                    onPressed: _refreshAll,
                  ),
          IconButton(
            icon: Icon(Icons.person_add_alt_1_rounded, color: scheme.onSurface),
            tooltip: '查找并添加好友',
            onPressed: () => context.push('/users'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: SlidingPillTabStrip(
              items: [
                SlidingPillTabItem(
                  label: '好友 ($friendCount)',
                  icon: Icons.group_rounded,
                ),
                const SlidingPillTabItem(
                  label: '动态',
                  icon: Icons.dynamic_feed_rounded,
                ),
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
                _FriendsRosterTab(onRefresh: () => _refreshAll(showToast: false)),
                _FriendsFeedTab(onRefresh: () => _refreshAll(showToast: false)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FriendsRosterTab extends ConsumerStatefulWidget {
  const _FriendsRosterTab({required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<_FriendsRosterTab> createState() => _FriendsRosterTabState();
}

class _FriendsRosterTabState extends ConsumerState<_FriendsRosterTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(friendServiceProvider);
    if (state.friends.isEmpty) {
      return const _FriendsEmptyState();
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return SilentPullToRefresh(
      onRefresh: widget.onRefresh,
      child: ListView.builder(
        key: const PageStorageKey('friends_roster_list'),
        padding: EdgeInsets.fromLTRB(12, 4, 12, bottomInset + 32),
        itemCount: state.friends.length + 1,
        itemBuilder: (context, i) {
          if (i == state.friends.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
              child: Text(
                '纯客户端单向关注 · 仅展示好友在 VNDB 公开的列表与评分（Private 隐私标签不可见）',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            );
          }
          final friend = state.friends[i];
          final summary = state.summaryFor(friend.id);
          return _FriendRosterCard(
            friend: friend,
            playing: summary.playing,
            latest: summary.latest,
            averageVote: summary.averageVote,
            isSyncing: state.syncingFriendIds.contains(friend.id),
          );
        },
      ),
    );
  }
}

class _FriendsFeedTab extends ConsumerStatefulWidget {
  const _FriendsFeedTab({required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<_FriendsFeedTab> createState() => _FriendsFeedTabState();
}

class _FriendsFeedTabState extends ConsumerState<_FriendsFeedTab>
    with AutomaticKeepAliveClientMixin {
  FriendActivityFilter _feedFilter = FriendActivityFilter.all;
  String? _selectedFriendId;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final slice = ref.watch(
      friendServiceProvider.select((s) => (s.friends, s.isSyncingAll)),
    );
    final friends = slice.$1;
    final isSyncingAll = slice.$2;
    if (friends.isEmpty) {
      return const _FriendsEmptyState();
    }

    if (_selectedFriendId != null &&
        !friends.any((f) => f.id == _selectedFriendId)) {
      _selectedFriendId = null;
    }

    final feed = ref.watch(
      friendActivityFeedProvider((
        friendId: _selectedFriendId,
        filter: _feedFilter,
        limit: 120,
      )),
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        // Activity category filter chips
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: FriendActivityFilter.values.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final f = FriendActivityFilter.values[i];
              return GlassChip(
                label: f.label,
                selected: _feedFilter == f,
                onTap: () => setState(() => _feedFilter = f),
              );
            },
          ),
        ),
        // Optional per-friend filter strip when following > 1 friend
        if (friends.length > 1) ...[
          const SizedBox(height: 6),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                GlassChip(
                  label: '全部好友',
                  fontSize: 11.5,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  selected: _selectedFriendId == null,
                  onTap: () => setState(() => _selectedFriendId = null),
                ),
                for (final f in friends) ...[
                  const SizedBox(width: 6),
                  GlassChip(
                    label: f.displayName,
                    fontSize: 11.5,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    selected: _selectedFriendId == f.id,
                    onTap: () => setState(() => _selectedFriendId = f.id),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        Expanded(
          child: SilentPullToRefresh(
            onRefresh: widget.onRefresh,
            child: feed.isEmpty
                ? ListView(
                    padding: EdgeInsets.fromLTRB(24, 72, 24, bottomInset + 40),
                    children: [
                      Icon(
                        isSyncingAll
                            ? Icons.sync_rounded
                            : Icons.inbox_outlined,
                        size: 46,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        isSyncingAll ? '正在同步好友公开列表…' : '暂无符合条件的公开动态',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '下拉刷新可拉取好友最新在玩、通关和评分动态。',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  )
                : ListView.builder(
                    key: const PageStorageKey('friends_feed_list'),
                    padding: EdgeInsets.fromLTRB(12, 2, 12, bottomInset + 32),
                    itemCount: feed.length,
                    itemBuilder: (context, i) =>
                        _FriendActivityCard(item: feed[i]),
                  ),
          ),
        ),
      ],
    );
  }
}

class _FriendsEmptyState extends StatelessWidget {
  const _FriendsEmptyState();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: GlassCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ScallopedBadge(
                size: 62,
                child: Icon(
                  Icons.people_alt_rounded,
                  size: 28,
                  color: scheme.onPrimary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '还没有关注任何好友',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                '输入朋友的 VNDB 用户名、UID（如 u2）或主页链接即可单向关注。\n随时查看 TA 最近在玩什么、打了多少分、收藏书单与口味对比。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: 1.45,
                    ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                icon: const Icon(Icons.person_search_rounded, size: 18),
                label: const Text('查找并添加好友'),
                onPressed: () => context.push('/users'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FriendRosterCard extends ConsumerWidget {
  const _FriendRosterCard({
    required this.friend,
    required this.playing,
    required this.latest,
    required this.averageVote,
    required this.isSyncing,
  });

  final FollowedFriend friend;
  final List<UlistEntry> playing;
  final UlistEntry? latest;
  final double? averageVote;
  final bool isSyncing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));

    String resolveTitle(UlistEntry e) =>
        e.vn != null ? TitleResolver.resolve(e.vn!, titleMode) : e.id;

    final playtimeText = formatPlaytimeMinutes(friend.lengthvotesSum);
    final latestTs =
        latest != null ? formatRelativeUnixTime(effectiveEntryTimestamp(latest!)) : '';
    final showSeparateLatest = latest != null &&
        (playing.isEmpty ||
            latest!.id != playing.first.id ||
            latest!.vote != null);

    return GlassCard(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      borderRadius: 22,
      enableBlur: false,
      onTap: () => context.push('/user/${friend.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            friend.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: glass.pillBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            friend.id,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        if (isSyncing) ...[
                          const SizedBox(width: 6),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 1.8),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      friend.hasAlias
                          ? '@${friend.username}'
                          : (friend.lastSyncedAt > 0
                              ? '更新于 ${formatRelativeUnixTime(friend.lastSyncedAt ~/ 1000)}'
                              : '等待同步公开列表'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                          ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                onSelected: (action) async {
                  switch (action) {
                    case 'alias':
                      await showFriendAliasDialog(context, ref, friend);
                    case 'sync':
                      final ok = await ref
                          .read(friendServiceProvider.notifier)
                          .syncFriend(friend.id, force: true);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ok
                                ? '已更新 ${friend.displayName} 的动态'
                                : '刷新失败，请稍后重试',
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    case 'web':
                      openUserProfile(context, friend.id);
                    case 'unfollow':
                      await ref
                          .read(friendServiceProvider.notifier)
                          .unfollow(friend.id);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已取消关注 ${friend.displayName}'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'alias', child: Text('修改备注名')),
                  PopupMenuItem(value: 'sync', child: Text('立即刷新')),
                  PopupMenuItem(value: 'web', child: Text('在网页查看')),
                  PopupMenuItem(value: 'unfollow', child: Text('取消关注')),
                ],
              ),
            ],
          ),

          // Currently playing strip ("他在干嘛")
          if (playing.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => context.push('/vn/${playing.first.id}'),
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.only(right: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    VndbIcons.listImage(AppConstants.labelPlaying, size: 15),
                    const SizedBox(width: 6),
                    Text(
                      '正在玩',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        playing.length == 1
                            ? resolveTitle(playing.first)
                            : '${resolveTitle(playing.first)} 等 ${playing.length} 部',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Latest activity preview (skip duplicate if identical to the single playing strip)
          if (showSeparateLatest) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 13.5,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    activityKindLabel(inferActivityKind(latest!)),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      resolveTitle(latest!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (latest!.vote != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '★ ${(latest!.vote! / 10).toStringAsFixed(1)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                  if (latestTs.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      latestTs,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ] else if (friend.isPrivateOrEmpty) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '该用户未公开列表或暂无作品记录',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],

          // Compact taste metrics footer
          if (friend.totalPublicCount > 0 ||
              averageVote != null ||
              playtimeText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (friend.totalPublicCount > 0)
                    _miniMetric(context, '公开 ${friend.totalPublicCount} 部'),
                  if (averageVote != null)
                    _miniMetric(
                      context,
                      '均分 ${averageVote!.toStringAsFixed(1)}',
                    ),
                  if (playtimeText.isNotEmpty)
                    _miniMetric(context, '时长 $playtimeText'),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniMetric(BuildContext context, String text) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
    );
  }
}

class _FriendActivityCard extends ConsumerWidget {
  const _FriendActivityCard({required this.item});

  final FriendActivityItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));
    final entry = item.entry;
    final vn = entry.vn;
    final title = vn != null ? TitleResolver.resolve(vn, titleMode) : entry.id;
    final timeLabel = formatRelativeUnixTime(item.timestampSeconds);
    final playDates = [
      if (entry.started != null && entry.started!.trim().isNotEmpty)
        '开始 ${entry.started!.trim()}',
      if (entry.finished != null && entry.finished!.trim().isNotEmpty)
        '完成 ${entry.finished!.trim()}',
    ].join(' · ');

    final fallbackBg = scheme.surfaceContainerHighest.withValues(alpha: 0.5);

    return GlassCard(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(12),
      borderRadius: 20,
      enableBlur: false,
      onTap: () => context.push('/vn/${entry.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: friend + action pill + vote + time
          Row(
            children: [
              GestureDetector(
                onTap: () => context.push('/user/${item.friend.id}'),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    item.friend.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  activityKindLabel(item.kind),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ),
              if (entry.vote != null) ...[
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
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
              const Spacer(),
              if (timeLabel.isNotEmpty)
                Text(
                  timeLabel,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                      ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          // VN row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: vn?.image?.thumbnail != null
                    ? CachedNetworkImage(
                        imageUrl: vn!.image!.thumbnail!,
                        width: 46,
                        height: 66,
                        memCacheWidth: 150,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          width: 46,
                          height: 66,
                          color: fallbackBg,
                        ),
                        errorWidget: (_, __, ___) => Container(
                          width: 46,
                          height: 66,
                          color: fallbackBg,
                          child: const Icon(Icons.broken_image_outlined,
                              size: 18),
                        ),
                      )
                    : Container(
                        width: 46,
                        height: 66,
                        color: fallbackBg,
                        child: const Icon(Icons.book_outlined, size: 18),
                      ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    if (entry.labels.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          for (final l in entry.labels)
                            if (l.id != 0 && l.id != AppConstants.labelVoted)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1.5),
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
                  ],
                ),
              ),
            ],
          ),
          if (entry.notes != null && entry.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '“${entry.notes!.trim()}”',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      height: 1.35,
                    ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
