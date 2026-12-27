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

/// Renders layered drifting sakura petals with authentic elongated notched
/// silhouettes, subtle veins, lateral 3D tumble, and soft depth-of-field blur
/// on distant petals (no circular halo artifacts).
class SakuraBackdrop extends StatelessWidget {
  const SakuraBackdrop({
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
        painter: _SakuraPainter(
          time: time,
          intensity: intensity,
          speed: speed,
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
    required this.driftSpeed,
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
  final double driftSpeed;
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
    required this.isDark,
  });

  final double time;
  final double intensity;
  final double speed;
  final bool isDark;

  static const int _maxPetals = 64;

  /// Three elongated, authentic sakura petal silhouettes with shallow apical
  /// notches and slender tapered bases (height/width ~1.55–2.05) so they read
  /// distinctly as real blossoms rather than hearts.
  static final List<Path> _petalPaths = [
    _buildClassicPetalPath(),
    _buildCurvedPetalPath(),
    _buildSoftPetalPath(),
  ];

  static final Path _veinPath = _buildVeinPath();

  static Path _buildClassicPetalPath() {
    // Classic Somei-Yoshino petal: slender base at y=+1.05, widest near y=-0.34,
    // delicate shallow V-notch at tip y=-0.96 -> -0.83 -> -0.96.
    return Path()
      ..moveTo(0.0, 1.05)
      ..cubicTo(0.24, 0.72, 0.56, 0.16, 0.56, -0.34)
      ..cubicTo(0.56, -0.74, 0.30, -1.03, 0.085, -0.95)
      ..quadraticBezierTo(0.0, -0.82, -0.085, -0.95)
      ..cubicTo(-0.30, -1.03, -0.56, -0.74, -0.56, -0.34)
      ..cubicTo(-0.56, 0.16, -0.24, 0.72, 0.0, 1.05)
      ..close();
  }

  static Path _buildCurvedPetalPath() {
    // Slightly asymmetric, slender wind-swept petal.
    return Path()
      ..moveTo(0.02, 1.10)
      ..cubicTo(0.28, 0.72, 0.54, 0.12, 0.48, -0.42)
      ..cubicTo(0.44, -0.82, 0.24, -1.06, 0.04, -0.98)
      ..quadraticBezierTo(-0.04, -0.86, -0.11, -0.97)
      ..cubicTo(-0.30, -1.02, -0.48, -0.72, -0.46, -0.26)
      ..cubicTo(-0.44, 0.26, -0.20, 0.76, 0.02, 1.10)
      ..close();
  }

  static Path _buildSoftPetalPath() {
    // Rounded inner petal with only a gentle dimple at the tip.
    return Path()
      ..moveTo(0.0, 0.96)
      ..cubicTo(0.28, 0.68, 0.58, 0.18, 0.56, -0.28)
      ..cubicTo(0.54, -0.70, 0.28, -0.98, 0.07, -0.93)
      ..quadraticBezierTo(0.0, -0.84, -0.07, -0.93)
      ..cubicTo(-0.28, -0.98, -0.54, -0.70, -0.56, -0.28)
      ..cubicTo(-0.58, 0.18, -0.28, 0.68, 0.0, 0.96)
      ..close();
  }

  static Path _buildVeinPath() {
    return Path()
      ..moveTo(0.0, 0.92)
      ..quadraticBezierTo(0.0, 0.0, 0.0, -0.66)
      ..moveTo(0.0, 0.88)
      ..quadraticBezierTo(0.18, 0.12, 0.24, -0.58)
      ..moveTo(0.0, 0.88)
      ..quadraticBezierTo(-0.18, 0.12, -0.24, -0.58);
  }

  static final List<_SakuraPetalSeed> _petals = List.generate(
    _maxPetals,
    (i) {
      final depth = _hash01(i, 1.1);
      final isNear = depth > 0.78;
      return _SakuraPetalSeed(
        x0: _hash01(i, 2.3),
        y0: _hash01(i, 3.7),
        depth: depth,
        variant: i % _petalPaths.length,
        fallSpeed: 0.030 + depth * 0.052 + _hash01(i, 4.9) * 0.016,
        driftSpeed: 0.015 + depth * 0.022 + _hash01(i, 5.2) * 0.012,
        swayAmp: 0.022 + depth * 0.038 + _hash01(i, 6.4) * 0.016,
        swayFreq: 0.55 + _hash01(i, 7.1) * 0.90,
        swayPhase: _hash01(i, 8.3) * math.pi * 2,
        rot0: _hash01(i, 9.6) * math.pi * 2,
        rotSpeed: (_hash01(i, 10.7) - 0.5) * (isNear ? 1.25 : 0.95),
        flipPhase: _hash01(i, 11.4) * math.pi * 2,
        flipSpeed: 0.9 + _hash01(i, 12.8) * 1.45,
        sizeScale: 0.76 + _hash01(i, 13.5) * 0.44,
        tint: _hash01(i, 14.9),
      );
    },
    growable: false,
  );

  // Authentic sakura coloring: pale blossom-white tip transitioning into a soft
  // blush-pink body and slightly warmer rose base.
  static const _tipLightA = Color(0xFFFFF6F9);
  static const _tipLightB = Color(0xFFFFE5EE);
  static const _midLight = Color(0xFFFFBFD4);
  static const _baseLight = Color(0xFFF08FB0);
  static const _backLight = Color(0xFFF4A8C2);

  static const _tipDarkA = Color(0xFFFFEFF5);
  static const _tipDarkB = Color(0xFFFFD6E5);
  static const _midDark = Color(0xFFF6A8C5);
  static const _baseDark = Color(0xFFDB749B);
  static const _backDark = Color(0xFFE088AB);

  static const _petalStops = [0.0, 0.54, 1.0];
  static const _petalRect = Rect.fromLTWH(-0.65, -1.08, 1.30, 2.20);
  static const _farBlur = MaskFilter.blur(BlurStyle.normal, 1.4);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final petalCount = (14 + (clampedIntensity * (_maxPetals - 14)).round())
        .clamp(12, _maxPetals);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final gust = math.sin(t * 0.31) * 0.012;

    final veinPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.032
      ..strokeCap = StrokeCap.round;

    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.028;

    for (var i = 0; i < petalCount; i++) {
      final p = _petals[i];
      final rawY = (p.y0 + t * p.fallSpeed) % 1.18 - 0.09;
      final sway = math.sin(t * p.swayFreq + p.swayPhase) * p.swayAmp +
          math.cos(t * p.swayFreq * 0.52 + p.swayPhase) * (p.swayAmp * 0.36);
      final rawX = (p.x0 + t * p.driftSpeed + sway + gust * (0.5 + p.depth)) %
              1.18 -
          0.09;

      final pos = Offset(rawX * size.width, rawY * size.height);
      final scale = (baseUnit * (0.010 + p.depth * 0.017)) * p.sizeScale;
      final rotation = p.rot0 + t * p.rotSpeed + sway * 4.5;

      // Lateral 3D flip narrows the petal sideways into a slim crescent arc,
      // matching real tumbling sakura petals without squashing them into hearts.
      final flipCos = math.cos(t * p.flipSpeed + p.flipPhase);
      final flipScaleX = 0.22 + 0.78 * flipCos.abs();
      final isBackFace = flipCos < 0;

      final alpha = (isDark
              ? (0.28 + p.depth * 0.56)
              : (0.34 + p.depth * 0.52))
          .clamp(0.18, 0.90);

      final tipColor = isDark
          ? Color.lerp(_tipDarkA, _tipDarkB, p.tint)!
          : Color.lerp(_tipLightA, _tipLightB, p.tint)!;
      final midColor = isBackFace
          ? (isDark ? _backDark : _backLight)
          : (isDark ? _midDark : _midLight);
      final baseColor = isDark ? _baseDark : _baseLight;

      final petalPath = _petalPaths[p.variant];
      final isFar = p.depth < 0.28;

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(rotation);
      canvas.scale(scale * flipScaleX, scale);

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tipColor.withValues(alpha: alpha * 0.96),
            midColor.withValues(alpha: alpha * 0.94),
            baseColor.withValues(alpha: alpha * 0.90),
          ],
          stops: _petalStops,
        ).createShader(_petalRect);
      if (isFar) {
        fillPaint.maskFilter = _farBlur;
      }
      canvas.drawPath(petalPath, fillPaint);

