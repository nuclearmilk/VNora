import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/follow_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/glass_surface.dart';

/// Lists all producers the user follows. Tapping an entry opens the producer
/// detail page; entries can be unfollowed by swiping or via the trailing icon.
class FollowListPage extends ConsumerStatefulWidget {
  const FollowListPage({super.key});

  @override
  ConsumerState<FollowListPage> createState() => _FollowListPageState();
}

class _FollowListPageState extends ConsumerState<FollowListPage> {
  bool _checking = false;

  Future<void> _checkNewWorks() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final count = await ref
          .read(followServiceProvider.notifier)
          .checkForNewWorks(force: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(count > 0 ? '发现 $count 部新作品' : '暂无新作品'),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final followed = ref.watch(followServiceProvider.select((s) => s.followed));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('关注列表'),
        actions: [
          if (_checking)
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
              icon: const Icon(Icons.refresh),
              tooltip: '检查新作',
              onPressed: _checkNewWorks,
            ),
        ],
      ),
      body: followed.isEmpty
          ? _buildEmpty(context)
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(0, 8, 0, bottomInset + 24),
              itemCount: followed.length,
              itemBuilder: (context, i) {
                final p = followed[i];
                final glass = AppGlassTheme.of(context);
                final scheme = Theme.of(context).colorScheme;
                return Dismissible(
                  key: ValueKey(p.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: scheme.error,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    child: const Icon(Icons.person_remove, color: Colors.white),
                  ),
                  onDismissed: (_) {
                    ref.read(followServiceProvider.notifier).unfollow(p.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('已取消关注 ${p.name}'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                  child: GlassCard(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    borderRadius: 20,
                    enableBlur: false,
                    onTap: () => context.push('/producer/${p.id}'),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: glass.pillBg,
                        child: Icon(Icons.domain_rounded, color: scheme.primary),
                      ),
                      title: Text(
                        p.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        p.lastSeenAt == 0
                            ? '尚未检查新作'
                            : '上次检查: ${formatLastSeenAt(p.lastSeenAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.person_remove_outlined, size: 20),
                        tooltip: '取消关注',
                        onPressed: () {
                          ref
                              .read(followServiceProvider.notifier)
                              .unfollow(p.id);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('已取消关注 ${p.name}'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite_border, size: 56),
          const SizedBox(height: 12),
          const Text('暂未关注任何制作商'),
          const SizedBox(height: 8),
          const Text(
            '在制作商详情页点击"关注制作方",\n当其发布新作品时将在此提醒。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.search),
            label: const Text('浏览制作商'),
            onPressed: () => context.push('/producers'),
          ),
        ],
      ),
    );
  }
}
