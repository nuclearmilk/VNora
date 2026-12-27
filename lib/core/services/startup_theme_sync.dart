import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Synchronizes VNora's in-app [ThemeMode] preference (`light` / `dark` /
/// `system`) with the Android host window & Android 12+ persistent per-app
/// night mode (`UiModeManager.setApplicationNightMode`), so cold-start launch
/// screens follow the user's in-app day/night setting without flashing.
class StartupThemeSync {
  StartupThemeSync._();

  static const MethodChannel channel = MethodChannel('vnora/startup_theme');

  static String modeToKey(ThemeMode mode) => switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };

  static ThemeMode modeFromKey(String? raw) => switch (raw) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };

  /// Syncs [mode] to Android's native startup theme channel. No-op on non-Android
  /// platforms and safely ignores missing plugin handlers in unit tests.
  static Future<void> syncMode(ThemeMode mode) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod<void>(
        'setThemeMode',
        <String, String>{'mode': modeToKey(mode)},
      );
    } on MissingPluginException {
      // Running in unit tests or without the native handler registered.
    } on PlatformException {
      // Ignore OEM restrictions; Flutter-side placeholder still prevents flashes.
    }
  }

  /// Reads the persisted `theme_mode` key from [prefs] and syncs it to Android.
  static Future<void> syncFromPrefs(SharedPreferences prefs) {
    return syncMode(modeFromKey(prefs.getString('theme_mode')));
  }
}
