import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';

/// Modern Material 3 Expressive vote distribution chart + recent votes card
/// placed at the bottom of the VN Detail overview tab.
///
/// All colors derive dynamically from [Theme.of(context).colorScheme] and
/// [AppGlassTheme.of(context)] so it blends seamlessly with frosted glass,
/// dark aurora, and 0% opacity custom wallpaper themes.
class VnVoteStatsSection extends ConsumerStatefulWidget {
  const VnVoteStatsSection({
    super.key,
    required this.vnId,
    this.vnTitle,
    this.onOpenReviewsTab,
  });

  final String vnId;
  final String? vnTitle;

  /// When non-null (i.e. the Reviews tab is enabled in settings), tapping the
  /// review count badge jumps straight to the native Reviews tab.
  final VoidCallback? onOpenReviewsTab;

  @override
  ConsumerState<VnVoteStatsSection> createState() => _VnVoteStatsSectionState();
}

class _VnVoteStatsSectionState extends ConsumerState<VnVoteStatsSection> {
  int? _selectedScore;

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(vnVoteStatsProvider(widget.vnId));
    return statsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: '投票分布',
              icon: Icons.bar_chart_rounded,
              padding: EdgeInsets.only(top: 4, bottom: 8),
            ),
            GlassCard(
              padding: EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            ),
          ],
        ),
      ),
      error: (_, __) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: '投票分布',
              icon: Icons.bar_chart_rounded,
              padding: EdgeInsets.only(top: 4, bottom: 8),
            ),
            GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '投票分布暂未加载成功',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        ref.invalidate(vnVoteStatsProvider(widget.vnId)),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      data: (stats) {
        if (stats == null || !stats.hasVotes) {
          return const SizedBox.shrink();
        }
        return _buildLoaded(context, stats);
      },
    );
  }

  Widget _buildLoaded(BuildContext context, VnVoteStatsData stats) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final maxCount = stats.maxBucketCount > 0 ? stats.maxBucketCount : 1;
    final peakScore = stats.peakScore;
    final activeScore = _selectedScore ?? peakScore;
    final activeCount = stats.buckets[activeScore] ?? 0;
    final activePct = stats.totalVotes > 0
        ? (activeCount * 100.0 / stats.totalVotes)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: '投票分布',
            icon: Icons.bar_chart_rounded,
            padding: EdgeInsets.only(top: 4, bottom: 8),
          ),
          GlassCard(
            padding: const EdgeInsets.all(16),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                // Top metric headline + interactive score callout
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              stats.averageScore != null
                                  ? stats.averageScore!.toStringAsFixed(2)
                                  : '-',
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                height: 1.05,
                                color: scheme.primary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '/ 10',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '共 ${stats.totalVotes} 票',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (stats.voteRank != null ||
                              stats.averageRank != null)
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              alignment: WrapAlignment.end,
                              children: [
                                if (stats.voteRank != null)
                                  _rankPill(
                                    '人气 #${stats.voteRank}',
                                    glass.pillBg,
                                    scheme.primary,
                                  ),
                                if (stats.averageRank != null)
                                  _rankPill(
                                    '均分 #${stats.averageRank}',
                                    glass.pillBg,
                                    scheme.primary,
                                  ),
                              ],
                            ),
                          const SizedBox(height: 8),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            child: Container(
                              key: ValueKey('insight_$activeScore'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(
                                  alpha: glass.isLight ? 0.12 : 0.22,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${_selectedScore == null ? '最多' : '已选'} $activeScore 分 · '
                                '$activeCount 票 (${activePct.toStringAsFixed(1)}%)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // 10 -> 1 Google Material 3 Expressive pill bar chart
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 460),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, _) {
                    return Column(
                      children: [
                        for (var score = 10; score >= 1; score--)
                          _buildBarRow(
                            context,
                            score: score,
                            count: stats.buckets[score] ?? 0,
                            totalVotes: stats.totalVotes,
                            maxCount: maxCount,
                            isPeak: score == peakScore,
                            isSelected: _selectedScore == score,
                            animProgress: progress,
                            scheme: scheme,
                            glass: glass,
                          ),
                      ],
                    );
                  },
                ),

                // Recent votes sub-section (stacked cleanly for mobile)
                if (stats.recentVotes.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: glass.hairlineDivider,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 15,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 5),
                      const Text(
                        '最近投票',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          final title = widget.vnTitle;
                          final suffix = (title != null && title.isNotEmpty)
                              ? '?title=${Uri.encodeComponent(title)}'
                              : '';
                          context.push('/vn/${widget.vnId}/votes$suffix');
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            '查看全部',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ),
                      if (stats.reviewCount > 0) ...[
                        const SizedBox(width: 6),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            if (widget.onOpenReviewsTab != null) {
                              widget.onOpenReviewsTab!();
                            } else {
                              openWebView(
                                context,
                                'https://vndb.org/${widget.vnId}/reviews#review',
                                title: '用户评论',
                              );
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: glass.pillBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${stats.reviewCount} 篇评论 »',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final v in stats.recentVotes)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => context.push('/user/${v.userId}'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 5,
                          horizontal: 2,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                v.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: glass.pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '★ ${v.scoreText}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              v.date,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontSize: 11,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBarRow(
    BuildContext context, {
    required int score,
    required int count,
    required int totalVotes,
    required int maxCount,
    required bool isPeak,
    required bool isSelected,
    required double animProgress,
    required ColorScheme scheme,
    required AppGlassTheme glass,
  }) {
    final rawRatio = maxCount > 0 ? (count / maxCount).clamp(0.0, 1.0) : 0.0;
    final fillRatio = (rawRatio * animProgress).clamp(0.0, 1.0);
    final pct = totalVotes > 0 ? (count * 100.0 / totalVotes) : 0.0;
    final emphasized = isSelected || (_selectedScore == null && isPeak);

    final trackColor = scheme.primary.withValues(
      alpha: glass.isLight ? 0.10 : 0.16,
    );

    final barStartColor = emphasized
        ? scheme.primary
        : scheme.primary.withValues(
            alpha: (0.42 + 0.40 * rawRatio).clamp(0.42, 0.85),
          );
    final barEndColor = emphasized
        ? (Color.lerp(scheme.primary, scheme.tertiary, 0.25) ?? scheme.primary)
        : scheme.primary.withValues(
            alpha: (0.30 + 0.42 * rawRatio).clamp(0.30, 0.78),
          );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          setState(() {
            _selectedScore = _selectedScore == score ? null : score;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3.5, horizontal: 2),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '$score',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
                    color: emphasized
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.78),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Stack(
                    children: [
                      Container(
                        height: 11,
                        decoration: BoxDecoration(
                          color: trackColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      if (count > 0)
                        FractionallySizedBox(
                          widthFactor: fillRatio < 0.025 ? 0.025 : fillRatio,
                          child: Container(
                            height: 11,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [barEndColor, barStartColor],
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 9),
              SizedBox(
                width: 42,
                child: Text(
                  '$count',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
                    color: emphasized ? scheme.primary : scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 38,
                child: Text(
                  '${pct.toStringAsFixed(pct >= 10 ? 0 : 1)}%',
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rankPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
