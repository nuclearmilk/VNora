import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/endpoints/user_endpoint.dart';
import '../../core/models/user_info.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/friend_taste_analyzer.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';

/// A page to look up VNDB users by exact username, user ID (`u2`), or profile
/// URL (`https://vndb.org/u2`), and follow them as lightweight friends.
class UserSearchPage extends ConsumerStatefulWidget {
  const UserSearchPage({super.key});

  @override
  ConsumerState<UserSearchPage> createState() => _UserSearchPageState();
}

class _UserSearchPageState extends ConsumerState<UserSearchPage> {
  final _controller = TextEditingController();
  bool _loading = false;
  bool _hasSearched = false;
  String _lastQuery = '';
  Object? _error;
  UserRecord? _result;
  int _epoch = 0;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final normalized = UserEndpoint.normalizeQuery(_controller.text);
    if (normalized.isEmpty) return;
    _cancelToken?.cancel('new search');
    final token = CancelToken();
    _cancelToken = token;
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _hasSearched = true;
      _lastQuery = normalized;
      _error = null;
      _result = null;
    });
    try {
      final user = await ref
          .read(userEndpointProvider)
          .get(normalized, cancelToken: token);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _result = user;
        _loading = false;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auroraFlow =
        ref.watch(themeNotifierProvider.select((s) => s.auroraFlow));
    final friendCount =
        ref.watch(friendServiceProvider.select((s) => s.friends.length));
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('查找用户'),
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/friends'),
            icon: const Icon(Icons.group_rounded, size: 18),
            label: Text('好友 ($friendCount)'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: GeminiGlowPill(
              animate: auroraFlow,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Row(
                children: [
                  Icon(Icons.person_search_rounded,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      style: const TextStyle(fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: '输入完整用户名、UID (u2) 或主页链接',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 9),
                      ),
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.search_rounded,
                        size: 20, color: scheme.primary),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 34,
                      height: 34,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _search,
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: _buildBody(context, friendCount)),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, int friendCount) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return VndbErrorView(
        error: _error!,
        onRetry: _search,
      );
    }
    if (!_hasSearched) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          GlassCard(
            onTap: () => context.push('/friends'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(
                  Icons.people_alt_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '我的好友关注与动态',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        friendCount > 0
                            ? '已关注 $friendCount 位好友 · 查看最近在玩、评分与动态'
                            : '添加好友后，可随时查看 TA 的在玩进度、评分与书单',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                Icon(
                  Icons.person_search_rounded,
                  size: 44,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                const Text(
                  '输入完整用户名、UID（如 u2）或粘贴 vndb.org/uXXX 链接',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'VNDB 官方接口支持精确匹配（不区分大小写）',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      );
    }

    final user = _result;
    if (user == null || user.id.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.person_off_outlined,
                size: 48,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                '未找到用户「$_lastQuery」',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                '请确认输入了完整的 VNDB 用户名、正确的 UID（如 u2）或主页链接。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    final authUserId =
        ref.watch(authNotifierProvider.select((s) => s.user?.id));
    final isSelf =
        authUserId != null && authUserId.toLowerCase() == user.id.toLowerCase();
    final isFollowing = ref.watch(
      friendServiceProvider.select((s) => s.isFollowing(user.id)),
    );
    final displayName = user.username.isEmpty ? user.id : user.username;
    final playtimeText = formatPlaytimeMinutes(user.lengthvotesSum);
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      children: [
        GlassCard(
          onTap: () => context.push('/user/${user.id}'),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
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
                            style: const TextStyle(
                              fontSize: 15.5,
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
                            user.id,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      playtimeText.isNotEmpty
                          ? '公开游玩时长 $playtimeText · 点击查看书单与品味'
                          : '点击查看公开书单、近期动态与品味对比',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (!isSelf)
                isFollowing
                    ? FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: const Text('已关注'),
                        onPressed: () async {
                          await ref
                              .read(friendServiceProvider.notifier)
                              .unfollow(user.id);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('已取消关注 $displayName'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        },
                      )
                    : FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        icon:
                            const Icon(Icons.person_add_alt_1_rounded, size: 16),
                        label: const Text('关注'),
                        onPressed: () async {
                          await ref
                              .read(friendServiceProvider.notifier)
                              .follow(user);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('已关注好友 $displayName'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        },
                      )
              else
                const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ],
    );
  }
}
