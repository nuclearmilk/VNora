import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../providers/theme_provider.dart';
import 'app_backgrounds.dart';

export '../providers/theme_provider.dart' show GlassMaterial;

/// Custom theme extension providing frosted-glass / tinted-glass & expressive
/// Material 3 surface tokens for both Daylight Monet (light) and Luminous
/// Aurora (dark).
@immutable
class AppGlassTheme extends ThemeExtension<AppGlassTheme> {
  const AppGlassTheme({
    required this.isLight,
    required this.hasBackground,
    required this.material,
    required this.hideCardBorder,
    required this.canvasBase,
    required this.glassSurface,
    required this.glassHigh,
    required this.glassBorder,
    required this.controlBorder,
    required this.specularHighlight,
    required this.hairlineDivider,
    required this.pillBg,
    required this.cardRadius,
    required this.glowIntensity,
  });

  final bool isLight;
  final bool hasBackground;
  final GlassMaterial material;
  final bool hideCardBorder;
  final Color canvasBase;
  final Color glassSurface;
  final Color glassHigh;

  /// Outer border color for section cards ([GlassCard], [GlassGroupCard],
  /// [CardThemeData]). Controlled by [hideCardBorder] and keeps a visible
  /// floor at 0% opacity when [hideCardBorder] is `false`.
  final Color glassBorder;

  /// Border color for non-card controls (chips, bottom nav, icon buttons,
  /// inputs, dialogs, buttons). Unaffected by [hideCardBorder] so toggling
  /// "去掉背景框" only affects section cards.
  final Color controlBorder;

  final Color specularHighlight;
  final Color hairlineDivider;
  final Color pillBg;
  final double cardRadius;
  final double glowIntensity;

  static AppGlassTheme of(BuildContext context) {
    final ext = Theme.of(context).extension<AppGlassTheme>();
    if (ext != null) return ext;
    final brightness = Theme.of(context).brightness;
    final scheme = Theme.of(context).colorScheme;
    return AppGlassTheme.fromScheme(scheme, brightness: brightness);
  }

