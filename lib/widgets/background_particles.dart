import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Shared paced ticker wrapper powering ambient particle backdrops so GPU
/// pacing stays efficient and animations pause cleanly when
/// [disableAnimations] is enabled.
class _AmbientParticleHost extends StatefulWidget {
  const _AmbientParticleHost({
    required this.disableAnimations,
    required this.builder,
    this.frameIntervalUs = 33333, // ~30fps default pacing
  });

  final bool disableAnimations;
  final Widget Function(double timeSeconds) builder;
  final int frameIntervalUs;

  @override
  State<_AmbientParticleHost> createState() => _AmbientParticleHostState();
}

class _AmbientParticleHostState extends State<_AmbientParticleHost>
    with SingleTickerProviderStateMixin {
  static const double _initialOffsetSeconds = 12.5;

  late final Ticker _ticker;
  final ValueNotifier<double> _timeSeconds =
      ValueNotifier<double>(_initialOffsetSeconds);
  int _lastStepUs = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    if (!widget.disableAnimations) {
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final us = elapsed.inMicroseconds;
    if (us - _lastStepUs < widget.frameIntervalUs) return;
    _lastStepUs = us;
    // Wrap periodically well above visual repetition scales to keep float
    // precision crisp during long sessions.
    _timeSeconds.value = _initialOffsetSeconds + (us / 1000000.0) % 7200.0;
  }

  @override
  void didUpdateWidget(covariant _AmbientParticleHost oldWidget) {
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _timeSeconds,
        builder: (context, time, _) => widget.builder(time),
      ),
    );
  }
}

double _hash01(int seed, double salt) {
  final x = math.sin(seed * 12.9898 + salt * 78.233) * 43758.5453;
  return x - x.floorToDouble();
}

/// Renders layered drifting sakura petals with authentic obovate Somei-Yoshino
/// silhouettes across multiple viewing angles, pale blush-to-porcelain radial
/// gradients, subtle crosswind drift, lateral 3D tumble, and soft bokeh blur on
/// distant petals.
class SakuraBackdrop extends StatelessWidget {
  const SakuraBackdrop({
    super.key,
    required this.intensity,
    required this.speed,
    this.wind = 0.42,
    required this.isDark,
    required this.disableAnimations,
  });

  final double intensity;
  final double speed;

  /// Horizontal crosswind strength (`-1.0` blowing left .. `0.0` calm .. `+1.0` blowing right).
  final double wind;
  final bool isDark;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    return _AmbientParticleHost(
      disableAnimations: disableAnimations,
      builder: (time) => CustomPaint(
        painter: _SakuraPainter(
          time: time,
          intensity: intensity,
          speed: speed,
          wind: wind,
          isDark: isDark,
        ),
      ),
    );
  }
}

class _SakuraPetalSeed {
  const _SakuraPetalSeed({
    required this.x0,
    required this.y0,
    required this.depth,
    required this.variant,
    required this.fallSpeed,
    required this.swayAmp,
    required this.swayFreq,
    required this.swayPhase,
    required this.rot0,
    required this.rotSpeed,
    required this.flipPhase,
    required this.flipSpeed,
    required this.sizeScale,
    required this.tint,
  });

  final double x0;
  final double y0;
  final double depth;
  final int variant;
  final double fallSpeed;
  final double swayAmp;
  final double swayFreq;
  final double swayPhase;
  final double rot0;
  final double rotSpeed;
  final double flipPhase;
  final double flipSpeed;
  final double sizeScale;
  final double tint;
}

class _SakuraPainter extends CustomPainter {
  const _SakuraPainter({
    required this.time,
    required this.intensity,
    required this.speed,
    required this.wind,
    required this.isDark,
  });

  final double time;
  final double intensity;
  final double speed;
  final double wind;
  final bool isDark;

  static const int _maxPetals = 64;

  /// Four authentic obovate sakura petal silhouettes (narrow delicate stem
  /// base widening smoothly to soft shoulders with only a tiny clipped notch
  /// at the apex), including angled cup/crescent views like real drifting
  /// blossoms.
  static final List<Path> _petalPaths = [
    _buildFlatObovatePetal(),
    _buildAngledCupPetal(),
    _buildCrescentSidePetal(),
    _buildSlightlyCurledPetal(),
  ];

  static Path _buildFlatObovatePetal() {
    // Slender neck near base y=+1.02, broadest smoothly around y=-0.42,
    // gentle flattened top with a tiny crisp notch (width 0.13, depth 0.14).
    return Path()
      ..moveTo(0.0, 1.02)
      ..cubicTo(0.10, 0.78, 0.34, 0.36, 0.49, -0.06)
      ..cubicTo(0.58, -0.34, 0.56, -0.72, 0.34, -0.92)
      ..cubicTo(0.24, -1.00, 0.13, -0.98, 0.065, -0.92)
      ..lineTo(0.0, -0.79)
      ..lineTo(-0.065, -0.92)
      ..cubicTo(-0.13, -0.98, -0.24, -1.00, -0.34, -0.92)
      ..cubicTo(-0.56, -0.72, -0.58, -0.34, -0.49, -0.06)
      ..cubicTo(-0.34, 0.36, -0.10, 0.78, 0.0, 1.02)
      ..close();
  }

  static Path _buildAngledCupPetal() {
    // 45° oblique cup view: convex outer arc, softly tucked inner margin.
    return Path()
      ..moveTo(-0.04, 1.04)
      ..cubicTo(0.18, 0.78, 0.46, 0.28, 0.50, -0.24)
      ..cubicTo(0.52, -0.62, 0.36, -0.94, 0.14, -0.98)
      ..lineTo(0.06, -0.84)
      ..lineTo(-0.04, -0.94)
      ..cubicTo(-0.26, -0.90, -0.34, -0.54, -0.32, -0.12)
      ..cubicTo(-0.30, 0.36, -0.18, 0.78, -0.04, 1.04)
      ..close();
  }

  static Path _buildCrescentSidePetal() {
    // Sleek side-gliding curved petal (resembles an anime sakura petal).
    return Path()
      ..moveTo(-0.12, 1.04)
      ..cubicTo(0.18, 0.76, 0.42, 0.20, 0.36, -0.38)
      ..cubicTo(0.32, -0.72, 0.18, -0.96, 0.04, -1.02)
      ..cubicTo(0.06, -0.58, 0.04, -0.08, -0.04, 0.40)
      ..cubicTo(-0.10, 0.68, -0.18, 0.88, -0.12, 1.04)
      ..close();
  }

  static Path _buildSlightlyCurledPetal() {
    // Slightly asymmetric petal with one softly lifted lobe.
    return Path()
      ..moveTo(0.02, 1.00)
      ..cubicTo(0.16, 0.74, 0.44, 0.26, 0.52, -0.20)
      ..cubicTo(0.58, -0.56, 0.44, -0.88, 0.20, -0.98)
      ..cubicTo(0.14, -1.00, 0.08, -0.96, 0.04, -0.91)
      ..lineTo(-0.02, -0.79)
      ..lineTo(-0.08, -0.90)
      ..cubicTo(-0.20, -0.98, -0.38, -0.88, -0.46, -0.58)
      ..cubicTo(-0.54, -0.24, -0.40, 0.28, -0.14, 0.74)
      ..cubicTo(-0.06, 0.88, -0.01, 0.96, 0.02, 1.00)
      ..close();
  }

