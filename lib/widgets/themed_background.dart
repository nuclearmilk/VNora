import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/theme_provider.dart';
import '../core/theme/app_backgrounds.dart';
import '../core/theme/app_theme.dart';
import 'background_particles.dart';

/// Paints the application's continuous backdrop behind all routes:
/// - In plain theme mode: Daylight Monet (`#E9EFFA`) for light mode, or
///   Luminous Aurora (`#060A12`) for dark mode.
/// - When a wallpaper is selected: renders the wallpaper behind a subtle scrim.
/// - Depending on [ThemeSettings.backgroundEffect]:
///   - [BackgroundEffect.none]: static theme backdrop or wallpaper.
///   - [BackgroundEffect.aurora]: overlays smooth, GPU-friendly diffused radial
///     light orbs and a flowing aurora sweep paced at ~20fps so the signature
///     16-second drift remains visually smooth while slashing 120Hz GPU blur
///     re-captures by ~83%.
///   - [BackgroundEffect.rainGlass]: applies a real-time Impeller GLSL fragment
///     shader (`shaders/rain_glass.frag`) over the backdrop to render
///     accumulating and sliding raindrops with per-pixel lens refraction and
///     condensation fog wiping, falling back cleanly on non-Impeller backends.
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

  String? _cachedBgKey;
  ImageProvider<Object>? _cachedImageProvider;

  ImageProvider<Object>? _resolveWallpaperProvider(AppBackground bg) {
    if (bg.id == 'none') {
      _cachedBgKey = null;
      _cachedImageProvider = null;
      return null;
    }
    if (widget.debugWallpaperProvider != null) {
      return widget.debugWallpaperProvider;
    }
    final key = bg.id == 'custom' ? 'custom:${bg.customPath}' : 'asset:${bg.asset}';
    if (_cachedBgKey == key && _cachedImageProvider != null) {
      return _cachedImageProvider;
    }
    _cachedBgKey = key;
    if (bg.id == 'custom' && bg.customPath != null) {
      _cachedImageProvider = FileImage(File(bg.customPath!));
    } else {
      _cachedImageProvider = AssetImage(bg.asset);
    }
    return _cachedImageProvider;
  }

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

  void _syncAuroraAnimation(bool auroraEnabled, bool disableAnimations) {
    final shouldRun = auroraEnabled && !disableAnimations;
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
      (_, next) => _syncAuroraAnimation(next, disableAnimations),
    );

    final bgSlice = ref.watch(
      themeNotifierProvider.select(
        (s) => (
          backgroundId: s.backgroundId,
          customBackgroundPath: s.customBackgroundPath,
          auroraEnabled: s.auroraFlow,
          rainGlassEnabled: s.rainGlassEnabled,
          sakuraEnabled: s.sakuraEnabled,
          snowEnabled: s.snowEnabled,
          featherEnabled: s.featherEnabled,
          auroraIntensity: s.auroraIntensity,
          rainIntensity: s.rainIntensity,
          rainFog: s.rainFog,
          sakuraIntensity: s.sakuraIntensity,
          sakuraSpeed: s.sakuraSpeed,
          sakuraWind: s.sakuraWind,
          snowIntensity: s.snowIntensity,
          snowSpeed: s.snowSpeed,
          featherIntensity: s.featherIntensity,
          featherSpeed: s.featherSpeed,
          mode: s.mode,
        ),
      ),
    );
    _syncAuroraAnimation(bgSlice.auroraEnabled, disableAnimations);

    final bg = AppBackgrounds.byId(
      bgSlice.backgroundId,
      customPath: bgSlice.customBackgroundPath,
    );
    final hasBg = bg.id != 'none';
    final glass = AppGlassTheme.of(context);
    final seed = Theme.of(context).colorScheme.primary;
    final isDark = !glass.isLight;

    final imageProvider = _resolveWallpaperProvider(bg);
    final scrimColor = bg.isDark
        ? Colors.black.withValues(alpha: 0.36)
        : Colors.white.withValues(alpha: 0.34);

    Widget? wallpaperLayer;
    if (hasBg && imageProvider != null) {
      final placeholderColor = bg.id == 'custom'
          ? ThemedBackground.resolveStartupBackdropColor(
              bgSlice.mode,
              MediaQuery.platformBrightnessOf(context),
            )
          : glass.canvasBase;

      wallpaperLayer = _WallpaperImageLayer(
        imageProvider: imageProvider,
        placeholderColor: placeholderColor,
        scrimColor: scrimColor,
        fallbackColor: glass.canvasBase,
      );
    }

    final Widget auroraOverlay = RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _pacedProgress,
        builder: (context, progress, _) {
          return CustomPaint(
            painter: _AuroraGlowPainter(
              progress: progress,
              seed: seed,
              isDark: isDark,
              hasWallpaper: hasBg,
              intensity: bgSlice.auroraIntensity,
            ),
          );
        },
      ),
    );

    final Widget composedBackdrop = Stack(
      fit: StackFit.expand,
      children: [
        // Solid base canvas preventing flashes during route transitions.
        ColoredBox(color: glass.canvasBase),
        if (wallpaperLayer != null) wallpaperLayer,
        // Diffused ambient light orbs & flowing aurora layer. When rainGlass is
        // also active, aurora renders underneath it so raindrops refract the
        // live aurora glow naturally.
        if (bgSlice.auroraEnabled) IgnorePointer(child: auroraOverlay),
      ],
    );

    return Stack(
      children: [
        if (bgSlice.rainGlassEnabled)
          Positioned.fill(
            child: IgnorePointer(
              child: _RainGlassBackdrop(
                rainAmount: bgSlice.rainIntensity,
                fogAmount: bgSlice.rainFog,
                isDark: isDark,
                disableAnimations: disableAnimations,
                child: composedBackdrop,
              ),
            ),
          )
        else
          Positioned.fill(child: composedBackdrop),
        if (bgSlice.snowEnabled)
          Positioned.fill(
            child: IgnorePointer(
              child: SnowBackdrop(
                intensity: bgSlice.snowIntensity,
                speed: bgSlice.snowSpeed,
                isDark: isDark,
                disableAnimations: disableAnimations,
              ),
            ),
          ),
        if (bgSlice.sakuraEnabled)
          Positioned.fill(
            child: IgnorePointer(
              child: SakuraBackdrop(
                intensity: bgSlice.sakuraIntensity,
                speed: bgSlice.sakuraSpeed,
                wind: bgSlice.sakuraWind,
                isDark: isDark,
                disableAnimations: disableAnimations,
              ),
            ),
          ),
        if (bgSlice.featherEnabled)
          Positioned.fill(
            child: IgnorePointer(
              child: FeatherBackdrop(
                intensity: bgSlice.featherIntensity,
                speed: bgSlice.featherSpeed,
                isDark: isDark,
                disableAnimations: disableAnimations,
              ),
            ),
          ),
        AppBackdropScope(
          imageProvider: imageProvider,
          scrimColor: hasBg ? scrimColor : Colors.transparent,
          fallbackColor: glass.canvasBase,
          child: widget.child,
        ),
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
    this.intensity = 1.0,
  });

  final double progress;
  final Color seed;
  final bool isDark;
  final bool hasWallpaper;
  final double intensity;

  static const _orbStops = [0.0, 0.48, 1.0];
  static const _sweepStops = [0.0, 0.55, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final t = progress * math.pi * 2;
    final sinT = math.sin(t);
    final cosT = math.cos(t);
    final atten = (hasWallpaper ? 0.55 : 1.0) * intensity.clamp(0.15, 1.0);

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
        oldDelegate.hasWallpaper != hasWallpaper ||
        oldDelegate.intensity != intensity;
  }
}

