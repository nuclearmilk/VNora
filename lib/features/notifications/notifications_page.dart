import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/follow_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/glass_surface.dart';

/// Lists producer new-work notifications. Tapping a notification opens the
/// VN detail page; entries can be dismissed individually or all at once.
class NotificationsPage extends ConsumerWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifs =
        ref.watch(followServiceProvider.select((s) => s.notifications));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('消息中心'),
        actions: [
          if (notifs.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.done_all),
              tooltip: '全部标为已读',
              onPressed: () =>
                  ref.read(followServiceProvider.notifier).markAllRead(),
            ),
          if (notifs.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: '清空全部',
              onPressed: () => _confirmClearAll(context, ref),
            ),
        ],
      ),
      body: notifs.isEmpty
          ? _buildEmpty(context, ref)
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(0, 8, 0, bottomInset + 24),
              itemCount: notifs.length,
              itemBuilder: (context, i) {
                final n = notifs[i];
                final glass = AppGlassTheme.of(context);
                final scheme = Theme.of(context).colorScheme;
                return Dismissible(
                  key: ValueKey(n.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: scheme.error,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    child: const Icon(Icons.delete, color: Colors.white),
                  ),
                  onDismissed: (_) => ref
                      .read(followServiceProvider.notifier)
                      .dismissNotification(n.id),
                  child: GlassCard(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    borderRadius: 20,
                    enableBlur: false,
                    onTap: () {
                      ref
                          .read(followServiceProvider.notifier)
                          .markAllRead();
                      context.push('/vn/${n.vnId}');
                    },
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: n.read
                            ? glass.hairlineDivider
                            : glass.pillBg,
                        child: Icon(
                          Icons.notifications_rounded,
                          color: n.read
                              ? scheme.onSurfaceVariant
                              : scheme.primary,
                        ),
                      ),
                      title: Text(
                        n.vnTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              n.read ? FontWeight.normal : FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        [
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
              },
            ),
    );
  }

  Widget _buildEmpty(BuildContext context, WidgetRef ref) {
    final followedCount =
        ref.watch(followServiceProvider.select((s) => s.followed.length));
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.notifications_none, size: 56),
          const SizedBox(height: 12),
          const Text('暂无消息'),
          const SizedBox(height: 8),
          if (followedCount == 0)
            const Text(
              '在制作商详情页点击"关注制作方",\n有新作品时将在此提醒。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12),
            )
          else
            Text('已关注 $followedCount 个制作商, 暂无新作品。',
                style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  void _confirmClearAll(BuildContext context, WidgetRef ref) {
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
            },
            child: const Text('清空'),
          ),
        ],
      ),
    );
  }
}
