import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/follow_service.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/friend_taste_analyzer.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/silent_pull_to_refresh.dart';

enum _NotificationFilter {
  all('全部'),
  friend('好友动态'),
  producer('制作商新作');

  const _NotificationFilter(this.label);
  final String label;
}

sealed class _UnifiedNotification {
  const _UnifiedNotification();
  String get keyId;
  int get sortTimestamp;
  bool get isRead;
}

final class _ProducerItem extends _UnifiedNotification {
  const _ProducerItem(this.notification);
  final ProducerNotification notification;

  @override
  String get keyId => 'producer_${notification.id}';

  @override
  int get sortTimestamp => notification.createdAt;

  @override
  bool get isRead => notification.read;
}

final class _FriendItem extends _UnifiedNotification {
  const _FriendItem(this.notification);
  final FriendActivityNotification notification;

  @override
  String get keyId => 'friend_${notification.id}';

  @override
  int get sortTimestamp => notification.createdAt > 0
      ? notification.createdAt
      : notification.activityAt;

  @override
  bool get isRead => notification.read;
}

/// Unified notification center listing both followed-friend activity updates
/// and followed-producer new works. Supports filtering, pull-to-refresh,
/// individual swipe dismissal, mark-all-read, and clear-all.
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  _NotificationFilter _filter = _NotificationFilter.all;

  Future<void> _refresh() async {
    await Future.wait<dynamic>([
      ref.read(followServiceProvider.notifier).checkForNewWorks(force: true),
      ref.read(friendServiceProvider.notifier).syncAll(force: true),
    ]);
  }

  Future<void> _markAllRead() async {
    await Future.wait([
      ref.read(followServiceProvider.notifier).markAllRead(),
      ref.read(friendServiceProvider.notifier).markAllNotificationsRead(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final producerNotifs =
        ref.watch(followServiceProvider.select((s) => s.notifications));
    final friendNotifs =
        ref.watch(friendServiceProvider.select((s) => s.notifications));
    final friends = ref.watch(friendServiceProvider.select((s) => s.friends));
    final friendsById = {for (final f in friends) f.id: f};

    final totalCount = producerNotifs.length + friendNotifs.length;
    final hasAnyUnread =
        producerNotifs.any((n) => !n.read) || friendNotifs.any((n) => !n.read);

    final items = <_UnifiedNotification>[
      if (_filter == _NotificationFilter.all ||
          _filter == _NotificationFilter.friend)
        for (final n in friendNotifs) _FriendItem(n),
      if (_filter == _NotificationFilter.all ||
          _filter == _NotificationFilter.producer)
        for (final n in producerNotifs) _ProducerItem(n),
    ]..sort((a, b) => b.sortTimestamp.compareTo(a.sortTimestamp));

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('消息中心'),
        actions: [
          if (hasAnyUnread)
            IconButton(
              icon: const Icon(Icons.done_all),
              tooltip: '全部标为已读',
              onPressed: _markAllRead,
            ),
          if (totalCount > 0)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: '清空全部',
              onPressed: () => _confirmClearAll(context),
            ),
        ],
      ),
      body: Column(
        children: [
          if (totalCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: Row(
                children: [
                  for (final f in _NotificationFilter.values) ...[
                    GlassChip(
                      label: _chipLabel(
                        f,
                        total: totalCount,
                        friendCount: friendNotifs.length,
                        producerCount: producerNotifs.length,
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
          Expanded(
            child: SilentPullToRefresh(
              onRefresh: _refresh,
              child: items.isEmpty
                  ? _buildEmpty(context)
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(0, 6, 0, bottomInset + 24),
                      itemCount: items.length,
                      itemBuilder: (context, i) => switch (items[i]) {
                        _ProducerItem(:final notification) =>
                          _buildProducerCard(context, notification),
                        _FriendItem(:final notification) => _buildFriendCard(
                            context,
                            notification,
                            friendsById[notification.friendId],
                          ),
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _chipLabel(
    _NotificationFilter f, {
    required int total,
    required int friendCount,
    required int producerCount,
  }) {
    final count = switch (f) {
      _NotificationFilter.all => total,
      _NotificationFilter.friend => friendCount,
      _NotificationFilter.producer => producerCount,
    };
    return '${f.label} ($count)';
  }

  Widget _buildProducerCard(BuildContext context, ProducerNotification n) {
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('producer_${n.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: scheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      onDismissed: (_) =>
          ref.read(followServiceProvider.notifier).dismissNotification(n.id),
      child: GlassCard(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        borderRadius: 20,
        enableBlur: false,
        onTap: () {
          ref.read(followServiceProvider.notifier).markRead(n.id);
          context.push('/vn/${n.vnId}');
        },
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: n.read ? glass.hairlineDivider : glass.pillBg,
            child: Icon(
              Icons.business_rounded,
              size: 20,
              color: n.read ? scheme.onSurfaceVariant : scheme.primary,
            ),
          ),
          title: Text(
            n.vnTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: n.read ? FontWeight.normal : FontWeight.w700,
            ),
          ),
          subtitle: Text(
            [
              '制作商新作',
              n.producerName,
              if (n.released != null) n.released,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      ),
    );
  }

  Widget _buildFriendCard(
    BuildContext context,
    FriendActivityNotification n,
    FollowedFriend? liveFriend,
  ) {
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final displayName = liveFriend?.displayName ??
        (n.friendName.isNotEmpty ? n.friendName : n.friendId);
    final initial = displayName.trim().isNotEmpty
        ? displayName.trim().substring(0, 1).toUpperCase()
        : 'U';
    final relTime = formatRelativeUnixTime(
      (n.activityAt > 0 ? n.activityAt : n.createdAt) ~/ 1000,
    );
    final kindLabel = activityKindLabel(n.kind);
    final scoreText =
        n.vote != null && n.vote! > 0 ? (n.vote! / 10.0).toStringAsFixed(1) : null;
    final noteText = n.notes?.trim();

    return Dismissible(
      key: ValueKey('friend_${n.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: scheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      onDismissed: (_) =>
          ref.read(friendServiceProvider.notifier).dismissNotification(n.id),
      child: GlassCard(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        borderRadius: 20,
        enableBlur: false,
        onTap: () {
          ref.read(friendServiceProvider.notifier).markNotificationRead(n.id);
          context.push('/vn/${n.vnId}');
        },
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () {
                ref
                    .read(friendServiceProvider.notifier)
                    .markNotificationRead(n.id);
                context.push('/user/${n.friendId}');
              },
              child: CircleAvatar(
                radius: 20,
                backgroundColor:
                    n.read ? glass.hairlineDivider : glass.pillBg,
                child: Text(
                  initial,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: n.read ? scheme.onSurfaceVariant : scheme.primary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (!n.read) ...[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          '$displayName · $kindLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                n.read ? FontWeight.w500 : FontWeight.w700,
                            color: n.read
                                ? scheme.onSurfaceVariant
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                      if (scoreText != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '★ $scoreText',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                      if (relTime.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          relTime,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(fontSize: 11),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    n.vnTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: n.read ? FontWeight.normal : FontWeight.w700,
                    ),
                  ),
                  if (noteText != null && noteText.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '“$noteText”',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final followedProducers =
        ref.watch(followServiceProvider.select((s) => s.followed.length));
    final followedFriends =
        ref.watch(friendServiceProvider.select((s) => s.friends.length));
    final subtitle = switch (_filter) {
      _NotificationFilter.friend => followedFriends == 0
          ? '在好友页或用户资料页关注好友后，\n好友有新动态时将在此提醒。'
          : '已关注 $followedFriends 位好友，暂无新动态（下拉可检查更新）。',
      _NotificationFilter.producer => followedProducers == 0
          ? '在制作商详情页点击“关注制作方”，\n有新作品时将在此提醒。'
          : '已关注 $followedProducers 个制作商，暂无新作品（下拉可检查更新）。',
      _NotificationFilter.all => (followedProducers == 0 && followedFriends == 0)
          ? '关注制作商或添加好友后，\n有新作品或好友动态时将在此提醒。'
          : '已关注 $followedFriends 位好友 · $followedProducers 个制作商，\n暂无新动态（下拉可检查更新）。',
    };

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.sizeOf(context).height * 0.24),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.notifications_none, size: 56),
            const SizedBox(height: 12),
            const Text('暂无消息'),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _confirmClearAll(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部消息'),
        content: const Text('确定要清空所有通知吗? 此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              ref.read(followServiceProvider.notifier).clearAllNotifications();
              ref.read(friendServiceProvider.notifier).clearAllNotifications();
            },
            child: const Text('清空'),
          ),
        ],
      ),
    );
  }
}