/// Applies the GPU fragment shader (`shaders/rain_glass.frag`) directly to the
/// rendered backdrop layer via [ui.ImageFilter.shader] on Impeller, refracting
/// the user's wallpaper or theme surface through animated accumulating and
/// sliding raindrops with fog-wiping tracks.
///
/// Falls back to a lightweight [CustomPainter] overlay on non-Impeller backends
/// (e.g., Skia or unit-test runners) so the effect never throws.
class _RainGlassBackdrop extends StatefulWidget {
  const _RainGlassBackdrop({
    required this.rainAmount,
    required this.fogAmount,
    required this.isDark,
    required this.disableAnimations,
    required this.child,
  });

  final double rainAmount;
  final double fogAmount;
  final bool isDark;
  final bool disableAnimations;
  final Widget child;

  static const String _shaderAsset = 'shaders/rain_glass.frag';
  static Future<ui.FragmentProgram>? _programFuture;

  static Future<ui.FragmentProgram> _loadProgram() {
    return _programFuture ??= ui.FragmentProgram.fromAsset(_shaderAsset);
  }

  @override
  State<_RainGlassBackdrop> createState() => _RainGlassBackdropState();
}

class _RainGlassBackdropState extends State<_RainGlassBackdrop>
    with SingleTickerProviderStateMixin {
  static const int _frameIntervalUs = 33333; // ~30fps GPU pacing

  late final Ticker _ticker;
  final ValueNotifier<double> _timeSeconds = ValueNotifier<double>(4.2);
  int _lastStepUs = 0;
  ui.FragmentShader? _shader;
  bool _shaderReady = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    if (!widget.disableAnimations) {
      _ticker.start();
    }
    _initShader();
  }

  Future<void> _initShader() async {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    try {
      final program = await _RainGlassBackdrop._loadProgram();
      if (!mounted) return;
      final shader = program.fragmentShader();
      // Indices 0..1 (u_size) are populated by Impeller; initialize safely.
      shader.setFloat(0, 1.0);
      shader.setFloat(1, 1.0);
      _shader = shader;
      setState(() => _shaderReady = true);
    } catch (_) {
      // Fall back gracefully if the shader asset cannot be loaded.
    }
  }

  void _onTick(Duration elapsed) {
    final us = elapsed.inMicroseconds;
    if (us - _lastStepUs < _frameIntervalUs) return;
    _lastStepUs = us;
    // Wrap periodically well above visual repetition scales to keep float
    // precision crisp on mobile GPUs during long sessions.
    _timeSeconds.value = 4.2 + (us / 1000000.0) % 7200.0;
  }

  @override
  void didUpdateWidget(covariant _RainGlassBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.disableAnimations != oldWidget.disableAnimations) {
      if (widget.disableAnimations && _ticker.isActive) {
        _ticker.stop();
      } else if (!widget.disableAnimations && !_ticker.isActive) {
        _lastStepUs = 0;
        _ticker.start();
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _timeSeconds.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (_shaderReady && shader != null && ui.ImageFilter.isShaderFilterSupported) {
      return RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: _timeSeconds,
          child: widget.child,
          builder: (context, time, child) {
            shader
              ..setFloat(2, time)
              ..setFloat(3, widget.rainAmount)
              ..setFloat(4, widget.fogAmount)
              ..setFloat(5, widget.isDark ? 1.0 : 0.0);
            return ImageFiltered(
              imageFilter: ui.ImageFilter.shader(shader),
              child: child,
            );
          },
        ),
      );
    }

    // Fallback for non-Impeller backends or while the shader program compiles.
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          ValueListenableBuilder<double>(
            valueListenable: _timeSeconds,
            builder: (context, time, _) {
              return CustomPaint(
                painter: _RainGlassFallbackPainter(
                  time: time,
                  rainAmount: widget.rainAmount,
                  fogAmount: widget.fogAmount,
                  isDark: widget.isDark,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Lightweight Canvas fallback rendered only when [ui.ImageFilter.shader] is
/// unavailable (e.g., Skia backend or widget tests).
class _RainGlassFallbackPainter extends CustomPainter {
  const _RainGlassFallbackPainter({
    required this.time,
    required this.rainAmount,
    required this.fogAmount,
    required this.isDark,
  });

  final double time;
  final double rainAmount;
  final double fogAmount;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    if (fogAmount > 0.01) {
      final mistColor = isDark
          ? const Color(0xFFB8CCE4).withValues(alpha: 0.08 * fogAmount)
          : Colors.white.withValues(alpha: 0.14 * fogAmount);
      canvas.drawRect(Offset.zero & size, Paint()..color = mistColor);
    }

    final dropCount = (18 + (rainAmount * 42).round()).clamp(12, 64);
    final highlightPaint = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? 0.42 : 0.62);
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: isDark ? 0.22 : 0.12);

    for (var i = 0; i < dropCount; i++) {
      final seed = i * 12.9898;
      final fx = (math.sin(seed * 1.7) * 43758.5453) % 1.0;
      final fy0 = (math.sin(seed * 3.1 + 1.4) * 23421.631) % 1.0;
      final speed = 0.04 + ((math.sin(seed * 5.3) * 12345.6) % 1.0).abs() * 0.11;
      final r = 2.0 + ((math.sin(seed * 2.3) * 9876.5) % 1.0).abs() * 4.2;

      final x = fx.abs() * size.width;
      final y = ((fy0.abs() + time * speed) % 1.08 - 0.04) * size.height;

      canvas.drawOval(
        Rect.fromCenter(center: Offset(x + 0.6, y + 1.2), width: r * 1.9, height: r * 2.4),
        shadowPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: r * 1.8, height: r * 2.3),
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.3, -0.35),
            colors: [
              Colors.white.withValues(alpha: isDark ? 0.35 : 0.55),
              Colors.white.withValues(alpha: 0.06),
              Colors.black.withValues(alpha: isDark ? 0.24 : 0.12),
            ],
          ).createShader(
            Rect.fromCenter(center: Offset(x, y), width: r * 2.0, height: r * 2.4),
          ),
      );
      canvas.drawCircle(
        Offset(x - r * 0.28, y - r * 0.34),
        math.max(0.7, r * 0.24),
        highlightPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RainGlassFallbackPainter oldDelegate) {
    return oldDelegate.time != time ||
        oldDelegate.rainAmount != rainAmount ||
        oldDelegate.fogAmount != fogAmount ||
        oldDelegate.isDark != isDark;
  }
}