  static final List<_SakuraPetalSeed> _petals = List.generate(
    _maxPetals,
    (i) {
      final depth = _hash01(i, 1.1);
      final isNear = depth > 0.78;
      // Bias slightly toward natural flat & angled views with occasional sleek crescents.
      final vRoll = _hash01(i, 15.3);
      final variant = vRoll < 0.42
          ? 0
          : vRoll < 0.72
              ? 1
              : vRoll < 0.88
                  ? 3
                  : 2;
      return _SakuraPetalSeed(
        x0: _hash01(i, 2.3),
        y0: _hash01(i, 3.7),
        depth: depth,
        variant: variant,
        fallSpeed: 0.028 + depth * 0.048 + _hash01(i, 4.9) * 0.015,
        swayAmp: 0.020 + depth * 0.036 + _hash01(i, 6.4) * 0.014,
        swayFreq: 0.55 + _hash01(i, 7.1) * 0.85,
        swayPhase: _hash01(i, 8.3) * math.pi * 2,
        rot0: _hash01(i, 9.6) * math.pi * 2,
        rotSpeed: (_hash01(i, 10.7) - 0.5) * (isNear ? 1.15 : 0.85),
        flipPhase: _hash01(i, 11.4) * math.pi * 2,
        flipSpeed: 0.85 + _hash01(i, 12.8) * 1.35,
        sizeScale: 0.74 + _hash01(i, 13.5) * 0.44,
        tint: _hash01(i, 14.9),
      );
    },
    growable: false,
  );

  // Authentic Somei-Yoshino palette: soft blush concentrating right at the stem
  // base, fading smoothly to delicate porcelain snow-pink across the blade.
  static const _baseLight = Color(0xFFF3A1BE);
  static const _midLight = Color(0xFFFFDCE8);
  static const _tipLight = Color(0xFFFFF9FB);
  static const _backLight = Color(0xFFF7C1D4);

  static const _baseDark = Color(0xFFE07EA6);
  static const _midDark = Color(0xFFFAC7DA);
  static const _tipDark = Color(0xFFFFF4F8);
  static const _backDark = Color(0xFFE8A4C0);

  static const _gradStops = [0.0, 0.36, 1.0];
  static const _farBlur = MaskFilter.blur(BlurStyle.normal, 1.5);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final clampedWind = wind.clamp(-1.0, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final petalCount = (14 + (clampedIntensity * (_maxPetals - 14)).round())
        .clamp(12, _maxPetals);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);

    // Periodic spring breeze modulating crosswind strength smoothly.
    final gustWave = 0.72 + 0.28 * math.sin(t * 0.38) + 0.14 * math.cos(t * 0.87);
    final windAccel = clampedWind * gustWave;
    final windTilt = clampedWind * 0.32;

    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.020;

    for (var i = 0; i < petalCount; i++) {
      final p = _petals[i];
      final parallaxWind = 0.55 + p.depth * 0.90;
      final horizontalDrift = windAccel * 0.068 * parallaxWind;
      final sway = math.sin(t * p.swayFreq + p.swayPhase) * p.swayAmp +
          math.cos(t * p.swayFreq * 0.52 + p.swayPhase) * (p.swayAmp * 0.34);

      final rawY = (p.y0 + t * p.fallSpeed) % 1.20 - 0.10;
      final rawX = (p.x0 + t * horizontalDrift + sway) % 1.24 - 0.12;
      final wrappedX = rawX < -0.12 ? rawX + 1.24 : rawX;

      final pos = Offset(wrappedX * size.width, rawY * size.height);
      final scale = (baseUnit * (0.010 + p.depth * 0.017)) * p.sizeScale;
      final rotation = p.rot0 + t * p.rotSpeed + windTilt + sway * 3.8;

      // Side-on 3D tumble narrows petals gracefully without squashing into hearts.
      final flipCos = math.cos(t * p.flipSpeed + p.flipPhase);
      final flipScaleX =
          p.variant == 2 ? (0.72 + 0.28 * flipCos.abs()) : (0.24 + 0.76 * flipCos.abs());
      final isBackFace = flipCos < 0;

      final alpha = (isDark
              ? (0.28 + p.depth * 0.56)
              : (0.36 + p.depth * 0.52))
          .clamp(0.18, 0.90);

      final isFar = p.depth < 0.28;
      final petalPath = _petalPaths[p.variant];

      final baseColor = isBackFace
          ? (isDark ? _backDark : _backLight)
          : (isDark ? _baseDark : _baseLight);
      final midColor = Color.lerp(
        isDark ? _midDark : _midLight,
        isDark ? _tipDark : _tipLight,
        p.tint * 0.45,
      )!;
      final tipColor = isDark ? _tipDark : _tipLight;

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(rotation);
      canvas.scale(scale * flipScaleX, scale);

      final fillPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.0, 0.92),
          radius: 1.85,
          colors: [
            baseColor.withValues(alpha: alpha * 0.94),
            midColor.withValues(alpha: alpha * 0.92),
            tipColor.withValues(alpha: alpha * 0.80),
          ],
          stops: _gradStops,
        ).createShader(const Rect.fromLTWH(-0.65, -1.08, 1.30, 2.20));
      if (isFar) {
        fillPaint.maskFilter = _farBlur;
      }
      canvas.drawPath(petalPath, fillPaint);

      // Barely-there tint rim only on bright Daylight Monet canvases so
      // snow-white tips don't dissolve completely into light backgrounds.
      if (!isDark && !isFar) {
        edgePaint.color = const Color(0xFFE39AB6).withValues(alpha: 0.16 * alpha);
        canvas.drawPath(petalPath, edgePaint);
      }

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SakuraPainter oldDelegate) {
    return oldDelegate.time != time ||
        oldDelegate.intensity != intensity ||
        oldDelegate.speed != speed ||
        oldDelegate.wind != wind ||
        oldDelegate.isDark != isDark;
  }
}

/// Renders multi-depth falling snow combining soft distant flurries, gentle
/// mid-ground snowballs, and slowly rotating foreground hexagonal crystals.
class SnowBackdrop extends StatelessWidget {
  const SnowBackdrop({
    super.key,
    required this.intensity,
    required this.speed,
    required this.isDark,
    required this.disableAnimations,
  });

  final double intensity;
  final double speed;
  final bool isDark;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    return _AmbientParticleHost(
      disableAnimations: disableAnimations,
      builder: (time) => CustomPaint(
        painter: _SnowPainter(
          time: time,
          intensity: intensity,
          speed: speed,
          isDark: isDark,
        ),
      ),
    );
  }
}

class _SnowflakeSeed {
  const _SnowflakeSeed({
    required this.x0,
    required this.y0,
    required this.depth,
    required this.fallSpeed,
    required this.driftSpeed,
    required this.swayAmp,
    required this.swayFreq,
    required this.swayPhase,
    required this.rot0,
    required this.rotSpeed,
    required this.sizeScale,
    required this.isCrystal,
  });

  final double x0;
  final double y0;
  final double depth;
  final double fallSpeed;
  final double driftSpeed;
  final double swayAmp;
  final double swayFreq;
  final double swayPhase;
  final double rot0;
  final double rotSpeed;
  final double sizeScale;
  final bool isCrystal;
}

class _SnowPainter extends CustomPainter {
  const _SnowPainter({
    required this.time,
    required this.intensity,
    required this.speed,
    required this.isDark,
  });

  final double time;
  final double intensity;
  final double speed;
  final bool isDark;

  static const int _maxFlakes = 96;

  /// Pre-built unit hexagonal crystal snowflake centered at `(0, 0)`.
  static final Path _crystalPath = _buildCrystalPath();

  static Path _buildCrystalPath() {
    final p = Path();
    for (var k = 0; k < 6; k++) {
      final angle = k * (math.pi / 3);
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      p.moveTo(0, 0);
      p.lineTo(cosA, sinA);

      final bx = cosA * 0.56;
      final by = sinA * 0.56;
      for (final side in const [-0.62, 0.62]) {
        final barbAngle = angle + side;
        p.moveTo(bx, by);
        p.lineTo(
          bx + math.cos(barbAngle) * 0.34,
          by + math.sin(barbAngle) * 0.34,
        );
      }

      final tx = cosA * 0.80;
      final ty = sinA * 0.80;
      for (final side in const [-0.58, 0.58]) {
        final tipAngle = angle + side;
        p.moveTo(tx, ty);
        p.lineTo(
          tx + math.cos(tipAngle) * 0.18,
          ty + math.sin(tipAngle) * 0.18,
        );
      }
    }
    return p;
  }