  factory AppGlassTheme.fromScheme(
    ColorScheme scheme, {
    required Brightness brightness,
    bool hasBackground = false,
    double glassOpacity = 0.54,
    GlassMaterial material = GlassMaterial.frosted,
    bool hideCardBorder = false,
  }) {
    final isLight = brightness == Brightness.light;
    final baseAlpha = glassOpacity.clamp(0.0, 0.90);
    final highAlpha = (baseAlpha + 0.16).clamp(0.18, 0.95);
    final lineFactor = (baseAlpha / 0.15).clamp(0.0, 1.0);
    // Keep internal dividers visible (50% floor) even at 0% card opacity.
    final dividerFactor = 0.5 + 0.5 * lineFactor;

    if (material == GlassMaterial.tinted) {
      final isLightNoBg = isLight && !hasBackground;
      final controlBorder = lineFactor <= 0.001
          ? Colors.transparent
          : isLightNoBg
              ? scheme.primary.withValues(alpha: 0.45 * lineFactor)
              : Colors.white.withValues(alpha: 0.38 * lineFactor);
      final glassBorder = hideCardBorder
          ? Colors.transparent
          : isLightNoBg
              ? scheme.primary.withValues(alpha: 0.25 + 0.20 * lineFactor)
              : Colors.white.withValues(alpha: 0.18 + 0.20 * lineFactor);

      final hsl = HSLColor.fromColor(scheme.primary);
      final Color tintBase;
      final Color tintHigh;
      if (!isLight) {
        // Dark mode or custom wallpaper (light text): deep theme-derived tint.
        final sat = hsl.saturation.clamp(0.35, 0.65);
        tintBase = hsl.withSaturation(sat).withLightness(0.16).toColor();
        tintHigh = hsl.withSaturation(sat).withLightness(0.22).toColor();
      } else {
        // Light mode without dark wallpaper (dark text): pastel theme-derived
        // tint so dark text stays readable from 0% through 90% opacity.
        final sat = hsl.saturation.clamp(0.30, 0.55);
        tintBase = hsl.withSaturation(sat).withLightness(0.88).toColor();
        tintHigh = hsl.withSaturation(sat).withLightness(0.92).toColor();
      }

      return AppGlassTheme(
        isLight: isLight,
        hasBackground: hasBackground,
        material: material,
        hideCardBorder: hideCardBorder,
        canvasBase:
            isLight ? const Color(0xFFE9EFFA) : const Color(0xFF060A12),
        glassSurface: baseAlpha <= 0.001
            ? Colors.transparent
            : tintBase.withValues(alpha: baseAlpha),
        glassHigh: tintHigh.withValues(alpha: highAlpha),
        glassBorder: glassBorder,
        controlBorder: controlBorder,
        specularHighlight: lineFactor <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(
                alpha: (isLight ? 0.90 : 0.14) * lineFactor,
              ),
        hairlineDivider: isLight
            ? const Color(0xFF0F172A).withValues(alpha: 0.08 * dividerFactor)
            : Colors.white.withValues(alpha: 0.10 * dividerFactor),
        pillBg: scheme.primary.withValues(alpha: isLight ? 0.14 : 0.22),
        cardRadius: 24,
        glowIntensity: isLight ? 0.45 : 0.85,
      );
    }

    if (isLight) {
      final controlBorder = lineFactor <= 0.001
          ? Colors.transparent
          : Colors.white.withValues(alpha: 0.78 * lineFactor);
      final glassBorder = hideCardBorder
          ? Colors.transparent
          : hasBackground
              ? Colors.white.withValues(alpha: 0.16 + 0.10 * lineFactor)
              : Colors.white.withValues(alpha: 0.22 + 0.56 * lineFactor);
      return AppGlassTheme(
        isLight: true,
        hasBackground: hasBackground,
        material: material,
        hideCardBorder: hideCardBorder,
        canvasBase: const Color(0xFFE9EFFA),
        glassSurface: baseAlpha <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(alpha: baseAlpha),
        glassHigh: Colors.white.withValues(alpha: highAlpha),
        glassBorder: glassBorder,
        controlBorder: controlBorder,
        specularHighlight: lineFactor <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(alpha: 0.90 * lineFactor),
        hairlineDivider:
            const Color(0xFF0F172A).withValues(alpha: 0.08 * dividerFactor),
        pillBg: scheme.primary.withValues(alpha: 0.14),
        cardRadius: 24,
        glowIntensity: 0.45,
      );
    }

    final tintedBase = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.10),
      const Color(0xFF10192A),
    );
    final tintedHigh = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.14),
      const Color(0xFF18243B),
    );
    final controlBorder = lineFactor <= 0.001
        ? Colors.transparent
        : Colors.white.withValues(alpha: 0.16 * lineFactor);
    final glassBorder = hideCardBorder
        ? Colors.transparent
        : Colors.white.withValues(alpha: 0.16 + 0.10 * lineFactor);

    return AppGlassTheme(
      isLight: false,
      hasBackground: hasBackground,
      material: material,
      hideCardBorder: hideCardBorder,
      canvasBase: const Color(0xFF060A12),
      glassSurface: baseAlpha <= 0.001
          ? Colors.transparent
          : tintedBase.withValues(alpha: baseAlpha),
      glassHigh: tintedHigh.withValues(alpha: highAlpha),
      glassBorder: glassBorder,
      controlBorder: controlBorder,
      specularHighlight: lineFactor <= 0.001
          ? Colors.transparent
          : Colors.white.withValues(alpha: 0.14 * lineFactor),
      hairlineDivider: Colors.white.withValues(alpha: 0.10 * dividerFactor),
      pillBg: scheme.primary.withValues(alpha: 0.22),
      cardRadius: 24,
      glowIntensity: 0.85,
    );
  }

  @override
  AppGlassTheme copyWith({
    bool? isLight,
    bool? hasBackground,
    GlassMaterial? material,
    bool? hideCardBorder,
    Color? canvasBase,
    Color? glassSurface,
    Color? glassHigh,
    Color? glassBorder,
    Color? controlBorder,
    Color? specularHighlight,
    Color? hairlineDivider,
    Color? pillBg,
    double? cardRadius,
    double? glowIntensity,
  }) {
    return AppGlassTheme(
      isLight: isLight ?? this.isLight,
      hasBackground: hasBackground ?? this.hasBackground,
      material: material ?? this.material,
      hideCardBorder: hideCardBorder ?? this.hideCardBorder,
      canvasBase: canvasBase ?? this.canvasBase,
      glassSurface: glassSurface ?? this.glassSurface,
      glassHigh: glassHigh ?? this.glassHigh,
      glassBorder: glassBorder ?? this.glassBorder,
      controlBorder: controlBorder ?? this.controlBorder,
      specularHighlight: specularHighlight ?? this.specularHighlight,
      hairlineDivider: hairlineDivider ?? this.hairlineDivider,
      pillBg: pillBg ?? this.pillBg,
      cardRadius: cardRadius ?? this.cardRadius,
      glowIntensity: glowIntensity ?? this.glowIntensity,
    );
  }

  @override
  AppGlassTheme lerp(ThemeExtension<AppGlassTheme>? other, double t) {
    if (other is! AppGlassTheme) return this;
    return AppGlassTheme(
      isLight: t < 0.5 ? isLight : other.isLight,
      hasBackground: t < 0.5 ? hasBackground : other.hasBackground,
      material: t < 0.5 ? material : other.material,
      hideCardBorder: t < 0.5 ? hideCardBorder : other.hideCardBorder,
      canvasBase: Color.lerp(canvasBase, other.canvasBase, t) ?? canvasBase,
      glassSurface:
          Color.lerp(glassSurface, other.glassSurface, t) ?? glassSurface,
      glassHigh: Color.lerp(glassHigh, other.glassHigh, t) ?? glassHigh,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t) ?? glassBorder,
      controlBorder:
          Color.lerp(controlBorder, other.controlBorder, t) ?? controlBorder,
      specularHighlight:
          Color.lerp(specularHighlight, other.specularHighlight, t) ??
              specularHighlight,
      hairlineDivider: Color.lerp(hairlineDivider, other.hairlineDivider, t) ??
          hairlineDivider,
      pillBg: Color.lerp(pillBg, other.pillBg, t) ?? pillBg,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
      glowIntensity:
          lerpDouble(glowIntensity, other.glowIntensity, t) ?? glowIntensity,
    );
  }
}

