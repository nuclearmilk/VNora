import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';

/// A single-layer translucent frosted glass card following Google's
/// Material 3 Expressive surface language.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.onTap,
    this.onLongPress,
    this.highContrast = false,
    this.borderColor,
    this.blurSigma = 14,
    this.enableBlur = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? borderRadius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool highContrast;
  final Color? borderColor;
  final double blurSigma;

  /// Set `false` on repeating list-item cards inside scrollable lists so
  /// dozens of per-row `BackdropFilter` passes don't bottleneck scroll FPS.
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final radius = BorderRadius.circular(borderRadius ?? glass.cardRadius);
    final surfaceColor = highContrast ? glass.glassHigh : glass.glassSurface;
    final isFullyTransparent = surfaceColor.a <= 0.001;
    final effectiveBorder = borderColor ?? glass.glassBorder;
    final hasBorder = effectiveBorder.a > 0.001;

    Widget content = Container(
      padding: padding,
      decoration: isFullyTransparent && !hasBorder
          ? null
          : BoxDecoration(
              color: surfaceColor,
              borderRadius: radius,
              border: hasBorder
                  ? Border.all(color: effectiveBorder, width: 1)
                  : null,
            ),
      child: child,
    );

    if (onTap != null || onLongPress != null) {
      content = Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        ),
      );
    }

    if (glass.material == GlassMaterial.tinted ||
        isFullyTransparent ||
        !enableBlur) {
      return Padding(
        padding: margin ?? EdgeInsets.zero,
        child: content,
      );
    }

    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// A single frosted glass card that arranges [children] vertically separated
/// by crisp 1px hairline dividers, avoiding nested card-inside-card clutter.
class GlassGroupCard extends StatelessWidget {
  const GlassGroupCard({
    super.key,
    required this.children,
    this.margin,
    this.borderRadius,
    this.enableBlur = true,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  final double? borderRadius;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    if (children.isEmpty) return const SizedBox.shrink();

    final divided = <Widget>[];
    final showDivider = glass.hairlineDivider.a > 0.001;
    for (var i = 0; i < children.length; i++) {
      divided.add(children[i]);
      if (showDivider && i < children.length - 1) {
        divided.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: glass.hairlineDivider,
          ),
        );
      }
    }

    return GlassCard(
      margin: margin,
      borderRadius: borderRadius,
      enableBlur: enableBlur,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: divided,
        ),
      ),
    );
  }
}

