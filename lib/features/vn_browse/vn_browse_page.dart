import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/endpoints/vn_endpoint.dart';
import '../../core/models/vn.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/vn_card.dart';
import '../../widgets/vn_card_grid.dart';
import '../../widgets/silent_pull_to_refresh.dart';

class _VnBrowseSortOption {
  const _VnBrowseSortOption({
    required this.value,
    required this.label,
    required this.defaultReverse,
    required this.ascLabel,
    required this.descLabel,
  });

  final String value;
  final String label;
  final bool defaultReverse;
  final String ascLabel;
  final String descLabel;
}

/// Browse all Visual Novels on VNDB (corresponding to `vndb.org/v`),
/// with selectable sort field and ascending/descending order.
class VnBrowsePage extends ConsumerStatefulWidget {
  const VnBrowsePage({
    super.key,
    this.initialSort,
    this.initialReverse,
  });

  /// Optional initial sort field (e.g. `'id'`, `'votecount'`, `'rating'`,
  /// `'released'`, `'title'`). Defaults to `'votecount'` when omitted or
  /// unrecognized.
  final String? initialSort;

  /// Optional initial sort direction. Defaults to the selected sort option's
  /// `defaultReverse` when omitted.
  final bool? initialReverse;

  @override
  ConsumerState<VnBrowsePage> createState() => _VnBrowsePageState();
}

class _VnBrowsePageState extends ConsumerState<VnBrowsePage> {
  static const _sortOptions = <_VnBrowseSortOption>[
    _VnBrowseSortOption(
      value: 'votecount',
      label: '投票数',
      defaultReverse: true,
      ascLabel: '1→9',
      descLabel: '9→1',
    ),
    _VnBrowseSortOption(
      value: 'rating',
      label: '贝叶斯评分',
      defaultReverse: true,
      ascLabel: '低→高',
      descLabel: '高→低',
    ),
    _VnBrowseSortOption(
      value: 'released',
      label: '发布日期',
      defaultReverse: true,
      ascLabel: '旧→新',
      descLabel: '新→旧',
    ),
    _VnBrowseSortOption(
      value: 'title',
      label: '标题',
      defaultReverse: false,
      ascLabel: 'A→Z',
      descLabel: 'Z→A',
    ),
    _VnBrowseSortOption(
      value: 'id',
      label: '添加日期 (ID)',
      defaultReverse: true,
      ascLabel: '旧→新',
      descLabel: '新→旧',
    ),
  ];

  final _scrollController = ScrollController();
  final Map<String, GlobalKey> _sortChipKeys = {
    for (final opt in _sortOptions) opt.value: GlobalKey(),
  };
  final List<Vn> _items = [];
  late String _sort;
  late bool _reverse;
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  _VnBrowseSortOption get _currentSortOption => _sortOptions.firstWhere(
        (o) => o.value == _sort,
        orElse: () => _sortOptions.first,
      );

  @override
  void initState() {
    super.initState();
    final matched = _sortOptions.firstWhere(
      (o) => o.value == widget.initialSort,
      orElse: () => _sortOptions.first,
    );
    _sort = matched.value;
    _reverse = widget.initialReverse ?? matched.defaultReverse;
    _scrollController.addListener(_onScroll);
    if (_sort != _sortOptions.first.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final chipContext = _sortChipKeys[_sort]?.currentContext;
        if (chipContext != null && mounted) {
          Scrollable.ensureVisible(
            chipContext,
            alignment: 0.5,
            duration: Duration.zero,
          );
        }
      });
    }
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 500 &&
        !_loading &&
        _hasMore &&
        _error == null) {
      _fetch();
    }
  }

  Future<void> _fetch({bool reset = false}) async {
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
    try {
      final result = await ref.read(vnEndpointProvider).query(
            filters: [],
            fields: VnEndpoint.listFields,
            sort: _sort,
            reverse: _reverse,
            results: 25,
            page: targetPage,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(result.results);
        _page = targetPage;
        _hasMore = result.more;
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

  void _selectSort(_VnBrowseSortOption option) {
    if (_sort == option.value) {
      _reverse = !_reverse;
    } else {
      _sort = option.value;
      _reverse = option.defaultReverse;
    }
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _fetch(reset: true);
  }

  void _toggleReverse() {
    _reverse = !_reverse;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _fetch(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final columns = ref.watch(
      themeNotifierProvider.select((s) => s.effectiveVnCardColumns),
    );
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final activeOpt = _currentSortOption;

    return Scaffold(
      appBar: AppBar(
        title: const Text('视觉小说'),
        actions: [
          IconButton(
            icon: Icon(Icons.search_rounded, size: 22, color: scheme.onSurface),
            tooltip: '搜索',
            onPressed: () => context.push('/quick-search'),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          // Sort bar matching VNDB's Visual Novels browse sort options.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final opt in _sortOptions) ...[
                          GlassChip(
                            key: _sortChipKeys[opt.value],
                            label: opt.label,
                            selected: _sort == opt.value,
                            showCheckmark: false,
                            onTap: () => _selectSort(opt),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _toggleReverse,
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
                          _reverse
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 14,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          _reverse ? activeOpt.descLabel : activeOpt.ascLabel,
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
            child: SilentPullToRefresh(
              onRefresh: () => _fetch(reset: true),
              child: _buildBody(columns),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(int columns) {
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return ListView(
        children: [
          const SizedBox(height: 64),
          VndbErrorView(
            error: _error!,
            onRetry: () => _fetch(reset: true),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 160),
          Center(child: Text('暂无作品')),
        ],
      );
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return VnCardGridList(
      controller: _scrollController,
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(top: 2, bottom: bottomInset + 32),
      itemCount: _items.length,
      columns: columns,
      hasMore: _hasMore,
      errorText: _error != null ? '加载更多失败，请重试' : null,
      onRetryMore: () => _fetch(reset: false),
      itemBuilder: (context, i) {
        final vn = _items[i];
        return VnCard(
          vn: vn,
          compactGrid: columns > 1,
          onTap: () => context.push('/vn/${vn.id}'),
        );
      },
    );
  }
}