/// Application theme definitions following Google's AI-Era Material 3
/// Expressive visual language:
/// - Light mode: Daylight Monet frosted glass (晴空莫奈)
/// - Dark mode: Luminous Aurora frosted glass (极光光晕)
class AppTheme {
  AppTheme._();

  /// Default seed color mirroring the VNDB website accent.
  static const Color defaultSeed = Color(0xFFf59e0b);

  /// Legacy fixed accent, kept for widgets that reference [AppTheme.accent].
  static const Color accent = defaultSeed;
  static const Color cardBackground = Color(0xFF16213e);
  static const Color background = Color(0xFF1a1a2e);
  static const Color textMuted = Color(0xFF94a3b8);

  /// Caches expensive HCT `ColorScheme.fromSeed` palettes independently of
  /// `glassOpacity`, so adjusting glass transparency is instantaneous.
  static final Map<({int seedArgb, Brightness brightness, DynamicSchemeVariant variant}), ColorScheme>
      _schemeCache = {};

  static ColorScheme _cachedScheme(
    Color seed, {
    required Brightness brightness,
    required DynamicSchemeVariant variant,
  }) {
    final key = (
      seedArgb: seed.toARGB32(),
      brightness: brightness,
      variant: variant,
    );
    return _schemeCache.putIfAbsent(key, () {
      if (_schemeCache.length > 24) _schemeCache.clear();
      return ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
        dynamicSchemeVariant: variant,
      );
    });
  }

  /// Builds a dark Luminous Aurora theme from [seedColor].
  static ThemeData dark({
    Color? seedColor,
    double glassOpacity = 0.54,
    GlassMaterial material = GlassMaterial.frosted,
    bool hideCardBorder = false,
    bool predictiveBackEnabled = true,
  }) {
    final seed = seedColor ?? defaultSeed;
    final scheme = _cachedScheme(
      seed,
      brightness: Brightness.dark,
      variant: DynamicSchemeVariant.vibrant,
    );
    return _base(
      scheme,
      brightness: Brightness.dark,
      glassOpacity: glassOpacity,
      material: material,
      hideCardBorder: hideCardBorder,
      predictiveBackEnabled: predictiveBackEnabled,
    );
  }

  /// Builds a light Daylight Monet theme from [seedColor].
  static ThemeData light({
    Color? seedColor,
    double glassOpacity = 0.54,
    GlassMaterial material = GlassMaterial.frosted,
    bool hideCardBorder = false,
    bool predictiveBackEnabled = true,
  }) {
    final seed = seedColor ?? defaultSeed;
    final scheme = _cachedScheme(
      seed,
      brightness: Brightness.light,
      variant: DynamicSchemeVariant.fidelity,
    );
    return _base(
      scheme,
      brightness: Brightness.light,
      glassOpacity: glassOpacity,
      material: material,
      hideCardBorder: hideCardBorder,
      predictiveBackEnabled: predictiveBackEnabled,
    );
  }

  /// Builds a theme tuned for a background wallpaper, keeping translucent
  /// glass surfaces and high-contrast typography.
  static ThemeData forBackground(
    AppBackground bg, {
    Color? seedColor,
    double glassOpacity = 0.54,
    GlassMaterial material = GlassMaterial.frosted,
    bool hideCardBorder = false,
    bool predictiveBackEnabled = true,
  }) {
    final scheme = _cachedScheme(
      seedColor ?? bg.seedColor,
      brightness: bg.brightness,
      variant: bg.isDark
          ? DynamicSchemeVariant.vibrant
          : DynamicSchemeVariant.fidelity,
    );
    return _base(
      scheme,
      brightness: bg.brightness,
      hasBackground: true,
      glassOpacity: glassOpacity,
      material: material,
      hideCardBorder: hideCardBorder,
      predictiveBackEnabled: predictiveBackEnabled,
    );
  }

  /// Explicit transparent edge-to-edge system bar style with Android contrast
  /// enforcement disabled so status & gesture bars match the app canvas.
  static SystemUiOverlayStyle systemOverlayStyle(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemStatusBarContrastEnforced: false,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );
  }

  static ThemeData _base(
    ColorScheme scheme, {
    required Brightness brightness,
    bool hasBackground = false,
    double glassOpacity = 0.54,
    GlassMaterial material = GlassMaterial.frosted,
    bool hideCardBorder = false,
    bool predictiveBackEnabled = true,
  }) {
    final isDark = brightness == Brightness.dark;
    final glass = AppGlassTheme.fromScheme(
      scheme,
      brightness: brightness,
      hasBackground: hasBackground,
      glassOpacity: glassOpacity,
      material: material,
      hideCardBorder: hideCardBorder,
    );

    final inputFill = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.white.withValues(alpha: 0.65);

    final PageTransitionsBuilder transitionBuilder = predictiveBackEnabled
        ? const _VnoraPredictiveBackPageTransitionsBuilder()
        : const _FrostedSlidePageTransitionsBuilder();

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          TargetPlatform.android: transitionBuilder,
          TargetPlatform.iOS: const _FrostedSlidePageTransitionsBuilder(),
          TargetPlatform.windows: transitionBuilder,
          TargetPlatform.linux: transitionBuilder,
          TargetPlatform.macOS: transitionBuilder,
        },
      ),
      // Transparent scaffold lets ThemedBackground render continuous aurora &
      // wallpaper layers seamlessly across route transitions.
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: glass.canvasBase,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      extensions: [glass],
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: systemOverlayStyle(brightness),
      ),
      cardTheme: CardThemeData(
        color: glass.glassSurface,
        elevation: 0,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(glass.cardRadius),
          side: glass.glassBorder.a <= 0.001
              ? BorderSide.none
              : BorderSide(color: glass.glassBorder, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark
            ? const Color(0xFF131D30).withValues(alpha: 0.94)
            : const Color(0xFFF6F8FE).withValues(alpha: 0.96),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: glass.controlBorder, width: 1),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark
            ? const Color(0xFF10192A).withValues(alpha: 0.94)
            : const Color(0xFFF7F9FF).withValues(alpha: 0.96),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      chipTheme: ChipThemeData(
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.primary;
          }
          return glass.glassSurface;
        }),
        backgroundColor: glass.glassSurface,
        selectedColor: scheme.primary,
        checkmarkColor: scheme.onPrimary,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        pressElevation: 0,
        labelStyle: WidgetStateTextStyle.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? scheme.onPrimary : scheme.onSurface,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          );
        }),
        secondaryLabelStyle: TextStyle(color: scheme.onPrimary, fontSize: 12),
        side: glass.controlBorder.a <= 0.001
            ? BorderSide.none
            : BorderSide(color: glass.controlBorder, width: 1),
        shape: const StadiumBorder(),
      ),
      listTileTheme: ListTileThemeData(
        textColor: scheme.onSurface,
        iconColor: scheme.primary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: glass.controlBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: glass.controlBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: const StadiumBorder(),
          side: BorderSide(color: glass.controlBorder),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: const StadiumBorder(),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: scheme.primary,
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
        ),
      ),
      dividerColor: glass.hairlineDivider,
      dividerTheme: DividerThemeData(
        color: glass.hairlineDivider,
        thickness: 1,
        space: 1,
      ),
      textTheme: TextTheme(
        titleLarge: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        titleMedium: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        titleSmall: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(color: scheme.onSurface),
        bodySmall: TextStyle(color: scheme.onSurfaceVariant),
      ),
    );
  }
}