/// A stadium-shaped search pill framed by a fine 1.2px rotating Gemini
/// rainbow gradient border and matching diffused outer glow, whose interior
/// follows the active [GlassMaterial] (`frosted` with blur vs `tinted` without
/// blur) using [AppGlassTheme.glassHigh] (matching the floating bottom bar).
class GeminiGlowPill extends StatefulWidget {
  const GeminiGlowPill({
    super.key,
    required this.child,
    this.onTap,
    this.height,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.animate = true,
    this.focused,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double? height;
  final EdgeInsetsGeometry padding;
  final bool animate;

  /// Optional explicit focus state override. When `null`, automatically tracks
  /// whether any descendant input (such as a [TextField]) holds focus.
  final bool? focused;

  /// Softened conic/sweep rainbow palette (each stop mixed 35% toward white
  /// so the rim stays a fine pastel line over wallpaper instead of a heavy
  /// saturated band) with identical start & end stops for a seamless loop.
  static const List<Color> rainbowColors = <Color>[
    Color(0xFF84B0F8), // Blue, softened
    Color(0xFFBEA3DD), // Purple, softened
    Color(0xFFE69BA2), // Rose, softened
    Color(0xFFF7C594), // Orange, softened
    Color(0xFF84B0F8), // Blue (seamless close)
  ];

  static const List<double> rainbowStops = <double>[
    0.0,
    0.25,
    0.50,
    0.75,
    1.0,
  ];

  static const double borderWidth = 1.2;
  static const double glowSpread = 4.0;
  static const double glowBlurSigma = 12.0;
  static const double frostedBlurSigma = 16.0;
  static const double lightGlowOpacity = 0.40;
  static const double darkGlowOpacity = 0.45;
  static const double focusedGlowBoost = 0.15;

  /// Resolves the pill interior fill color from [AppGlassTheme.glassHigh] at
  /// reduced alpha, so the wallpaper shows through and the pill reads as
  /// tinted glass rather than a solid slab, while staying visible at 0% card
  /// opacity.
  static Color resolveFillColor(AppGlassTheme glass) =>
      glass.glassHigh.withValues(alpha: glass.glassHigh.a * 0.55);

  /// Whether the pill interior should apply a [BackdropFilter] blur (active in
  /// frosted glass mode, disabled in tinted glass mode — matching the floating
  /// bottom navigation bar).
  static bool shouldBlurInterior(AppGlassTheme glass) =>
      glass.material == GlassMaterial.frosted;

  /// Resolves the glow opacity for the given brightness and focus state.
  static double resolveGlowOpacity({
    required bool isLight,
    required bool isFocused,
  }) {
    final base = isLight ? lightGlowOpacity : darkGlowOpacity;
    return (base + (isFocused ? focusedGlowBoost : 0.0)).clamp(0.0, 1.0);
  }

  @override
  State<GeminiGlowPill> createState() => _GeminiGlowPillState();
}

class _GeminiGlowPillState extends State<GeminiGlowPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  final ValueNotifier<double> _pacedRotation = ValueNotifier<double>(0.0);

  /// 120 discrete steps over a 6-second linear cycle (~20fps), avoiding
  /// unnecessary 120Hz repaints over downstream BackdropFilter layers.
  static const int _stepsPerCycle = 120;
  int _lastStep = -1;
  bool _hasDescendantFocus = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..addListener(_onTick);
  }

  void _onTick() {
    final step = (_controller.value * _stepsPerCycle).floor() % _stepsPerCycle;
    if (step != _lastStep) {
      _lastStep = step;
      _pacedRotation.value = (step / _stepsPerCycle) * math.pi * 2;
    }
  }

  void _syncAnimate(bool shouldAnimate) {
    if (shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldAnimate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    _syncAnimate(widget.animate && !disableAnim);
  }

  @override
  void didUpdateWidget(GeminiGlowPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    _syncAnimate(widget.animate && !disableAnim);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    _pacedRotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    _syncAnimate(widget.animate && !disableAnim);

    final glass = AppGlassTheme.of(context);
    final radius = BorderRadius.circular(999);
    final effectiveFocused = widget.focused ?? _hasDescendantFocus;
    final fillColor = GeminiGlowPill.resolveFillColor(glass);
    final shouldBlur = GeminiGlowPill.shouldBlurInterior(glass);
    final glowOpacity = GeminiGlowPill.resolveGlowOpacity(
      isLight: glass.isLight,
      isFocused: effectiveFocused,
    );

    Widget pillInterior = Container(
      height: widget.height,
      padding: widget.padding,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: radius,
      ),
      child: widget.child,
    );

    if (widget.onTap != null) {
      pillInterior = Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: widget.onTap,
          child: pillInterior,
        ),
      );
    }

    Widget pillBody = shouldBlur
        ? ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: GeminiGlowPill.frostedBlurSigma,
                sigmaY: GeminiGlowPill.frostedBlurSigma,
              ),
              child: pillInterior,
            ),
          )
        : ClipRRect(
            borderRadius: radius,
            child: pillInterior,
          );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (_hasDescendantFocus != focused) {
          setState(() => _hasDescendantFocus = focused);
        }
      },
      child: RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: _pacedRotation,
          builder: (context, rotation, child) {
            return CustomPaint(
              painter: _GeminiOuterGlowPainter(
                rotation: rotation,
                glowOpacity: glowOpacity,
              ),
              foregroundPainter: _GeminiRimBorderPainter(
                rotation: rotation,
              ),
              child: child,
            );
          },
          child: pillBody,
        ),
      ),
    );
  }
}

class _GeminiOuterGlowPainter extends CustomPainter {
  _GeminiOuterGlowPainter({
    required this.rotation,
    required this.glowOpacity,
  });

