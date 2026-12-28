import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers/auth_provider.dart';
import 'core/providers/locale_provider.dart';
import 'core/providers/theme_provider.dart';
import 'core/router/app_router.dart';
import 'core/services/update_checker.dart';
import 'core/theme/app_backgrounds.dart';
import 'core/theme/app_theme.dart';
import 'widgets/themed_background.dart';
import 'widgets/update_dialog.dart';

/// Cache key avoiding repeated [ColorScheme.fromSeed] computation on
/// unrelated auth/locale rebuilds.
typedef _ThemeCacheKey = ({
  int seedArgb,
  String backgroundId,
  bool isDark,
  double glassOpacity,
  GlassMaterial glassMaterial,
  bool hideCardBorder,
  bool predictiveBackEnabled,
});

/// The root widget of the application.
class VndbApp extends ConsumerStatefulWidget {
  const VndbApp({super.key});

  @override
  ConsumerState<VndbApp> createState() => _VndbAppState();
}

class _VndbAppState extends ConsumerState<VndbApp> {
  static final Map<_ThemeCacheKey, ThemeData> _themeCache = {};
  bool _autoUpdateScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleSilentUpdateCheck();
    });
  }

  void _scheduleSilentUpdateCheck() {
    if (_autoUpdateScheduled) return;
    _autoUpdateScheduled = true;
    Future<void>.delayed(const Duration(seconds: 4), () async {
      if (!mounted) return;
      final prefsNotifier = ref.read(autoUpdatePrefsProvider.notifier);
      if (!ref.read(autoUpdatePrefsProvider).shouldAutoCheck()) return;

      await prefsNotifier.recordAutoCheck();
      final result = await ref.read(updateCheckerProvider).check();
      if (!mounted || result.isError || !result.hasUpdate) return;
      if (!ref.read(autoUpdatePrefsProvider).enabled ||
          ref.read(autoUpdatePrefsProvider).isSnoozed()) {
        return;
      }

      final navContext = rootNavigatorKey.currentContext;
      if (navContext == null || !navContext.mounted) return;

      await showUpdateAvailableDialog(
        navContext,
        result,
        isAutoPrompt: true,
        onSnooze7Days: () async {
          await prefsNotifier.snoozeForDays(7);
          final ctx = rootNavigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            ScaffoldMessenger.of(ctx).showSnackBar(
              const SnackBar(content: Text('已暂停更新提醒 7 天')),
            );
          }
        },
        onNeverRemind: () async {
          await prefsNotifier.setEnabled(false);
          final ctx = rootNavigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            ScaffoldMessenger.of(ctx).showSnackBar(
              const SnackBar(content: Text('已关闭自动检查更新，可在设置中重新开启')),
            );
          }
        },
      );
    });
  }

  static ThemeData _resolveTheme({
    required Color seedColor,
    required String backgroundId,
    required String? customBackgroundPath,
    required double glassOpacity,
    required GlassMaterial glassMaterial,
    required bool hideCardBorder,
    required bool predictiveBackEnabled,
    required Brightness brightness,
  }) {
    final hasBg = backgroundId != 'none';
    final bg = AppBackgrounds.byId(
      backgroundId,
      customPath: customBackgroundPath,
    );
    final effectiveDark = hasBg ? bg.isDark : brightness == Brightness.dark;
    final key = (
      seedArgb: seedColor.toARGB32(),
      backgroundId: backgroundId,
      isDark: effectiveDark,
      glassOpacity: glassOpacity,
      glassMaterial: glassMaterial,
      hideCardBorder: hideCardBorder,
      predictiveBackEnabled: predictiveBackEnabled,
    );
    return _themeCache.putIfAbsent(key, () {
      if (_themeCache.length > 16) _themeCache.clear();
      if (hasBg) {
        return AppTheme.forBackground(
          bg,
          seedColor: seedColor,
          glassOpacity: glassOpacity,
          material: glassMaterial,
          hideCardBorder: hideCardBorder,
          predictiveBackEnabled: predictiveBackEnabled,
        );
      }
      return effectiveDark
          ? AppTheme.dark(
              seedColor: seedColor,
              glassOpacity: glassOpacity,
              material: glassMaterial,
              hideCardBorder: hideCardBorder,
              predictiveBackEnabled: predictiveBackEnabled,
            )
          : AppTheme.light(
              seedColor: seedColor,
              glassOpacity: glassOpacity,
              material: glassMaterial,
              hideCardBorder: hideCardBorder,
              predictiveBackEnabled: predictiveBackEnabled,
            );
    });
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    final authStatus = ref.watch(authNotifierProvider.select((s) => s.status));
    // Subscribe strictly to ThemeData-affecting fields so non-visual settings
    // (list sort, cover scale, tablet columns, NSFW blur, etc.) never rebuild
    // MaterialApp.router.
    final themeSlice = ref.watch(
      themeNotifierProvider.select(
        (s) => (
          seedColor: s.effectiveSeedColor,
          backgroundId: s.backgroundId,
          customBackgroundPath: s.customBackgroundPath,
          mode: s.mode,
          glassOpacity: s.glassOpacity,
          glassMaterial: s.glassMaterial,
          hideCardBorder: s.hideCardBorder,
          predictiveBackEnabled: s.predictiveBackEnabled,
        ),
      ),
    );
    final locale = ref.watch(localeNotifierProvider);

    final hasBg = themeSlice.backgroundId != 'none';
    final bg = AppBackgrounds.byId(
      themeSlice.backgroundId,
      customPath: themeSlice.customBackgroundPath,
    );
    final effectiveMode = hasBg
        ? (bg.isDark ? ThemeMode.dark : ThemeMode.light)
        : themeSlice.mode;

    final darkTheme = effectiveMode == ThemeMode.light
        ? null
        : _resolveTheme(
            seedColor: themeSlice.seedColor,
            backgroundId: themeSlice.backgroundId,
            customBackgroundPath: themeSlice.customBackgroundPath,
            glassOpacity: themeSlice.glassOpacity,
            glassMaterial: themeSlice.glassMaterial,
            hideCardBorder: themeSlice.hideCardBorder,
            predictiveBackEnabled: themeSlice.predictiveBackEnabled,
            brightness: Brightness.dark,
          );
    final lightTheme = effectiveMode == ThemeMode.dark
        ? null
        : _resolveTheme(
            seedColor: themeSlice.seedColor,
            backgroundId: themeSlice.backgroundId,
            customBackgroundPath: themeSlice.customBackgroundPath,
            glassOpacity: themeSlice.glassOpacity,
            glassMaterial: themeSlice.glassMaterial,
            hideCardBorder: themeSlice.hideCardBorder,
            predictiveBackEnabled: themeSlice.predictiveBackEnabled,
            brightness: Brightness.light,
          );
    final resolvedBrightness = switch (effectiveMode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    final overlayStyle = AppTheme.systemOverlayStyle(resolvedBrightness);

    Widget wrapBackdrop(Widget? child) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: ThemedBackground(child: child ?? const SizedBox.shrink()),
      );
    }

    // Only block with a splash if auth state is genuinely unknown.
    if (authStatus == AuthStatus.unknown) {
      final fallbackTheme = darkTheme ?? lightTheme!;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        scrollBehavior: const _AppScrollBehavior(),
        theme: fallbackTheme,
        darkTheme: fallbackTheme,
        themeMode: effectiveMode,
        locale: locale,
        supportedLocales: supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => wrapBackdrop(child),
        home: const Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AppScrollBehavior(),
      title: 'VNora',
      theme: lightTheme ?? darkTheme!,
      darkTheme: darkTheme ?? lightTheme!,
      themeMode: effectiveMode,
      locale: locale,
      supportedLocales: supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
      builder: (context, child) => wrapBackdrop(child),
    );
  }
}

/// Replaces Android 12+'s [StretchingOverscrollIndicator] with
/// [GlowingOverscrollIndicator] so `BackdropFilter` frosted-glass surfaces
/// never drop out or flicker transparent during fast scrolling or overscroll.
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return GlowingOverscrollIndicator(
      axisDirection: details.direction,
      color: Theme.of(context).colorScheme.primary,
      child: child,
    );
  }
}