  static final List<_SnowflakeSeed> _flakes = List.generate(
    _maxFlakes,
    (i) {
      final depth = _hash01(i + 500, 1.3);
      final isNear = depth > 0.76;
      return _SnowflakeSeed(
        x0: _hash01(i + 500, 2.7),
        y0: _hash01(i + 500, 3.1),
        depth: depth,
        fallSpeed: 0.024 + depth * 0.052 + _hash01(i + 500, 4.3) * 0.014,
        driftSpeed: (_hash01(i + 500, 5.5) - 0.32) * 0.016,
        swayAmp: 0.012 + depth * 0.022 + _hash01(i + 500, 6.9) * 0.01,
        swayFreq: 0.45 + _hash01(i + 500, 7.7) * 0.85,
        swayPhase: _hash01(i + 500, 8.1) * math.pi * 2,
        rot0: _hash01(i + 500, 9.2) * math.pi * 2,
        rotSpeed: (_hash01(i + 500, 10.4) - 0.5) * 0.9,
        sizeScale: 0.76 + _hash01(i + 500, 11.8) * 0.5,
        isCrystal: isNear && _hash01(i + 500, 12.6) > 0.42,
      );
    },
    growable: false,
  );

  static const _orbStops = [0.0, 0.52, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final flakeCount = (20 + (clampedIntensity * (_maxFlakes - 20)).round())
        .clamp(18, _maxFlakes);
    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final breeze = math.sin(t * 0.23) * 0.015;

    final dotPaint = Paint()..style = PaintingStyle.fill;
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < flakeCount; i++) {
      final f = _flakes[i];
      final rawY = (f.y0 + t * f.fallSpeed) % 1.14 - 0.07;
      final sway = math.sin(t * f.swayFreq + f.swayPhase) * f.swayAmp;
      final rawX = (f.x0 + t * f.driftSpeed + sway + breeze * (0.4 + f.depth)) %
              1.14 -
          0.07;

      final pos = Offset(rawX * size.width, rawY * size.height);
      final twinkle = 0.8 + 0.2 * math.sin(t * 1.6 + f.swayPhase);
      final alpha = (isDark
              ? (0.24 + f.depth * 0.58)
              : (0.30 + f.depth * 0.55)) *
          twinkle;

      if (f.isCrystal) {
        final radius = (baseUnit * (0.011 + f.depth * 0.011)) * f.sizeScale;
        final rotation = f.rot0 + t * f.rotSpeed;

        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(rotation);
        canvas.scale(radius, radius);

        if (!isDark) {
          rimPaint
            ..color = const Color(0xFF7EA6D8).withValues(alpha: alpha * 0.42)
            ..strokeWidth = 0.16;
          canvas.drawPath(_crystalPath, rimPaint);
        } else {
          rimPaint
            ..color = const Color(0xFFBAE6FD).withValues(alpha: alpha * 0.28)
            ..strokeWidth = 0.18;
          canvas.drawPath(_crystalPath, rimPaint);
        }

        rimPaint
          ..color = Colors.white.withValues(alpha: alpha.clamp(0.0, 0.92))
          ..strokeWidth = 0.095;
        canvas.drawPath(_crystalPath, rimPaint);
        canvas.restore();
        continue;
      }

      final radius = (1.3 + f.depth * 4.4) * f.sizeScale;

      if (f.depth < 0.36) {
        dotPaint.color =
            (isDark ? const Color(0xFFEFF6FF) : const Color(0xFF9FBDE3))
                .withValues(alpha: alpha * (isDark ? 0.72 : 0.46));
        canvas.drawCircle(pos, radius, dotPaint);
        continue;
      }

      final rect = Rect.fromCircle(center: pos, radius: radius);
      final orbPaint = Paint()
        ..shader = RadialGradient(
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: alpha.clamp(0.0, 0.9)),
                  const Color(0xFFDCEEFF).withValues(alpha: alpha * 0.45),
                  Colors.white.withValues(alpha: 0.0),
                ]
              : [
                  Colors.white.withValues(alpha: alpha.clamp(0.0, 0.92)),
                  const Color(0xFFCDE2FA).withValues(alpha: alpha * 0.62),
                  const Color(0xFF9BC0EC).withValues(alpha: 0.0),
                ],
          stops: _orbStops,
        ).createShader(rect);
      canvas.drawCircle(pos, radius, orbPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SnowPainter oldDelegate) {
    return oldDelegate.time != time ||
        oldDelegate.intensity != intensity ||
        oldDelegate.speed != speed ||
        oldDelegate.isDark != isDark;
  }
}

/// Renders cinematic drifting white feathers backed by a once-baked
/// high-resolution painterly multi-variant texture atlas (crisp focal +
/// photographic bokeh LOD) and a single-batch GPU 3D flexible-mesh renderer
/// with aerodynamic U-glide lift, spine flex, directional 3D lighting, and
/// three-layer depth of field.
class FeatherBackdrop extends StatelessWidget {
  const FeatherBackdrop({
    super.key,
    required this.intensity,
    required this.speed,
    required this.isDark,
    required this.disableAnimations,
  });

  final double intensity;
  final double speed;
  final bool isDark;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    return _AmbientParticleHost(
      disableAnimations: disableAnimations,
      // Smooth ~60fps pacing — single-batch GPU mesh keeps frame cost tiny.
      frameIntervalUs: 16000,
      builder: (time) => CustomPaint(
        painter: _FeatherPainter(
          time: time,
          intensity: intensity,
          speed: speed,
          isDark: isDark,
        ),
      ),
    );
  }
}

class _FeatherCleft {
  const _FeatherCleft({
    required this.s,
    required this.width,
    required this.depth,
    required this.isRight,
  });

  final double s;
  final double width;
  final double depth;
  final bool isRight;
}

class _FeatherArchetype {
  const _FeatherArchetype({
    required this.curveAmp,
    required this.sBend,
    required this.leftWidthScale,
    required this.rightWidthScale,
    required this.vaneEndS,
    required this.quillEndS,
    required this.roundness,
    required this.downiness,
    required this.barbAngleBase,
    required this.clefts,
    required this.seedOffset,
  });

  final double curveAmp;
  final double sBend;
  final double leftWidthScale;
  final double rightWidthScale;
  final double vaneEndS;
  final double quillEndS;
  final double roundness;
  final double downiness;
  final double barbAngleBase;
  final List<_FeatherCleft> clefts;
  final int seedOffset;
}

/// Lazy single-atlas GPU texture cache storing 4 painterly feather archetypes
/// in two rows (row 0 = crisp focal plane, row 1 = true Gaussian bokeh LOD).
class _FeatherAtlasCache {
  static const int variants = 4;
  static const double cellW = 256.0;
  static const double cellH = 384.0;
  static const int atlasW = 1024; // 4 * 256
  static const int atlasH = 768; // 2 * 384

  static ui.Image? _cachedImage;
  static ui.ImageShader? _cachedShader;
  static bool? _cachedIsDark;