  final double rotation;
  final double glowOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    const halfStroke = GeminiGlowPill.borderWidth / 2;
    final pillRect = rect.deflate(halfStroke);
    final pillRRect = RRect.fromRectAndRadius(
      pillRect,
      Radius.circular(pillRect.height / 2),
    );

    // Soft diffused rainbow outer glow expanded 4px per side, clipped strictly
    // outside pillRRect so it never muddies the frosted/tinted/transparent
    // search bar interior.
    final glowRect = rect.inflate(GeminiGlowPill.glowSpread);
    final glowRRect = RRect.fromRectAndRadius(
      glowRect,
      Radius.circular(glowRect.height / 2),
    );
    final outerBounds = rect.inflate(
      GeminiGlowPill.glowSpread + GeminiGlowPill.glowBlurSigma * 3 + 16,
    );
    final outsidePillClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outerBounds)
      ..addRRect(pillRRect);

    final glowPaint = Paint()
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(
        BlurStyle.normal,
        GeminiGlowPill.glowBlurSigma,
      )
      ..shader = SweepGradient(
        colors: GeminiGlowPill.rainbowColors
            .map((c) => c.withValues(alpha: glowOpacity))
            .toList(growable: false),
        stops: GeminiGlowPill.rainbowStops,
        transform: GradientRotation(rotation),
      ).createShader(glowRect);

    canvas.save();
    canvas.clipPath(outsidePillClip);
    canvas.drawRRect(glowRRect, glowPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GeminiOuterGlowPainter oldDelegate) {
    return oldDelegate.rotation != rotation ||
        oldDelegate.glowOpacity != glowOpacity;
  }
}

class _GeminiRimBorderPainter extends CustomPainter {
  _GeminiRimBorderPainter({required this.rotation});

  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    const halfStroke = GeminiGlowPill.borderWidth / 2;
    final pillRect = rect.deflate(halfStroke);
    final pillRRect = RRect.fromRectAndRadius(
      pillRect,
      Radius.circular(pillRect.height / 2),
    );

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = GeminiGlowPill.borderWidth
      ..shader = SweepGradient(
        colors: GeminiGlowPill.rainbowColors,
        stops: GeminiGlowPill.rainbowStops,
        transform: GradientRotation(rotation),
      ).createShader(pillRect);
    canvas.drawRRect(pillRRect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _GeminiRimBorderPainter oldDelegate) {
    return oldDelegate.rotation != rotation;
  }
}

/// Material 3 Expressive scalloped flower-polygon badge for scores & highlights.
class ScallopedBadge extends StatelessWidget {
  const ScallopedBadge({
    super.key,
    required this.child,
    this.size = 54,
    this.colors,
    this.onTap,
  });

  final Widget child;
  final double size;
  final List<Color>? colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gradColors = colors ??
        [
          scheme.primary,
          Color.lerp(scheme.primary, const Color(0xFF3B82F6), 0.45)!,
        ];

    Widget badge = ClipPath(
      clipper: const _ScallopClipper(lobes: 10),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradColors,
          ),
        ),
        child: child,
      ),
    );

    if (onTap != null) {
      badge = GestureDetector(onTap: onTap, child: badge);
    }
    return badge;
  }
}

class _ScallopClipper extends CustomClipper<Path> {
  const _ScallopClipper({this.lobes = 10});
  final int lobes;

  @override
  Path getClip(Size size) {
    final path = Path();
    final cx = size.width / 2;
    final cy = size.height / 2;
    final rOuter = math.min(cx, cy);
    final rInner = rOuter * 0.86;
    const steps = 120;
    for (var i = 0; i <= steps; i++) {
      final angle = (i / steps) * math.pi * 2;
      final wave = (math.cos(angle * lobes) + 1) / 2;
      final r = rInner + (rOuter - rInner) * wave;
      final x = cx + r * math.cos(angle);
      final y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant _ScallopClipper oldClipper) =>
      oldClipper.lobes != lobes;
}

/// A frosted circular icon button for app bars and overlay headers.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.size = 40,
    this.badge,
  });

  final Widget icon;
  final VoidCallback onTap;
  final String? tooltip;
  final double size;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final btnSurface = Material(
      color: glass.glassHigh,
      shape: CircleBorder(
        side: BorderSide(color: glass.controlBorder, width: 1),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(child: icon),
        ),
      ),
    );
    final btn = ClipOval(
      child: glass.material == GlassMaterial.tinted
          ? btnSurface
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: btnSurface,
            ),
    );

    final wrapped = badge == null
        ? btn
        : Stack(
            clipBehavior: Clip.none,
            children: [btn, badge!],
          );

    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: wrapped);
    }
    return wrapped;
  }
}

