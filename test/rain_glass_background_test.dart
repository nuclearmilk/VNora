import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vndb_export_data.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/local_list_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/lists/user_list_page.dart';
import 'package:vnora/features/search/search_page.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/widgets/glass_surface.dart';
import 'package:vnora/widgets/themed_background.dart';

class _FakeLocalListNotifier extends LocalListNotifier {
  _FakeLocalListNotifier() : super(autoLoad: false) {
    state = LocalListState(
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
      },
    );
  }
}

void main() {
  group('BackgroundEffect persistence, migration & multi-effect coexistence', () {
    test('migrates legacy theme_aurora_flow=false to BackgroundEffect.none',
        () async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.backgroundEffect, BackgroundEffect.none);
      expect(notifier.state.activeBackgroundEffects, isEmpty);
      expect(notifier.state.auroraFlow, isFalse);
      expect(notifier.state.rainGlassEnabled, isFalse);
    });

    test('persists rainGlass effect, rainIntensity, and rainFog across reloads',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.backgroundEffect, BackgroundEffect.aurora);
      expect(notifier.state.auroraIntensity, closeTo(1.0, 0.001));
      expect(notifier.state.rainIntensity, closeTo(0.62, 0.001));
      expect(notifier.state.rainFog, closeTo(0.48, 0.001));

      await notifier.setBackgroundEffect(BackgroundEffect.rainGlass);
      await notifier.setRainIntensity(0.85);
      await notifier.setRainFog(0.75);

      expect(notifier.state.backgroundEffect, BackgroundEffect.rainGlass);
      expect(notifier.state.auroraFlow, isFalse);
      expect(notifier.state.rainGlassEnabled, isTrue);
      expect(prefs.getString('theme_background_effect'), 'rainGlass');
      expect(prefs.getBool('theme_aurora_flow'), isFalse);

      // Clamping checks.
      await notifier.setAuroraIntensity(0.0);
      expect(notifier.state.auroraIntensity, closeTo(0.15, 0.001));
      await notifier.setAuroraIntensity(2.0);
      expect(notifier.state.auroraIntensity, closeTo(1.0, 0.001));
      await notifier.setRainIntensity(0.0);
      expect(notifier.state.rainIntensity, closeTo(0.15, 0.001));
      await notifier.setRainIntensity(1.5);
      expect(notifier.state.rainIntensity, closeTo(1.0, 0.001));
      await notifier.setRainFog(-0.3);
      expect(notifier.state.rainFog, closeTo(0.0, 0.001));
      await notifier.setRainFog(1.4);
      expect(notifier.state.rainFog, closeTo(1.0, 0.001));

      await notifier.setRainIntensity(0.80);
      await notifier.setRainFog(0.60);

      // Reload from SharedPreferences.
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.backgroundEffect, BackgroundEffect.rainGlass);
      expect(reloaded.state.rainIntensity, closeTo(0.80, 0.001));
      expect(reloaded.state.rainFog, closeTo(0.60, 0.001));
    });

    test(
        'supports multi-effect coexistence, independent intensities, persistence, and single-mode collapse',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.multiBackgroundEffects, isFalse);
      expect(notifier.state.activeBackgroundEffects, {BackgroundEffect.aurora});

      // Enable multi-effect coexistence and also toggle rainGlass on.
      await notifier.setMultiBackgroundEffects(true);
      await notifier.toggleBackgroundEffect(BackgroundEffect.rainGlass);
      await notifier.setAuroraIntensity(0.45);
      await notifier.setRainIntensity(0.78);
      await notifier.setRainFog(0.35);

      expect(notifier.state.multiBackgroundEffects, isTrue);
      expect(notifier.state.auroraFlow, isTrue);
      expect(notifier.state.rainGlassEnabled, isTrue);
      expect(
        notifier.state.activeBackgroundEffects,
        {BackgroundEffect.aurora, BackgroundEffect.rainGlass},
      );

      // Reload verifies multi-effect set + intensities persist intact.
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.multiBackgroundEffects, isTrue);
      expect(
        reloaded.state.activeBackgroundEffects,
        {BackgroundEffect.aurora, BackgroundEffect.rainGlass},
      );
      expect(reloaded.state.auroraIntensity, closeTo(0.45, 0.001));
      expect(reloaded.state.rainIntensity, closeTo(0.78, 0.001));
      expect(reloaded.state.rainFog, closeTo(0.35, 0.001));

      // Disabling multi-effect mode collapses cleanly to one primary effect.
      await reloaded.setMultiBackgroundEffects(false);
      expect(reloaded.state.multiBackgroundEffects, isFalse);
      expect(reloaded.state.activeBackgroundEffects, hasLength(1));
    });

    test(
        'persists sakura, snow, and feather effects, density, speed, and clamping',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.sakuraEnabled, isFalse);
      expect(notifier.state.snowEnabled, isFalse);
      expect(notifier.state.featherEnabled, isFalse);
      expect(notifier.state.sakuraIntensity, closeTo(0.62, 0.001));
      expect(notifier.state.sakuraSpeed, closeTo(0.55, 0.001));
      expect(notifier.state.sakuraWind, closeTo(0.42, 0.001));
      expect(notifier.state.snowIntensity, closeTo(0.65, 0.001));
      expect(notifier.state.snowSpeed, closeTo(0.50, 0.001));
      expect(notifier.state.featherIntensity, closeTo(0.45, 0.001));
      expect(notifier.state.featherSpeed, closeTo(0.45, 0.001));
      expect(notifier.state.predictiveBackEnabled, isFalse);

      await notifier.setMultiBackgroundEffects(true);
      await notifier.toggleBackgroundEffect(BackgroundEffect.sakura);
      await notifier.toggleBackgroundEffect(BackgroundEffect.snow);
      await notifier.toggleBackgroundEffect(BackgroundEffect.feather);

      // Clamping checks.
      await notifier.setSakuraIntensity(0.0);
      expect(notifier.state.sakuraIntensity, closeTo(0.15, 0.001));
      await notifier.setSakuraIntensity(2.0);
      expect(notifier.state.sakuraIntensity, closeTo(1.0, 0.001));
      await notifier.setSakuraSpeed(0.0);
      expect(notifier.state.sakuraSpeed, closeTo(0.25, 0.001));
      await notifier.setSakuraWind(-2.5);
      expect(notifier.state.sakuraWind, closeTo(-1.0, 0.001));
      await notifier.setSakuraWind(2.5);
      expect(notifier.state.sakuraWind, closeTo(1.0, 0.001));
      await notifier.setSnowIntensity(0.0);
      expect(notifier.state.snowIntensity, closeTo(0.15, 0.001));
      await notifier.setSnowSpeed(2.0);
      expect(notifier.state.snowSpeed, closeTo(1.0, 0.001));
      await notifier.setFeatherIntensity(0.0);
      expect(notifier.state.featherIntensity, closeTo(0.15, 0.001));
      await notifier.setFeatherSpeed(2.0);
      expect(notifier.state.featherSpeed, closeTo(1.0, 0.001));

      await notifier.setSakuraIntensity(0.82);
      await notifier.setSakuraSpeed(0.70);
      await notifier.setSakuraWind(-0.55);
      await notifier.setSnowIntensity(0.45);
      await notifier.setSnowSpeed(0.40);
      await notifier.setFeatherIntensity(0.72);
      await notifier.setFeatherSpeed(0.35);
      await notifier.setPredictiveBackEnabled(true);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.sakuraEnabled, isTrue);
      expect(reloaded.state.snowEnabled, isTrue);
      expect(reloaded.state.featherEnabled, isTrue);
      expect(reloaded.state.sakuraIntensity, closeTo(0.82, 0.001));
      expect(reloaded.state.sakuraSpeed, closeTo(0.70, 0.001));
      expect(reloaded.state.sakuraWind, closeTo(-0.55, 0.001));
      expect(reloaded.state.snowIntensity, closeTo(0.45, 0.001));
      expect(reloaded.state.snowSpeed, closeTo(0.40, 0.001));
      expect(reloaded.state.featherIntensity, closeTo(0.72, 0.001));
      expect(reloaded.state.featherSpeed, closeTo(0.35, 0.001));
      expect(reloaded.state.predictiveBackEnabled, isTrue);
    });
  });

  group('SettingsPage BackgroundEffect UI', () {
    testWidgets(
        'switches single effects and enables multi-effect coexistence with per-effect sliders',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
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
                  predictiveBackEnabled: s.predictiveBackEnabled,
                ),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('背景动态效果'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Initially aurora is selected: 弥散流光强度 is visible, rain sliders hidden.
      expect(find.text('弥散流光强度'), findsOneWidget);
      expect(find.text('雨量强度'), findsNothing);
      expect(find.text('玻璃雾气'), findsNothing);

      // Predictive back switch defaults to OFF.
      expect(
        container.read(themeNotifierProvider).predictiveBackEnabled,
        isFalse,
      );
      expect(find.text('预测性返回'), findsOneWidget);

      // Switch to 雨滴玻璃 in single-select mode.
      await tester.ensureVisible(find.text('雨滴玻璃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('雨滴玻璃'));
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.rainGlass,
      );
      expect(find.text('弥散流光强度'), findsNothing);
      expect(find.text('雨量强度'), findsOneWidget);
      expect(find.text('玻璃雾气'), findsOneWidget);

      // Switch to 樱花飘落 in single-select mode.
      await tester.ensureVisible(find.text('樱花飘落'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('樱花飘落'));
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.sakura,
      );
      expect(find.text('花瓣密度'), findsOneWidget);
      expect(find.text('樱花飘速'), findsOneWidget);
      expect(find.text('樱花侧风'), findsOneWidget);

      // Switch to 雪花飘落 in single-select mode.
      await tester.ensureVisible(find.text('雪花飘落'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('雪花飘落'));
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.snow,
      );
      expect(find.text('雪花密度'), findsOneWidget);
      expect(find.text('雪花飘速'), findsOneWidget);

      // Switch to 羽毛飘落 in single-select mode.
      await tester.ensureVisible(find.text('羽毛飘落'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('羽毛飘落'));
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.feather,
      );
      expect(find.text('羽毛密度'), findsOneWidget);
      expect(find.text('羽毛飘速'), findsOneWidget);

      // Turn on 多效果共存 and also enable 弥散流光 via FilterChip.
      await tester.ensureVisible(find.text('多效果共存'));
      await tester.pumpAndSettle();
      final multiSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('多效果共存'),
          matching: find.byType(Row),
        ),
        matching: find.byType(Switch),
      );
      await tester.tap(multiSwitch);
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).multiBackgroundEffects,
        isTrue,
      );
      expect(find.byType(FilterChip), findsNWidgets(5));

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 180));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '弥散流光'));
      await tester.pumpAndSettle();

      final s = container.read(themeNotifierProvider);
      expect(s.auroraFlow, isTrue);
      expect(s.featherEnabled, isTrue);
      expect(find.text('已叠加：弥散流光 · 羽毛飘落'), findsOneWidget);
      expect(find.text('弥散流光强度'), findsOneWidget);
      expect(find.text('羽毛密度'), findsOneWidget);
      expect(find.text('羽毛飘速'), findsOneWidget);
    });
  });

  group('ThemedBackground Rain Glass & multi-effect rendering', () {
    testWidgets(
        'renders coexisting aurora + rainGlass + snow + sakura + feather cleanly and transitions back to none without leaks',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_multi_background_effects': true,
        'theme_active_background_effects': [
          'aurora',
          'rainGlass',
          'sakura',
          'snow',
          'feather',
        ],
        'theme_aurora_intensity': 0.65,
        'theme_rain_intensity': 0.72,
        'theme_rain_fog': 0.55,
        'theme_sakura_intensity': 0.68,
        'theme_sakura_speed': 0.60,
        'theme_snow_intensity': 0.75,
        'theme_snow_speed': 0.50,
        'theme_feather_intensity': 0.60,
        'theme_feather_speed': 0.45,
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
                home: const ThemedBackground(
                  child: Scaffold(
                    body: Center(child: Text('VNora Multi-Effect Test')),
                  ),
                ),
              );
            },
          ),
        ),
      );

      // Pump several animation frames with all 5 effects active.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('VNora Multi-Effect Test'), findsOneWidget);

      // Switch to none and ensure tickers dispose cleanly.
      await container
          .read(themeNotifierProvider.notifier)
          .setBackgroundEffect(BackgroundEffect.none);
      await tester.pumpAndSettle();
      expect(find.text('VNora Multi-Effect Test'), findsOneWidget);
    });
  });

  group('Unified search bar size between SearchPage and UserListPage', () {
    testWidgets('SearchPage GeminiGlowPill matches UserListPage exact size',
        (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();
      final localNotifier = _FakeLocalListNotifier();

      // 1. Measure UserListPage search bar size.
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localListServiceProvider.overrideWith((_) => localNotifier),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const UserListPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final listPillSize = tester.getSize(find.byType(GeminiGlowPill));

      // 2. Measure SearchPage search bar size at identical viewport.
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SearchPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final searchPillSize = tester.getSize(find.byType(GeminiGlowPill));

      expect(searchPillSize.width, closeTo(listPillSize.width, 0.5));
      expect(searchPillSize.height, closeTo(listPillSize.height, 0.5));
    });
  });

  group('Predictive back card transition', () {
    testWidgets(
      'shrinks current page into rounded card and reveals previous page on right-edge swipe',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        Future<void> sendBackGesture(String method, [Object? args]) async {
          final data = const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          );
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/backgesture',
            data,
            (_) {},
          );
        }

        // 1x1 transparent PNG bytes to verify AppBackdropScope wallpaper wiring.
        final pngBytes = Uint8List.fromList(const <int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
          0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
          0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
          0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63,
          0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
          0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
          0x82,
        ]);
        final wallpaperProvider = MemoryImage(pngBytes);

        await tester.pumpWidget(
          AppBackdropScope(
            imageProvider: wallpaperProvider,
            scrimColor: Colors.black38,
            fallbackColor: const Color(0xFF060A12),
            child: MaterialApp(
              theme: AppTheme.dark(predictiveBackEnabled: true),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const Scaffold(
                            body: Center(child: Text('Detail Page')),
                          ),
                        ),
                      ),
                      child: const Text('Open Detail'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Detail'));
        await tester.pumpAndSettle();
        // Idle top page hides underlying route completely to prevent transparent bleed.
        expect(find.text('Detail Page'), findsOneWidget);
        expect(find.text('Open Detail'), findsNothing);

        // Simulate Android 14+ right-edge predictive back gesture.
        await sendBackGesture('startBackGesture', <String, dynamic>{
          'touchOffset': <double>[390.0, 420.0],
          'progress': 0.0,
          'swipeEdge': 1, // right edge
        });
        await tester.pump();
        await sendBackGesture('updateBackGestureProgress', <String, dynamic>{
          'touchOffset': <double>[260.0, 430.0],
          'progress': 0.45,
          'swipeEdge': 1,
        });
        await tester.pump();

        // Both top rounded card (with user wallpaper backing) and revealed
        // underlying page are visible.
        expect(find.text('Detail Page'), findsOneWidget);
        expect(find.text('Open Detail'), findsOneWidget);
        expect(find.byType(ClipRRect), findsWidgets);
        expect(
          find.descendant(
            of: find.byType(ClipRRect),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );

        // Canceling the gesture settles cleanly back to Detail Page.
        await sendBackGesture('cancelBackGesture');
        await tester.pumpAndSettle();
        expect(find.text('Detail Page'), findsOneWidget);
        expect(find.text('Open Detail'), findsNothing);
      },
    );
  });
}