  static const List<_FeatherArchetype> _archetypes = [
    // 0: Classic graceful dove/angel plume — balanced gentle S-curve, rounded crown.
    _FeatherArchetype(
      curveAmp: 11.0,
      sBend: 6.5,
      leftWidthScale: 0.72,
      rightWidthScale: 0.96,
      vaneEndS: 0.80,
      quillEndS: 0.95,
      roundness: 0.52,
      downiness: 0.95,
      barbAngleBase: 0.42,
      clefts: [
        _FeatherCleft(s: 0.30, width: 0.020, depth: 0.30, isRight: true),
        _FeatherCleft(s: 0.58, width: 0.024, depth: 0.36, isRight: true),
        _FeatherCleft(s: 0.46, width: 0.021, depth: 0.24, isRight: false),
      ],
      seedOffset: 101,
    ),
    // 1: Soft fluffy down plume — plush rounded crown, airy translucent base.
    _FeatherArchetype(
      curveAmp: 7.5,
      sBend: 4.0,
      leftWidthScale: 0.84,
      rightWidthScale: 0.94,
      vaneEndS: 0.76,
      quillEndS: 0.91,
      roundness: 0.44,
      downiness: 1.25,
      barbAngleBase: 0.46,
      clefts: [
        _FeatherCleft(s: 0.36, width: 0.022, depth: 0.24, isRight: true),
        _FeatherCleft(s: 0.55, width: 0.024, depth: 0.26, isRight: false),
      ],
      seedOffset: 211,
    ),
    // 2: Slender sweeping wing feather — graceful elongated C-arch.
    _FeatherArchetype(
      curveAmp: 17.0,
      sBend: 2.5,
      leftWidthScale: 0.56,
      rightWidthScale: 0.82,
      vaneEndS: 0.83,
      quillEndS: 0.97,
      roundness: 0.62,
      downiness: 0.72,
      barbAngleBase: 0.38,
      clefts: [
        _FeatherCleft(s: 0.26, width: 0.018, depth: 0.28, isRight: true),
        _FeatherCleft(s: 0.52, width: 0.022, depth: 0.34, isRight: true),
        _FeatherCleft(s: 0.68, width: 0.020, depth: 0.22, isRight: false),
      ],
      seedOffset: 307,
    ),
    // 3: Poetic wind-swept crescent plume — sleek tucked leading edge, airy trailing curve.
    _FeatherArchetype(
      curveAmp: 15.5,
      sBend: 9.5,
      leftWidthScale: 0.48,
      rightWidthScale: 1.00,
      vaneEndS: 0.79,
      quillEndS: 0.94,
      roundness: 0.50,
      downiness: 0.98,
      barbAngleBase: 0.44,
      clefts: [
        _FeatherCleft(s: 0.25, width: 0.018, depth: 0.25, isRight: true),
        _FeatherCleft(s: 0.47, width: 0.023, depth: 0.35, isRight: true),
        _FeatherCleft(s: 0.66, width: 0.022, depth: 0.30, isRight: true),
        _FeatherCleft(s: 0.40, width: 0.020, depth: 0.20, isRight: false),
      ],
      seedOffset: 409,
    ),
  ];

  static ui.ImageShader shaderFor({required bool isDark}) {
    if (_cachedShader != null && _cachedIsDark == isDark) {
      return _cachedShader!;
    }
    _cachedImage?.dispose();
    final image = _bakeAtlas(isDark: isDark);
    _cachedImage = image;
    _cachedIsDark = isDark;
    _cachedShader = ui.ImageShader(
      image,
      TileMode.clamp,
      TileMode.clamp,
      Matrix4.identity().storage,
    );
    return _cachedShader!;
  }

  static Offset _spine(double s, _FeatherArchetype a) {
    // Tip crown reaches ~y=42, vane ends ~y=282, calamus ends ~y=334 inside
    // 256x384 cell (ample margin for Gaussian bokeh blur without clipping).
    final y = 58.0 + s * 282.0;
    final x = 128.0 +
        a.curveAmp * math.sin(s * math.pi) +
        a.sBend * math.sin(s * math.pi * 2.0) * (1.0 - s * 0.45) -
        a.curveAmp * 0.36;
    return Offset(x, y);
  }

  static double _cleftCut(double s, _FeatherArchetype a, bool isRight) {
    var factor = 1.0;
    for (final c in a.clefts) {
      if (c.isRight != isRight) continue;
      final d = (s - c.s) / c.width;
      if (d.abs() < 1.0) {
        // Slender silky parting with soft curved shoulders (never saw-toothed).
        final bell = 0.5 * (1.0 + math.cos(d * math.pi));
        final notch = math.pow(bell, 1.35).toDouble();
        factor *= 1.0 - c.depth * notch;
      }
    }
    return factor;
  }

  static double _vaneWidth(double s, _FeatherArchetype a, bool isRight) {
    if (s <= 0.0 || s >= a.vaneEndS) return 0.0;
    final u = (s / a.vaneEndS).clamp(0.0, 1.0);
    // Plush rounded plume crown near u=0 (pow(u, roundness) rounds the tip
    // smoothly like a real dove feather!) tapering gently toward downy base.
    final tipRound = math.pow(u, a.roundness).toDouble();
    final baseTaper = math.pow(1.0 - u, 0.72).toDouble();
    // Normalize envelope peak to ~1.0.
    final env = (tipRound * baseTaper) / 0.38;
    final sideScale = isRight ? a.rightWidthScale : a.leftWidthScale;
    final cleft = _cleftCut(s, a, isRight);
    final wave = 1.0 +
        0.022 * math.sin(u * 19.0 + a.seedOffset) +
        0.014 * math.cos(u * 35.0 + a.seedOffset * 1.7);
    return (46.0 * sideScale * env * cleft * wave).clamp(0.0, 62.0);
  }

  /// Exact shared barb endpoint used by BOTH the sculpted vane silhouette AND
  /// every silky micro-barb so fibers stay seamlessly aligned inside the plume.
  static Offset _barbEndpoint(
    double s,
    _FeatherArchetype a,
    bool isRight, {
    double extend = 1.0,
  }) {
    final sp = _spine(s, a);
    final sign = isRight ? 1.0 : -1.0;
    final w = _vaneWidth(s, a, isRight) * extend;
    final u = (s / a.vaneEndS).clamp(0.0, 1.0);
    // Smooth pillowy dome at crown (u -> 0): sweepLift scales smoothly with
    // u^0.55 so outer shoulders never rise above the center crown apex.
    final crownLift = 18.0 * math.pow(1.0 - u, 2.2).toDouble();
    final sweepLift =
        w * a.barbAngleBase * (0.42 + 0.50 * (1.0 - u)) * math.pow(u, 0.52);
    return Offset(sp.dx + sign * w, sp.dy - sweepLift - crownLift);
  }

  static Path _buildHalfVanePath(_FeatherArchetype a, bool isRight) {
    const steps = 128;
    final crownTop = _barbEndpoint(0.0, a, isRight);
    final p = Path()..moveTo(crownTop.dx, crownTop.dy);

    for (var i = 1; i <= steps; i++) {
      final s = (i / steps) * a.vaneEndS;
      final pt = _barbEndpoint(s, a, isRight);
      p.lineTo(pt.dx, pt.dy);
    }

    // Return cleanly up the curved spine to the crown.
    for (var i = steps - 1; i >= 0; i--) {
      final s = (i / steps) * a.vaneEndS;
      final sp = _spine(s, a);
      p.lineTo(sp.dx, sp.dy);
    }
    p.close();
    return p;
  }

  static Path _buildFullVanePath(_FeatherArchetype a) {
    const steps = 110;
    final crownTop = _barbEndpoint(0.0, a, true);
    final p = Path()..moveTo(crownTop.dx, crownTop.dy);
    for (var i = 1; i <= steps; i++) {
      final s = (i / steps) * a.vaneEndS;
      final pt = _barbEndpoint(s, a, true);
      p.lineTo(pt.dx, pt.dy);
    }
    for (var i = steps; i >= 0; i--) {
      final s = (i / steps) * a.vaneEndS;
      final pt = _barbEndpoint(s, a, false);
      p.lineTo(pt.dx, pt.dy);
    }
    p.close();
    return p;
  }

  static Path _buildRachisPath(_FeatherArchetype a) {
    const samples = 44;
    final left = <Offset>[];
    final right = <Offset>[];
    for (var i = 0; i <= samples; i++) {
      final frac = i / samples;
      // Rachis fades invisibly into the soft plume before the crown tip.
      final s = 0.06 + frac * (a.quillEndS - 0.06);
      final sp = _spine(s, a);
      // Delicate tapering: hair-fine near tip (0.28px) to slender ivory stem (1.85px).
      final hw = 0.28 + math.pow(frac, 1.9).toDouble() * 1.60;
      left.add(Offset(sp.dx - hw, sp.dy));
      right.add(Offset(sp.dx + hw, sp.dy));
    }
    final p = Path()..moveTo(left.first.dx, left.first.dy);
    for (var i = 1; i < left.length; i++) {
      p.lineTo(left[i].dx, left[i].dy);
    }
    final base = _spine(a.quillEndS, a);
    p.quadraticBezierTo(base.dx, base.dy + 2.4, right.last.dx, right.last.dy);
    for (var i = right.length - 2; i >= 0; i--) {
      p.lineTo(right[i].dx, right[i].dy);
    }
    p.close();
    return p;
  }