/// A frosted-glass stadium pill chip that stays truly transparent at 0% glass
/// opacity (never leaking Flutter's opaque [Material.canvasColor] underneath)
/// and highlights with the active theme's primary color when selected.
class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.showCheckmark = false,
    this.leading,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    this.fontSize = 12,
  });

  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool showCheckmark;
  final Widget? leading;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final hasBorder = !selected && glass.controlBorder.a > 0.001;
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    final bg = selected ? scheme.primary : glass.glassSurface;

    final effectiveLeading = leading ??
        (selected && showCheckmark
            ? Icon(Icons.check_rounded, size: 14, color: fg)
            : null);

    final deco = BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      border: hasBorder
          ? Border.all(color: glass.controlBorder, width: 1)
          : null,
    );
    final innerRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (effectiveLeading != null) ...[
          IconTheme(
            data: IconThemeData(size: 14, color: fg),
            child: effectiveLeading,
          ),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: fg,
              fontSize: fontSize,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              height: 1.2,
            ),
          ),
        ),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(999),
        child: showCheckmark || selected
            ? AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: padding,
                decoration: deco,
                child: innerRow,
              )
            : Container(
                padding: padding,
                decoration: deco,
                child: innerRow,
              ),
      ),
    );
  }
}

/// Item descriptor for [SlidingPillTabStrip].
class SlidingPillTabItem {
  const SlidingPillTabItem({required this.label, this.icon});
  final String label;
  final IconData? icon;
}

/// Horizontally scrollable pill tab strip where the active [scheme.primary]
/// capsule smoothly slides to whichever tab is selected.
///
/// When [positionAnimation] (e.g. `TabController.animation`) is supplied, the
/// capsule tracks horizontal swipes and tab transitions synchronously frame-by-frame
/// with zero lag.
class SlidingPillTabStrip extends StatefulWidget {
  const SlidingPillTabStrip({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.positionAnimation,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
    this.height = 38,
  });

  final List<SlidingPillTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Animation<double>? positionAnimation;
  final EdgeInsetsGeometry padding;
  final double height;

  @override
  State<SlidingPillTabStrip> createState() => _SlidingPillTabStripState();
}

typedef _TabRect = ({double left, double width});

class _SlidingPillTabStripState extends State<SlidingPillTabStrip> {
  final GlobalKey _rowKey = GlobalKey();
  late List<GlobalKey> _tabKeys;
  List<_TabRect> _tabRects = const [];
  int? _lastEnsuredIndex;

  @override
  void initState() {
    super.initState();
    _tabKeys = List.generate(widget.items.length, (_) => GlobalKey());
    _scheduleMeasureAll(ensureIndex: widget.selectedIndex, animateScroll: false);
  }

  @override
  void didUpdateWidget(SlidingPillTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lengthChanged = oldWidget.items.length != widget.items.length;
    if (lengthChanged) {
      _tabKeys = List.generate(widget.items.length, (_) => GlobalKey());
      _tabRects = const [];
    }
    final labelsChanged =
        lengthChanged || !_sameLabels(oldWidget.items, widget.items);
    if (labelsChanged || oldWidget.selectedIndex != widget.selectedIndex) {
      _scheduleMeasureAll(
        ensureIndex: widget.selectedIndex,
        animateScroll: oldWidget.selectedIndex != widget.selectedIndex,
      );
    }
  }