      // Subtle internal veins on mid/near petals for lifelike detail.
      if (p.depth >= 0.36 && flipScaleX > 0.38) {
        veinPaint.color = (isDark ? const Color(0xFFC85D88) : const Color(0xFFD96F96))
            .withValues(alpha: (isDark ? 0.18 : 0.20) * alpha);
        canvas.drawPath(_veinPath, veinPaint);
      }

      // Feather-light edge only on pale themes so translucent white tips stay
      // visible over Daylight Monet canvases without a harsh dark border.
      if (!isDark && !isFar) {
        edgePaint.color = const Color(0xFFE38AAA).withValues(alpha: 0.22 * alpha);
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
      // Main arm
      p.moveTo(0, 0);
      p.lineTo(cosA, sinA);

      // Pair of delicate side barbs at 56% along the arm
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

      // Smaller tip chevron at 80%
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

        // Soft ice-blue backing on light mode so crystals stay crisp on pale
        // Daylight Monet backdrops.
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
        // Distant crisp-soft flurry dot.
        dotPaint.color =
            (isDark ? const Color(0xFFEFF6FF) : const Color(0xFF9FBDE3))
                .withValues(alpha: alpha * (isDark ? 0.72 : 0.46));
        canvas.drawCircle(pos, radius, dotPaint);
        continue;
      }

