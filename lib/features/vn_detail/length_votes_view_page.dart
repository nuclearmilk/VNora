import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/vndb_icons.dart';
import '../../widgets/silent_pull_to_refresh.dart';

/// Native viewer for VNDB's `/v<id>/lengthvotes` public play time statistics
/// and paginated user votes table.
class LengthVotesViewPage extends ConsumerStatefulWidget {
  const LengthVotesViewPage({
    super.key,
    required this.vnId,
    this.vnTitle,
  });

  final String vnId;
  final String? vnTitle;

  @override
  ConsumerState<LengthVotesViewPage> createState() =>
      _LengthVotesViewPageState();
}

class _LengthVotesViewPageState extends ConsumerState<LengthVotesViewPage> {
  final _scrollController = ScrollController();

  LengthVoteSortField _sort = LengthVoteSortField.date;
  bool _descending = true;

  List<LengthVoteSummaryRow> _summaryRows = const [];
  final List<PublicLengthVoteEntry> _entries = [];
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
      final data = await ref.read(vndbWebDataServiceProvider).fetchLengthVotes(
            widget.vnId,
            page: targetPage,
            sort: _sort,
            descending: _descending,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        if (data.summaryRows.isNotEmpty) {
          _summaryRows = data.summaryRows;
        }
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

  void _selectSort(LengthVoteSortField field) {
    if (_sort == field) {
      _descending = !_descending;
    } else {
      _sort = field;
      _descending = field != LengthVoteSortField.user;
    }
    _fetch(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('时长投票统计'),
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
              'https://vndb.org/${widget.vnId}/lengthvotes',
              title: '时长投票统计',
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SilentPullToRefresh(
        onRefresh: () => _fetch(reset: true),
        child: _buildBody(context, bottomInset),
      ),
    );
  }

  Widget _buildBody(BuildContext context, double bottomInset) {
    if (_entries.isEmpty && _summaryRows.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty && _summaryRows.isEmpty && _error != null) {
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

    final scheme = Theme.of(context).colorScheme;
    final showFooter = _entries.isNotEmpty && (_hasNext || _loading || _error != null);
    final itemCount = 2 + _entries.length + (showFooter ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 32),
      itemCount: _entries.isEmpty ? 3 : itemCount,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _buildSummaryCard(context);
        }
        if (index == 1) {
          return _buildSortBar(context, scheme);
        }
        if (_entries.isEmpty) {
          if (_loading) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (_error != null) {
            return Padding(
              padding: const EdgeInsets.only(top: 24),
              child: VndbErrorView(
                error: _error!,
                onRetry: () => _fetch(reset: true),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Column(
              children: [
                Icon(
                  Icons.hourglass_empty_rounded,
                  size: 44,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                const Text('该作品暂无公开的游玩时长投票'),
              ],
            ),
          );
        }

        final entryIdx = index - 2;
        if (entryIdx >= _entries.length) {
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
        return _LengthVoteEntryCard(entry: _entries[entryIdx]);
      },
    );
  }

  Widget _buildSummaryCard(BuildContext context) {
    if (_summaryRows.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    LengthVoteSummaryRow? totalRow;
    final speedRows = <LengthVoteSummaryRow>[];
    for (final row in _summaryRows) {
      if (row.speed.toLowerCase() == 'total') {
        totalRow = row;
      } else {
        speedRows.add(row);
      }
    }
    final totalVotes = totalRow?.votes ??
        speedRows.fold<int>(0, (sum, r) => sum + r.votes);

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              const Text(
                '游玩时长分布汇总',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '共 $totalVotes 票',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
              ),
            ],
          ),
          if (totalRow != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                _headlineMetric(context, totalRow.median, '中位数', highlight: true),
                _headlineMetric(context, totalRow.average, '平均值'),
                _headlineMetric(context, totalRow.stddev, '标准差'),
              ],
            ),
          ],
          if (speedRows.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, thickness: 1, color: glass.hairlineDivider),
            const SizedBox(height: 12),
            for (var i = 0; i < speedRows.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _buildSpeedRow(context, speedRows[i], totalVotes, scheme, glass),
            ],
          ],
        ],
      ),
    );
  }

  Widget _headlineMetric(
    BuildContext context,
    String value,
    String label, {
    bool highlight = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        children: [
          Text(
            value.isEmpty ? '-' : value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: highlight ? scheme.primary : scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpeedRow(
    BuildContext context,
    LengthVoteSummaryRow row,
    int totalVotes,
    ColorScheme scheme,
    AppGlassTheme glass,
  ) {
    final ratio = totalVotes > 0 ? (row.votes / totalVotes).clamp(0.0, 1.0) : 0.0;
    final pct = (ratio * 100).round();
    final isNormal = row.speed.toLowerCase() == 'normal';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: isNormal
                    ? scheme.primary.withValues(alpha: 0.16)
                    : glass.pillBg,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${row.localizedSpeed} · ${row.speed}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '中位 ${row.median} · 平均 ${row.average}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${row.votes} 票 ($pct%)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Stack(
            children: [
              Container(height: 6, color: glass.pillBg),
              FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: isNormal
                        ? scheme.primary
                        : scheme.primary.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSortBar(BuildContext context, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final field in LengthVoteSortField.values) ...[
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
    );
  }
}

class _LengthVoteEntryCard extends StatelessWidget {
  const _LengthVoteEntryCard({required this.entry});

  final PublicLengthVoteEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final isCountedSpeed = entry.speed != '-' && entry.speed.isNotEmpty;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      borderRadius: 18,
      enableBlur: false,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Text(
                entry.timeText,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: scheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: isCountedSpeed
                      ? glass.pillBg
                      : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  entry.localizedSpeed,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: isCountedSpeed
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                entry.date,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: entry.userId.isNotEmpty
                    ? () => context.push('/user/${entry.userId}')
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        entry.username,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              for (final rel in entry.releases)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => context.push('/release/${rel.id}'),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: glass.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (VndbIcons.langImage(rel.langCode, size: 12)
                            case final flag?) ...[
                          flag,
                          const SizedBox(width: 4),
                        ],
                        Text(
                          rel.id,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (entry.notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              entry.notes,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.4,
                    color: scheme.onSurface.withValues(alpha: 0.88),
                  ),
            ),
          ],
        ],
      ),
      ),
    );
  }
}
