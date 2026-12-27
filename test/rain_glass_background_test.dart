import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/widgets/themed_background.dart';

void main() {
  group('BackgroundEffect persistence & migration', () {
    test('migrates legacy theme_aurora_flow=false to BackgroundEffect.none',
        () async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.backgroundEffect, BackgroundEffect.none);
      expect(notifier.state.auroraFlow, isFalse);
    });

    test('persists rainGlass effect, rainIntensity, and rainFog across reloads',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.backgroundEffect, BackgroundEffect.aurora);
      expect(notifier.state.rainIntensity, closeTo(0.62, 0.001));
      expect(notifier.state.rainFog, closeTo(0.48, 0.001));

      await notifier.setBackgroundEffect(BackgroundEffect.rainGlass);
      await notifier.setRainIntensity(0.85);
      await notifier.setRainFog(0.75);

      expect(notifier.state.backgroundEffect, BackgroundEffect.rainGlass);
      expect(notifier.state.auroraFlow, isFalse);
      expect(prefs.getString('theme_background_effect'), 'rainGlass');
      expect(prefs.getBool('theme_aurora_flow'), isFalse);

      // Clamping checks.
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
  });

  group('SettingsPage BackgroundEffect UI', () {
    testWidgets(
        'switches to 雨滴玻璃 and reveals 雨量强度 and 玻璃雾气 sliders cleanly',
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

      // Initially aurora is selected; rain sliders are hidden.
      expect(find.text('雨量强度'), findsNothing);
      expect(find.text('玻璃雾气'), findsNothing);

      // Switch to 雨滴玻璃.
      await tester.ensureVisible(find.text('雨滴玻璃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('雨滴玻璃'));
      await tester.pumpAndSettle();

      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.rainGlass,
      );
      expect(find.text('雨量强度'), findsOneWidget);
      expect(find.text('玻璃雾气'), findsOneWidget);

      // Switch back to 弥散流光; sliders hide again.
      await tester.tap(find.text('弥散流光'));
      await tester.pumpAndSettle();
      expect(
        container.read(themeNotifierProvider).backgroundEffect,
        BackgroundEffect.aurora,
      );
      expect(find.text('雨量强度'), findsNothing);
      expect(find.text('玻璃雾气'), findsNothing);
    });
  });

  group('ThemedBackground Rain Glass rendering', () {
    testWidgets(
        'renders rainGlass mode cleanly and transitions back to none without leaks',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_background_effect': 'rainGlass',
        'theme_rain_intensity': 0.72,
        'theme_rain_fog': 0.55,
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
                    body: Center(child: Text('VNora Rain Test')),
                  ),
                ),
              );
            },
          ),
        ),
      );

      // Pump several animation frames in rainGlass mode.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('VNora Rain Test'), findsOneWidget);

      // Switch to none and ensure ticker disposes cleanly.
      await container
          .read(themeNotifierProvider.notifier)
          .setBackgroundEffect(BackgroundEffect.none);
      await tester.pumpAndSettle();
      expect(find.text('VNora Rain Test'), findsOneWidget);
    });
  });
}
