import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/theme/app_backgrounds.dart';
import 'package:vnora/core/theme/app_theme.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  group('GeminiGlowPill rainbow search bar visual specification', () {
    test('rainbow gradient stops, colors, fill, border, and glow match spec',
        () {
      expect(
        GeminiGlowPill.rainbowColors,
        const <Color>[
          Color(0xFF4285F4),
          Color(0xFF9B72CB),
          Color(0xFFD96570),
          Color(0xFFF2A65A),
          Color(0xFF4285F4),
        ],
      );
      expect(GeminiGlowPill.rainbowColors.first,
          GeminiGlowPill.rainbowColors.last);
      expect(GeminiGlowPill.rainbowStops, const [0.0, 0.25, 0.50, 0.75, 1.0]);

      expect(GeminiGlowPill.borderWidth, 2.5);
      expect(GeminiGlowPill.glowSpread, 4.0);
      expect(GeminiGlowPill.glowBlurSigma, inInclusiveRange(10.0, 12.0));

      // Fill colors: pure white in light, #1D2230 in dark, alpha >= 0.92 with wallpaper.
      expect(
        GeminiGlowPill.resolveFillColor(isLight: true, hasBackground: false),
        const Color(0xFFFFFFFF),
      );
      expect(
        GeminiGlowPill.resolveFillColor(isLight: false, hasBackground: false),
        const Color(0xFF1D2230),
      );
      final lightWallpaperFill = GeminiGlowPill.resolveFillColor(
        isLight: true,
        hasBackground: true,
      );
      final darkWallpaperFill = GeminiGlowPill.resolveFillColor(
        isLight: false,
        hasBackground: true,
      );
      expect(lightWallpaperFill.a, greaterThanOrEqualTo(0.92));
      expect(darkWallpaperFill.a, greaterThanOrEqualTo(0.92));

      // Glow opacities: 0.55 light, 0.70 dark, +0.15 when focused.
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: true, isFocused: false),
        closeTo(0.55, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: true, isFocused: true),
        closeTo(0.70, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: false, isFocused: false),
        closeTo(0.70, 1e-6),
      );
      expect(
        GeminiGlowPill.resolveGlowOpacity(isLight: false, isFocused: true),
        closeTo(0.85, 1e-6),
      );
    });

    testWidgets(
        'renders without BackdropFilter across light, dark, and wallpaper modes and boosts glow on TextField focus',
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

      // Light mode.
      await tester.pumpWidget(buildApp(AppTheme.light()));
      expect(find.byType(BackdropFilter), findsNothing);
      final pillCustomPaint = find.descendant(
        of: find.byType(GeminiGlowPill),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter != null &&
              w.painter.runtimeType.toString() == '_GeminiRimPainter',
        ),
      );
      expect(pillCustomPaint, findsOneWidget);

      dynamic painterBefore =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterBefore.fillColor, const Color(0xFFFFFFFF));
      expect(painterBefore.glowOpacity, closeTo(0.55, 1e-6));

      // Focus the TextField -> glow opacity increases by +0.15.
      focusNode.requestFocus();
      await tester.pump();
      dynamic painterFocused =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterFocused.glowOpacity, closeTo(0.70, 1e-6));

      // Unfocus -> returns to 0.55.
      focusNode.unfocus();
      await tester.pump();
      dynamic painterUnfocused =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterUnfocused.glowOpacity, closeTo(0.55, 1e-6));

      // Dark mode with wallpaper (near-opaque fill >= 0.92, dark glow 0.70).
      await tester.pumpWidget(
        buildApp(
          AppTheme.forBackground(
            AppBackgrounds.custom('/tmp/bg.jpg'),
            material: GlassMaterial.frosted,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      dynamic painterWallpaper =
          tester.widget<CustomPaint>(pillCustomPaint).painter;
      expect(painterWallpaper.fillColor.a, greaterThanOrEqualTo(0.92));
      expect(painterWallpaper.glowOpacity, closeTo(0.70, 1e-6));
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

      // Animations enabled: angle advances cleanly over time (1.5s ≈ 90° = pi/2).
      await tester.pumpWidget(buildAnimated(disableAnimations: false));
      final pillCustomPaint = find.descendant(
        of: find.byType(GeminiGlowPill),
        matching: find.byType(CustomPaint),
      );
      dynamic p0 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      final double startAngle = p0.rotation as double;

      await tester.pump(const Duration(milliseconds: 1500));
      dynamic p1 = tester.widget<CustomPaint>(pillCustomPaint).painter;
      final double quarterAngle = p1.rotation as double;
      expect(quarterAngle, greaterThan(startAngle + 1.0));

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