/// Non-overlapping horizontal slide page transition with zero [Opacity]
/// `saveLayer` and zero raster snapshotting.
///
/// Using pure [SlideTransition] avoids Flutter's `FadeTransition` +
/// `BackdropFilter` conflict (where `0 < opacity < 1` forces a `saveLayer`
/// that makes frosted glass cards flicker transparent during route switches),
/// while keeping [ThemedBackground] completely stationary underneath.
class _FrostedSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _FrostedSlidePageTransitionsBuilder();

  static final Animatable<Offset> _slideInTween = Tween<Offset>(
    begin: const Offset(1.0, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  static final Animatable<Offset> _slideOutTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-1.0, 0.0),
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Stateless Animatable.drive avoids leaking undisposed CurvedAnimation
    // listeners on every route subtree rebuild.
    return SlideTransition(
      position: secondaryAnimation.drive(_slideOutTween),
      child: SlideTransition(
        position: animation.drive(_slideInTween),
        child: child,
      ),
    );
  }
}

enum _VnoraBackPhase { idle, start, update, commit, cancel }

/// Android 14+ predictive back transition inspired by X/Twitter's rounded
/// shrinking card gesture:
/// - While dragging from the left/right screen edge, the current page scales
///   down into a rounded card and slides toward the swipe direction (exposing
///   the previous page cleanly underneath without double-vision bleed).
/// - When idle, both the opaque card backing and the covered previous route
///   are disabled/offstaged so VNora's transparent glass backdrop continues
///   showing through cleanly with zero [Opacity] `saveLayer` flicker.
/// - Programmatic pushes/pops continue to use the crisp horizontal slide.
class _VnoraPredictiveBackPageTransitionsBuilder extends PageTransitionsBuilder {
  const _VnoraPredictiveBackPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _VnoraPredictiveBackHost(
      route: route,
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      child: child,
    );
  }
}

