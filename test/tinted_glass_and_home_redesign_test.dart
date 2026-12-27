import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/character_endpoint.dart';
import 'package:vnora/core/api/endpoints/release_endpoint.dart';
import 'package:vnora/core/api/endpoints/stats_endpoint.dart';
import 'package:vnora/core/api/endpoints/vn_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/theme/app_backgrounds.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/home/home_page.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/widgets/glass_surface.dart';

/// Computes WCAG 2.1 relative luminance for an opaque color.
double _relativeLuminance(Color color) {
  double linearize(double c) =>
      c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linearize(color.r) +
      0.7152 * linearize(color.g) +
      0.0722 * linearize(color.b);
}

/// Computes WCAG 2.1 contrast ratio between foreground and background.
double _contrastRatio(Color fg, Color bg) {
  final opaqueBg = bg.withValues(alpha: 1.0);
  final compositedFg = Color.alphaBlend(fg, opaqueBg);
  final l1 = _relativeLuminance(compositedFg);
  final l2 = _relativeLuminance(opaqueBg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

class _MockVndbClient extends VndbClient {
  _MockVndbClient({this.throwOnStats = false});

  final bool throwOnStats;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    if (path == '/stats') {
      if (throwOnStats) {
        throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.connectionError,
          message: 'offline',
        );
      }
      return const {
        'vn': 69344,
        'chars': 176048,
        'tags': 3120,
        'releases': 148250,
        'producers': 19420,
        'staff': 41200,
        'traits': 3560,
      };
    }
    return const {'results': <dynamic>[], 'more': false};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    return const {'results': <dynamic>[], 'more': false};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Upgrade migration & persistence (Requirements 1 & 3)', () {
    test(
        'legacy user without new keys upgrades to frosted + border visible and preserves existing settings',
        () async {
      SharedPreferences.setMockInitialValues({
        'theme_mode': 'dark',
        'theme_glass_opacity': 0.32,
        'theme_aurora_flow': false,
        'theme_seed_color': const Color(0xFF10B981).toARGB32(),
        'theme_use_custom_seed': true,
        'home_module_order': ['stats', 'menuGrid', 'recentChanges'],
        'hidden_home_modules': ['siteLinks'],
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.glassMaterial, GlassMaterial.frosted);
      expect(notifier.state.hideCardBorder, isFalse);
      expect(notifier.state.mode, ThemeMode.dark);
      expect(notifier.state.glassOpacity, closeTo(0.32, 0.001));
      expect(notifier.state.auroraFlow, isFalse);
      expect(notifier.state.seedColor, const Color(0xFF10B981));
      expect(notifier.state.homeModuleOrder.first, HomeModule.stats);
      expect(notifier.state.homeModuleOrder[1], HomeModule.menuGrid);
      expect(notifier.state.hiddenHomeModules, {HomeModule.siteLinks});
      expect(HomeModule.menuGrid.id, 'menuGrid');
      expect(HomeModule.menuGrid.label, '探索数据库');

      notifier.dispose();
    });

    test('unknown glass material value safely falls back to frosted', () async {
      SharedPreferences.setMockInitialValues({
        'theme_glass_material': 'unknown_future_value',
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);
      expect(notifier.state.glassMaterial, GlassMaterial.frosted);
      notifier.dispose();
    });

    test(
        'switching glassMaterial persists across reloads and never mutates glassOpacity, background, seedColor, or auroraFlow',
        () async {
      SharedPreferences.setMockInitialValues({
        'theme_glass_opacity': 0.42,
        'theme_aurora_flow': true,
        'theme_seed_color': const Color(0xFF10B981).toARGB32(),
        'theme_use_custom_seed': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      await notifier.setGlassMaterial(GlassMaterial.tinted);
      expect(notifier.state.glassMaterial, GlassMaterial.tinted);
      expect(prefs.getString('theme_glass_material'), 'tinted');
      expect(notifier.state.glassOpacity, closeTo(0.42, 0.001));
      expect(notifier.state.auroraFlow, isTrue);
      expect(notifier.state.seedColor, const Color(0xFF10B981));
      expect(notifier.state.backgroundId, 'none');

      await notifier.setHideCardBorder(true);
      expect(notifier.state.hideCardBorder, isTrue);
      expect(prefs.getBool('theme_hide_card_border'), isTrue);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.glassMaterial, GlassMaterial.tinted);
      expect(reloaded.state.hideCardBorder, isTrue);
      expect(reloaded.state.glassOpacity, closeTo(0.42, 0.001));

      await reloaded.setGlassMaterial(GlassMaterial.frosted);
      expect(reloaded.state.glassMaterial, GlassMaterial.frosted);
      expect(prefs.getString('theme_glass_material'), 'frosted');
      expect(reloaded.state.glassOpacity, closeTo(0.42, 0.001));

      notifier.dispose();
      reloaded.dispose();
    });
  });

  group('AppGlassTheme material, color derivation, contrast & borders', () {
    test('tinted glass derives hue from scheme.primary rather than fixed pink',
        () {
      const pink = Color(0xFFEC4899);
      const green = Color(0xFF10B981);
      const blue = Color(0xFF3B82F6);

      final darkPink = AppTheme.dark(
        seedColor: pink,
        glassOpacity: 0.54,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;
      final darkGreen = AppTheme.dark(
        seedColor: green,
        glassOpacity: 0.54,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;
      final darkBlue = AppTheme.dark(
        seedColor: blue,
        glassOpacity: 0.54,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;

      // Hue tracks seed color (green has higher G channel; blue has higher B;
      // pink has higher R).
      expect(darkGreen.glassSurface.g, greaterThan(darkGreen.glassSurface.r));
      expect(darkBlue.glassSurface.b, greaterThan(darkBlue.glassSurface.r));
      expect(darkPink.glassSurface.r, greaterThan(darkPink.glassSurface.g));

      // Dark tinted uses L=0.16 surface and L=0.22 high.
      final pinkHsl = HSLColor.fromColor(
        darkPink.glassSurface.withValues(alpha: 1.0),
      );
      final pinkHighHsl = HSLColor.fromColor(
        darkPink.glassHigh.withValues(alpha: 1.0),
      );
      expect(pinkHsl.lightness, closeTo(0.16, 0.02));
      expect(pinkHighHsl.lightness, closeTo(0.22, 0.02));
      expect(darkPink.glassSurface.a, closeTo(0.54, 0.01));

      // Light no-bg tinted uses pastel L=0.88 surface.
      final lightGreen = AppTheme.light(
        seedColor: green,
        glassOpacity: 0.54,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;
      final lightGreenHsl = HSLColor.fromColor(
        lightGreen.glassSurface.withValues(alpha: 1.0),
      );
      expect(lightGreenHsl.lightness, closeTo(0.88, 0.02));
    });

    test(
        'text contrast stays WCAG AA+ (>= 4.5:1) across tinted 0%/28%/90% in light, dark, custom bg, and dialogs',
        () {
      const seeds = [
        Color(0xFFEC4899), // pink
        Color(0xFF10B981), // green
        Color(0xFF3B82F6), // blue
        Color(0xFFF59E0B), // amber
      ];
      const opacities = [0.0, 0.28, 0.90];
      final customBg = AppBackgrounds.custom('/tmp/fake_wallpaper.jpg');

      for (final seed in seeds) {
        for (final opacity in opacities) {
          final themes = <ThemeData>[
            AppTheme.light(
              seedColor: seed,
              glassOpacity: opacity,
              material: GlassMaterial.tinted,
            ),
            AppTheme.dark(
              seedColor: seed,
              glassOpacity: opacity,
              material: GlassMaterial.tinted,
            ),
            AppTheme.forBackground(
              customBg,
              seedColor: seed,
              glassOpacity: opacity,
              material: GlassMaterial.tinted,
            ),
          ];

          for (final theme in themes) {
            final glass = theme.extension<AppGlassTheme>()!;
            if (opacity == 0.0) {
              expect(glass.glassSurface, Colors.transparent);
            } else {
              expect(glass.glassSurface.a, closeTo(opacity, 0.01));
            }
            final cardBg = Color.alphaBlend(glass.glassSurface, glass.canvasBase);
            final cardContrast = _contrastRatio(
              theme.colorScheme.onSurface,
              cardBg,
            );
            expect(
              cardContrast,
              greaterThanOrEqualTo(4.5),
              reason:
                  'seed=$seed opacity=$opacity brightness=${theme.brightness} hasBg=${glass.hasBackground}',
            );

            // Dialog readability at 90% tinted.
            final dialogBg = Color.alphaBlend(
              theme.dialogTheme.backgroundColor!,
              glass.canvasBase,
            );
            expect(
              _contrastRatio(theme.colorScheme.onSurface, dialogBg),
              greaterThanOrEqualTo(4.5),
            );
          }
        }
      }
    });

    test(
        'hideCardBorder decouples outer card borders from opacity while preserving divider floor & controlBorder',
        () {
      for (final material in GlassMaterial.values) {
        for (final isLight in [true, false]) {
          ThemeData build(double opacity, bool hideBorder) => isLight
              ? AppTheme.light(
                  seedColor: const Color(0xFF3B82F6),
                  glassOpacity: opacity,
                  material: material,
                  hideCardBorder: hideBorder,
                )
              : AppTheme.dark(
                  seedColor: const Color(0xFF3B82F6),
                  glassOpacity: opacity,
                  material: material,
                  hideCardBorder: hideBorder,
                );

          final zeroShown = build(0.0, false).extension<AppGlassTheme>()!;
          expect(zeroShown.glassSurface, Colors.transparent);
          expect(zeroShown.glassBorder.a, greaterThan(0.1));
          expect(zeroShown.hairlineDivider.a, greaterThan(0.03));
          expect(zeroShown.controlBorder, Colors.transparent);

          final zeroHidden = build(0.0, true).extension<AppGlassTheme>()!;
          expect(zeroHidden.glassBorder, Colors.transparent);
          expect(zeroHidden.hairlineDivider.a, greaterThan(0.03));

          final midShown = build(0.54, false).extension<AppGlassTheme>()!;
          final midHidden = build(0.54, true).extension<AppGlassTheme>()!;
          expect(midShown.glassBorder.a, greaterThan(0.15));
          expect(midHidden.glassBorder, Colors.transparent);
          expect(midHidden.hairlineDivider, midShown.hairlineDivider);
          // Non-card control border is unaffected by hideCardBorder.
          expect(midHidden.controlBorder, midShown.controlBorder);
          expect(midHidden.controlBorder.a, greaterThan(0.1));
        }
      }

      // Light frosted at default 54% preserves exact original 0.78 border & 0.08 divider.
      final lightDefault = AppTheme.light(
        seedColor: const Color(0xFF3B82F6),
        glassOpacity: 0.54,
      ).extension<AppGlassTheme>()!;
      expect(lightDefault.glassBorder.a, closeTo(0.78, 0.005));
      expect(lightDefault.hairlineDivider.a, closeTo(0.08, 0.005));
    });
  });

  group('Glass widgets: blur exclusion & border isolation', () {
    testWidgets(
        'tinted material renders zero BackdropFilters while frosted renders them',
        (tester) async {
      Widget buildHarness(GlassMaterial material) {
        return MaterialApp(
          theme: AppTheme.dark(
            seedColor: const Color(0xFFEC4899),
            glassOpacity: 0.28,
            material: material,
          ),
          home: Scaffold(
            body: Column(
              children: [
                const GlassCard(child: Text('Card')),
                const GlassGroupCard(
                  children: [Text('Row 1'), Text('Row 2')],
                ),
                const GeminiGlowPill(
                  animate: false,
                  child: Text('Search'),
                ),
                GlassIconButton(
                  icon: const Icon(Icons.settings),
                  onTap: () {},
                ),
              ],
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(GlassMaterial.frosted));
      await tester.pumpAndSettle();
      // GlassCard, GlassGroupCard, GeminiGlowPill, and GlassIconButton all blur
      // in frosted mode at 54% opacity.
      expect(find.byType(BackdropFilter), findsNWidgets(4));

      await tester.pumpWidget(buildHarness(GlassMaterial.tinted));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets(
        'hideCardBorder hides card borders, preserves dividers, explicit borderColor, and non-card borders',
        (tester) async {
      Future<void> pumpCase({
        required double opacity,
        required bool hideBorder,
        required GlassMaterial material,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(
              seedColor: const Color(0xFF3B82F6),
              glassOpacity: opacity,
              material: material,
              hideCardBorder: hideBorder,
            ),
            home: Scaffold(
              body: Column(
                children: [
                  const GlassCard(
                    key: ValueKey('plain_card'),
                    child: Text('Plain Card'),
                  ),
                  const GlassCard(
                    key: ValueKey('error_card'),
                    borderColor: Colors.red,
                    child: Text('Error Card'),
                  ),
                  const GlassGroupCard(
                    key: ValueKey('group_card'),
                    children: [Text('Item A'), Text('Item B')],
                  ),
                  GlassChip(
                    key: const ValueKey('chip'),
                    label: 'Tag Chip',
                    onTap: () {},
                  ),
                  GlassIconButton(
                    key: const ValueKey('icon_btn'),
                    icon: const Icon(Icons.star),
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      BoxDecoration? cardDeco(Key key) {
        final container = tester.widget<Container>(
          find
              .descendant(of: find.byKey(key), matching: find.byType(Container))
              .first,
        );
        return container.decoration as BoxDecoration?;
      }

      for (final material in GlassMaterial.values) {
        // 0% + hideBorder=false -> visible card border, divider present.
        await pumpCase(opacity: 0.0, hideBorder: false, material: material);
        expect(cardDeco(const ValueKey('plain_card'))?.border, isNotNull);
        expect(cardDeco(const ValueKey('group_card'))?.border, isNotNull);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('group_card')),
            matching: find.byType(Divider),
          ),
          findsOneWidget,
        );

        // 0% + hideBorder=true -> no card border, divider STILL present, explicit borderColor STILL present.
        await pumpCase(opacity: 0.0, hideBorder: true, material: material);
        expect(cardDeco(const ValueKey('plain_card'))?.border, isNull);
        expect(cardDeco(const ValueKey('group_card'))?.border, isNull);
        expect(cardDeco(const ValueKey('error_card'))?.border, isNotNull);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('group_card')),
            matching: find.byType(Divider),
          ),
          findsOneWidget,
        );

        // 54% + hideBorder=true -> card has no border, but GlassChip & GlassIconButton keep borders.
        await pumpCase(opacity: 0.54, hideBorder: true, material: material);
        expect(cardDeco(const ValueKey('plain_card'))?.border, isNull);
        expect(cardDeco(const ValueKey('error_card'))?.border, isNotNull);
        expect(cardDeco(const ValueKey('chip'))?.border, isNotNull);
        final iconBtnMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byKey(const ValueKey('icon_btn')),
                matching: find.byType(Material),
              )
              .first,
        );
        final shape = iconBtnMaterial.shape! as CircleBorder;
        expect(shape.side.color.a, greaterThan(0.1));
      }
    });

    testWidgets(
        'floating bottom nav omits BackdropFilter in tinted mode and keeps border when hideCardBorder is true',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      Widget buildShell({
        required GlassMaterial material,
        required bool hideCardBorder,
      }) {
        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            StatefulShellRoute.indexedStack(
              builder: (_, __, shell) => HomeShell(navigationShell: shell),
              branches: [
                for (final path in ['/home', '/search', '/list', '/profile'])
                  StatefulShellBranch(
                    routes: [
                      GoRoute(
                        path: path,
                        builder: (_, __) => const SizedBox.shrink(),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        );
        return ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp.router(
            theme: AppTheme.dark(
              seedColor: const Color(0xFFEC4899),
              glassOpacity: 0.28,
              material: material,
              hideCardBorder: hideCardBorder,
            ),
            routerConfig: router,
          ),
        );
      }

      await tester.pumpWidget(
        buildShell(material: GlassMaterial.frosted, hideCardBorder: true),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);

      await tester.pumpWidget(
        buildShell(material: GlassMaterial.tinted, hideCardBorder: true),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      // Nav bar container still keeps its controlBorder even with hideCardBorder=true.
      final navContainers = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.decoration is BoxDecoration)
          .map((c) => c.decoration! as BoxDecoration)
          .where((d) => d.border != null);
      expect(navContainers, isNotEmpty);
    });
  });

  group('SettingsPage controls (Requirements 1 & 3)', () {
    testWidgets(
        'displays Card Material & Hide Card Border in expected order and toggles cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_glass_opacity': 0.54,
        'theme_aurora_flow': true,
      });
      final prefs = await SharedPreferences.getInstance();
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final s = ref.watch(themeNotifierProvider);
              return MaterialApp(
                theme: AppTheme.light(
                  seedColor: s.effectiveSeedColor,
                  glassOpacity: s.glassOpacity,
                  material: s.glassMaterial,
                  hideCardBorder: s.hideCardBorder,
                ),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to the Appearance group.
      await tester.scrollUntilVisible(
        find.text('去掉背景框'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('卡片材质'), findsOneWidget);
      expect(find.text('毛玻璃'), findsOneWidget);
      expect(find.text('染色玻璃'), findsOneWidget);
      expect(find.text('模糊半透明卡片（现有效果）'), findsOneWidget);
      expect(find.text('去掉背景框'), findsOneWidget);
      expect(
        find.text('开启后卡片不显示外框；关闭时即使透明度为 0% 也保留外框'),
        findsOneWidget,
      );

      // Verify vertical order: 主题模式 < 卡片材质 < 背景动态效果 < 区块背景透明度 < 去掉背景框 < 背景主题.
      final yMaterial = tester.getTopLeft(find.text('卡片材质')).dy;
      final yEffect = tester.getTopLeft(find.text('背景动态效果')).dy;
      final yOpacity = tester.getTopLeft(find.text('区块背景透明度')).dy;
      final yHideBorder = tester.getTopLeft(find.text('去掉背景框')).dy;
      expect(yMaterial, lessThan(yEffect));
      expect(yEffect, lessThan(yOpacity));
      expect(yOpacity, lessThan(yHideBorder));

      // Switch to tinted glass: opacity stays 0.54, auroraFlow stays enabled.
      await tester.ensureVisible(find.text('染色玻璃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('染色玻璃'));
      await tester.pumpAndSettle();
      expect(
        container.read(themeNotifierProvider).glassMaterial,
        GlassMaterial.tinted,
      );
      expect(
        container.read(themeNotifierProvider).glassOpacity,
        closeTo(0.54, 0.001),
      );
      expect(
        find.text('无模糊的染色半透明卡片，建议透明度 28% 左右'),
        findsOneWidget,
      );

      // Background effect selector remains interactive under tinted glass.
      await tester.ensureVisible(find.text('背景动态效果'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.none,
      );
      expect(container.read(themeNotifierProvider).auroraFlow, isFalse);

      // Toggle Hide Card Border on.
      await tester.ensureVisible(find.text('去掉背景框'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('去掉背景框'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).hideCardBorder, isTrue);
      expect(prefs.getBool('theme_hide_card_border'), isTrue);
      expect(prefs.getString('theme_glass_material'), 'tinted');
    });

    testWidgets('Home module order page labels menuGrid as 探索数据库',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'home_module_order': ['menuGrid', 'stats'],
        'hidden_home_modules': ['siteLinks'],
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('首页模块排序'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('首页模块排序'));
      await tester.pumpAndSettle();

      expect(find.text('探索数据库'), findsOneWidget);
      expect(find.text('探索数据库（九宫格）'), findsNothing);
      expect(find.text('+ 站点与社区'), findsOneWidget);
    });
  });

  group('HomePage explore database redesign & stats migration (Requirement 2)',
      () {
    test('formatStatCount adds ASCII thousands commas without external deps',
        () {
      expect(formatStatCount(0), '0');
      expect(formatStatCount(999), '999');
      expect(formatStatCount(1000), '1,000');
      expect(formatStatCount(69344), '69,344');
      expect(formatStatCount(176048), '176,048');
      expect(formatStatCount(1234567), '1,234,567');
    });

    Future<List<String>> pumpHomeAndCaptureRoutes(
      WidgetTester tester, {
      required GlassMaterial material,
      bool throwOnStats = false,
      List<String>? hiddenModules,
    }) async {
      SwrFileStore.cacheDir = null;
      SharedPreferences.setMockInitialValues({
        'theme_glass_material': material.name,
        'home_module_order': ['menuGrid', 'stats'],
        'hidden_home_modules': [
          'recentChanges',
          'recommendations',
          'todayBirthdays',
          'justReleased',
          'upcoming',
          'userMenu',
          'editorTools',
          'siteLinks',
          ...?hiddenModules,
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      final mockClient = _MockVndbClient(throwOnStats: throwOnStats);
      final pushedRoutes = <String>[];

      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, __) => const HomePage(),
          ),
          for (final route in const [
            '/vns',
            '/characters',
            '/tags',
            '/releases',
            '/producers',
            '/staff',
            '/traits',
            '/quotes',
            '/users',
            '/random',
          ])
            GoRoute(
              path: route,
              builder: (_, __) {
                pushedRoutes.add(route);
                return Scaffold(
                  appBar: AppBar(title: Text('ROUTE:$route')),
                );
              },
            ),
        ],
      );

      final theme = AppTheme.dark(
        seedColor: const Color(0xFF10B981),
        glassOpacity: 0.28,
        material: material,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            statsEndpointProvider.overrideWithValue(StatsEndpoint(mockClient)),
            vnEndpointProvider.overrideWithValue(VnEndpoint(mockClient)),
            releaseEndpointProvider
                .overrideWithValue(ReleaseEndpoint(mockClient)),
            characterEndpointProvider
                .overrideWithValue(CharacterEndpoint(mockClient)),
          ],
          child: MaterialApp.router(
            theme: theme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Dispose pending follow-check timer cleanly after test.
      addTearDown(() async {
        await tester.pump(const Duration(seconds: 4));
      });
      return pushedRoutes;
    }

    testWidgets(
        'renders 2 feature cards + 7 list rows with comma stats, simplified stats card, monochrome primary icons, and all 10 routes work in both materials',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      for (final material in GlassMaterial.values) {
        final pushed = await pumpHomeAndCaptureRoutes(
          tester,
          material: material,
        );

        // Two featured cards with formatted counts.
        expect(find.text('视觉小说'), findsOneWidget);
        expect(find.text('69,344 部作品'), findsNWidgets(2)); // feature card + stats card
        expect(find.text('角色图鉴'), findsOneWidget);
        expect(find.text('176,048 位角色'), findsOneWidget);

        // Seven rows in exact vertical order.
        const rowLabels = [
          '标签词典',
          '发行版本',
          '制作商',
          '制作人员',
          '角色特征',
          '名言语录',
          '用户查询',
          '随机 VN',
        ];
        // Random VN button is removed from the HomePage AppBar.
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byIcon(Icons.casino_outlined),
          ),
          findsNothing,
        );
        double prevY = tester.getTopLeft(find.text('视觉小说')).dy;
        for (final label in rowLabels) {
          final finder = find.text(label);
          expect(finder, findsOneWidget);
          final y = tester.getTopLeft(finder).dy;
          expect(y, greaterThan(prevY));
          prevY = y;

          // Every row meets >= 48px touch target height.
          final inkWell = find.ancestor(
            of: finder,
            matching: find.byType(InkWell),
          );
          expect(tester.getSize(inkWell.first).height, greaterThanOrEqualTo(48));
        }

        // Five row counts formatted with commas.
        expect(find.text('3,120'), findsOneWidget);
        expect(find.text('148,250'), findsOneWidget);
        expect(find.text('19,420'), findsOneWidget);
        expect(find.text('41,200'), findsOneWidget);
        expect(find.text('3,560'), findsOneWidget);

        // Simplified stats card: keeps title + total VNs + explore badge,
        // no longer duplicates sub-stats.
        expect(find.text('VNDB 数据库统计'), findsOneWidget);
        expect(find.text('探索'), findsOneWidget);
        expect(find.textContaining('版本 '), findsNothing);
        expect(find.textContaining('Staff '), findsNothing);

        // All 10 entry icons use scheme.primary (monochrome, no rainbow tints).
        final ctx = tester.element(find.text('探索数据库'));
        final primary = Theme.of(ctx).colorScheme.primary;
        const entryIcons = [
          Icons.menu_book_rounded,
          Icons.face_rounded,
          Icons.label_rounded,
          Icons.album_rounded,
          Icons.business_rounded,
          Icons.palette_rounded,
          Icons.auto_awesome_rounded,
          Icons.format_quote_rounded,
          Icons.group_rounded,
          Icons.casino_rounded,
        ];
        for (final iconData in entryIcons) {
          final iconWidget = tester.widget<Icon>(find.byIcon(iconData).first);
          expect(iconWidget.color, primary);
        }

        // Tap all 10 explore routes + stats explore badge (/random).
        final expectedRouteTaps = <(String, String)>[
          ('视觉小说', '/vns'),
          ('角色图鉴', '/characters'),
          ('标签词典', '/tags'),
          ('发行版本', '/releases'),
          ('制作商', '/producers'),
          ('制作人员', '/staff'),
          ('角色特征', '/traits'),
          ('名言语录', '/quotes'),
          ('用户查询', '/users'),
          ('随机 VN', '/random'),
          ('探索', '/random'),
        ];

        for (final (label, expectedRoute) in expectedRouteTaps) {
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(find.text('ROUTE:$expectedRoute'), findsOneWidget);
          // Navigate back to HomePage.
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator).first,
          );
          navigator.pop();
          await tester.pumpAndSettle();
        }
        expect(
          pushed,
          expectedRouteTaps.map((e) => e.$2).toList(),
        );
      }
    });

    testWidgets(
        'offline/error stats still renders all 9 tappable explore entries without numbers or spinner',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final pushed = await pumpHomeAndCaptureRoutes(
        tester,
        material: GlassMaterial.tinted,
        throwOnStats: true,
        hiddenModules: const ['stats'],
      );

      for (final label in const [
        '视觉小说',
        '角色图鉴',
        '标签词典',
        '发行版本',
        '制作商',
        '制作人员',
        '角色特征',
        '名言语录',
        '用户查询',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      // No counts shown and no loading spinner in explore section.
      expect(find.textContaining('部作品'), findsNothing);
      expect(find.textContaining('位角色'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Still tappable.
      await tester.tap(find.text('视觉小说'));
      await tester.pumpAndSettle();
      expect(pushed, ['/vns']);
    });

    testWidgets('hiding stats module still feeds numbers to explore section',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await pumpHomeAndCaptureRoutes(
        tester,
        material: GlassMaterial.frosted,
        hiddenModules: const ['stats'],
      );

      expect(find.text('VNDB 数据库统计'), findsNothing);
      expect(find.text('69,344 部作品'), findsOneWidget);
      expect(find.text('176,048 位角色'), findsOneWidget);
      expect(find.text('3,120'), findsOneWidget);
    });
  });

  group('Theme color expansion (Requirement 4)', () {
    test(
        'exposes 35 presets in 4 groups keeping all original 20 colors and order intact',
        () {
      expect(allThemeColorPresets, hasLength(35));
      expect(
        themeColorPresetGroups.map((g) => g.title).toList(),
        ['现有色', '柔和莫兰迪', '深邃', '清透补充'],
      );
      expect(themeColorPresetGroups[0].items, hasLength(20));
      expect(themeColorPresetGroups[1].items, hasLength(7));
      expect(themeColorPresetGroups[2].items, hasLength(5));
      expect(themeColorPresetGroups[3].items, hasLength(3));

      // Original 20 color values and order must not change.
      const original20 = <int>[
        0xFFFF85B3,
        0xFFFF5C9E,
        0xFFFF2E7E,
        0xFFF472B6,
        0xFFEC4899,
        0xFFFB7185,
        0xFFEF4444,
        0xFFF97316,
        0xFFF59E0B,
        0xFFEAB308,
        0xFF84CC16,
        0xFF10B981,
        0xFF2DD4BF,
        0xFF14B8A6,
        0xFF06B6D4,
        0xFF38BDF8,
        0xFF3B82F6,
        0xFF6366F1,
        0xFF8B5CF6,
        0xFFA855F7,
      ];
      expect(
        allThemeColorPresets
            .take(20)
            .map((p) => p.color.toARGB32())
            .toList(),
        original20,
      );

      // Verify all 15 new presets match exact spec names & hex values.
      final new15 = {
        for (final p in allThemeColorPresets.skip(20))
          p.name: formatHexColor(p.color),
      };
      expect(new15, {
        '雾粉': '#D8A7B1',
        '豆沙': '#B76E79',
        '奶茶': '#C8A165',
        '抹茶': '#8FA98F',
        '雾蓝': '#8FA8C8',
        '灰紫': '#9B8EC4',
        '石板灰': '#7A8699',
        '酒红': '#8E2A3C',
        '藏青': '#2B4C7E',
        '墨绿': '#2F5D50',
        '深紫': '#5B4B8A',
        '炭灰': '#4A4A52',
        '蜜桃': '#FFAB91',
        '薄荷': '#7ED3B2',
        '奶黄': '#E8C766',
      });
    });

    test('parseHexColor accepts #RRGGBB and RRGGBB case-insensitively and rejects invalid inputs',
        () {
      expect(parseHexColor('#B76E79'), const Color(0xFFB76E79));
      expect(parseHexColor('b76e79'), const Color(0xFFB76E79));
      expect(parseHexColor('  #8e2a3c '), const Color(0xFF8E2A3C));
      expect(parseHexColor('#XYZ'), isNull);
      expect(parseHexColor('12345'), isNull);
      expect(parseHexColor('#1234567'), isNull);
      expect(parseHexColor('#FF123456'), isNull);
      expect(parseHexColor(''), isNull);
      expect(formatHexColor(const Color(0xFFB76E79)), '#B76E79');
    });

    test(
        'all 15 new Morandi, deep, and fresh presets maintain WCAG AA+ contrast in frosted/tinted and light/dark modes',
        () {
      for (final preset in allThemeColorPresets.skip(20)) {
        for (final material in GlassMaterial.values) {
          for (final opacity in const [0.0, 0.28, 0.54, 0.90]) {
            for (final isLight in const [true, false]) {
              final theme = isLight
                  ? AppTheme.light(
                      seedColor: preset.color,
                      glassOpacity: opacity,
                      material: material,
                    )
                  : AppTheme.dark(
                      seedColor: preset.color,
                      glassOpacity: opacity,
                      material: material,
                    );
              final glass = theme.extension<AppGlassTheme>()!;
              final cardBg = Color.alphaBlend(
                glass.glassSurface,
                glass.canvasBase,
              );
              final ratio = _contrastRatio(theme.colorScheme.onSurface, cardBg);
              expect(
                ratio,
                greaterThanOrEqualTo(4.5),
                reason:
                    'preset=${preset.name} material=$material opacity=$opacity isLight=$isLight',
              );
            }
          }
        }
      }
    });

    testWidgets(
        'color picker renders 35 presets cleanly, updates live preview, cancels safely, handles HEX input & errors, and toggles follow-background',
        (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': '/tmp/fake_bg.jpg',
        'theme_use_custom_seed': false,
        'theme_seed_color': const Color(0xFF325064).toARGB32(),
      });
      final prefs = await SharedPreferences.getInstance();
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final s = ref.watch(themeNotifierProvider);
              return MaterialApp(
                theme: AppTheme.dark(
                  seedColor: s.effectiveSeedColor,
                  glassOpacity: s.glassOpacity,
                  material: s.glassMaterial,
                  hideCardBorder: s.hideCardBorder,
                ),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openPicker() async {
        await tester.scrollUntilVisible(
          find.text('主题色'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('主题色'));
        await tester.pumpAndSettle();
      }

      // Initially following background -> subtitle shows 跟随背景主题.
      await tester.scrollUntilVisible(
        find.text('主题色'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('跟随背景主题'), findsOneWidget);

      // 1) Open picker in follow-background state -> follow option selected.
      await openPicker();
      expect(find.text('现有色'), findsOneWidget);
      expect(find.text('柔和莫兰迪'), findsOneWidget);
      expect(find.text('深邃'), findsOneWidget);
      expect(find.text('清透补充'), findsOneWidget);
      expect(find.text('按钮样例'), findsOneWidget);
      expect(find.text('染色玻璃卡片'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(find.text('#325064'), findsWidgets);

      // 2) Tap a preset (豆沙) -> preview updates live, Cancel discards change.
      final douShaFinder = find.byKey(const ValueKey('preset_color_豆沙'));
      await tester.ensureVisible(douShaFinder);
      await tester.tap(douShaFinder);
      await tester.pumpAndSettle();
      expect(find.text('豆沙'), findsOneWidget);
      expect(find.text('#B76E79'), findsWidgets);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).useCustomSeedColor, isFalse);
      expect(
        container.read(themeNotifierProvider).effectiveSeedColor,
        const Color(0xFF325064),
      );

      // 3) Reopen -> test invalid HEX disables Save, valid lowercase HEX saves.
      await openPicker();
      final hexField = find.byKey(const ValueKey('hex_color_input'));
      await tester.ensureVisible(hexField);
      await tester.enterText(hexField, '#XYZ');
      await tester.pumpAndSettle();
      expect(find.textContaining('请输入 6 位 HEX 色值'), findsOneWidget);
      final saveBtnDisabled = tester.widget<FilledButton>(
        find.ancestor(of: find.text('保存'), matching: find.byType(FilledButton)),
      );
      expect(saveBtnDisabled.onPressed, isNull);

      // Enter valid lowercase non-preset custom HEX without '#'.
      await tester.enterText(hexField, '12ab34');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('自定义'),
        ),
        findsOneWidget,
      );
      expect(find.text('#12AB34'), findsOneWidget);
      final saveBtnEnabled = tester.widget<FilledButton>(
        find.ancestor(of: find.text('保存'), matching: find.byType(FilledButton)),
      );
      expect(saveBtnEnabled.onPressed, isNotNull);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).useCustomSeedColor, isTrue);
      expect(
        container.read(themeNotifierProvider).effectiveSeedColor,
        const Color(0xFF12AB34),
      );
      expect(find.text('自定义莫奈主题色'), findsOneWidget);

      // Reload persistence check for custom HEX color.
      final reloadedCustom = ThemeNotifier(prefs);
      expect(reloadedCustom.state.useCustomSeedColor, isTrue);
      expect(reloadedCustom.state.effectiveSeedColor, const Color(0xFF12AB34));
      reloadedCustom.dispose();

      // 4) Reopen with non-preset custom color -> shows 自定义 + #12AB34 without error.
      await openPicker();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('自定义'),
        ),
        findsOneWidget,
      );
      expect(find.text('#12AB34'), findsWidgets);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);

      // 5) Select 跟随背景 and Save -> reverts to background seed color & subtitle.
      final followFinder = find.byKey(const ValueKey('follow_background_option'));
      await tester.ensureVisible(followFinder);
      await tester.tap(followFinder);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).useCustomSeedColor, isFalse);
      expect(
        container.read(themeNotifierProvider).effectiveSeedColor,
        const Color(0xFF325064),
      );
      expect(find.text('跟随背景主题'), findsOneWidget);

      // 6) Pick a Morandi/deep preset (酒红) and Save -> switches back to custom.
      await openPicker();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      final wineFinder = find.byKey(const ValueKey('preset_color_酒红'));
      await tester.ensureVisible(wineFinder);
      await tester.tap(wineFinder);
      await tester.pumpAndSettle();
      expect(find.text('酒红'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).useCustomSeedColor, isTrue);
      expect(
        container.read(themeNotifierProvider).effectiveSeedColor,
        const Color(0xFF8E2A3C),
      );
      expect(find.text('自定义莫奈主题色'), findsOneWidget);
    });
  });
}