  static void _paintFeatherVariant(
    Canvas canvas,
    _FeatherArchetype a,
    bool isDark,
  ) {
    final fullPath = _buildFullVanePath(a);
    final rightPath = _buildHalfVanePath(a, true);
    final leftPath = _buildHalfVanePath(a, false);
    final rachisPath = _buildRachisPath(a);

    // 1. Soft atmospheric subsurface glow tightly hugging the plume.
    final haloPaint = Paint()
      ..maskFilter = ui.MaskFilter.blur(
        ui.BlurStyle.normal,
        isDark ? 6.0 : 3.2,
      )
      ..color = isDark
          ? const Color(0xFFEAF4FF).withValues(alpha: 0.28)
          : const Color(0xFF9AB7DC).withValues(alpha: 0.14);
    canvas.drawPath(fullPath, haloPaint);

    // 2. Sculpted continuous velvety vane body with a gentle 1.3px feather-soft
    // edge blur so contours feel pillowy and natural, never paper-cut sharp.
    const softEdge = ui.MaskFilter.blur(ui.BlurStyle.normal, 1.3);

    final rightFill = Paint()
      ..maskFilter = softEdge
      ..shader = ui.Gradient.linear(
        const Offset(122, 165),
        const Offset(188, 152),
        isDark
            ? const [
                Color(0xF5F2F8FF),
                Color(0xFCFFFFFF),
                Color(0xF2FFFFFF),
                Color(0xA6EAF4FF),
              ]
            : const [
                Color(0xF0DCE8F7),
                Color(0xFCFFFFFF),
                Color(0xF8FFFFFF),
                Color(0xB8F3F8FF),
              ],
        const [0.0, 0.28, 0.78, 1.0],
      );
    canvas.drawPath(rightPath, rightFill);

    final leftFill = Paint()
      ..maskFilter = softEdge
      ..shader = ui.Gradient.linear(
        const Offset(132, 165),
        const Offset(72, 152),
        isDark
            ? const [
                Color(0xE8C4D9F4),
                Color(0xF0E4F0FD),
                Color(0xF6F8FCFF),
                Color(0xBAFFFFFF),
              ]
            : const [
                Color(0xECACC4E2),
                Color(0xF0D2E2F6),
                Color(0xF6F1F7FE),
                Color(0xCCFFFFFF),
              ],
        const [0.0, 0.34, 0.78, 1.0],
      );
    canvas.drawPath(leftPath, leftFill);

    // Luminous crown highlight + soft melt toward lower downy transition.
    final sheenPaint = Paint()
      ..shader = ui.Gradient.radial(
        const Offset(136, 114),
        116,
        [
          Colors.white.withValues(alpha: isDark ? 0.36 : 0.44),
          Colors.white.withValues(alpha: isDark ? 0.12 : 0.16),
          const Color(0x00FFFFFF),
        ],
        const [0.0, 0.55, 1.0],
      );
    canvas.save();
    canvas.clipPath(fullPath);
    canvas.drawRect(const Rect.fromLTWH(40, 20, 180, 290), sheenPaint);
    canvas.restore();

    // 3. Dense, ultra-fine silky micro-barbs (~148 per side) strictly aligned
    // with _barbEndpoint so every strand flows silkily inside the crown & clefts.
    final shadowBarbPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final silkBarbPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const barbCount = 148;
    for (var i = 0; i < barbCount; i++) {
      final frac = i / (barbCount - 1);
      final s = 0.015 + frac * (a.vaneEndS - 0.025);
      final root = _spine(s, a);
      final h1 = _hash01(i + a.seedOffset, 3.1);
      final h2 = _hash01(i + a.seedOffset, 7.9);

      for (var sideIdx = 0; sideIdx < 2; sideIdx++) {
        final isRight = sideIdx == 0;
        final w = _vaneWidth(s, a, isRight);
        if (w < 2.2) continue;

        // Whisper-delicate natural micro-variation at edge (0.95..1.03, never bristly!).
        final end = _barbEndpoint(
          s,
          a,
          isRight,
          extend: 0.95 + h1 * 0.08,
        );
        // Smooth organic upward bow matching real curved barbules.
        final midX = root.dx + (end.dx - root.dx) * 0.52;
        final midY = root.dy + (end.dy - root.dy) * 0.36;

        final barbPath = Path()
          ..moveTo(root.dx, root.dy)
          ..quadraticBezierTo(midX, midY, end.dx, end.dy);

        // Fade micro-barbs gently near the bottom downy transition.
        final baseFade = (1.0 - ((frac - 0.78) / 0.22).clamp(0.0, 1.0) * 0.45);

        if ((i + sideIdx) % 3 == 0) {
          shadowBarbPaint
            ..strokeWidth = 0.68 + h2 * 0.38
            ..color = (isDark
                    ? const Color(0xFF9AB9DF)
                    : const Color(0xFF8AA8CE))
                .withValues(
              alpha: (isRight ? 0.09 : 0.15) * (0.65 + 0.35 * h1) * baseFade,
            );
          canvas.drawPath(barbPath, shadowBarbPaint);
        } else {
          silkBarbPaint
            ..strokeWidth = 0.68 + h1 * 0.48
            ..color = Colors.white.withValues(
              alpha: (isRight ? 0.34 : 0.24) * (0.55 + 0.45 * h2) * baseFade,
            );
          canvas.drawPath(barbPath, silkBarbPaint);
        }
      }
    }

    // 4. Pillowy cotton-soft downy transition (upward-billowing gossamer wisps
    // seamlessly blending the lower vane into the slender calamus).
    final downCenter = _spine(a.vaneEndS - 0.01, a);
    final downPuffPaint = Paint()
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 9.0)
      ..color = (isDark ? const Color(0xFFF4F9FF) : const Color(0xFFFFFFFF))
          .withValues(alpha: 0.46 * a.downiness.clamp(0.65, 1.15));
    canvas.drawOval(
      Rect.fromCenter(
        center: downCenter,
        width: 36.0 * a.downiness,
        height: 46.0,
      ),
      downPuffPaint,
    );

