import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/theme_provider.dart';
import '../core/theme/app_backgrounds.dart';
import '../core/theme/app_theme.dart';

/// Paints the application's continuous backdrop behind all routes:
/// - In plain theme mode: Daylight Monet (`#E9EFFA`) for light mode, or
///   Luminous Aurora (`#060A12`) for dark mode.
/// - When a wallpaper is selected: renders the wallpaper behind a subtle scrim.
/// - When [ThemeSettings.auroraFlow] is enabled: overlays smooth, GPU-friendly
///   diffused radial light orbs and a flowing aurora sweep paced at ~20fps so
///   the signature 16-second drift remains visually smooth while slashing
///   120Hz GPU blur re-captures by ~83%.
class ThemedBackground extends ConsumerStatefulWidget {
  const ThemedBackground({
    super.key,
    required this.child,
    @visibleForTesting this.debugWallpaperProvider,
  });

  final Widget child;
  final ImageProvider<Object>? debugWallpaperProvider;

  /// Resolves the solid loading backdrop color from the user's in-app
  /// [ThemeMode] setting: pure white in day mode, pure black in night mode,
  /// and matching [platformBrightness] when set to [ThemeMode.system].
  static Color resolveStartupBackdropColor(
    ThemeMode mode,
    Brightness platformBrightness,
  ) {
    final isDark = switch (mode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformBrightness == Brightness.dark,
    };
    return isDark ? Colors.black : Colors.white;
  }

  @override
  ConsumerState<ThemedBackground> createState() => _ThemedBackgroundState();
}

class _ThemedBackgroundState extends ConsumerState<ThemedBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Discrete ~20fps phase notifier (320 steps per 16s cycle) so downstream
  /// `BackdropFilter` layers reuse cached blur textures across 5 out of 6
  /// frames on 120Hz displays while keeping the slow aurora visually fluid.
  final ValueNotifier<double> _pacedProgress = ValueNotifier<double>(0.0);
  static const int _stepsPerCycle = 320;
  int _lastStep = -1;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..addListener(_onTick);
    if (ref.read(themeNotifierProvider).auroraFlow) {
      _controller.repeat();
    }
  }

  void _onTick() {
    final step = (_controller.value * _stepsPerCycle).floor();
    if (step != _lastStep) {
      _lastStep = step;
      _pacedProgress.value = step / _stepsPerCycle;
    }
  }

  void _syncAnimation(bool enabled, bool disableAnimations) {
    final shouldRun = enabled && !disableAnimations;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    _pacedProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    ref.listen<bool>(
      themeNotifierProvider.select((s) => s.auroraFlow),
      (_, next) => _syncAnimation(next, disableAnimations),
    );

    final bgSlice = ref.watch(
      themeNotifierProvider.select(
        (s) => (
          backgroundId: s.backgroundId,
          customBackgroundPath: s.customBackgroundPath,
          auroraFlow: s.auroraFlow,
          mode: s.mode,
        ),
      ),
    );
    _syncAnimation(bgSlice.auroraFlow, disableAnimations);

    final bg = AppBackgrounds.byId(
      bgSlice.backgroundId,
      customPath: bgSlice.customBackgroundPath,
    );
    final hasBg = bg.id != 'none';
    final glass = AppGlassTheme.of(context);
    final seed = Theme.of(context).colorScheme.primary;
    final isDark = !glass.isLight;

    Widget? wallpaperLayer;
    if (hasBg) {
      final ImageProvider<Object> imageProvider;
      if (widget.debugWallpaperProvider != null) {
        imageProvider = widget.debugWallpaperProvider!;
      } else if (bg.id == 'custom' && bg.customPath != null) {
        imageProvider = FileImage(File(bg.customPath!));
      } else {
        imageProvider = AssetImage(bg.asset);
      }
      final placeholderColor = bg.id == 'custom'
          ? ThemedBackground.resolveStartupBackdropColor(
              bgSlice.mode,
              MediaQuery.platformBrightnessOf(context),
            )
          : glass.canvasBase;
      final scrimColor = bg.isDark
          ? Colors.black.withValues(alpha: 0.36)
          : Colors.white.withValues(alpha: 0.34);

      wallpaperLayer = _WallpaperImageLayer(
        imageProvider: imageProvider,
        placeholderColor: placeholderColor,
        scrimColor: scrimColor,
        fallbackColor: glass.canvasBase,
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
        if (bgSlice.auroraFlow)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: _pacedProgress,
                  builder: (context, progress, _) {
                    return CustomPaint(
                      painter: _AuroraGlowPainter(
                        progress: progress,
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

/// Renders the wallpaper image and its scrim without ever revealing the dark
/// `canvasBase` underneath during day-mode cold start:
/// - Pre-decoded / cached images render immediately on frame 1 at full opacity.
/// - While decoding asynchronously (`frame == null`), shows solid
///   [placeholderColor] (white in app day mode, black in app night mode) with
///   no dark scrim painted yet.
/// - When the first async frame arrives, keeps [placeholderColor] directly
///   underneath the opacity fade so day mode blends cleanly White -> Wallpaper
///   and night mode blends cleanly Black -> Wallpaper.
class _WallpaperImageLayer extends StatefulWidget {
  const _WallpaperImageLayer({
    required this.imageProvider,
    required this.placeholderColor,
    required this.scrimColor,
    required this.fallbackColor,
  });

  final ImageProvider<Object> imageProvider;
  final Color placeholderColor;
  final Color scrimColor;
  final Color fallbackColor;

  @override
  State<_WallpaperImageLayer> createState() => _WallpaperImageLayerState();
}

class _WallpaperImageLayerState extends State<_WallpaperImageLayer> {
  bool _sawUnloadedFrame = false;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Image(
        image: widget.imageProvider,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => ColoredBox(color: widget.fallbackColor),
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame == null) {
            _sawUnloadedFrame = true;
            return ColoredBox(color: widget.placeholderColor);
          }

          final wallpaperWithScrim = Stack(
            fit: StackFit.expand,
            children: [
              child,
              ColoredBox(color: widget.scrimColor),
            ],
          );

          // Already pre-decoded in main() or switching between saved wallpapers
          // via gaplessPlayback: paint directly at full opacity with zero flash.
          if (wasSynchronouslyLoaded || !_sawUnloadedFrame) {
            return wallpaperWithScrim;
          }

          // Cross-fade directly over placeholderColor (NOT over dark canvasBase)
          // so there is never an intermediate black flash in day mode.
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: widget.placeholderColor),
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                builder: (context, opacity, inner) => Opacity(
                  opacity: opacity,
                  child: inner,
                ),
                child: wallpaperWithScrim,
              ),
            ],
          );
        },
      ),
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

  static const _orbStops = [0.0, 0.48, 1.0];
  static const _sweepStops = [0.0, 0.55, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final t = progress * math.pi * 2;
    final sinT = math.sin(t);
    final cosT = math.cos(t);
    final atten = hasWallpaper ? 0.55 : 1.0;

    // Orb 1: Primary seed color drifting top-left <-> center
    _paintOrb(
      canvas,
      center: Offset(
        size.width * (0.20 + 0.14 * sinT),
        size.height * (0.16 + 0.10 * cosT),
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
      size.width * (0.50 + 0.22 * sinT),
      size.height * (0.48 + 0.14 * cosT),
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
        stops: _sweepStops,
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
        stops: _orbStops,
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