  bool _sameLabels(
    List<SlidingPillTabItem> a,
    List<SlidingPillTabItem> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].label != b[i].label) return false;
    }
    return true;
  }

  void _ensureIndexVisible(int index, {required bool animate}) {
    if (widget.items.isEmpty) return;
    final clamped = index.clamp(0, widget.items.length - 1);
    if (_lastEnsuredIndex == clamped) return;
    _lastEnsuredIndex = clamped;
    final tabCtx = _tabKeys[clamped].currentContext;
    if (tabCtx == null) return;
    Scrollable.ensureVisible(
      tabCtx,
      duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
      curve: Curves.easeOutCubic,
      alignment: 0.5,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
    );
  }

  void _scheduleMeasureAll({int? ensureIndex, bool animateScroll = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.items.isEmpty) return;
      final rowCtx = _rowKey.currentContext;
      if (rowCtx == null) return;
      final rowBox = rowCtx.findRenderObject() as RenderBox?;
      if (rowBox == null || !rowBox.hasSize) return;

      final measured = <_TabRect>[];
      for (final key in _tabKeys) {
        final tabBox = key.currentContext?.findRenderObject() as RenderBox?;
        if (tabBox == null || !tabBox.hasSize) return;
        final offset = tabBox.localToGlobal(Offset.zero, ancestor: rowBox);
        measured.add((left: offset.dx, width: tabBox.size.width));
      }

      var changed = measured.length != _tabRects.length;
      if (!changed) {
        for (var i = 0; i < measured.length; i++) {
          if ((measured[i].left - _tabRects[i].left).abs() > 0.5 ||
              (measured[i].width - _tabRects[i].width).abs() > 0.5) {
            changed = true;
            break;
          }
        }
      }
      if (changed) {
        setState(() => _tabRects = measured);
      }
      if (ensureIndex != null) {
        _ensureIndexVisible(ensureIndex, animate: animateScroll);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final hasBorder = glass.controlBorder.a > 0.001;
    final fallbackIndex = widget.selectedIndex.clamp(0, widget.items.length - 1);
    final anim = widget.positionAnimation;

    Widget buildContent(double pos, bool isInteractiveAnim) {
      final hasMeasured = _tabRects.length == widget.items.length;
      final clampedPos = pos.clamp(0.0, (widget.items.length - 1).toDouble());
      final lower = clampedPos.floor();
      final upper = clampedPos.ceil();
      final frac = clampedPos - lower;
      final roundIdx = clampedPos.round();

      if (isInteractiveAnim && _lastEnsuredIndex != roundIdx) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureIndexVisible(roundIdx, animate: true);
        });
      }

      double? pillLeft;
      double? pillWidth;
      if (hasMeasured) {
        pillLeft = lerpDouble(_tabRects[lower].left, _tabRects[upper].left, frac);
        pillWidth =
            lerpDouble(_tabRects[lower].width, _tabRects[upper].width, frac);
      }

      final capsuleDecoration = BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.28),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      );

      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (pillLeft != null && pillWidth != null)
              isInteractiveAnim
                  ? Positioned(
                      left: pillLeft,
                      top: 0,
                      bottom: 0,
                      width: pillWidth,
                      child: DecoratedBox(decoration: capsuleDecoration),
                    )
                  : AnimatedPositioned(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      left: pillLeft,
                      top: 0,
                      bottom: 0,
                      width: pillWidth,
                      child: DecoratedBox(decoration: capsuleDecoration),
                    ),
            Row(
              key: _rowKey,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _buildTabItem(
                    key: _tabKeys[i],
                    item: widget.items[i],
                    activeWeight:
                        (1.0 - (clampedPos - i).abs()).clamp(0.0, 1.0),
                    paintFallbackBg: i == roundIdx && !hasMeasured,
                    scheme: scheme,
                    glass: glass,
                    hasBorder: hasBorder,
                    onTap: () => widget.onSelected(i),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      child: anim != null
          ? AnimatedBuilder(
              animation: anim,
              builder: (context, _) => buildContent(anim.value, true),
            )
          : buildContent(fallbackIndex.toDouble(), false),
    );
  }

  Widget _buildTabItem({
    required Key key,
    required SlidingPillTabItem item,
    required double activeWeight,
    required bool paintFallbackBg,
    required ColorScheme scheme,
    required AppGlassTheme glass,
    required bool hasBorder,
    required VoidCallback onTap,
  }) {
    final isMostlyActive = activeWeight > 0.5;
    final fg = Color.lerp(scheme.onSurface, scheme.onPrimary, activeWeight) ??
        scheme.onSurface;
    final iconColor =
        Color.lerp(scheme.onSurfaceVariant, scheme.onPrimary, activeWeight) ??
            scheme.onSurfaceVariant;
    return Material(
      key: key,
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: paintFallbackBg
                ? scheme.primary
                : (isMostlyActive ? Colors.transparent : glass.glassSurface),
            borderRadius: BorderRadius.circular(999),
            border: isMostlyActive || !hasBorder
                ? null
                : Border.all(color: glass.controlBorder, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.icon != null) ...[
                Icon(item.icon, size: 15, color: iconColor),
                const SizedBox(width: 6),
              ],
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 12,
                  // Constant weight prevents horizontal relayout jitter at
                  // the 0.5 swipe midpoint while smoothly interpolating color.
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Collapses a top bar / search area smoothly into the top bar without
/// triggering [Opacity] `saveLayer` artifacts over frosted glass.
class CollapsibleHeader extends StatelessWidget {
  const CollapsibleHeader({
    super.key,
    required this.collapsed,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
  });

  final bool collapsed;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: collapsed ? 0.0 : 1.0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, factor, innerChild) {
        Widget aligned = Align(
          alignment: Alignment.topCenter,
          heightFactor: factor,
          child: innerChild,
        );
        if (factor < 0.999) {
          aligned = ClipRect(child: aligned);
        }
        return aligned;
      },
      child: TickerMode(
        enabled: !collapsed,
        child: child,
      ),
    );
  }
}

