import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/vndb_client.dart';
import '../../core/i18n/vndb_zh.dart';
import '../../core/models/tag.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/silent_pull_to_refresh.dart';
import 'tag_detail_page.dart';

/// A searchable, paginated list of all tags with category filtering and
/// sort options.
class TagListPage extends ConsumerStatefulWidget {
  const TagListPage({super.key});

  @override
  ConsumerState<TagListPage> createState() => _TagListPageState();
}

class _TagListPageState extends ConsumerState<TagListPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  String _term = '';
  String? _category;
  String _sort = 'name';
  bool _countDescending = true;
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  final List<Tag> _items = [];
  bool _hasMore = true;
  bool _loading = false;
  bool _fetched = false;
  Object? _error;

  static const _categories = <_CategoryOption>[
    _CategoryOption(label: '全部', value: null),
    _CategoryOption(label: '内容', value: 'cont'),
    _CategoryOption(label: '色情', value: 'ero'),
    _CategoryOption(label: '技术', value: 'tech'),
  ];

  static const _sorts = <_SortOption>[
    _SortOption(label: '名称', value: 'name'),
    _SortOption(label: '数量', value: 'vn_count'),
  ];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasMore || _error != null) return;
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 250) {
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
        _items.clear();
        _page = 1;
        _hasMore = true;
      }
      _loading = true;
      _error = null;
    });
    try {
      final endpoint = ref.read(tagEndpointProvider);
      final result = _term.isEmpty
          ? await endpoint.list(
              page: targetPage,
              sort: _sort,
              reverse: _sort == 'vn_count' ? _countDescending : false,
              category: _category,
              cancelToken: token,
            )
          : await endpoint.search(_term, page: targetPage, cancelToken: token);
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

  void _selectSort(String value) {
    if (_sort == value) {
      if (value == 'vn_count') {
        _countDescending = !_countDescending;
        _fetch(reset: true);
      }
      return;
    }
    _sort = value;
    _fetch(reset: true);
  }

  void _toggleCountDirection() {
    _countDescending = !_countDescending;
    _fetch(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final showFooter = _hasMore || _error != null;
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('标签')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _controller,
                  decoration: InputDecoration(
                    hintText: '搜索标签（支持中/英文或 g ID）…',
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
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final cat in _categories) ...[
                        GlassChip(
                          label: cat.label,
                          selected: _category == cat.value,
                          showCheckmark: true,
                          onTap: () {
                            _category = cat.value;
                            _fetch(reset: true);
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Text('排序: ', style: TextStyle(fontSize: 12)),
                    for (final s in _sorts) ...[
                      GlassChip(
                        label: s.label,
                        selected: _sort == s.value,
                        showCheckmark: true,
                        onTap: () => _selectSort(s.value),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (_sort == 'vn_count') ...[
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _toggleCountDirection,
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
                                _countDescending
                                    ? Icons.arrow_downward_rounded
                                    : Icons.arrow_upward_rounded,
                                size: 14,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                _countDescending ? '从高到低' : '从低到高',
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
                  ],
                ),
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
                    ? const Center(child: Text('未找到标签'))
                    : SilentPullToRefresh(
                        onRefresh: () => _fetch(reset: true),
                        child: ListView.builder(
                          controller: _scrollController,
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
                            final t = _items[i];
                            return ListTile(
                              title: Text(VndbZh.tagTitle(t.id, t.name)),
                              subtitle: Text(
                                '${VndbZh.tagCategory(t.category)} · ${t.vnCount} VN',
                              ),
                              trailing: t.vnCount > 0
                                  ? CircleAvatar(
                                      radius: 14,
                                      backgroundColor: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer,
                                      child: Text(
                                        '${t.vnCount}',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                    )
                                  : null,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => TagDetailPage(tag: t),
                                ),
                              ),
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

class _CategoryOption {
  const _CategoryOption({required this.label, required this.value});
  final String label;
  final String? value;
}

class _SortOption {
  const _SortOption({required this.label, required this.value});
  final String label;
  final String value;
}
