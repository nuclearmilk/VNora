import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/theme_provider.dart';
import '../core/theme/app_theme.dart';

/// Paints the application's continuous backdrop behind all routes:
/// - In plain theme mode: Daylight Monet (`#E9EFFA`) for light mode, or
///   Luminous Aurora (`#060A12`) for dark mode.
/// - When a wallpaper is selected: renders the wallpaper behind a subtle scrim.
/// - When [ThemeSettings.auroraFlow] is enabled: overlays smooth, GPU-friendly
///   diffused radial light orbs and a flowing aurora sweep so translucent
///   frosted-glass cards refract ambient color softly.
class ThemedBackground extends ConsumerStatefulWidget {
  const ThemedBackground({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ThemedBackground> createState() => _ThemedBackgroundState();
}

class _ThemedBackgroundState extends ConsumerState<ThemedBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
    if (ref.read(themeNotifierProvider).auroraFlow) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      themeNotifierProvider.select((s) => s.auroraFlow),
      (prev, next) {
        if (next && !_controller.isAnimating) {
          _controller.repeat();
        } else if (!next && _controller.isAnimating) {
          _controller.stop();
        }
      },
    );

    final theme = ref.watch(themeNotifierProvider);
    final bg = theme.background;
    final hasBg = bg.id != 'none';
    final glass = AppGlassTheme.of(context);
    final seed = Theme.of(context).colorScheme.primary;
    final isDark = !glass.isLight;

    final mq = MediaQuery.of(context);
    final decodeWidth = (mq.size.width * mq.devicePixelRatio).round().clamp(480, 1440);

    Widget? wallpaperLayer;
    if (hasBg) {
      final image = bg.id == 'custom' && bg.customPath != null
          ? Image.file(
              File(bg.customPath!),
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
            )
          : Image.asset(
              bg.asset,
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
            );
      wallpaperLayer = Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: image),
          ColoredBox(
            color: bg.isDark
                ? Colors.black.withValues(alpha: 0.36)
                : Colors.white.withValues(alpha: 0.34),
          ),
        ],
      );
    }

    return Stack(
      children: [
        // Solid base canvas preventing flashes during route transitions.
        Positioned.fill(
          child: ColoredBox(color: glass.canvasBase),
        ),
        if (wallpaperLayer != null) Positioned.fill(child: wallpaperLayer),
        // Diffused ambient light orbs & flowing aurora layer.
        if (theme.auroraFlow)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    return CustomPaint(
                      painter: _AuroraGlowPainter(
                        progress: _controller.value,
                        seed: seed,
                        isDark: isDark,
                        hasWallpaper: hasBg,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}

class _AuroraGlowPainter extends CustomPainter {
  _AuroraGlowPainter({
    required this.progress,
    required this.seed,
    required this.isDark,
    required this.hasWallpaper,
  });

  final double progress;
  final Color seed;
  final bool isDark;
  final bool hasWallpaper;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final t = progress * math.pi * 2;
    final atten = hasWallpaper ? 0.55 : 1.0;

    // Strictly integer angular frequencies (1*t, 2*t) guarantee progress=0.0
    // and progress=1.0 match identically in both position and velocity for a
    // seamless infinite loop.
    // Orb 1: Primary seed color drifting top-left <-> center
    _paintOrb(
      canvas,
      center: Offset(
        size.width * (0.20 + 0.14 * math.sin(t)),
        size.height * (0.16 + 0.10 * math.cos(t)),
      ),
      radius: size.width * 0.62,
      color: seed.withValues(alpha: (isDark ? 0.38 : 0.34) * atten),
    );

    // Orb 2: Lavender / Violet drifting mid-right
    _paintOrb(
      canvas,
      center: Offset(
        size.width * (0.84 - 0.14 * math.cos(t + 0.7)),
        size.height * (0.34 + 0.12 * math.sin(2 * t + 0.3)),
      ),
      radius: size.width * 0.58,
      color: const Color(0xFFA855F7)
          .withValues(alpha: (isDark ? 0.28 : 0.24) * atten),
    );

    // Orb 3: Electric cyan drifting mid-left
    _paintOrb(
      canvas,
      center: Offset(
        size.width * (0.18 + 0.12 * math.cos(t + 1.4)),
        size.height * (0.62 - 0.10 * math.sin(t + 0.5)),
      ),
      radius: size.width * 0.56,
      color: const Color(0xFF38BDF8)
          .withValues(alpha: (isDark ? 0.28 : 0.28) * atten),
    );

    // Orb 4: Soft sakura coral drifting bottom-right
    _paintOrb(
      canvas,
      center: Offset(
        size.width * (0.76 + 0.12 * math.sin(t + 1.2)),
        size.height * (0.86 - 0.08 * math.cos(2 * t)),
      ),
      radius: size.width * 0.60,
      color: const Color(0xFFF472B6)
          .withValues(alpha: (isDark ? 0.22 : 0.20) * atten),
    );

    // Diagonal flowing aurora sweep across the center
    final sweepCenter = Offset(
      size.width * (0.50 + 0.22 * math.sin(t)),
      size.height * (0.48 + 0.14 * math.cos(t)),
    );
    final sweepRect = Rect.fromCenter(
      center: sweepCenter,
      width: size.width * 1.35,
      height: size.height * 0.42,
    );
    final sweepPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Color.lerp(seed, const Color(0xFF06B6D4), 0.4)!
              .withValues(alpha: (isDark ? 0.22 : 0.18) * atten),
          const Color(0xFF6366F1)
              .withValues(alpha: (isDark ? 0.12 : 0.10) * atten),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(sweepRect);
    canvas.drawOval(sweepRect, sweepPaint);
  }

  void _paintOrb(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          color,
          color.withValues(alpha: color.a * 0.38),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(rect);
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _AuroraGlowPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.seed != seed ||
        oldDelegate.isDark != isDark ||
        oldDelegate.hasWallpaper != hasWallpaper;
  }
}