class _VnoraPredictiveBackHost extends StatefulWidget {
  const _VnoraPredictiveBackHost({
    required this.route,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<_VnoraPredictiveBackHost> createState() =>
      _VnoraPredictiveBackHostState();
}

class _VnoraPredictiveBackHostState extends State<_VnoraPredictiveBackHost>
    with WidgetsBindingObserver {
  _VnoraBackPhase _phase = _VnoraBackPhase.idle;
  PredictiveBackEvent? _startEvent;
  PredictiveBackEvent? _currentEvent;
  SwipeEdge _lastSwipeEdge = SwipeEdge.left;
  Offset _commitStartOffset = Offset.zero;
  double _commitStartScale = 1.0;
  double _commitStartProgress = 0.0;
  double _lastDragY = 0.0;
  double _lastProgress = 0.0;
  Offset _lastOffset = Offset.zero;
  double _lastScale = 1.0;

  bool get _isGestureEnabled =>
      widget.route.isCurrent && widget.route.popGestureEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.animation.addStatusListener(_onAnimationStatus);
  }

  @override
  void didUpdateWidget(covariant _VnoraPredictiveBackHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onAnimationStatus);
      widget.animation.addStatusListener(_onAnimationStatus);
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if ((status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) &&
        !widget.route.popGestureInProgress &&
        _phase != _VnoraBackPhase.idle) {
      if (mounted) {
        setState(() {
          _phase = _VnoraBackPhase.idle;
          _startEvent = null;
          _currentEvent = null;
          _lastDragY = 0.0;
          _lastProgress = 0.0;
        });
      }
    }
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !_isGestureEnabled) {
      return false;
    }
    _startEvent = backEvent;
    _currentEvent = backEvent;
    _lastSwipeEdge = backEvent.swipeEdge;
    _phase = _VnoraBackPhase.start;
    widget.route.handleStartBackGesture(progress: 1.0 - backEvent.progress);
    if (mounted) setState(() {});
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_phase == _VnoraBackPhase.idle) return;
    _currentEvent = backEvent;
    _lastSwipeEdge = backEvent.swipeEdge;
    _phase = _VnoraBackPhase.update;
    widget.route.handleUpdateBackGestureProgress(
      progress: 1.0 - backEvent.progress,
    );
    if (mounted) setState(() {});
  }

  @override
  void handleCancelBackGesture() {
    if (_phase == _VnoraBackPhase.idle) return;
    _phase = _VnoraBackPhase.cancel;
    widget.route.handleCancelBackGesture();
    if (mounted) setState(() {});
  }

  @override
  void handleCommitBackGesture() {
    if (_phase == _VnoraBackPhase.idle) return;
    _commitStartOffset = _lastOffset;
    _commitStartScale = _lastScale;
    _commitStartProgress = _lastProgress;
    _phase = _VnoraBackPhase.commit;
    widget.route.handleCommitBackGesture();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onAnimationStatus);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  double _computeDampedYShift(double screenHeight) {
    final start = _startEvent?.touchOffset;
    final current = _currentEvent?.touchOffset;
    if (start == null || current == null || screenHeight <= 0) return _lastDragY;
    final rawY = current.dy - start.dy;
    final maxY = screenHeight * 0.055;
    final normalized = (rawY.abs() / (screenHeight * 0.5)).clamp(0.0, 1.0);
    final eased = Curves.easeOut.transform(normalized) * rawY.sign * maxY;
    _lastDragY = eased;
    return eased;
  }

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final screenSize = MediaQuery.sizeOf(context);
    final listenable = Listenable.merge([
      widget.animation,
      widget.secondaryAnimation,
    ]);

    return AnimatedBuilder(
      animation: listenable,
      child: widget.child,
      builder: (context, child) {
        final primary = widget.animation.value.clamp(0.0, 1.0);
        final secondary = widget.secondaryAnimation.value.clamp(0.0, 1.0);
        final content = child ?? const SizedBox.shrink();

        // Completely hide covered routes once the top page settles so its
        // transparent frosted backdrop never reveals duplicate text underneath.
        if (secondary >= 0.999) {
          return Offstage(offstage: true, child: content);
        }

        // Underlying route revealed during a push/pop or predictive back swipe.
        Widget wrapped = content;
        if (secondary > 0.001) {
          final parallaxX = -screenSize.width * 0.14 * secondary;
          final underScale = lerpDouble(1.0, 0.94, secondary)!;
          final scrimAlpha = 0.24 * secondary;
          wrapped = Stack(
            fit: StackFit.expand,
            children: [
              Transform.translate(
                offset: Offset(parallaxX, 0.0),
                child: Transform.scale(
                  scale: underScale,
                  child: wrapped,
                ),
              ),
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: scrimAlpha),
                ),
              ),
            ],
          );
          return wrapped;
        }

        final isPredictive = _phase != _VnoraBackPhase.idle ||
            widget.route.popGestureInProgress;

        // Idle top route: keep completely unwrapped & transparent.
        if (!isPredictive && primary >= 0.999) {
          return wrapped;
        }

        // Predictive back gesture: Twitter-style rounded shrinking card sliding
        // toward the swipe direction (left edge -> right, right edge -> left).
        if (isPredictive) {
          final dir = _lastSwipeEdge == SwipeEdge.right ? -1.0 : 1.0;
          final rawProgress = (1.0 - primary).clamp(0.0, 1.0);
          final Offset offset;
          final double scale;
          final double cardBlend;

          if (_phase == _VnoraBackPhase.commit) {
            final denom = (1.0 - _commitStartProgress).clamp(0.05, 1.0);
            final commitT =
                ((rawProgress - _commitStartProgress) / denom).clamp(0.0, 1.0);
            final eased = Curves.easeInCubic.transform(commitT);
            offset = Offset(
              lerpDouble(
                _commitStartOffset.dx,
                dir * screenSize.width * 1.06,
                eased,
              )!,
              lerpDouble(_commitStartOffset.dy, _commitStartOffset.dy * 0.4, eased)!,
            );
            scale = lerpDouble(_commitStartScale, 0.86, eased)!;
            cardBlend = 1.0;
          } else {
            final eased = Curves.easeOutCubic.transform(rawProgress);
            final xShift = dir * screenSize.width * 0.32 * eased;
            final yShift = _computeDampedYShift(screenSize.height) *
                (rawProgress * 2.5).clamp(0.0, 1.0);
            offset = Offset(xShift, yShift);
            scale = lerpDouble(1.0, 0.88, eased)!;
            cardBlend = (rawProgress * 6.0).clamp(0.0, 1.0);
            _lastProgress = rawProgress;
            _lastOffset = offset;
            _lastScale = scale;
          }

          final cornerRadius = BorderRadius.circular(28.0 * cardBlend);
          final backingColor = glass.canvasBase.withValues(
            alpha: (glass.isLight ? 0.96 : 0.95) * cardBlend,
          );
          final borderColor = (glass.isLight ? Colors.black : Colors.white)
              .withValues(alpha: (glass.isLight ? 0.08 : 0.12) * cardBlend);

          return Transform.translate(
            offset: offset,
            child: Transform.scale(
              scale: scale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: cornerRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: (glass.isLight ? 0.18 : 0.42) * cardBlend,
                      ),
                      blurRadius: 28 * cardBlend,
                      spreadRadius: -4,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: cornerRadius,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: backingColor,
                      borderRadius: cornerRadius,
                      border: Border.all(color: borderColor, width: 1.0),
                    ),
                    child: wrapped,
                  ),
                ),
              ),
            ),
          );
        }

        // Standard non-gesture push/pop slide transition with clean card backing
        // so transparent scaffolds don't bleed over the underlying route mid-slide.
        final slideT = 1.0 - Curves.easeOutCubic.transform(primary);
        final cardFade = (slideT * 8.0).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(screenSize.width * slideT, 0.0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: glass.canvasBase.withValues(alpha: 0.96 * cardFade),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14 * cardFade),
                  blurRadius: 18 * cardFade,
                ),
              ],
            ),
            child: wrapped,
          ),
        );
      },
    );
  }
}
