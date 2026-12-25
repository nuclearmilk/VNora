import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Native viewer for VNDB's `/v<id>/votes` paginated public votes table.
class VnAllVotesPage extends ConsumerStatefulWidget {
  const VnAllVotesPage({
    super.key,
    required this.vnId,
    this.vnTitle,
  });

  final String vnId;
  final String? vnTitle;

  @override
  ConsumerState<VnAllVotesPage> createState() => _VnAllVotesPageState();
}

class _VnAllVotesPageState extends ConsumerState<VnAllVotesPage> {
  final _scrollController = ScrollController();

  VnVotesSortField _sort = VnVotesSortField.date;
  bool _descending = true;

  final List<VnPublicVoteRow> _entries = [];
  int _page = 1;
  int _totalPages = 1;
  bool _hasNext = false;
  bool _loading = false;
  Object? _error;
  int _epoch = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasNext || _error != null) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 360) {
      _fetch(reset: false);
    }
  }

  Future<void> _fetch({required bool reset}) async {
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
        _entries.clear();
        _page = 1;
        _hasNext = false;
      }
    });

    try {
      final data = await ref.read(vndbWebDataServiceProvider).fetchAllVotes(
            widget.vnId,
            page: targetPage,
            sort: _sort,
            descending: _descending,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _entries.addAll(data.entries);
        _page = targetPage;
        _totalPages = data.totalPages;
        _hasNext = data.hasNext;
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

  void _selectSort(VnVotesSortField field) {
    if (_sort == field) {
      _descending = !_descending;
    } else {
      _sort = field;
      _descending = field != VnVotesSortField.user;
    }
    _fetch(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stats = ref.watch(vnVoteStatsProvider(widget.vnId)).valueOrNull;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('全部投票'),
            if (widget.vnTitle != null && widget.vnTitle!.trim().isNotEmpty)
              Text(
                widget.vnTitle!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: scheme.onSurface),
            tooltip: '刷新',
            onPressed: () => _fetch(reset: true),
          ),
          IconButton(
            icon: Icon(Icons.public_rounded, color: scheme.onSurface),
            tooltip: '在网页查看',
            onPressed: () => openWebView(
              context,
              'https://vndb.org/${widget.vnId}/votes',
              title: '全部投票',
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // Optional compact summary banner when vote stats are cached
          if (stats != null && stats.hasVotes)
            _buildCompactHeader(context, stats),
          // Sort bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final field in VnVotesSortField.values) ...[
                          GlassChip(
                            label: field.label,
                            selected: _sort == field,
                            fontSize: 12,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            onTap: () => _selectSort(field),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_totalPages > 1)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      '$_page/$_totalPages 页',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _descending ? '当前倒序，点击切换正序' : '当前正序，点击切换倒序',
                  icon: Icon(
                    _descending
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  onPressed: () {
                    _descending = !_descending;
                    _fetch(reset: true);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: SilentPullToRefresh(
              onRefresh: () => _fetch(reset: true),
              child: _buildBody(context, bottomInset),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactHeader(BuildContext context, VnVoteStatsData stats) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 18,
      child: Row(
        children: [
          Text(
            stats.averageScore != null
                ? stats.averageScore!.toStringAsFixed(2)
                : '-',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: scheme.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '均分 · 共 ${stats.totalVotes} 票',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const Spacer(),
          if (stats.voteRank != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: glass.pillBg,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '人气 #${stats.voteRank}',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, double bottomInset) {
    if (_entries.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty && _error != null) {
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
    if (_entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
        children: [
          Icon(
            Icons.how_to_vote_outlined,
            size: 46,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          const Text(
            '该作品暂无公开投票记录',
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final showFooter = _hasNext || _loading || _error != null;

    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(12, 2, 12, bottomInset + 32),
      itemCount: _entries.length + (showFooter ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _entries.length) {
          if (_loading) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (_error != null) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: FilledButton.tonalIcon(
                  onPressed: () => _fetch(reset: false),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('加载失败，点击重试'),
                ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: () => _fetch(reset: false),
                icon: const Icon(Icons.expand_more_rounded, size: 18),
                label: Text('加载第 ${_page + 1} 页'),
              ),
            ),
          );
        }

        final row = _entries[index];
        return GlassCard(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          borderRadius: 16,
          enableBlur: false,
          onTap: (!row.isHidden && row.userId.isNotEmpty)
              ? () => context.push('/user/${row.userId}')
              : null,
          child: Row(
            children: [
              if (row.isHidden) ...[
                Icon(
                  Icons.lock_outline_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '隐藏用户',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          color: scheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                  ),
                ),
              ] else ...[
                Expanded(
                  child: Text(
                    row.username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '★ ${row.scoreText}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 78,
                child: Text(
                  row.date,
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              if (!row.isHidden && row.userId.isNotEmpty) ...[
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
