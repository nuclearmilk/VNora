import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vndb_export_data.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/local_list_service.dart';
import 'package:vnora/core/theme/app_backgrounds.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/lists/user_list_page.dart';
import 'package:vnora/features/search/search_page.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/features/users/user_search_page.dart';
import 'package:vnora/widgets/glass_surface.dart';

/// Minimal valid 1x1 PNG so `Image.file` decodes cleanly in widget tests.
final Uint8List _tinyPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeLocalListNotifier extends LocalListNotifier {
  _FakeLocalListNotifier(LocalListState initial) : super(autoLoad: false) {
    state = initial;
  }
}

LocalListState _sampleLocalListState() => LocalListState(
      loaded: true,
      labels: kDefaultVndbLabels,
      entries: {
        'v17': LocalGuestEntry(
          entry: const VndbExportVn(
            id: 'v17',
            title: 'Ever17 -the out of infinity-',
            vote: 90,
            labels: [VndbExportLabel(id: 1, label: 'Playing')],
          ),
        ),
        'v2002': LocalGuestEntry(
          entry: const VndbExportVn(
            id: 'v2002',
            title: 'Steins;Gate',
            vote: 95,
            labels: [VndbExportLabel(id: 2, label: 'Finished')],
          ),
        ),
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  group('GeminiGlowPill rainbow search bar & glass material parity', () {
    test('rainbow gradient stops, colors, border, glow, and material helpers match spec',
        () {
      expect(
        GeminiGlowPill.rainbowColors,
        const <Color>[
          Color(0xFF84B0F8),
          Color(0xFFBEA3DD),
          Color(0xFFE69BA2),
          Color(0xFFF7C594),
          Color(0xFF84B0F8),
        ],
      );
      expect(GeminiGlowPill.rainbowColors.first,
          GeminiGlowPill.rainbowColors.last);
      expect(GeminiGlowPill.rainbowStops, const [0.0, 0.25, 0.50, 0.75, 1.0]);

      expect(GeminiGlowPill.borderWidth, 1.2);
      expect(GeminiGlowPill.glowSpread, 4.0);
      expect(GeminiGlowPill.glowBlurSigma, inInclusiveRange(10.0, 12.0));

      // Interior follows active GlassMaterial using glassHigh (matching the
      // floating bottom nav bar) so frosted & tinted effects remain visible
      // even when section card opacity is 0%.
      final frosted54 = AppTheme.dark(
        glassOpacity: 0.54,
        material: GlassMaterial.frosted,
      ).extension<AppGlassTheme>()!;
      expect(GeminiGlowPill.resolveFillColor(frosted54), frosted54.glassHigh.withValues(alpha: frosted54.glassHigh.a * 0.55));
      expect(GeminiGlowPill.shouldBlurInterior(frosted54), isTrue);

      final frostedZero = AppTheme.dark(
        glassOpacity: 0.0,
        material: GlassMaterial.frosted,
      ).extension<AppGlassTheme>()!;
      expect(GeminiGlowPill.resolveFillColor(frostedZero), frostedZero.glassHigh.withValues(alpha: frostedZero.glassHigh.a * 0.55));
      expect(frostedZero.glassHigh.a, greaterThanOrEqualTo(0.18));
      expect(GeminiGlowPill.shouldBlurInterior(frostedZero), isTrue);

      final tinted28 = AppTheme.dark(
        seedColor: const Color(0xFFEC4899),
        glassOpacity: 0.28,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;
      expect(GeminiGlowPill.resolveFillColor(tinted28), tinted28.glassHigh.withValues(alpha: tinted28.glassHigh.a * 0.55));
      expect(GeminiGlowPill.shouldBlurInterior(tinted28), isFalse);

      final tintedZero = AppTheme.forBackground(
        AppBackgrounds.custom('/tmp/bg.jpg'),
        seedColor: const Color(0xFFEC4899),
        glassOpacity: 0.0,
        material: GlassMaterial.tinted,
      ).extension<AppGlassTheme>()!;
      expect(GeminiGlowPill.resolveFillColor(tintedZero), tintedZero.glassHigh.withValues(alpha: tintedZero.glassHigh.a * 0.55));
      expect(tintedZero.glassHigh.a, greaterThanOrEqualTo(0.18));
      expect(GeminiGlowPill.shouldBlurInterior(tintedZero), isFalse);

      // Glow opacities: 0.40 light, 0.45 dark, +0.15 when focused.
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: true, isFocused: false),
        closeTo(0.40, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: true, isFocused: true),
        closeTo(0.55, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: false, isFocused: false),
        closeTo(0.45, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: false, isFocused: true),
        closeTo(0.60, 1e-6),
      );
    });

    testWidgets(
        'follows frosted vs tinted glassHigh material even at 0% card opacity and boosts glow on TextField focus',
        (tester) async {
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      Widget buildApp(ThemeData theme) {
        return MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: GeminiGlowPill(
                  animate: false,
                  child: TextField(
                    focusNode: focusNode,
                    decoration: const InputDecoration(
                      hintText: '搜索作品…',
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      final pillCustomPaint = find.descendant(
        of: find.byType(GeminiGlowPill),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter != null &&
              w.painter.runtimeType.toString() == '_GeminiOuterGlowPainter',
        ),
      );

      // 1. Light frosted 54% -> uses BackdropFilter and frosted glassHigh.
      final lightFrostedTheme = AppTheme.light(
        glassOpacity: 0.54,
        material: GlassMaterial.frosted,
      );
      await tester.pumpWidget(buildApp(lightFrostedTheme));
      expect(
        find.descendant(
          of: find.byType(GeminiGlowPill),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      expect(pillCustomPaint, findsOneWidget);

      dynamic painterBefore =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterBefore.glowOpacity, closeTo(0.40, 1e-6));

      // Focus the TextField -> glow opacity increases by +0.15.
      focusNode.requestFocus();
      await tester.pump();
      dynamic painterFocused =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterFocused.glowOpacity, closeTo(0.55, 1e-6));

      // Unfocus -> returns to 0.40.
      focusNode.unfocus();
      await tester.pump();
      dynamic painterUnfocused =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterUnfocused.glowOpacity, closeTo(0.40, 1e-6));

      // 2. Tinted glass at 0% card opacity -> NO BackdropFilter, still fills
      // with tinted glassHigh (18% floor, matching the floating bottom nav bar).
      final tintedZeroTheme = AppTheme.forBackground(
        AppBackgrounds.custom('/tmp/bg.jpg'),
        seedColor: const Color(0xFFEC4899),
        glassOpacity: 0.0,
        material: GlassMaterial.tinted,
      );
      await tester.pumpWidget(buildApp(tintedZeroTheme));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      final tintedInterior = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(GeminiGlowPill),
              matching: find.byType(Container),
            )
            .first,
      );
      final tintedColor = (tintedInterior.decoration as BoxDecoration).color!;
      expect(tintedColor, GeminiGlowPill.resolveFillColor(tintedZeroTheme.extension<AppGlassTheme>()!));
      expect(tintedColor.a, greaterThan(0.0));

      // 3. Frosted glass at 0% card opacity -> STILL uses BackdropFilter and
      // frosted glassHigh (18% floor) so frosted blur stays visible.
      final frostedZeroTheme = AppTheme.forBackground(
        AppBackgrounds.custom('/tmp/bg.jpg'),
        glassOpacity: 0.0,
        material: GlassMaterial.frosted,
      );
      await tester.pumpWidget(buildApp(frostedZeroTheme));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(GeminiGlowPill),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      final frostedZeroInterior = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(GeminiGlowPill),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (frostedZeroInterior.decoration as BoxDecoration).color,
        GeminiGlowPill.resolveFillColor(
            frostedZeroTheme.extension<AppGlassTheme>()!),
      );
      dynamic painterWallpaper =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterWallpaper.glowOpacity, closeTo(0.45, 1e-6));
    });

    testWidgets(
        'rotates linearly over 6 seconds when enabled and stops when disableAnimations is true',
        (tester) async {
      Widget buildAnimated({required bool disableAnimations}) {
        return MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(
              body: GeminiGlowPill(
                animate: true,
                child: SizedBox(height: 44, width: 260),
              ),
            ),
          ),
        );
      }

      final pillCustomPaint = find.descendant(
        of: find.byType(GeminiGlowPill),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter != null &&
              w.painter.runtimeType.toString() == '_GeminiOuterGlowPainter',
        ),
      );

      // Animations enabled: angle advances cleanly over time (1.5s ≈ 90° = pi/2).
      await tester.pumpWidget(buildAnimated(disableAnimations: false));
      dynamic p0 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      dynamic b0 =
          tester.widget<CustomPaint>(pillCustomPaint).foregroundPainter;
      final double startAngle = p0.rotation as double;
      expect(b0.rotation, startAngle);

      await tester.pump(const Duration(milliseconds: 1500));
      dynamic p1 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      dynamic b1 =
          tester.widget<CustomPaint>(pillCustomPaint).foregroundPainter;
      final double quarterAngle = p1.rotation as double;
      expect(quarterAngle, greaterThan(startAngle + 1.0));
      // Border and outer glow remain strictly synchronized at the same angle.
      expect(b1.rotation, quarterAngle);

      // Reduced motion enabled: angle stays completely static across time.
      await tester.pumpWidget(buildAnimated(disableAnimations: true));
      await tester.pump();
      dynamic pStatic0 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      final double staticAngle = pStatic0.rotation as double;

      await tester.pump(const Duration(seconds: 2));
      dynamic pStatic1 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(pStatic1.rotation, staticAngle);
    });

    testWidgets(
        'SearchPage and UserSearchPage preserve filter chip, placeholder, and search icon inside GeminiGlowPill',
        (tester) async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const SearchPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pill = find.byType(GeminiGlowPill);
      expect(pill, findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text('筛选')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.byType(TextField)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.byIcon(Icons.search_rounded)),
        findsOneWidget,
      );

      // Tapping 筛选 still toggles advanced filter panel.
      await tester.tap(find.text('筛选'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);

      // UserSearchPage also renders GeminiGlowPill with search field & icon.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const UserSearchPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GeminiGlowPill), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GeminiGlowPill),
          matching: find.byIcon(Icons.search_rounded),
        ),
        findsOneWidget,
      );
    });
  });

  group('UserListPage unified header & hideListSearchBar setting', () {
    test('ThemeNotifier persists hideListSearchBar (default false)', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final notifier = ThemeNotifier(prefs);
      expect(notifier.state.hideListSearchBar, isFalse);

      await notifier.setHideListSearchBar(true);
      expect(notifier.state.hideListSearchBar, isTrue);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.hideListSearchBar, isTrue);

      await reloaded.setHideListSearchBar(false);
      expect(ThemeNotifier(prefs).state.hideListSearchBar, isFalse);
    });

    testWidgets(
        'UserListPage integrates SlidingPillTabStrip and GeminiGlowPill above TabBarView and respects hideListSearchBar',
        (tester) async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();
      final localNotifier = _FakeLocalListNotifier(_sampleLocalListState());

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localListServiceProvider.overrideWith((_) => localNotifier),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: AppTheme.dark(
                  glassOpacity: 0.0,
                  material: GlassMaterial.tinted,
                ),
                home: const UserListPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unified header: both tab strip and GeminiGlowPill are rendered, and
      // GeminiGlowPill is OUTSIDE TabBarView so its outer glow is never clipped.
      expect(find.byType(SlidingPillTabStrip), findsOneWidget);
      expect(find.byType(GeminiGlowPill), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TabBarView),
          matching: find.byType(GeminiGlowPill),
        ),
        findsNothing,
      );

      // Search box filters the local list cleanly.
      expect(find.text('Ever17 -the out of infinity-'), findsOneWidget);
      expect(find.text('Steins;Gate'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Steins');
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      expect(find.text('Steins;Gate'), findsOneWidget);
      expect(find.text('Ever17 -the out of infinity-'), findsNothing);

      // Tapping 筛选 opens the advanced filters panel.
      await tester.tap(find.text('筛选'));
      await tester.pumpAndSettle();
      expect(find.text('高级筛选'), findsOneWidget);

      // Enabling hideListSearchBar hides GeminiGlowPill and closes the filter
      // panel while keeping SlidingPillTabStrip intact.
      await container
          .read(themeNotifierProvider.notifier)
          .setHideListSearchBar(true);
      await tester.pumpAndSettle();
      expect(find.byType(GeminiGlowPill), findsNothing);
      expect(find.text('高级筛选'), findsNothing);
      expect(find.byType(SlidingPillTabStrip), findsOneWidget);

      // Disabling hideListSearchBar restores GeminiGlowPill immediately.
      await container
          .read(themeNotifierProvider.notifier)
          .setHideListSearchBar(false);
      await tester.pumpAndSettle();
      expect(find.byType(GeminiGlowPill), findsOneWidget);
    });

    testWidgets(
        'SettingsPage displays and toggles 隐藏列表页搜索框 switch',
        (tester) async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: AppTheme.light(),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('隐藏列表页搜索框'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('隐藏列表页搜索框'), findsOneWidget);
      expect(container.read(themeNotifierProvider).hideListSearchBar, isFalse);

      await tester.tap(find.text('隐藏列表页搜索框'));
      await tester.pumpAndSettle();
      expect(container.read(themeNotifierProvider).hideListSearchBar, isTrue);
    });
  });

  group('Custom background image history & single-record delete', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('vnora_bg_history_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    File writeDummyImage(String name) {
      final f = File('${tempDir.path}/$name');
      f.writeAsBytesSync(_tinyPng);
      return f;
    }

    test(
        'setCustomBackground preserves every added image in history, switches cleanly, and deletes individual records + files',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storageDir = Directory('${tempDir.path}/saved_bgs');

      final src1 = writeDummyImage('src1.png');
      final src2 = writeDummyImage('src2.jpg');
      final src3 = writeDummyImage('src3.webp');

      final notifier = ThemeNotifier(prefs);
      await notifier.setSeedColor(const Color(0xFFB76E79));

      // Add 3 custom backgrounds sequentially -> each saved under unique file.
      await notifier.setCustomBackground(src1, targetDir: storageDir);
      final path1 = notifier.state.customBackgroundPath!;
      await notifier.setCustomBackground(src2, targetDir: storageDir);
      final path2 = notifier.state.customBackgroundPath!;
      await notifier.setCustomBackground(src3, targetDir: storageDir);
      final path3 = notifier.state.customBackgroundPath!;

      expect({path1, path2, path3}.length, 3);
      expect(notifier.state.backgroundId, 'custom');
      expect(notifier.state.customBackgroundPath, path3);
      expect(notifier.state.customBackgroundHistory, [path3, path2, path1]);
      expect(File(path1).existsSync(), isTrue);
      expect(File(path2).existsSync(), isTrue);
      expect(File(path3).existsSync(), isTrue);

      // Persists across reload.
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.backgroundId, 'custom');
      expect(reloaded.state.customBackgroundPath, path3);
      expect(reloaded.state.customBackgroundHistory, [path3, path2, path1]);

      // Switch to saved record path1 -> keeps history order & custom seed color.
      await reloaded.selectCustomBackground(path1);
      expect(reloaded.state.backgroundId, 'custom');
      expect(reloaded.state.customBackgroundPath, path1);
      expect(reloaded.state.customBackgroundHistory, [path3, path2, path1]);
      expect(reloaded.state.useCustomSeedColor, isTrue);
      expect(reloaded.state.seedColor, const Color(0xFFB76E79));

      // Switching back to default keeps saved history intact.
      await reloaded.setBackground('none');
      expect(reloaded.state.backgroundId, 'none');
      expect(reloaded.state.customBackgroundHistory, [path3, path2, path1]);

      // Re-select path2 as active, then delete inactive record path3.
      await reloaded.selectCustomBackground(path2);
      await reloaded.removeCustomBackground(path3);
      expect(reloaded.state.backgroundId, 'custom');
      expect(reloaded.state.customBackgroundPath, path2);
      expect(reloaded.state.customBackgroundHistory, [path2, path1]);
      expect(File(path3).existsSync(), isFalse);
      expect(File(path2).existsSync(), isTrue);
      expect(File(path1).existsSync(), isTrue);

      // Delete currently active record path2 -> switches to remaining path1.
      await reloaded.removeCustomBackground(path2);
      expect(reloaded.state.backgroundId, 'custom');
      expect(reloaded.state.customBackgroundPath, path1);
      expect(reloaded.state.customBackgroundHistory, [path1]);
      expect(File(path2).existsSync(), isFalse);
      expect(File(path1).existsSync(), isTrue);

      // Delete the final remaining active record path1 -> falls back to default.
      await reloaded.removeCustomBackground(path1);
      expect(reloaded.state.backgroundId, 'none');
      expect(reloaded.state.customBackgroundPath, isNull);
      expect(reloaded.state.customBackgroundHistory, isEmpty);
      expect(File(path1).existsSync(), isFalse);

      // Reload confirms clean persistence after all deletions.
      final finalReload = ThemeNotifier(prefs);
      expect(finalReload.state.backgroundId, 'none');
      expect(finalReload.state.customBackgroundPath, isNull);
      expect(finalReload.state.customBackgroundHistory, isEmpty);
    });

    test(
        'migrates legacy single theme_custom_bg_path into customBackgroundHistory on upgrade',
        () async {
      final legacyFile = writeDummyImage('custom_bg.jpg');
      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': legacyFile.path,
      });
      final prefs = await SharedPreferences.getInstance();

      final notifier = ThemeNotifier(prefs);
      expect(notifier.state.backgroundId, 'custom');
      expect(notifier.state.customBackgroundPath, legacyFile.path);
      expect(notifier.state.customBackgroundHistory, [legacyFile.path]);
    });

    test('formatCustomBackgroundSubtitle formats timestamped and legacy paths',
        () {
      final dt = DateTime(2026, 12, 26, 9, 5);
      final stampedPath =
          '/app/backgrounds/custom_bg_${dt.microsecondsSinceEpoch}.png';
      expect(
        formatCustomBackgroundSubtitle(stampedPath),
        '2026-12-26 09:05',
      );
      expect(
        formatCustomBackgroundSubtitle('/app/backgrounds/custom_bg.jpg'),
        '已保存的自定义图片',
      );
    });

    testWidgets(
        'SettingsPage background picker lists saved images, switches live, and deletes a single record with confirmation',
        (tester) async {
      final img1 = writeDummyImage('custom_bg_1798280000000000.png');
      final img2 = writeDummyImage('custom_bg_1798283600000000.png');

      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': img1.path,
        'theme_custom_bg_history': [img1.path, img2.path],
        'theme_aurora_flow': false,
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
                ),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Settings tile reflects saved count.
      expect(find.text('自定义（已保存 2 张）'), findsOneWidget);

      // Open background picker dialog.
      await tester.scrollUntilVisible(
        find.text('背景主题'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('背景主题'));
      await tester.pumpAndSettle();

      expect(find.text('选择背景主题'), findsOneWidget);
      expect(find.text('添加自定义图片'), findsOneWidget);
      expect(find.text('已保存的自定义背景 (2)'), findsOneWidget);
      expect(find.text('自定义背景 1'), findsOneWidget);
      expect(find.text('自定义背景 2'), findsOneWidget);

      // Tap 2nd saved record to switch immediately.
      await tester.tap(find.byKey(const ValueKey('saved_custom_bg_1')));
      await tester.pumpAndSettle();
      expect(
        container.read(themeNotifierProvider).customBackgroundPath,
        img2.path,
      );

      // Tap delete on 1st saved record, cancel first -> nothing deleted.
      await tester.tap(find.byKey(const ValueKey('delete_custom_bg_0')));
      await tester.pumpAndSettle();
      expect(find.text('删除背景记录'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        container.read(themeNotifierProvider).customBackgroundHistory.length,
        2,
      );
      expect(img1.existsSync(), isTrue);

      // Tap delete again and confirm -> only 1st record removed, 2nd stays active.
      await tester.tap(find.byKey(const ValueKey('delete_custom_bg_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final afterDelete = container.read(themeNotifierProvider);
      expect(afterDelete.customBackgroundHistory, [img2.path]);
      expect(afterDelete.backgroundId, 'custom');
      expect(afterDelete.customBackgroundPath, img2.path);
      expect(img1.existsSync(), isFalse);
      expect(img2.existsSync(), isTrue);
      expect(find.text('已保存的自定义背景 (1)'), findsOneWidget);

      // Tap 默认 -> switches to default while keeping saved history intact.
      await tester.tap(find.byKey(const ValueKey('builtin_bg_none')));
      await tester.pumpAndSettle();
      final afterDefault = container.read(themeNotifierProvider);
      expect(afterDefault.backgroundId, 'none');
      expect(afterDefault.customBackgroundHistory, [img2.path]);

      // Close dialog with 完成.
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('默认（已保存 1 张）'), findsOneWidget);
    });
  });
}
