import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_backgrounds.dart';

/// Custom theme extension providing frosted-glass & expressive Material 3
/// surface tokens for both Daylight Monet (light) and Luminous Aurora (dark).
@immutable
class AppGlassTheme extends ThemeExtension<AppGlassTheme> {
  const AppGlassTheme({
    required this.isLight,
    required this.hasBackground,
    required this.canvasBase,
    required this.glassSurface,
    required this.glassHigh,
    required this.glassBorder,
    required this.specularHighlight,
    required this.hairlineDivider,
    required this.pillBg,
    required this.cardRadius,
    required this.glowIntensity,
  });

  final bool isLight;
  final bool hasBackground;
  final Color canvasBase;
  final Color glassSurface;
  final Color glassHigh;
  final Color glassBorder;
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
  }) {
    final isLight = brightness == Brightness.light;
    final baseAlpha = glassOpacity.clamp(0.0, 0.90);
    final highAlpha = (baseAlpha + 0.16).clamp(0.18, 0.95);
    // Smoothly fade borders & dividers out to completely transparent at 0%.
    final lineFactor = (baseAlpha / 0.15).clamp(0.0, 1.0);
    if (isLight) {
      return AppGlassTheme(
        isLight: true,
        hasBackground: hasBackground,
        canvasBase: const Color(0xFFE9EFFA),
        glassSurface: baseAlpha <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(alpha: baseAlpha),
        glassHigh: Colors.white.withValues(alpha: highAlpha),
        glassBorder: lineFactor <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(alpha: 0.78 * lineFactor),
        specularHighlight: lineFactor <= 0.001
            ? Colors.transparent
            : Colors.white.withValues(alpha: 0.90 * lineFactor),
        hairlineDivider: lineFactor <= 0.001
            ? Colors.transparent
            : const Color(0xFF0F172A).withValues(alpha: 0.08 * lineFactor),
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

    return AppGlassTheme(
      isLight: false,
      hasBackground: hasBackground,
      canvasBase: const Color(0xFF060A12),
      glassSurface: baseAlpha <= 0.001
          ? Colors.transparent
          : tintedBase.withValues(alpha: baseAlpha),
      glassHigh: tintedHigh.withValues(alpha: highAlpha),
      glassBorder: lineFactor <= 0.001
          ? Colors.transparent
          : Colors.white.withValues(alpha: 0.16 * lineFactor),
      specularHighlight: lineFactor <= 0.001
          ? Colors.transparent
          : Colors.white.withValues(alpha: 0.14 * lineFactor),
      hairlineDivider: lineFactor <= 0.001
          ? Colors.transparent
          : Colors.white.withValues(alpha: 0.10 * lineFactor),
      pillBg: scheme.primary.withValues(alpha: 0.22),
      cardRadius: 24,
      glowIntensity: 0.85,
    );
  }

  @override
  AppGlassTheme copyWith({
    bool? isLight,
    bool? hasBackground,
    Color? canvasBase,
    Color? glassSurface,
    Color? glassHigh,
    Color? glassBorder,
    Color? specularHighlight,
    Color? hairlineDivider,
    Color? pillBg,
    double? cardRadius,
    double? glowIntensity,
  }) {
    return AppGlassTheme(
      isLight: isLight ?? this.isLight,
      hasBackground: hasBackground ?? this.hasBackground,
      canvasBase: canvasBase ?? this.canvasBase,
      glassSurface: glassSurface ?? this.glassSurface,
      glassHigh: glassHigh ?? this.glassHigh,
      glassBorder: glassBorder ?? this.glassBorder,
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
      canvasBase: Color.lerp(canvasBase, other.canvasBase, t) ?? canvasBase,
      glassSurface:
          Color.lerp(glassSurface, other.glassSurface, t) ?? glassSurface,
      glassHigh: Color.lerp(glassHigh, other.glassHigh, t) ?? glassHigh,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t) ?? glassBorder,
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
  static ThemeData dark({Color? seedColor, double glassOpacity = 0.54}) {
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
    );
  }

  /// Builds a light Daylight Monet theme from [seedColor].
  static ThemeData light({Color? seedColor, double glassOpacity = 0.54}) {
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
    );
  }

  /// Builds a theme tuned for a background wallpaper, keeping translucent
  /// frosted surfaces and high-contrast typography.
  static ThemeData forBackground(
    AppBackground bg, {
    Color? seedColor,
    double glassOpacity = 0.54,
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
  }) {
    final isDark = brightness == Brightness.dark;
    final glass = AppGlassTheme.fromScheme(
      scheme,
      brightness: brightness,
      hasBackground: hasBackground,
      glassOpacity: glassOpacity,
    );

    final inputFill = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.white.withValues(alpha: 0.65);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _FrostedSlidePageTransitionsBuilder(),
          TargetPlatform.iOS: _FrostedSlidePageTransitionsBuilder(),
          TargetPlatform.windows: _FrostedSlidePageTransitionsBuilder(),
          TargetPlatform.linux: _FrostedSlidePageTransitionsBuilder(),
          TargetPlatform.macOS: _FrostedSlidePageTransitionsBuilder(),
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
          side: BorderSide(color: glass.glassBorder, width: 1),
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
        side: glass.glassBorder.a <= 0.001
            ? BorderSide.none
            : BorderSide(color: glass.glassBorder, width: 1),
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
          borderSide: BorderSide(color: glass.glassBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: glass.glassBorder),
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
          side: BorderSide(color: glass.glassBorder),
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
