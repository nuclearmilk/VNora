import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Shared ~30fps ticker wrapper powering both [SakuraBackdrop] and
/// [SnowBackdrop] so GPU pacing matches `_RainGlassBackdrop` and animations
/// pause cleanly when [disableAnimations] is enabled.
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

/// Renders layered drifting sakura petals with 3D-like tumble, gentle wind
/// sway, and day/night adapted translucent gradients.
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
    required this.glow,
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
  final double flipPhase;
  final double flipSpeed;
  final double sizeScale;
  final double tint;
  final bool glow;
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
  static const int _maxDust = 16;

  /// Pre-built unit sakura petal path with the signature soft top notch and
  /// rounded teardrop base centered near `(0, 0)`.
  static final Path _petalPath = _buildPetalPath();

  static Path _buildPetalPath() {
    final p = Path()
      ..moveTo(0, -0.58)
      // Top-right notch lobe
      ..cubicTo(0.28, -1.06, 0.96, -0.72, 0.72, 0.14)
      // Lower-right curve to tapered base
      ..cubicTo(0.58, 0.64, 0.18, 0.96, 0.0, 1.05)
      // Lower-left curve back up
      ..cubicTo(-0.18, 0.96, -0.58, 0.64, -0.72, 0.14)
      // Top-left notch lobe
      ..cubicTo(-0.96, -0.72, -0.28, -1.06, 0, -0.58)
      ..close();
    return p;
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
        fallSpeed: 0.032 + depth * 0.056 + _hash01(i, 4.9) * 0.018,
        driftSpeed: 0.014 + depth * 0.022 + _hash01(i, 5.2) * 0.012,
        swayAmp: 0.022 + depth * 0.038 + _hash01(i, 6.4) * 0.018,
        swayFreq: 0.55 + _hash01(i, 7.1) * 0.95,
        swayPhase: _hash01(i, 8.3) * math.pi * 2,
        rot0: _hash01(i, 9.6) * math.pi * 2,
        rotSpeed: (_hash01(i, 10.7) - 0.5) * (isNear ? 1.4 : 1.0),
        flipPhase: _hash01(i, 11.4) * math.pi * 2,
        flipSpeed: 0.8 + _hash01(i, 12.8) * 1.4,
        sizeScale: 0.78 + _hash01(i, 13.5) * 0.45,
        tint: _hash01(i, 14.9),
        glow: isNear && _hash01(i, 15.6) > 0.45,
      );
    },
    growable: false,
  );

  // Subtle light & dark palettes matching sakura blossom aesthetics.
  static const _tipLightA = Color(0xFFFF96B6);
  static const _tipLightB = Color(0xFFFFB7CF);
  static const _coreLight = Color(0xFFFFF4F7);
  static const _backLight = Color(0xFFF690B2);

  static const _tipDarkA = Color(0xFFF48FB1);
  static const _tipDarkB = Color(0xFFFFB3CE);
  static const _coreDark = Color(0xFFFFEAF2);
  static const _backDark = Color(0xFFD96D98);

  static const _petalStops = [0.0, 0.58, 1.0];
  static const _petalRect = Rect.fromLTWH(-1.0, -1.1, 2.0, 2.2);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final clampedIntensity = intensity.clamp(0.15, 1.0);
    final speedMul = 0.45 + speed.clamp(0.25, 1.0) * 1.15;
    final t = time * speedMul;

    final petalCount = (14 + (clampedIntensity * (_maxPetals - 14)).round())
        .clamp(12, _maxPetals);
    final dustCount = (4 + (clampedIntensity * (_maxDust - 4)).round())
        .clamp(3, _maxDust);

    final baseUnit = math.min(size.width, size.height).clamp(320.0, 720.0);
    final gust = math.sin(t * 0.31) * 0.012;

    // 1. Subtle drifting luminous sakura pollen / dust specks.
    final dustPaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < dustCount; i++) {
      final dSeed = i + 200;
      final fx = (_hash01(dSeed, 1.3) + t * (0.008 + _hash01(dSeed, 2.1) * 0.01)) %
          1.08;
      final fy = (_hash01(dSeed, 3.4) + t * (0.018 + _hash01(dSeed, 4.7) * 0.02)) %
          1.08;
      final twinkle = 0.45 + 0.55 * math.sin(t * 1.8 + _hash01(dSeed, 5.9) * 6.28);
      final radius = 1.1 + _hash01(dSeed, 6.2) * 1.7;
      dustPaint.color = (isDark ? const Color(0xFFFFC1D9) : const Color(0xFFFFB2CA))
          .withValues(alpha: (isDark ? 0.24 : 0.28) * twinkle);
      canvas.drawCircle(
        Offset((fx - 0.04) * size.width, (fy - 0.04) * size.height),
        radius,
        dustPaint,
      );
    }

    // 2. Layered sakura petals with parallax size, opacity & 3D tumble.
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.08;
    final glowPaint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < petalCount; i++) {
      final p = _petals[i];
      final rawY = (p.y0 + t * p.fallSpeed) % 1.18 - 0.09;
      final sway = math.sin(t * p.swayFreq + p.swayPhase) * p.swayAmp +
          math.cos(t * p.swayFreq * 0.52 + p.swayPhase) * (p.swayAmp * 0.38);
      final rawX = (p.x0 + t * p.driftSpeed + sway + gust * (0.5 + p.depth)) %
              1.18 -
          0.09;

      final pos = Offset(rawX * size.width, rawY * size.height);
      final scale = (baseUnit * (0.011 + p.depth * 0.018)) * p.sizeScale;
      final rotation = p.rot0 + t * p.rotSpeed + sway * 5.0;
      final flipCos = math.cos(t * p.flipSpeed + p.flipPhase);
      final flipScaleY = 0.24 + 0.76 * flipCos.abs();
      final isBackFace = flipCos < 0;

      final depthAlpha = isDark
          ? (0.28 + p.depth * 0.52)
          : (0.34 + p.depth * 0.50);
      final alpha = depthAlpha.clamp(0.18, 0.88);

      final tipColor = isDark
          ? Color.lerp(_tipDarkA, _tipDarkB, p.tint)!
          : Color.lerp(_tipLightA, _tipLightB, p.tint)!;
      final coreColor = isBackFace
          ? (isDark ? _backDark : _backLight)
          : (isDark ? _coreDark : _coreLight);

      canvas.save();
      canvas.translate(pos.dx, pos.dy);

      // Soft ambient halo on select foreground petals for depth.
      if (p.glow) {
        glowPaint.color = tipColor.withValues(alpha: (isDark ? 0.14 : 0.12) * alpha);
        canvas.drawCircle(Offset.zero, scale * 1.45, glowPaint);
      }

      canvas.rotate(rotation);
      canvas.scale(scale, scale * flipScaleY);

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tipColor.withValues(alpha: alpha),
            Color.lerp(tipColor, coreColor, 0.58)!.withValues(alpha: alpha * 0.96),
            coreColor.withValues(alpha: alpha * 0.88),
          ],
          stops: _petalStops,
        ).createShader(_petalRect);
      canvas.drawPath(_petalPath, fillPaint);

      // Crisp delicate rim so petals stay legible over light themes too.
      outlinePaint.color = (isDark ? Colors.white : const Color(0xFFE06D95))
          .withValues(alpha: (isDark ? 0.18 : 0.24) * alpha);
      canvas.drawPath(_petalPath, outlinePaint);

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
        dotPaint.color = (isDark ? const Color(0xFFEFF6FF) : const Color(0xFF9FBDE3))
            .withValues(alpha: alpha * (isDark ? 0.72 : 0.46));
        canvas.drawCircle(pos, radius, dotPaint);
        continue;
      }

      // Midground / bokeh snowball with subtle radial falloff.
      if (!isDark) {
        // Faint cool-blue halo keeps white snow visible over light backgrounds.
        dotPaint.color = const Color(0xFF8CB4E8).withValues(alpha: alpha * 0.28);
        canvas.drawCircle(pos, radius * 1.18, dotPaint);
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
                  const Color(0xFFE4F0FF).withValues(alpha: alpha * 0.55),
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
