import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/vn.dart';
import '../core/providers/theme_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/title_resolver.dart';
import 'glass_surface.dart';
import 'rating_bar.dart';
import 'vndb_icons.dart';

/// A single-layer frosted-glass card representing a single visual novel.
class VnCard extends ConsumerWidget {
  const VnCard({
    super.key,
    required this.vn,
    this.onTap,
    this.compactGrid = false,
  });

  final Vn vn;
  final VoidCallback? onTap;
  final bool compactGrid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(
      themeNotifierProvider.select(
        (s) => (
          titleDisplay: s.titleDisplay,
          hideListLangPlat: s.hideListLangPlat,
          effectiveCoverScale: s.effectiveCoverScale,
        ),
      ),
    );
    final titleMode = prefs.titleDisplay;
    final hideLangPlat = prefs.hideListLangPlat;
    final coverScale = prefs.effectiveCoverScale;
    final title = TitleResolver.resolve(vn, titleMode);
    final subtitle = TitleResolver.secondary(vn, titleMode);
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;

    Widget buildHorizontal(double? maxCoverWidth) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Cover(
            url: vn.image?.displayUrl,
            scale: coverScale,
            maxWidth: maxCoverWidth,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                      ),
                    ),
                    if (vn.rating != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: glass.pillBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '★ ${(vn.rating! / 10).toStringAsFixed(1)}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (subtitle != null && subtitle != title) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (vn.released != null ||
                    (!hideLangPlat &&
                        (vn.languages.isNotEmpty ||
                            vn.platforms.isNotEmpty))) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (vn.released != null)
                        _InfoChip(
                          icon: Icons.calendar_today_outlined,
                          label: vn.released!,
                        ),
                      if (!hideLangPlat && vn.languages.isNotEmpty)
                        VndbIcons.langRow(vn.languages),
                      if (!hideLangPlat && vn.platforms.isNotEmpty)
                        VndbIcons.platRow(vn.platforms),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: RatingBar(
                        rating: vn.rating,
                        votes: vn.votecount,
                        starSize: 14,
                        showValue: vn.rating == null || vn.votecount > 0,
                      ),
                    ),
                    if (vn.lengthMinutes != null)
                      Text(
                        '约 ${(vn.lengthMinutes! / 60).toStringAsFixed(1)}h',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    }

    return GlassCard(
      margin: compactGrid
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 5)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: EdgeInsets.all(compactGrid ? 10 : 12),
      borderRadius: compactGrid ? 18 : 22,
      enableBlur: false,
      onTap: onTap,
      child: !compactGrid
          ? buildHorizontal(140)
          : LayoutBuilder(
              builder: (context, constraints) {
                final useVertical = constraints.maxWidth < 230;
                if (useVertical) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: _Cover(
                          url: vn.image?.displayUrl,
                          scale: coverScale,
                          maxWidth: constraints.maxWidth,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              height: 1.25,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (vn.rating != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: glass.pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '★ ${(vn.rating! / 10).toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          if (vn.released != null)
                            _InfoChip(
                              icon: Icons.calendar_today_outlined,
                              label: vn.released!,
                            ),
                        ],
                      ),
                      if (!hideLangPlat &&
                          (vn.languages.isNotEmpty ||
                              vn.platforms.isNotEmpty)) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            if (vn.languages.isNotEmpty)
                              VndbIcons.langRow(vn.languages, size: 12),
                            if (vn.platforms.isNotEmpty)
                              VndbIcons.platRow(vn.platforms, size: 12),
                          ],
                        ),
                      ],
                    ],
                  );
                }

                return buildHorizontal(constraints.maxWidth * 0.42);
              },
            ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({this.url, this.scale = 1.0, this.maxWidth});
  final String? url;
  final double scale;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final rawWidth = 62.0 * scale;
    final width = (maxWidth != null && maxWidth!.isFinite && rawWidth > maxWidth!)
        ? maxWidth!
        : rawWidth;
    final height = width * (88.0 / 62.0);
    final radius = (14.0 * (width / 62.0)).clamp(10.0, 22.0);
    final cacheWidth = (width * 3).round().clamp(120, 600);
    final fallbackBg = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (url == null || url!.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          width: width,
          height: height,
          color: fallbackBg,
          child: const Icon(Icons.image_outlined, size: 26),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        memCacheWidth: cacheWidth,
        filterQuality: FilterQuality.medium,
        fadeInDuration: const Duration(milliseconds: 120),
        fit: BoxFit.cover,
        placeholder: (_, __) => Container(
          color: fallbackBg,
          width: width,
          height: height,
        ),
        errorWidget: (_, __, ___) => Container(
          color: fallbackBg,
          width: width,
          height: height,
          child: const Icon(Icons.broken_image_outlined, size: 22),
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: Theme.of(context).textTheme.bodySmall?.color),
        const SizedBox(width: 3),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}