      // Midground / bokeh snowball with subtle radial falloff.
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

/// Renders luminous drifting feathers with curved shafts, natural notched
/// vanes, fine barb striations, and pendulum-like gliding physics.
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

  static const int _maxFeathers = 34;

  /// Pre-built curved feather vane silhouette with delicate lateral barb
  /// notches so feathers remain unmistakable at every scale.
  static final Path _vanePath = _buildVanePath();

  /// Curved central shaft (rachis) extending down into a short quill.
  static final Path _shaftPath = _buildShaftPath();

  /// Fine diagonal barb lines and fluffy basal wisps for texture.
  static final Path _barbLinesPath = _buildBarbLinesPath();

  static Path _buildVanePath() {
    return Path()
      ..moveTo(-0.04, 0.88)
      // Right downy base fanning out gently
      ..cubicTo(0.14, 0.72, 0.30, 0.48, 0.36, 0.24)
      // Lower-right barb notch
      ..lineTo(0.19, 0.19)
      ..lineTo(0.39, 0.12)
      ..cubicTo(0.45, -0.06, 0.47, -0.24, 0.45, -0.40)
      // Upper-right barb notch
      ..lineTo(0.28, -0.43)
      ..lineTo(0.43, -0.50)
      // Soft curved feather tip bending subtly right
      ..cubicTo(0.38, -0.78, 0.22, -1.04, 0.06, -1.10)
      ..cubicTo(-0.09, -1.06, -0.26, -0.82, -0.34, -0.54)
      // Upper-left barb notch
      ..lineTo(-0.18, -0.48)
      ..lineTo(-0.37, -0.40)
      ..cubicTo(-0.42, -0.18, -0.41, 0.02, -0.36, 0.20)
      // Lower-left barb notch
      ..lineTo(-0.20, 0.24)
      ..lineTo(-0.33, 0.34)
      // Left downy base converging to rachis
      ..cubicTo(-0.26, 0.56, -0.16, 0.74, -0.04, 0.88)
      ..close();
  }

  static Path _buildShaftPath() {
    return Path()
      ..moveTo(-0.11, 1.24)
      ..cubicTo(-0.08, 0.80, -0.02, 0.10, 0.02, -0.46)
      ..cubicTo(0.04, -0.74, 0.055, -0.94, 0.06, -1.06);
  }

  static Path _buildBarbLinesPath() {
    final p = Path();
    const pairs = [
      (0.01, -0.78, 0.26, -0.88, -0.20, -0.82),
      (0.02, -0.56, 0.34, -0.68, -0.26, -0.60),
      (0.01, -0.30, 0.39, -0.42, -0.31, -0.34),
      (0.00, -0.04, 0.40, -0.16, -0.34, -0.08),
      (-0.01, 0.22, 0.34, 0.10, -0.30, 0.16),
      (-0.03, 0.46, 0.26, 0.36, -0.24, 0.42),
      (-0.04, 0.68, 0.16, 0.60, -0.18, 0.64),
    ];
    for (final (sx, sy, rx, ry, lx, ly) in pairs) {
      p
        ..moveTo(sx, sy)
        ..lineTo(rx, ry)
        ..moveTo(sx, sy)
        ..lineTo(lx, ly);
    }
    // Delicate fluffy wisps sprouting off the lower quill
    p
      ..moveTo(-0.06, 0.88)
      ..quadraticBezierTo(0.08, 0.90, 0.16, 0.98)
      ..moveTo(-0.07, 0.94)
      ..quadraticBezierTo(-0.20, 0.94, -0.26, 1.00);
    return p;
  }