/// Computes the next collapsed header state for a vertical [ScrollNotification].
///
/// Uses `dragDetails != null` and small thresholds so programmatic layout
/// relayouts when the header collapses/expands cannot trigger a feedback loop.
/// Returns `null` when no state transition is needed.
bool? resolveHeaderCollapsedOnScroll(
  ScrollNotification notification, {
  required bool currentCollapsed,
  required bool autoCollapse,
}) {
  if (!autoCollapse) {
    return currentCollapsed ? false : null;
  }
  if (notification.metrics.axis != Axis.vertical) return null;
  if (notification is! ScrollUpdateNotification) return null;

  final pixels = notification.metrics.pixels;
  if (pixels <= 8 && currentCollapsed) {
    return false;
  }
  if (notification.dragDetails == null) return null;

  final delta = notification.scrollDelta ?? 0;
  if (delta > 6 && pixels > 24 && notification.metrics.maxScrollExtent > 100) {
    return currentCollapsed ? null : true;
  }
  if (delta < -6 && currentCollapsed) {
    return false;
  }
  return null;
}

/// Frosted capsule translate toggle button shared across VN description,
/// character description, and user review cards/sheets for visual consistency.
class TranslatePillButton extends StatelessWidget {
  const TranslatePillButton({
    super.key,
    required this.translating,
    required this.showingTranslated,
    required this.onTap,
    this.compact = false,
  });

  final bool translating;
  final bool showingTranslated;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final iconSize = compact ? 13.5 : 14.0;
    final fontSize = compact ? 11.5 : 12.0;
    final padding = compact
        ? const EdgeInsets.symmetric(horizontal: 9, vertical: 4)
        : const EdgeInsets.symmetric(horizontal: 10, vertical: 5);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: translating ? null : onTap,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: glass.pillBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (translating)
                SizedBox(
                  width: iconSize,
                  height: iconSize,
                  child: const CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(Icons.translate_rounded,
                    size: iconSize, color: scheme.primary),
              const SizedBox(width: 4),
              Text(
                translating
                    ? '翻译中…'
                    : (showingTranslated ? '原文' : '翻译'),
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
