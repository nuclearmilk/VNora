import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/widgets/themed_background.dart';

/// Regression test for the cold-start black flash: with a custom
/// background (classified dark, so the canvas base is near-black),
/// the placeholder shown while the wallpaper decodes must follow the
/// system brightness — white in system light mode, black in system
/// dark mode — matching the Android launch screen, with no black
/// scrim painted before the first wallpaper frame.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpBackground(
    WidgetTester tester, {
    required Brightness systemBrightness,
  }) async {
    tester.platformDispatcher.platformBrightnessTestValue = systemBrightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({
      'theme_background': 'custom',
      'theme_custom_bg_path': '/nonexistent/wallpaper.jpg',
      'theme_mode': 'light',
      'theme_aurora_flow': false,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: AppTheme.dark(seedColor: const Color(0xFF325064)),
          home: const ThemedBackground(child: SizedBox.expand()),
        ),
      ),
    );
    // First frame only: the wallpaper file has not decoded (and does
    // not exist), so the placeholder must be what is on screen.
    await tester.pump();
  }

  bool hasColoredBox(WidgetTester tester, Color color) => tester
      .widgetList<ColoredBox>(find.byType(ColoredBox))
      .any((box) => box.color == color);

  testWidgets('custom wallpaper placeholder is white in system light mode',
      (tester) async {
    await pumpBackground(tester, systemBrightness: Brightness.light);
    expect(hasColoredBox(tester, Colors.white), isTrue);
    expect(
      hasColoredBox(tester, Colors.black.withValues(alpha: 0.36)),
      isFalse,
      reason: 'black scrim must not paint before the wallpaper frame',
    );
  });

  testWidgets('custom wallpaper placeholder is black in system dark mode',
      (tester) async {
    await pumpBackground(tester, systemBrightness: Brightness.dark);
    expect(hasColoredBox(tester, Colors.black), isTrue);
    expect(hasColoredBox(tester, Colors.white), isFalse);
  });
}