  static final List<_FeatherSeed> _feathers = List.generate(
    _maxFeathers,
    (i) {
      final depth = _hash01(i + 900, 1.2);
      return _FeatherSeed(
        x0: _hash01(i + 900, 2.4),
        y0: _hash01(i + 900, 3.6),
        depth: depth,
        fallSpeed: 0.016 + depth * 0.024 + _hash01(i + 900, 4.8) * 0.009,
        driftSpeed: (_hash01(i + 900, 5.1) - 0.5) * 0.012,
        swayAmp: 0.038 + depth * 0.056 + _hash01(i + 900, 6.3) * 0.024,
        swayFreq: 0.42 + _hash01(i + 900, 7.5) * 0.42,
        swayPhase: _hash01(i + 900, 8.7) * math.pi * 2,
        baseTilt: (_hash01(i + 900, 9.9) - 0.5) * 0.35,
        maxTilt: 0.48 + _hash01(i + 900, 10.2) * 0.32,
        flipPhase: _hash01(i + 900, 11.4) * math.pi * 2,
        flipSpeed: 0.45 + _hash01(i + 900, 12.6) * 0.55,
        sizeScale: 0.78 + _hash01(i + 900, 13.8) * 0.44,
        mirrorX: _hash01(i + 900, 14.3) > 0.5,
      );
    },
    growable: false,
  );

  static const _vaneStops = [0.0, 0.55, 1.0];
  static const _vaneRect = Rect.fromLTWH(-0.5, -1.15, 1.0, 2.15);
  static const _farBlur = MaskFilter.blur(BlurStyle.normal, 1.3);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final featherCount = (8 + (clampedIntensity * (_maxFeathers - 8)).round())
        .clamp(7, _maxFeathers);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final breeze = math.sin(t * 0.21) * 0.014;

    final shaftPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.044
      ..strokeCap = StrokeCap.round;

    final barbPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.022
      ..strokeCap = StrokeCap.round;

    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.026;

    for (var i = 0; i < featherCount; i++) {
      final f = _feathers[i];
      final rawY = (f.y0 + t * f.fallSpeed) % 1.24 - 0.12;
      final phaseAngle = t * f.swayFreq + f.swayPhase;

      // Pendulum-like glide: tilt leads lateral velocity so each feather leans
      // naturally into its horizontal arc before pausing and swinging back.
      final sway = math.sin(phaseAngle) * f.swayAmp;
      final tilt = f.baseTilt - math.cos(phaseAngle) * f.maxTilt;
      final rawX = (f.x0 + t * f.driftSpeed + sway + breeze * (0.4 + f.depth)) %
              1.24 -
          0.12;

      final pos = Offset(rawX * size.width, rawY * size.height);
      final scale = (baseUnit * (0.018 + f.depth * 0.030)) * f.sizeScale;
      final flipCos = math.cos(t * f.flipSpeed + f.flipPhase);
      final flipScaleX = (0.46 + 0.54 * flipCos.abs()) * (f.mirrorX ? -1.0 : 1.0);

      final alpha = (isDark
              ? (0.30 + f.depth * 0.56)
              : (0.34 + f.depth * 0.54))
          .clamp(0.20, 0.90);
      final isFar = f.depth < 0.28;

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(tilt);
      canvas.scale(scale * flipScaleX, scale);

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: alpha * 0.98),
                  const Color(0xFFEAF3FF).withValues(alpha: alpha * 0.88),
                  const Color(0xFFCBDEF5).withValues(alpha: alpha * 0.62),
                ]
              : [
                  Colors.white.withValues(alpha: alpha * 0.96),
                  const Color(0xFFEFF5FC).withValues(alpha: alpha * 0.90),
                  const Color(0xFFC8D9EC).withValues(alpha: alpha * 0.72),
                ],
          stops: _vaneStops,
        ).createShader(_vaneRect);
      if (isFar) {
        fillPaint.maskFilter = _farBlur;
      }
      canvas.drawPath(_vanePath, fillPaint);

      if (!isFar) {
        outlinePaint.color =
            (isDark ? const Color(0xFFD6E6FA) : const Color(0xFF8CA8C8))
                .withValues(alpha: (isDark ? 0.22 : 0.30) * alpha);
        canvas.drawPath(_vanePath, outlinePaint);

        if (f.depth >= 0.34) {
          barbPaint.color =
              (isDark ? const Color(0xFFC7DCF4) : const Color(0xFF8AA6C6))
                  .withValues(alpha: (isDark ? 0.32 : 0.36) * alpha);
          canvas.drawPath(_barbLinesPath, barbPaint);
        }
      }

      shaftPaint.color =
          (isDark ? Colors.white : const Color(0xFF7D9BBA))
              .withValues(alpha: (isDark ? 0.82 : 0.56) * alpha);
      canvas.drawPath(_shaftPath, shaftPaint);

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
