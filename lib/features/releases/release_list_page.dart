import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_client.dart';
import '../../core/models/release.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/release_card.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// A searchable, paginated list of releases using the same horizontal
/// cover-left + info-right list card format as VN lists.
class ReleaseListPage extends ConsumerStatefulWidget {
  const ReleaseListPage({super.key, this.initialUpcoming = false});

  final bool initialUpcoming;

  @override
  ConsumerState<ReleaseListPage> createState() => _ReleaseListPageState();
}

class _ReleaseListPageState extends ConsumerState<ReleaseListPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  String _term = '';
  late bool _upcoming = widget.initialUpcoming;
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  final List<Release> _items = [];
  bool _hasMore = true;
  bool _loading = false;
  bool _fetched = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  void _onScroll() {
    if (_loading || !_hasMore || _error != null) return;
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 300) {
      _fetch();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    _controller.dispose();
    super.dispose();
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
        _items.clear();
        _page = 1;
        _hasMore = true;
      }
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(releaseEndpointProvider).search(
            _term,
            page: targetPage,
            upcoming: _upcoming,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(result.results);
        _hasMore = result.more;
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

  @override
  Widget build(BuildContext context) {
    final showFooter = _hasMore || _error != null;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(title: const Text('发行版本')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              children: [
                TextField(
                  controller: _controller,
                  decoration: InputDecoration(
                    hintText: '搜索发行版本…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.search),
                      onPressed: () {
                        _term = _controller.text.trim();
                        _fetch(reset: true);
                      },
                    ),
                  ),
                  onSubmitted: (_) {
                    _term = _controller.text.trim();
                    _fetch(reset: true);
                  },
                ),
                if (_term.isEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      GlassChip(
                        label: '刚刚发售',
                        selected: !_upcoming,
                        showCheckmark: true,
                        onTap: () {
                          if (!_upcoming) return;
                          _upcoming = false;
                          _fetch(reset: true);
                        },
                      ),
                      const SizedBox(width: 8),
                      GlassChip(
                        label: '即将发售',
                        selected: _upcoming,
                        showCheckmark: true,
                        onTap: () {
                          if (_upcoming) return;
                          _upcoming = true;
                          _fetch(reset: true);
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: _error != null && _items.isEmpty && !_loading
                ? VndbErrorView(
                    error: _error!,
                    onRetry: () => _fetch(reset: true),
                  )
                : _fetched && _items.isEmpty && !_loading
                    ? const Center(child: Text('未找到发行版本'))
                    : SilentPullToRefresh(
                        onRefresh: () => _fetch(reset: true),
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: EdgeInsets.only(bottom: bottomInset + 24),
                          itemCount: _items.length + (showFooter ? 1 : 0),
                          itemBuilder: (context, i) {
                            if (i >= _items.length) {
                              if (_error != null) {
                                return Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Center(
                                    child: TextButton.icon(
                                      onPressed: () => _fetch(),
                                      icon: const Icon(Icons.refresh_rounded,
                                          size: 18),
                                      label: Text(
                                        '${friendlyErrorMessage(_error!)} · 点击重试',
                                      ),
                                    ),
                                  ),
                                );
                              }
                              return const Padding(
                                padding: EdgeInsets.all(16),
                                child:
                                    Center(child: CircularProgressIndicator()),
                              );
                            }
                            final r = _items[i];
                            return ReleaseListCard(
                              release: r,
                              onTap: () => context.push('/release/${r.id}'),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