    final downCount = (34 * a.downiness).round();
    final downStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 0.6);
    for (var i = 0; i < downCount; i++) {
      final frac = i / math.max(1, downCount - 1);
      final s = (a.vaneEndS - 0.14) + frac * 0.20;
      final root = _spine(s, a);
      final side = (i % 2 == 0) ? 1.0 : -1.0;
      final r1 = _hash01(i + a.seedOffset * 3, 2.3);
      final r2 = _hash01(i + a.seedOffset * 3, 5.7);
      final r3 = _hash01(i + a.seedOffset * 3, 8.9);

      // Soft bell envelope tapering cleanly to zero toward lower quill.
      final env = math.pow(math.sin(frac * math.pi), 0.85).toDouble();
      final reach = (10.0 + 22.0 * env + r1 * 8.0) * (0.78 + 0.22 * a.downiness);
      // Billow gracefully UPWARD & outward like real fluffy swan down (never spider legs!).
      final sweepUp = -(8.0 + 18.0 * (1.0 - frac) + r2 * 8.0);
      final tipCurlX = side * reach * (0.92 + 0.14 * r3);
      final tipCurlY = sweepUp - 6.0 * (0.4 + r1);

      final dp = Path()
        ..moveTo(root.dx, root.dy)
        ..cubicTo(
          root.dx + side * reach * 0.32,
          root.dy + sweepUp * 0.15,
          root.dx + side * reach * 0.78,
          root.dy + sweepUp * 0.82,
          root.dx + tipCurlX,
          root.dy + tipCurlY,
        );

      downStroke
        ..strokeWidth = 0.75 + r2 * 0.60
        ..color = (isDark ? Colors.white : const Color(0xFFF6FAFF))
            .withValues(alpha: (0.16 + 0.22 * r1) * (0.35 + 0.65 * env));
      canvas.drawPath(dp, downStroke);
    }

    // 5. Delicate sculpted rachis groove + slender tapered ivory quill + glint.
    final groovePath = Path();
    for (var i = 0; i <= 36; i++) {
      final s = 0.08 + (i / 36) * (a.quillEndS - 0.10);
      final sp = _spine(s, a);
      if (i == 0) {
        groovePath.moveTo(sp.dx - 1.1, sp.dy);
      } else {
        groovePath.lineTo(sp.dx - 1.1, sp.dy);
      }
    }
    canvas.drawPath(
      groovePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 1.6)
        ..color = (isDark ? const Color(0xFF7B9EC8) : const Color(0xFF7F9EC4))
            .withValues(alpha: isDark ? 0.22 : 0.28),
    );

    canvas.drawPath(
      rachisPath,
      Paint()
        ..style = PaintingStyle.fill
        ..shader = ui.Gradient.linear(
          const Offset(128, 60),
          const Offset(128, 336),
          isDark
              ? const [Color(0xD8FFFFFF), Color(0xF6FFFFFF), Color(0xB8CFE1F7)]
              : const [Color(0xD8FFFFFF), Color(0xF6FFFFFF), Color(0xB8C6D9F0)],
          const [0.0, 0.58, 1.0],
        ),
    );

    final glintPath = Path();
    for (var i = 0; i <= 32; i++) {
      final s = 0.10 + (i / 32) * (a.quillEndS - 0.16);
      final sp = _spine(s, a);
      if (i == 0) {
        glintPath.moveTo(sp.dx + 0.38, sp.dy);
      } else {
        glintPath.lineTo(sp.dx + 0.38, sp.dy);
      }
    }
    canvas.drawPath(
      glintPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.82),
    );
  }

  static ui.Image _bakeAtlas({required bool isDark}) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, atlasW.toDouble(), atlasH.toDouble()),
    );

    for (var v = 0; v < variants; v++) {
      final arch = _archetypes[v];
      final cellX = v * cellW;

      // Row 0: Crisp focal-plane feather.
      canvas.save();
      canvas.translate(cellX, 0);
      canvas.clipRect(const Rect.fromLTWH(0, 0, cellW, cellH));
      _paintFeatherVariant(canvas, arch, isDark);
      canvas.restore();

      // Row 1: True photographic Gaussian bokeh LOD (fixed pixel-space blur!).
      canvas.save();
      canvas.translate(cellX, cellH);
      canvas.clipRect(const Rect.fromLTWH(0, 0, cellW, cellH));
      canvas.saveLayer(
        const Rect.fromLTWH(0, 0, cellW, cellH),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(sigmaX: 4.8, sigmaY: 4.8),
      );
      _paintFeatherVariant(canvas, arch, isDark);
      canvas.restore();
      canvas.restore();
    }

    final picture = recorder.endRecording();
    final image = picture.toImageSync(atlasW, atlasH);
    picture.dispose();
    return image;
  }
}

class _FeatherSeed {
  const _FeatherSeed({
    required this.x0,
    required this.y0,
    required this.depth,
    required this.variant,
    required this.fallSpeed,
    required this.driftSpeed,
    required this.swayAmp,
    required this.swayFreq,
    required this.swayPhase,
    required this.harmonicPhase,
    required this.gustFreq,
    required this.gustPhase,
    required this.baseTilt,
    required this.maxTilt,
    required this.rollBase,
    required this.rollAmp,
    required this.rollSpeed,
    required this.rollPhase,
    required this.continuousRoll,
    required this.pitchPhase,
    required this.archSign,
    required this.sizeScale,
    required this.mirrorX,
  });

  final double x0;
  final double y0;
  final double depth;
  final int variant;
  final double fallSpeed;
  final double driftSpeed;
  final double swayAmp;
  final double swayFreq;
  final double swayPhase;
  final double harmonicPhase;
  final double gustFreq;
  final double gustPhase;
  final double baseTilt;
  final double maxTilt;
  final double rollBase;
  final double rollAmp;
  final double rollSpeed;
  final double rollPhase;
  final bool continuousRoll;
  final double pitchPhase;
  final double archSign;
  final double sizeScale;
  final bool mirrorX;
}

class _FeatherPainter extends CustomPainter {
  const _FeatherPainter({
    required this.time,
    required this.intensity,
    required this.speed,
    required this.isDark,
  });

  final double time;
  final double intensity;
  final double speed;
  final bool isDark;

  static const int _maxFeathers = 30;

  // Mesh grid per feather: 3 columns across vane x 8 rows along spine
  // = 24 vertices, 28 triangles per feather, batched into ONE GPU draw call.
  static const int _cols = 3;
  static const int _rows = 8;
  static const int _vertsPerMesh = _cols * _rows;
  static const int _trisPerMesh = (_cols - 1) * (_rows - 1) * 2;
  static const int _indicesPerMesh = _trisPerMesh * 3;

  // Pre-generated seeds sorted strictly back-to-front by depth once so close
  // hero/bokeh feathers always pass cleanly in front of distant ones.
  static final List<_FeatherSeed> _feathers = _buildFeatherSeeds();

  static List<_FeatherSeed> _buildFeatherSeeds() {
    // 2D R2 low-discrepancy plastic-constant sequence guarantees uniform
    // full-screen coverage without diagonal banding or ugly clumping.
    const r2X = 0.7548776662466927;
    const r2Y = 0.5698402909980532;

    final list = List.generate(_maxFeathers, (i) {
      // Stratified 3-layer cinematic depth distribution:
      // ~34% far atmospheric (0.06..0.30), ~52% focal midground (0.34..0.78),
      // ~14% foreground camera bokeh (0.82..1.00).
      final layerRoll = (i + 0.5) / _maxFeathers;
      final jitter = _hash01(i + 900, 1.2);
      final double depth;
      if (layerRoll < 0.34) {
        depth = 0.06 + jitter * 0.24;
      } else if (layerRoll < 0.86) {
        depth = 0.34 + jitter * 0.44;
      } else {
        depth = 0.82 + jitter * 0.18;
      }

      final sideSign = _hash01(i + 900, 9.7) > 0.5 ? 1.0 : -1.0;
      final poseRoll = _hash01(i + 900, 9.4);
      // Natural mix: ~68% glide in gentle horizontal/shallow-diagonal arcs,
      // ~32% drift at poetic steeper angles so feathers never look parallel.
      final baseTilt = poseRoll < 0.68
          ? sideSign * (1.22 + (_hash01(i + 900, 9.9) - 0.5) * 0.52)
          : sideSign * (0.56 + _hash01(i + 900, 9.9) * 0.48);

      final vRoll = _hash01(i + 900, 15.1);
      final variant = vRoll < 0.32
          ? 0
          : vRoll < 0.62
              ? 1
              : vRoll < 0.84
                  ? 2
                  : 3;

      final isFore = depth > 0.80;
      return _FeatherSeed(
        x0: (0.17 + (i + 1) * r2X + (jitter - 0.5) * 0.08) % 1.0,
        y0: (0.11 + (i + 1) * r2Y + (_hash01(i + 900, 3.6) - 0.5) * 0.08) % 1.0,
        depth: depth,
        variant: variant,
        fallSpeed: 0.014 + depth * 0.026 + _hash01(i + 900, 4.8) * 0.007,
        driftSpeed: (_hash01(i + 900, 5.1) - 0.42) * 0.012,
        swayAmp: 0.054 + depth * 0.072 + _hash01(i + 900, 6.3) * 0.024,
        swayFreq: 0.50 + _hash01(i + 900, 7.5) * 0.38,
        swayPhase: _hash01(i + 900, 8.7) * math.pi * 2,
        harmonicPhase: _hash01(i + 900, 16.2) * math.pi * 2,
        gustFreq: 0.16 + _hash01(i + 900, 17.4) * 0.18,
        gustPhase: _hash01(i + 900, 18.6) * math.pi * 2,
        baseTilt: baseTilt,
        maxTilt: 0.40 + _hash01(i + 900, 10.2) * 0.24,
        rollBase: (_hash01(i + 900, 19.3) - 0.5) * 0.65,
        rollAmp: 0.64 + _hash01(i + 900, 20.1) * 0.50,
        rollSpeed: 0.36 + _hash01(i + 900, 12.6) * 0.42,
        rollPhase: _hash01(i + 900, 11.4) * math.pi * 2,
        continuousRoll: _hash01(i + 900, 21.7) > 0.72,
        pitchPhase: _hash01(i + 900, 22.9) * math.pi * 2,
        archSign: _hash01(i + 900, 23.4) > 0.5 ? 1.0 : -1.0,
        sizeScale: (isFore ? 1.08 : 0.84) + _hash01(i + 900, 13.8) * 0.32,
        mirrorX: _hash01(i + 900, 14.3) > 0.5,
      );
    });
    // Sort back-to-front so painter's algorithm renders depth cleanly.
    list.sort((a, b) => a.depth.compareTo(b.depth));
    return List<_FeatherSeed>.unmodifiable(list);
  }

