import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/startup_theme_sync.dart';
import 'package:vnora/core/theme/app_backgrounds.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/main.dart' show precacheStartupWallpaper;
import 'package:vnora/widgets/themed_background.dart';

/// Minimal valid 1x1 PNG so `FileImage` decodes cleanly in widget tests.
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

/// Deterministic async [ImageProvider] that stays at `frame == null` until
/// [completeWith] is invoked, allowing exact frame-by-frame inspection of the
/// placeholder and fade-in transition under `FakeAsync`.
class _DeferredTestImageProvider extends ImageProvider<_DeferredTestImageProvider> {
  final _completer = _ManualImageStreamCompleter();

  void completeWith(ui.Image image) {
    _completer.emit(ImageInfo(image: image));
  }

  @override
  Future<_DeferredTestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_DeferredTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _DeferredTestImageProvider key,
    ImageDecoderCallback decode,
  ) =>
      _completer;
}

class _ManualImageStreamCompleter extends ImageStreamCompleter {
  void emit(ImageInfo info) => setImage(info);
}

Future<ui.Image> _createSolidUiImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 4, 4),
    Paint()..color = const Color(0xFFEC4899),
  );
  return recorder.endRecording().toImage(4, 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StartupThemeSync & in-app ThemeMode loading color', () {
    test('resolveStartupBackdropColor strictly follows in-app ThemeMode', () {
      // App set to Light (day mode): always pure white regardless of OS mode.
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.light,
          Brightness.light,
        ),
        Colors.white,
      );
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.light,
          Brightness.dark,
        ),
        Colors.white,
      );

      // App set to Dark (night mode): always pure black regardless of OS mode.
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.dark,
          Brightness.light,
        ),
        Colors.black,
      );
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.dark,
          Brightness.dark,
        ),
        Colors.black,
      );

      // App set to System: follows OS brightness.
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.system,
          Brightness.light,
        ),
        Colors.white,
      );
      expect(
        ThemedBackground.resolveStartupBackdropColor(
          ThemeMode.system,
          Brightness.dark,
        ),
        Colors.black,
      );
    });

    test('ThemeNotifier.setMode notifies Android startup_theme channel',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final recordedModes = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(StartupThemeSync.channel, (call) async {
        if (call.method == 'setThemeMode') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          recordedModes.add(args['mode'] as String);
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(StartupThemeSync.channel, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      await notifier.setMode(ThemeMode.dark);
      await notifier.setMode(ThemeMode.light);
      await notifier.setMode(ThemeMode.system);

      expect(recordedModes, ['dark', 'light', 'system']);

      await StartupThemeSync.syncFromPrefs(prefs);
      expect(recordedModes.last, 'system');
    });
  });

  group('ThemedBackground cold-start custom wallpaper loading', () {
    late Directory tempDir;

    setUp(() {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      tempDir = Directory.systemTemp.createTempSync('vnora_startup_test_');
    });

    tearDown(() {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    File writeSampleWallpaper(String name) {
      final f = File('${tempDir.path}/$name');
      f.writeAsBytesSync(_tinyPng);
      return f;
    }

    bool hasColoredBox(WidgetTester tester, Color color) => tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .any((box) => box.color == color);

    testWidgets(
        'day mode keeps pure white placeholder while decoding and keeps white underneath async fade (no black flash even when OS is dark)',
        (tester) async {
      final provider = _DeferredTestImageProvider();
      late ui.Image decodedImage;
      await tester.runAsync(() async {
        decodedImage = await _createSolidUiImage();
      });

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': '/virtual/day_wallpaper.png',
        'theme_mode': 'light',
        'theme_aurora_flow': false,
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.forBackground(
              AppBackgrounds.custom('/virtual/day_wallpaper.png'),
            ),
            home: ThemedBackground(
              debugWallpaperProvider: provider,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      // Frame 1 (frame == null): pure white placeholder, NO dark scrim yet.
      expect(hasColoredBox(tester, Colors.white), isTrue);
      expect(
        hasColoredBox(tester, Colors.black.withValues(alpha: 0.36)),
        isFalse,
      );

      // Complete async image decode -> transition begins at opacity 0.0.
      provider.completeWith(decodedImage);
      await tester.pump();

      // Pure white MUST stay directly underneath Opacity(0.0 -> 1.0) so dark
      // canvasBase (#060A12) NEVER flashes through!
      expect(hasColoredBox(tester, Colors.white), isTrue);
      expect(find.byType(Opacity), findsOneWidget);
      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        closeTo(0.0, 1e-6),
      );
      expect(
        hasColoredBox(tester, Colors.black.withValues(alpha: 0.36)),
        isTrue,
      );

      // Mid-fade & completion.
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        inExclusiveRange(0.0, 1.0),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        closeTo(1.0, 1e-6),
      );
    });

    testWidgets(
        'night mode keeps pure black placeholder while decoding and during fade even when OS is light',
        (tester) async {
      final provider = _DeferredTestImageProvider();
      late ui.Image decodedImage;
      await tester.runAsync(() async {
        decodedImage = await _createSolidUiImage();
      });

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': '/virtual/night_wallpaper.png',
        'theme_mode': 'dark',
        'theme_aurora_flow': false,
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.forBackground(
              AppBackgrounds.custom('/virtual/night_wallpaper.png'),
            ),
            home: ThemedBackground(
              debugWallpaperProvider: provider,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      // Frame 1: pure black placeholder, zero white flash.
      expect(hasColoredBox(tester, Colors.black), isTrue);
      expect(hasColoredBox(tester, Colors.white), isFalse);

      provider.completeWith(decodedImage);
      await tester.pump();
      expect(hasColoredBox(tester, Colors.black), isTrue);
      expect(hasColoredBox(tester, Colors.white), isFalse);
      expect(find.byType(Opacity), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets(
        'precacheStartupWallpaper warms FileImage so Frame 1 renders wallpaper synchronously with zero placeholder/fade flash',
        (tester) async {
      final wallpaper = writeSampleWallpaper('predecoded.png');

      SharedPreferences.setMockInitialValues({
        'theme_background': 'custom',
        'theme_custom_bg_path': wallpaper.path,
        'theme_mode': 'light',
        'theme_aurora_flow': false,
      });
      final prefs = await SharedPreferences.getInstance();

      // Simulate main() warming the wallpaper before runApp().
      await tester.runAsync(() => precacheStartupWallpaper(prefs));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.forBackground(
              AppBackgrounds.custom(wallpaper.path),
            ),
            home: const ThemedBackground(child: SizedBox.expand()),
          ),
        ),
      );

      // Frame 1 hits ImageCache synchronously: wallpaper + scrim are already
      // painted at full opacity with NO placeholder box and NO Opacity fade!
      expect(hasColoredBox(tester, Colors.white), isFalse);
      expect(find.byType(Opacity), findsNothing);
      expect(
        hasColoredBox(tester, Colors.black.withValues(alpha: 0.36)),
        isTrue,
      );
    });
  });
}
