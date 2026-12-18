import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../widgets/glass_surface.dart';

/// A page to look up VNDB users by id or username.
class UserSearchPage extends ConsumerStatefulWidget {
  const UserSearchPage({super.key});

  @override
  ConsumerState<UserSearchPage> createState() => _UserSearchPageState();
}

class _UserSearchPageState extends ConsumerState<UserSearchPage> {
  final _controller = TextEditingController();
  bool _loading = false;
  Object? _error;
  dynamic _result;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final term = _controller.text.trim();
    if (term.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final user = await ref.read(userEndpointProvider).get(term);
      setState(() {
        _result = user;
        _loading = false;
      });
    } catch (e) {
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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Users')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: GeminiGlowPill(
              animate: auroraFlow,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              child: Row(
                children: [
                  Icon(Icons.person_search_rounded,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      decoration: const InputDecoration(
                        hintText: '输入用户名或 ID (如 yorhel)',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.search_rounded, color: scheme.primary),
                    onPressed: _search,
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text('$_error'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _search,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_result == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.group, size: 48),
            SizedBox(height: 12),
            Text('输入用户名或 ID 查找用户'),
          ],
        ),
      );
    }
    if (_result.id.isEmpty) {
      return const Center(child: Text('未找到该用户'));
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      children: [
        GlassCard(
          onTap: () => context.push('/user/${_result.id}'),
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
            title: Text(
              _result.username.isEmpty ? _result.id : _result.username,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(_result.id),
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
        ),
      ],
    );
  }
}