  static double _smoothstep(double edge0, double edge1, double x) {
    final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  static int _packArgb(double a, double r, double g, double b) {
    final ai = (a.clamp(0.0, 1.0) * 255.0).round();
    final ri = (r.clamp(0.0, 1.0) * 255.0).round();
    final gi = (g.clamp(0.0, 1.0) * 255.0).round();
    final bi = (b.clamp(0.0, 1.0) * 255.0).round();
    return ((ai << 24) | (ri << 16) | (gi << 8) | bi).toSigned(32);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final featherCount = (6 + (clampedIntensity * (_maxFeathers - 6)).round())
        .clamp(6, _maxFeathers);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final shader = _FeatherAtlasCache.shaderFor(isDark: isDark);

    // Select a depth-stratified subset when density < 100% so even at low
    // density we preserve far, mid, and occasional foreground bokeh feathers.
    final activeIndices = <int>[];
    for (var k = 0; k < featherCount; k++) {
      final idx = ((k * _maxFeathers) / featherCount).floor().clamp(0, _maxFeathers - 1);
      activeIndices.add(idx);
    }

    // Count shadow passes needed on light mode (soft floating elevation).
    var meshCount = activeIndices.length;
    if (!isDark) {
      for (final idx in activeIndices) {
        if (_feathers[idx].depth >= 0.30) meshCount++;
      }
    }

    final positions = Float32List(meshCount * _vertsPerMesh * 2);
    final texCoords = Float32List(meshCount * _vertsPerMesh * 2);
    final colors = Int32List(meshCount * _vertsPerMesh);
    final indices = Uint16List(meshCount * _indicesPerMesh);

    var meshCursor = 0;

    // Soft upper-left key light vector (normalized).
    const lx = -0.38;
    const ly = -0.64;
    const lz = 0.67;

    void emitMesh({
      required _FeatherSeed f,
      required Offset center,
      required double scalePx,
      required double bank,
      required double roll,
      required double pitch,
      required double vxNorm,
      required double axNorm,
      required double flutterSin2,
      required bool useBokehRow,
      required double alpha,
      required bool isShadowPass,
    }) {
      final baseVert = meshCursor * _vertsPerMesh;
      final baseIdx = meshCursor * _indicesPerMesh;
      meshCursor++;

      final halfW = scalePx * 0.44;
      final halfH = scalePx * 0.66;

      final cosR = math.cos(roll);
      final sinR = math.sin(roll);
      final cosP = math.cos(pitch);
      final sinP = math.sin(pitch);
      final cosB = math.cos(bank);
      final sinB = math.sin(bank);

      // UV rectangle inside the atlas cell (inset 1.5px to prevent bleed).
      final cellX = f.variant * _FeatherAtlasCache.cellW;
      final cellY = useBokehRow ? _FeatherAtlasCache.cellH : 0.0;
      final u0 = cellX + 1.5;
      final u1 = cellX + _FeatherAtlasCache.cellW - 1.5;
      final v0 = cellY + 1.5;
      final v1 = cellY + _FeatherAtlasCache.cellH - 1.5;

      var vi = baseVert;
      for (var row = 0; row < _rows; row++) {
        final vFrac = row / (_rows - 1); // 0 = tip, 1 = quill end
        final vLocal = -1.0 + vFrac * 2.0; // -1..+1
        final texV = v0 + vFrac * (v1 - v0);

        // Tip is light and flexible; lower quill is stiffer.
        final tipFlex = math.pow((1.0 - vFrac).clamp(0.0, 1.0), 1.65).toDouble();
        // Gentle aerodynamic tip whip & smooth spine camber (never self-folding).
        final bendX = -vxNorm * 0.14 * tipFlex * halfW;
        final archZ = f.archSign * 0.13 * (1.0 - vLocal * vLocal) * halfH;
        final flexZ =
            (0.08 * flutterSin2 + 0.045 * axNorm) * tipFlex * halfH;

        final dzDy = (-0.26 * f.archSign * vLocal) - 0.10 * tipFlex * flutterSin2;

        for (var col = 0; col < _cols; col++) {
          final uFrac = col / (_cols - 1); // 0..1
          final uLocal = -1.0 + uFrac * 2.0; // -1, 0, +1
          // Mirror cleanly in UV space only so triangle winding stays consistent.
          final texU = f.mirrorX
              ? (u1 - uFrac * (u1 - u0))
              : (u0 + uFrac * (u1 - u0));

          // Gentle dihedral V-cup gives natural crescent profile even edge-on.
          final cupZ = 0.055 * uLocal * uLocal * halfW;

          final px = uLocal * halfW + bendX;
          final py = vLocal * halfH;
          final pz = archZ + cupZ + flexZ;

          // 1) Roll around local Y (feather spine).
          final x1 = px * cosR + pz * sinR;
          final y1 = py;
          final z1 = -px * sinR + pz * cosR;

          // 2) Pitch around local X (tip nodding toward/away from camera).
          final x2 = x1;
          final y2 = y1 * cosP - z1 * sinP;
          final z2 = y1 * sinP + z1 * cosP;

          // 3) Bank around Z (screen-plane aerodynamic glide angle).
          final rx = x2 * cosB - y2 * sinB;
          final ry = x2 * sinB + y2 * cosB;
          final rz = z2;

          // Gentle natural perspective projection.
          final persp = 1.0 / (1.0 - (rz / (scalePx * 4.2)).clamp(-0.28, 0.28));

          final pOff = vi * 2;
          positions[pOff] = center.dx + rx * persp;
          positions[pOff + 1] = center.dy + ry * persp;
          texCoords[pOff] = texU;
          texCoords[pOff + 1] = texV;

          if (isShadowPass) {
            // Whisper-soft cool sky-slate drop shadow on light backgrounds.
            colors[vi] = _packArgb(alpha, 0.36, 0.49, 0.68);
          } else {
            // Transform local surface normal into view space for 3D lighting.
            var nx = -0.18 * uLocal;
            var ny = -dzDy;
            var nz = 1.0;
            final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
            nx /= nLen;
            ny /= nLen;
            nz /= nLen;

            final nx1 = nx * cosR + nz * sinR;
            final ny1 = ny;
            final nz1 = -nx * sinR + nz * cosR;

            final nx2 = nx1;
            final ny2 = ny1 * cosP - nz1 * sinP;
            final nz2 = ny1 * sinP + nz1 * cosP;

            final rnx = nx2 * cosB - ny2 * sinB;
            final rny = nx2 * sinB + ny2 * cosB;
            final rnz = nz2;

            // Two-sided translucent lighting (feathers transmit light softly).
            final frontFacing = rnz >= 0 ? 1.0 : -1.0;
            final ndotl = (rnx * lx + rny * ly + rnz * lz) * frontFacing;
            final lit = (0.5 + 0.5 * ndotl).clamp(0.0, 1.0);
            // Grazing edge-on backlit shimmer (subsurface scattering).
            final rim = math.pow(1.0 - rnz.abs().clamp(0.0, 1.0), 1.7).toDouble();
            final backSideDim = rnz < 0 ? 0.94 : 1.0;

            final double cr;
            final double cg;
            final double cb;
            if (isDark) {
              // Luminous moonlit pure white on lit side, soft ice-pearl shadow.
              final shade = (0.82 + 0.18 * lit + 0.16 * rim) * backSideDim;
              cr = (shade * (0.94 + 0.06 * lit)).clamp(0.0, 1.0);
              cg = (shade * (0.97 + 0.03 * lit)).clamp(0.0, 1.0);
              cb = (shade * 1.04).clamp(0.0, 1.0);
            } else {
              // Sunlit pearl white on light mode with subtle periwinkle depth.
              final shade = (0.84 + 0.16 * lit + 0.10 * rim) * backSideDim;
              cr = (shade * (0.92 + 0.08 * lit)).clamp(0.0, 1.0);
              cg = (shade * (0.95 + 0.05 * lit)).clamp(0.0, 1.0);
              cb = (shade * 1.02).clamp(0.0, 1.0);
            }

            colors[vi] = _packArgb(alpha, cr, cg, cb);
          }

          vi++;
        }
      }

      // Emit triangle indices for the (rows-1) x (cols-1) quads.
      var ii = baseIdx;
      for (var row = 0; row < _rows - 1; row++) {
        for (var col = 0; col < _cols - 1; col++) {
          final tl = baseVert + row * _cols + col;
          final tr = tl + 1;
          final bl = tl + _cols;
          final br = bl + 1;
          indices[ii++] = tl;
          indices[ii++] = bl;
          indices[ii++] = tr;
          indices[ii++] = tr;
          indices[ii++] = bl;
          indices[ii++] = br;
        }
      }
    }

    for (final idx in activeIndices) {
      final f = _feathers[idx];
      final u = t * f.swayFreq + f.swayPhase;
      final sinU = math.sin(u);
      final cosU = math.cos(u);

      // Breathing wind-gust envelope so consecutive swings vary organically.
      final ampEnv = 0.72 + 0.28 * math.sin(t * f.gustFreq + f.gustPhase);

      // Multi-harmonic horizontal glide + analytical velocity/acceleration.
      final sway =
          (sinU + 0.16 * math.sin(2.0 * u + f.harmonicPhase)) * f.swayAmp * ampEnv;
      final vxNorm = cosU + 0.32 * math.cos(2.0 * u + f.harmonicPhase);
      final axNorm = -sinU - 0.64 * math.sin(2.0 * u + f.harmonicPhase);

      // Living layered breeze varying smoothly with altitude & time.
      final breeze = (0.014 * math.sin(t * 0.19) +
              0.008 * math.cos(t * 0.41 + f.y0 * 4.2)) *
          (0.42 + f.depth);

      // Generous aerodynamic U-bowl hover-and-glide: pauses/lifts gently at
      // turning apexes (cos(2u) = -1) and swoops down through center (+1).
      final liftAmp = (0.015 + f.depth * 0.019) * ampEnv;
      final flutterY = math.cos(2.0 * u) * liftAmp;

      final rawY = (f.y0 + t * f.fallSpeed + flutterY) % 1.32 - 0.16;
      final rawX = (f.x0 + t * f.driftSpeed + sway + breeze) % 1.32 - 0.16;

      // Smooth fade-in at top & fade-out at bottom so feathers never pop.
      final edgeFade =
          _smoothstep(-0.14, 0.06, rawY) * (1.0 - _smoothstep(0.90, 1.12, rawY));

      final pos = Offset(rawX * size.width, rawY * size.height);

      // Lush cinematic scale progression: delicate atmospheric far specks (~34-54px),
      // rich detailed focal midground feathers (~66-112px), and occasional
      // close-up foreground bokeh feathers (~130-185px).
      final isFar = f.depth < 0.30;
      final isFore = f.depth > 0.80;
      final depthScale = isFore
          ? (0.19 + (f.depth - 0.80) * 0.46)
          : (0.056 + f.depth * 0.128);
      final scalePx = (baseUnit * depthScale) * f.sizeScale;

      // Aerodynamically coupled glide bank angle: lifts trailing edge at each
      // turning apex so feather slides smoothly down-left / down-right.
      final bank = f.baseTilt - sinU * f.maxTilt - 0.09 * vxNorm;

      // Smooth continuous 3D roll around rachis (no abrupt .abs() bounce!).
      final roll = f.continuousRoll
          ? (f.rollPhase + t * f.rollSpeed * 0.82 + 0.30 * sinU)
          : (f.rollBase +
              math.sin(t * f.rollSpeed + f.rollPhase) * f.rollAmp +
              0.22 * cosU);

      // Subtle 3D pitch nodding toward/away from camera.
      final pitch = 0.28 * math.sin(u * 0.85 + f.pitchPhase);
      final flutterSin2 = math.sin(2.0 * u + f.rollPhase);

      final baseAlpha = isFore
          ? (isDark ? 0.66 : 0.70)
          : isFar
              ? (isDark ? (0.30 + f.depth * 0.70) : (0.38 + f.depth * 0.70))
              : (isDark ? (0.66 + f.depth * 0.28) : (0.76 + f.depth * 0.20));
      final alpha = (baseAlpha * edgeFade).clamp(0.0, 0.94);

      final useBokeh = isFar || isFore;

      // On light mode, emit a whisper-soft offset floating shadow beneath
      // midground feathers so white plumes pop cleanly off the canvas.
      if (!isDark && !isFar) {
        final shadowOffset = isFore
            ? Offset(scalePx * 0.035, scalePx * 0.055)
            : Offset(
                scalePx * (0.052 + f.depth * 0.040),
                scalePx * (0.080 + f.depth * 0.058),
              );
        emitMesh(
          f: f,
          center: pos + shadowOffset,
          scalePx: scalePx * 1.03,
          bank: bank,
          roll: roll,
          pitch: pitch,
          vxNorm: vxNorm,
          axNorm: axNorm,
          flutterSin2: flutterSin2,
          useBokehRow: true,
          alpha: alpha * (isFore ? 0.07 : 0.22),
          isShadowPass: true,
        );
      }

      emitMesh(
        f: f,
        center: pos,
        scalePx: scalePx,
        bank: bank,
        roll: roll,
        pitch: pitch,
        vxNorm: vxNorm,
        axNorm: axNorm,
        flutterSin2: flutterSin2,
        useBokehRow: useBokeh,
        alpha: alpha,
        isShadowPass: false,
      );
    }

    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      positions,
      textureCoordinates: texCoords,
      colors: colors,
      indices: indices,
    );

    final paint = Paint()
      ..shader = shader
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.medium;

    canvas.drawVertices(vertices, BlendMode.modulate, paint);
    vertices.dispose();
  }

