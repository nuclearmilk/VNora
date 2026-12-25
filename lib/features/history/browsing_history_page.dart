import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/endpoints/vn_endpoint.dart';
import '../../core/models/vn.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/browsing_history_service.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/vn_card_grid.dart';
import '../../widgets/vndb_icons.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Displays the user's recently-viewed VNs, most-recent first.
class BrowsingHistoryPage extends ConsumerWidget {
  const BrowsingHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(browsingHistoryProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('浏览历史'),
        actions: [
          if (history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: '清空历史',
              onPressed: () => _confirmClear(context, ref),
            ),
        ],
      ),
      body: history.isEmpty
          ? _buildEmpty(context)
          : _HistoryList(history: history),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.history, size: 56),
          const SizedBox(height: 12),
          const Text('暂无浏览历史'),
          const SizedBox(height: 8),
          Text(
            '浏览过的 VN 会在此显示',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空历史'),
        content: const Text('确定清空所有浏览历史吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(browsingHistoryProvider.notifier).clear();
    }
  }
}

class _HistoryList extends ConsumerStatefulWidget {
  const _HistoryList({required this.history});
  final List<HistoryEntry> history;

  @override
  ConsumerState<_HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends ConsumerState<_HistoryList> {
  final Map<String, Vn> _cache = {};
  List<Vn> _vns = const [];
  Object? _error;
  bool _loading = true;
  int _epoch = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _syncFromHistory(forceRefresh: false);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  @override
  void didUpdateWidget(_HistoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.history.map((e) => e.vnId).toList();
    final newIds = widget.history.map((e) => e.vnId).toList();
    if (oldIds.length != newIds.length || !_listEquals(oldIds, newIds)) {
      _syncFromHistory(forceRefresh: false);
    }
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  List<Vn> _orderedFromCache(List<String> ids) => [
        for (final id in ids)
          if (_cache[id] case final vn?) vn,
      ];

  Future<void> _syncFromHistory({required bool forceRefresh}) async {
    final ids = widget.history.map((e) => e.vnId).toList();
    if (ids.isEmpty) {
      _cancelToken?.cancel('empty');
      setState(() {
        _vns = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    if (forceRefresh) {
      _cache.clear();
    }
    final missing = [
      for (final id in ids)
        if (!_cache.containsKey(id)) id,
    ];
    if (missing.isEmpty) {
      setState(() {
        _vns = _orderedFromCache(ids);
        _loading = false;
        _error = null;
      });
      return;
    }

    _cancelToken?.cancel('sync');
    final epoch = ++_epoch;
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _loading = _vns.isEmpty;
      _error = null;
    });
    try {
      final endpoint = ref.read(vnEndpointProvider);
      const batchSize = 25;
      for (var i = 0; i < missing.length; i += batchSize) {
        final chunk = missing.sublist(
          i,
          (i + batchSize).clamp(0, missing.length),
        );
        final filters = chunk.length == 1
            ? ['id', '=', chunk.first]
            : ['or', for (final id in chunk) ['id', '=', id]];
        final result = await endpoint.query(
          filters: filters,
          fields: VnEndpoint.listFields,
          sort: 'id',
          results: chunk.length,
          cancelToken: token,
        );
        if (!mounted || epoch != _epoch) return;
        for (final vn in result.results) {
          _cache[vn.id] = vn;
        }
      }
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _vns = _orderedFromCache(ids);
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
    final columns = ref.watch(
      themeNotifierProvider.select((s) => s.effectiveVnCardColumns),
    );
    if (_loading && _vns.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _vns.isEmpty) {
      return VndbErrorView(
        error: _error!,
        onRetry: () => _syncFromHistory(forceRefresh: true),
      );
    }
    if (_vns.isEmpty) {
      return const Center(child: Text('暂无浏览历史'));
    }
    final historyMap = {
      for (final e in widget.history) e.vnId: e.viewedAt,
    };
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return SilentPullToRefresh(
      onRefresh: () => _syncFromHistory(forceRefresh: true),
      child: VnCardGridList(
        padding: EdgeInsets.only(top: 4, bottom: bottomInset + 24),
        itemCount: _vns.length,
        columns: columns,
        itemBuilder: (context, i) {
          final vn = _vns[i];
          final viewedAt = historyMap[vn.id] ?? 0;
          return _HistoryTile(
            vn: vn,
            viewedAt: viewedAt,
            compactGrid: columns > 1,
            onRemove: () => ref
                .read(browsingHistoryProvider.notifier)
                .remove(vn.id),
          );
        },
      ),
    );
  }
}

class _HistoryTile extends ConsumerWidget {
  const _HistoryTile({
    required this.vn,
    required this.viewedAt,
    required this.onRemove,
    this.compactGrid = false,
  });

  final Vn vn;
  final int viewedAt;
  final VoidCallback onRemove;
  final bool compactGrid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(
      themeNotifierProvider.select(
        (s) => (s.titleDisplay, s.hideListLangPlat, s.effectiveCoverScale),
      ),
    );
    final title = TitleResolver.resolve(vn, prefs.$1);
    final hideLangPlat = prefs.$2;
    final coverScale = prefs.$3;
    final coverW = 52.0 * coverScale;
    final coverH = 74.0 * coverScale;
    final coverRadius = (12.0 * coverScale).clamp(8.0, 20.0);
    final cacheW = (coverW * 3).round().clamp(100, 560);
    return Dismissible(
      key: ValueKey('history_${vn.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: Colors.red,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      confirmDismiss: (_) async {
        return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('移除'),
            content: Text('从浏览历史移除 ${vn.title} 吗？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('移除'),
              ),
            ],
          ),
        );
      },
      onDismissed: (_) => onRemove(),
      child: GlassCard(
        margin: compactGrid
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 5)
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        padding: EdgeInsets.all(compactGrid ? 8 : 10),
        borderRadius: compactGrid ? 16 : 20,
        enableBlur: false,
        onTap: () => context.push('/vn/${vn.id}'),
        child: Row(
          children: [
            vn.image?.thumbnail != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(coverRadius),
                    child: CachedNetworkImage(
                      imageUrl: vn.image!.thumbnail!,
                      width: coverW,
                      height: coverH,
                      memCacheWidth: cacheW,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => Container(
                        width: coverW,
                        height: coverH,
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                      ),
                      errorWidget: (_, __, ___) => Container(
                        width: coverW,
                        height: coverH,
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined, size: 20),
                      ),
                    ),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(coverRadius),
                    child: Container(
                      width: coverW,
                      height: coverH,
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      child: const Icon(Icons.book_outlined),
                    ),
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (!hideLangPlat &&
                      (vn.languages.isNotEmpty || vn.platforms.isNotEmpty)) ...[
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (vn.languages.isNotEmpty)
                          VndbIcons.langRow(vn.languages),
                        if (vn.platforms.isNotEmpty)
                          VndbIcons.platRow(vn.platforms),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    _formatViewedAt(viewedAt),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  String _formatViewedAt(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final y = dt.year.toString();
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '浏览于 $y-$m-$d $h:$min';
  }
}
