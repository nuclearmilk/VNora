import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/translation_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/widgets/vn_card.dart';

class _ScriptedHttpAdapter implements HttpClientAdapter {
  _ScriptedHttpAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options, int callCount)
      _handler;

  int calls = 0;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    requests.add(options);
    return _handler(options, calls);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object data, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: const {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

ResponseBody _plainResponse(String text, {int status = 200}) {
  return ResponseBody.fromString(
    text,
    status,
    headers: const {
      Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
    },
  );
}

String _makeFakeJwt(int expEpochSeconds) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
  final payload = base64Url.encode(utf8.encode('{"exp":$expEpochSeconds}'));
  return '$header.$payload.sig';
}

void main() {
  group('Multi-engine TranslationService', () {
    test('uses Google POST primary, preserves paragraphs, and caches to disk across restarts',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      SwrFileStore.cacheDir = null;

      final googleAdapter = _ScriptedHttpAdapter((options, call) async {
        expect(options.method, 'POST');
        expect(options.path, '/translate_a/single');
        expect(options.queryParameters['client'], 'gtx');
        expect(options.queryParameters['tl'], 'zh-CN');
        return _jsonResponse([
          [
            ['第一段译文。\n\n', 'First paragraph.\n\n', null, null, 10],
            ['第二段译文。', 'Second paragraph.', null, null, 10],
          ],
          null,
          'en',
        ]);
      });

      final googleDio = Dio(
        BaseOptions(baseUrl: 'https://translate.googleapis.com'),
      )..httpClientAdapter = googleAdapter;
      final edgeDio = Dio()
        ..httpClientAdapter = _ScriptedHttpAdapter((_, __) async {
          fail('Edge should not be called when Google succeeds');
        });
      final myMemoryDio = Dio(
        BaseOptions(baseUrl: 'https://api.mymemory.translated.net'),
      )..httpClientAdapter = _ScriptedHttpAdapter((_, __) async {
          fail('MyMemory should not be called when Google succeeds');
        });

      final service = TranslationService(
        dio: myMemoryDio,
        googleDio: googleDio,
        edgeDio: edgeDio,
        prefs: prefs,
        engineResolver: () => TranslationEngine.auto,
      );

      final res = await service.translateWithMeta(
        'First paragraph.\n\nSecond paragraph.',
      );
      expect(res.text, '第一段译文。\n\n第二段译文。');
      expect(res.engine, TranslationEngine.google);
      expect(res.sourceLabel, 'Google 翻译');
      expect(googleAdapter.calls, 1);

      // Wait for debounced disk cache write.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      service.close();

      // A brand-new service instance must hit the persisted disk cache with 0 HTTP calls.
      final freshGoogleAdapter = _ScriptedHttpAdapter((_, __) async {
        fail('Persisted cache should avoid network call after restart');
      });
      final restartedService = TranslationService(
        dio: Dio()..httpClientAdapter = freshGoogleAdapter,
        googleDio: Dio(BaseOptions(baseUrl: 'https://translate.googleapis.com'))
          ..httpClientAdapter = freshGoogleAdapter,
        edgeDio: Dio()..httpClientAdapter = freshGoogleAdapter,
        prefs: prefs,
        engineResolver: () => TranslationEngine.auto,
      );

      final cached = await restartedService.translateWithMeta(
        'First paragraph.\n\nSecond paragraph.',
      );
      expect(cached.text, '第一段译文。\n\n第二段译文。');
      expect(cached.engine, TranslationEngine.google);
      expect(freshGoogleAdapter.calls, 0);
      restartedService.close();
    });

    test('falls back Google 429 -> Microsoft Edge (with JWT reuse & 401 refresh) -> MyMemory',
        () async {
      final googleAdapter = _ScriptedHttpAdapter((options, call) async {
        return _plainResponse('rate limited', status: 429);
      });

      var edgeAuthCalls = 0;
      var edgeTranslateCalls = 0;
      var failEdgeCompletely = false;
      final futureExp =
          DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch ~/
              1000;

      final edgeAdapter = _ScriptedHttpAdapter((options, call) async {
        if (options.path.contains('/translate/auth')) {
          edgeAuthCalls++;
          return _plainResponse(_makeFakeJwt(futureExp));
        }
        edgeTranslateCalls++;
        if (failEdgeCompletely) {
          return _plainResponse('edge limited', status: 429);
        }
        // First translate attempt simulates expired token (401), retry succeeds.
        if (edgeTranslateCalls == 1) {
          return _plainResponse('unauthorized', status: 401);
        }
        expect(options.queryParameters['profanityAction'], 'NoAction');
        expect(options.queryParameters['to'], 'zh-Hans');
        return _jsonResponse([
          {
            'translations': [
              {'text': '微软译文结果', 'to': 'zh-Hans'},
            ],
          },
        ]);
      });

      final myMemoryAdapter = _ScriptedHttpAdapter((options, call) async {
        return _jsonResponse({
          'responseStatus': 200,
          'responseData': {'translatedText': '兜底 MyMemory 译文'},
        });
      });

      final service = TranslationService(
        dio: Dio(BaseOptions(baseUrl: 'https://api.mymemory.translated.net'))
          ..httpClientAdapter = myMemoryAdapter,
        googleDio: Dio(BaseOptions(baseUrl: 'https://translate.googleapis.com'))
          ..httpClientAdapter = googleAdapter,
        edgeDio: Dio()..httpClientAdapter = edgeAdapter,
        engineResolver: () => TranslationEngine.auto,
      );

      // 1. Google returns 429 -> falls back to Edge -> 401 refreshes token -> succeeds!
      final first = await service.translateWithMeta('A dark mystery story.');
      expect(first.text, '微软译文结果');
      expect(first.engine, TranslationEngine.microsoft);
      expect(first.sourceLabel, 'Microsoft 翻译');
      expect(googleAdapter.calls, 1);
      expect(edgeAuthCalls, 2); // initial fetch + 401 refresh
      expect(edgeTranslateCalls, 2);

      // 2. While Google is in cooldown, next call skips Google and reuses cached Edge JWT!
      final second = await service.translateWithMeta('Another VN review.');
      expect(second.engine, TranslationEngine.microsoft);
      expect(googleAdapter.calls, 1); // still 1 (cooldown active)
      expect(edgeAuthCalls, 2); // reused cached JWT!

      // 3. When Edge also fails, falls back cleanly to MyMemory!
      failEdgeCompletely = true;
      final third = await service.translateWithMeta('Third fallback test.');
      expect(third.text, '兜底 MyMemory 译文');
      expect(third.engine, TranslationEngine.mymemory);
      expect(myMemoryAdapter.calls, 1);

      service.close();
    });

    test('auto-detects Japanese kana text and sends sl=ja to Google', () async {
      final googleAdapter = _ScriptedHttpAdapter((options, call) async {
        expect(options.queryParameters['sl'], 'ja');
        return _jsonResponse([
          [
            ['这是一段日语简介。', 'これは日本語の説明文です。', null, null, 10],
          ],
          null,
          'ja',
        ]);
      });

      final service = TranslationService(
        dio: Dio()..httpClientAdapter = googleAdapter,
        googleDio: Dio(BaseOptions(baseUrl: 'https://translate.googleapis.com'))
          ..httpClientAdapter = googleAdapter,
        edgeDio: Dio()..httpClientAdapter = googleAdapter,
        engineResolver: () => TranslationEngine.google,
      );

      final res = await service.translateWithMeta('これは日本語の説明文です。');
      expect(res.text, '这是一段日语简介。');
      expect(res.engine, TranslationEngine.google);
      service.close();
    });
  });

  group('ThemeNotifier translationEngine & 250% cover scale', () {
    test('persists translationEngine and supports up to 250% cover scale',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.translationEngine, TranslationEngine.auto);

      await notifier.setTranslationEngine(TranslationEngine.microsoft);
      expect(notifier.state.translationEngine, TranslationEngine.microsoft);

      await notifier.setEnableCustomCoverSize(true);
      await notifier.setCoverSizeScale(2.5);
      expect(notifier.state.coverSizeScale, 2.5);
      expect(notifier.state.effectiveCoverScale, 2.5);

      await notifier.setCoverSizeScale(3.2);
      expect(notifier.state.coverSizeScale, 2.5);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.translationEngine, TranslationEngine.microsoft);
      expect(reloaded.state.coverSizeScale, 2.5);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets('VnCard renders cleanly at 250% cover scale on tablet width',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'enable_custom_cover_size': true,
        'cover_size_scale': 2.5,
      });
      final prefs = await SharedPreferences.getInstance();

      const vn = Vn(
        id: 'v17',
        title: 'Ever17 -the out of infinity-',
        released: '2002-08-29',
        rating: 86.2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const Scaffold(
              body: SizedBox(
                width: 600,
                child: VnCard(vn: vn),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 62 * 2.5 = 155 <= 600 * 0.42 (252), height = 88 * 2.5 = 220.
      final iconFinder = find.byIcon(Icons.image_outlined);
      final container = tester.widget<Container>(
        find.ancestor(of: iconFinder, matching: find.byType(Container)).first,
      );
      expect(container.constraints?.maxWidth, closeTo(155.0, 0.1));
      expect(container.constraints?.maxHeight, closeTo(220.0, 0.1));
      expect(tester.takeException(), isNull);
    });
  });
}
