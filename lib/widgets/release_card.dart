import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/release.dart';
import '../core/providers/theme_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/title_resolver.dart';
import 'glass_surface.dart';
import 'vndb_icons.dart';

/// A compact vertical frosted-glass card for a release entry in home carousels.
class ReleaseCard extends ConsumerWidget {
  const ReleaseCard({super.key, required this.release, this.onTap});

  final Release release;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    TitleDisplayMode titleMode = TitleDisplayMode.romanized;
    try {
      titleMode = ref.watch(
        themeNotifierProvider.select((s) => s.titleDisplay),
      );
    } catch (_) {
      // Fallback safely in isolated widget tests without SharedPreferences override.
    }
    final displayTitle = TitleResolver.resolveRelease(release, titleMode);
    final img = release.coverUrl;
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fallbackBg = scheme.surfaceContainerHighest.withValues(alpha: 0.6);

    return GlassCard(
      borderRadius: 20,
      enableBlur: false,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: SizedBox(
              height: 88,
              width: double.infinity,
              child: img != null
                  ? CachedNetworkImage(
                      imageUrl: img,
                      memCacheWidth: 324,
                      filterQuality: FilterQuality.medium,
                      fadeInDuration: const Duration(milliseconds: 120),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      placeholder: (_, __) => Container(color: fallbackBg),
                      errorWidget: (_, __, ___) => Container(
                        color: fallbackBg,
                        child: const Icon(Icons.album_outlined, size: 28),
                      ),
                    )
                  : Container(
                      color: fallbackBg,
                      child: const Icon(Icons.album_outlined, size: 28),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                        height: 1.2,
                      ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    if (release.released != null)
                      _MiniPill(
                        release.released!,
                        bg: glass.pillBg,
                        fg: scheme.primary,
                      ),
                    if (release.platforms.isNotEmpty)
                      _MiniPill(
                        release.platforms.join(', '),
                        bg: glass.hairlineDivider,
                        fg: scheme.onSurfaceVariant,
                      ),
                    if (release.official)
                      _MiniPill(
                        'Official',
                        bg: glass.pillBg,
                        fg: scheme.primary,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontal frosted-glass release list card matching [VnCard]'s list layout:
/// portrait cover on the left and title, date, language/platform icons, and
/// status badges on the right.
class ReleaseListCard extends ConsumerWidget {
  const ReleaseListCard({
    super.key,
    required this.release,
    this.onTap,
  });

  final Release release;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    TitleDisplayMode titleMode = TitleDisplayMode.romanized;
    bool hideLangPlat = true;
    double coverScale = 1.0;
    try {
      final prefs = ref.watch(
        themeNotifierProvider.select(
          (s) => (
            titleDisplay: s.titleDisplay,
            hideListLangPlat: s.hideListLangPlat,
            effectiveCoverScale: s.effectiveCoverScale,
          ),
        ),
      );
      titleMode = prefs.titleDisplay;
      hideLangPlat = prefs.hideListLangPlat;
      coverScale = prefs.effectiveCoverScale;
    } catch (_) {
      // Fallback safely in isolated widget tests without SharedPreferences override.
    }

    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final img = release.coverUrl;
    final langCodes = [
      for (final l in release.languages)
        if (l.lang.isNotEmpty) l.lang,
    ];
    final primaryTitle = TitleResolver.resolveRelease(release, titleMode);
    final secondaryTitle = TitleResolver.secondaryRelease(release, titleMode);

    return GlassCard(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(12),
      borderRadius: 22,
      enableBlur: false,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ReleasePortraitCover(
            url: img,
            scale: coverScale,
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
                        primaryTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _MiniPill(
                      release.official ? 'Official' : '非官方',
                      bg: release.official
                          ? glass.pillBg
                          : glass.hairlineDivider,
                      fg: release.official
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (secondaryTitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    secondaryTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (release.released != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 12,
                            color: Theme.of(context).textTheme.bodySmall?.color,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            release.released!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    if (!hideLangPlat && langCodes.isNotEmpty)
                      VndbIcons.langRow(langCodes),
                    if (!hideLangPlat && release.platforms.isNotEmpty)
                      VndbIcons.platRow(release.platforms),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    if (release.platforms.isNotEmpty)
                      _MiniPill(
                        release.platforms.join(' / '),
                        bg: glass.hairlineDivider,
                        fg: scheme.onSurfaceVariant,
                      ),
                    if (release.patch)
                      _MiniPill(
                        'Patch',
                        bg: glass.pillBg,
                        fg: scheme.primary,
                      ),
                    if (release.freeware)
                      _MiniPill(
                        '免费',
                        bg: glass.pillBg,
                        fg: scheme.primary,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReleasePortraitCover extends StatelessWidget {
  const _ReleasePortraitCover({this.url, this.scale = 1.0});

  final String? url;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final width = (62.0 * scale).clamp(48.0, 140.0);
    final height = width * (88.0 / 62.0);
    final radius = (14.0 * (width / 62.0)).clamp(10.0, 20.0);
    final cacheWidth = (width * 3).round().clamp(120, 600);
    final fallbackBg = Theme.of(context).colorScheme.surfaceContainerHighest;

    if (url == null || url!.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          width: width,
          height: height,
          color: fallbackBg,
          child: const Icon(Icons.album_outlined, size: 26),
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
          child: const Icon(Icons.album_outlined, size: 24),
        ),
      ),
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill(this.label, {required this.bg, required this.fg});
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
