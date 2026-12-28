import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Shared ~30fps ticker wrapper powering ambient particle backdrops so GPU
/// pacing matches `_RainGlassBackdrop` and animations pause cleanly when
/// [disableAnimations] is enabled.
class _AmbientParticleHost extends StatefulWidget {
  const _AmbientParticleHost({
    required this.disableAnimations,
    required this.builder,
  });

  final bool disableAnimations;
  final Widget Function(double timeSeconds) builder;

  @override
  State<_AmbientParticleHost> createState() => _AmbientParticleHostState();
}

class _AmbientParticleHostState extends State<_AmbientParticleHost>
    with SingleTickerProviderStateMixin {
  static const int _frameIntervalUs = 33333; // ~30fps pacing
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
    if (us - _lastStepUs < _frameIntervalUs) return;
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

/// Renders lifelike drifting white feathers composed from curved translucent
/// barb clusters along a tapered arched rachis, wispy downy base filaments,
/// soft misted vane fill (no hard outline or jagged cutouts), and pendulum
/// gliding physics.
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

class _FeatherSeed {
  const _FeatherSeed({
    required this.x0,
    required this.y0,
    required this.depth,
    required this.fallSpeed,
    required this.driftSpeed,
    required this.swayAmp,
    required this.swayFreq,
    required this.swayPhase,
    required this.baseTilt,
    required this.maxTilt,
    required this.flipPhase,
    required this.flipSpeed,
    required this.sizeScale,
    required this.mirrorX,
  });

  final double x0;
  final double y0;
  final double depth;
  final double fallSpeed;
  final double driftSpeed;
  final double swayAmp;
  final double swayFreq;
  final double swayPhase;
  final double baseTilt;
  final double maxTilt;
  final double flipPhase;
  final double flipSpeed;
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

  static const int _maxFeathers = 28;

  /// Smooth asymmetric under-wash giving the plume airy body without sharp edges.
  static final Path _softVanePath = _buildSoftVanePath();

  /// Tapered filled curved central shaft (rachis) tapering cleanly to a fine tip.
  static final Path _rachisPath = _buildTaperedRachis();

  /// Dense flowing primary barb filaments sweeping upward in silky arcs with
  /// subtle natural separations (no triangular cartoon notches).
  static final Path _primaryBarbs = _buildPrimaryBarbs();

  /// Delicate wispy downy filaments fanning loosely from the lower quill.
  static final Path _downyBarbs = _buildDownyBarbs();

  /// Evaluates a point along the feather's gentle S-curved spine (`s=0` tip,
  /// `s=1` lower quill base).
  static Offset _spinePoint(double s) {
    final x = 0.08 * math.pow(1 - s, 2) - 0.04 * s + 0.06 * math.sin(s * math.pi);
    final y = -1.08 + s * 2.34;
    return Offset(x, y);
  }

  static Path _buildSoftVanePath() {
    // Asymmetric flight-feather silhouette: narrower leading vane (left),
    // fuller airy trailing vane (right), gracefully tapered at both ends.
    return Path()
      ..moveTo(-0.02, 0.88)
      ..cubicTo(0.18, 0.72, 0.42, 0.34, 0.46, -0.14)
      ..cubicTo(0.49, -0.56, 0.32, -0.96, 0.08, -1.08)
      ..cubicTo(-0.08, -0.96, -0.26, -0.64, -0.28, -0.20)
      ..cubicTo(-0.30, 0.24, -0.22, 0.66, -0.02, 0.88)
      ..close();
  }

  static Path _buildTaperedRachis() {
    final leftPts = <Offset>[];
    final rightPts = <Offset>[];
    const samples = 20;
    for (var i = 0; i <= samples; i++) {
      final s = i / samples; // 0 = tip, 1 = quill end
      final pt = _spinePoint(s);
      // Very fine at tip (0.006), gently swelling to quill base (0.032).
      final halfW = 0.005 + s * s * 0.026;
      leftPts.add(Offset(pt.dx - halfW, pt.dy));
      rightPts.add(Offset(pt.dx + halfW, pt.dy));
    }
    final p = Path()..moveTo(leftPts.first.dx, leftPts.first.dy);
    for (var i = 1; i < leftPts.length; i++) {
      p.lineTo(leftPts[i].dx, leftPts[i].dy);
    }
    for (var i = rightPts.length - 1; i >= 0; i--) {
      p.lineTo(rightPts[i].dx, rightPts[i].dy);
    }
    p.close();
    return p;
  }

  static Path _buildPrimaryBarbs() {
    final p = Path();
    const count = 26;
    for (var i = 0; i < count; i++) {
      final frac = i / (count - 1); // 0 near tip .. 1 near base
      final s = 0.04 + frac * 0.72;
      final root = _spinePoint(s);

      // Smooth teardrop width envelope: fuller lower-mid, tapering smoothly to tip.
      final env = math.pow(math.sin(frac * math.pi), 0.78).toDouble();

      // Trailing (right) vane: broader, softer sweep with two subtle natural splits.
      final rightGap = (i == 9 || i == 17) ? 0.065 : 0.0;
      final rLen = (0.09 + 0.40 * env) * (i == 9 || i == 17 ? 0.90 : 1.0);
      final rLift = 0.22 + (1.0 - frac) * 0.16;
      p
        ..moveTo(root.dx, root.dy)
        ..quadraticBezierTo(
          root.dx + rLen * 0.56,
          root.dy - rLift * 0.48 + rightGap,
          root.dx + rLen,
          root.dy - rLift + rightGap * 1.4,
        );

      // Leading (left) vane: slightly sleeker and tighter sweep.
      final leftGap = (i == 13) ? 0.055 : 0.0;
      final lLen = (0.07 + 0.28 * env) * (i == 13 ? 0.88 : 1.0);
      final lLift = 0.24 + (1.0 - frac) * 0.15;
      p
        ..moveTo(root.dx, root.dy)
        ..quadraticBezierTo(
          root.dx - lLen * 0.55,
          root.dy - lLift * 0.50 + leftGap,
          root.dx - lLen,
          root.dy - lLift + leftGap * 1.2,
        );
    }
    return p;
  }

  static Path _buildDownyBarbs() {
    final p = Path();
    const tufts = [
      (0.78, 0.22, -0.05, 0.20, -0.10),
      (0.81, -0.20, -0.04, -0.24, -0.06),
      (0.84, 0.18, 0.02, 0.28, -0.02),
      (0.86, -0.16, 0.03, -0.22, 0.05),
      (0.89, 0.12, 0.06, 0.19, 0.09),
      (0.91, -0.11, 0.06, -0.15, 0.11),
    ];
    for (final (s, cx, cy, ex, ey) in tufts) {
      final root = _spinePoint(s);
      p
        ..moveTo(root.dx, root.dy)
        ..quadraticBezierTo(root.dx + cx, root.dy + cy, root.dx + ex, root.dy + ey);
    }
    return p;
  }

  static final List<_FeatherSeed> _feathers = List.generate(
    _maxFeathers,
    (i) {
      final depth = _hash01(i + 900, 1.2);
      final orientationRoll = _hash01(i + 900, 9.4);
      final sideSign = _hash01(i + 900, 9.7) > 0.5 ? 1.0 : -1.0;
      // ~75% float nearly horizontally (gentle side-to-side rocking like a
      // real downy feather); ~25% glide at an airy diagonal slant.
      final baseTilt = orientationRoll < 0.75
          ? sideSign * (math.pi / 2 + (_hash01(i + 900, 9.9) - 0.5) * 0.34)
          : sideSign * (0.72 + _hash01(i + 900, 9.9) * 0.42);
      return _FeatherSeed(
        x0: _hash01(i + 900, 2.4),
        y0: _hash01(i + 900, 3.6),
        depth: depth,
        fallSpeed: 0.014 + depth * 0.022 + _hash01(i + 900, 4.8) * 0.008,
        driftSpeed: (_hash01(i + 900, 5.1) - 0.5) * 0.010,
        swayAmp: 0.056 + depth * 0.068 + _hash01(i + 900, 6.3) * 0.026,
        swayFreq: 0.55 + _hash01(i + 900, 7.5) * 0.42,
        swayPhase: _hash01(i + 900, 8.7) * math.pi * 2,
        baseTilt: baseTilt,
        maxTilt: 0.34 + _hash01(i + 900, 10.2) * 0.24,
        flipPhase: _hash01(i + 900, 11.4) * math.pi * 2,
        flipSpeed: 0.38 + _hash01(i + 900, 12.6) * 0.48,
        sizeScale: 0.80 + _hash01(i + 900, 13.8) * 0.44,
        mirrorX: _hash01(i + 900, 14.3) > 0.5,
      );
    },
    growable: false,
  );

  static const _vaneStops = [0.0, 0.52, 1.0];
  static const _vaneRect = Rect.fromLTWH(-0.42, -1.12, 0.96, 2.10);
  static const _farBlur = MaskFilter.blur(BlurStyle.normal, 1.5);
  static const _softBlur = MaskFilter.blur(BlurStyle.normal, 0.7);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final featherCount = (6 + (clampedIntensity * (_maxFeathers - 6)).round())
        .clamp(6, _maxFeathers);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final breeze = math.sin(t * 0.21) * 0.016;

    final primaryBarbPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.024
      ..strokeCap = StrokeCap.round;

    final downyBarbPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.017
      ..strokeCap = StrokeCap.round;

    final rachisPaint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < featherCount; i++) {
      final f = _feathers[i];
      final phaseAngle = t * f.swayFreq + f.swayPhase;
      final sinP = math.sin(phaseAngle);

      // Gentle falling-leaf flutter: slightly slower descent at each turning
      // apex (|sinP| -> 1), rocking horizontally from side to side.
      final flutterDip = math.cos(phaseAngle * 2.0) * 0.008 * (0.4 + f.depth);
      final rawY = (f.y0 + t * f.fallSpeed + flutterDip) % 1.24 - 0.12;
      final sway = sinP * f.swayAmp;
      // Coupling `-sinP * maxTilt` lifts the trailing side at each apex so the
      // feather gracefully slides down-left from the right peak and down-right
      // from the left peak (works identically for +pi/2 and -pi/2 poses).
      final tilt = f.baseTilt - sinP * f.maxTilt;
      final rawX = (f.x0 + t * f.driftSpeed + sway + breeze * (0.4 + f.depth)) %
              1.24 -
          0.12;

      final pos = Offset(rawX * size.width, rawY * size.height);
      final scale = (baseUnit * (0.022 + f.depth * 0.036)) * f.sizeScale;
      final flipCos = math.cos(t * f.flipSpeed + f.flipPhase);
      final flipScaleX = (0.54 + 0.46 * flipCos.abs()) * (f.mirrorX ? -1.0 : 1.0);

      final alpha = (isDark
              ? (0.36 + f.depth * 0.54)
              : (0.38 + f.depth * 0.50))
          .clamp(0.24, 0.92);
      final isFar = f.depth < 0.28;

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(tilt);
      canvas.scale(scale * flipScaleX, scale);

      // 1. Airy translucent vane under-wash (soft edges, zero hard outline).
      final washPaint = Paint()
        ..maskFilter = isFar ? _farBlur : _softBlur
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: alpha * 0.48),
                  const Color(0xFFE6F1FF).withValues(alpha: alpha * 0.34),
                  const Color(0xFFC2D7F0).withValues(alpha: alpha * 0.10),
                ]
              : [
                  Colors.white.withValues(alpha: alpha * 0.54),
                  const Color(0xFFD5E4F5).withValues(alpha: alpha * 0.40),
                  const Color(0xFFA7C1DF).withValues(alpha: alpha * 0.16),
                ],
          stops: _vaneStops,
        ).createShader(_vaneRect);
      canvas.drawPath(_softVanePath, washPaint);

      // 2. Flowing silky barb filaments defining the authentic feather edge.
      final barbTint = isDark ? const Color(0xFFF3F8FF) : const Color(0xFF7D9BBA);
      primaryBarbPaint
        ..color = barbTint.withValues(alpha: (isDark ? 0.68 : 0.44) * alpha)
        ..maskFilter = isFar ? _farBlur : null;
      canvas.drawPath(_primaryBarbs, primaryBarbPaint);

      // On light backgrounds add a whisper of white highlight over the barbs.
      if (!isDark && !isFar) {
        downyBarbPaint
          ..color = Colors.white.withValues(alpha: 0.72 * alpha)
          ..strokeWidth = 0.015;
        canvas.drawPath(_primaryBarbs, downyBarbPaint);
      }

      // 3. Wispy fluffy downy filaments at the lower quill.
      downyBarbPaint
        ..strokeWidth = 0.017
        ..color = (isDark ? Colors.white : const Color(0xFF91ABC8))
            .withValues(alpha: (isDark ? 0.62 : 0.46) * alpha);
      canvas.drawPath(_downyBarbs, downyBarbPaint);

      // 4. Tapered curved central rachis/quill.
      rachisPaint.color = (isDark ? Colors.white : const Color(0xFF839FBE))
          .withValues(alpha: (isDark ? 0.90 : 0.64) * alpha);
      canvas.drawPath(_rachisPath, rachisPaint);

      canvas.restore();
    }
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