  @override
  bool shouldRepaint(covariant _FeatherPainter oldDelegate) {
    return oldDelegate.time != time ||
        oldDelegate.intensity != intensity ||
        oldDelegate.speed != speed ||
        oldDelegate.isDark != isDark;
  }
}

/// Compact vector feather icon used in the settings effect selector.
class FeatherEffectIcon extends StatelessWidget {
  const FeatherEffectIcon({super.key, this.size = 16, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? IconTheme.of(context).color ?? Colors.grey;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _FeatherIconPainter(tint)),
    );
  }
}

class _FeatherIconPainter extends CustomPainter {
  const _FeatherIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, w * 0.09)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final vane = Path()
      ..moveTo(w * 0.28, h * 0.72)
      ..cubicTo(w * 0.20, h * 0.42, w * 0.46, h * 0.14, w * 0.84, h * 0.14)
      ..cubicTo(w * 0.84, h * 0.48, w * 0.58, h * 0.76, w * 0.28, h * 0.72)
      ..close();
    canvas.drawPath(vane, outline);

    final shaft = Path()
      ..moveTo(w * 0.16, h * 0.86)
      ..quadraticBezierTo(w * 0.42, h * 0.58, w * 0.72, h * 0.28);
    canvas.drawPath(shaft, outline);
  }

  @override
  bool shouldRepaint(covariant _FeatherIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
