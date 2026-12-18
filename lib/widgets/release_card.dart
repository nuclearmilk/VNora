import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/models/release.dart';
import '../core/theme/app_theme.dart';
import 'glass_surface.dart';

/// A compact frosted-glass card for a release entry.
class ReleaseCard extends StatelessWidget {
  const ReleaseCard({super.key, required this.release, this.onTap});

  final Release release;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final img = release.images.isNotEmpty
        ? (release.images.first.image?.thumbnail ??
            release.images.first.image?.url)
        : null;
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
                  release.title,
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
