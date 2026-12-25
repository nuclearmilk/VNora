import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/translation_service.dart';
import 'package:vnora/core/services/update_checker.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/settings/settings_page.dart';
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

void main() {
  group('Multi-engine TranslationService', () {
    test('uses tight Google timeouts (5s connect/send, 10s receive)', () {
      final service = TranslationService();
      expect(service.googleDio.options.connectTimeout, const Duration(seconds: 5));
      expect(service.googleDio.options.sendTimeout, const Duration(seconds: 5));
      expect(service.googleDio.options.receiveTimeout, const Duration(seconds: 10));
      service.close();
    });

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
      expect(res.succeeded, isTrue);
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
      expect(cached.succeeded, isTrue);
      expect(cached.text, '第一段译文。\n\n第二段译文。');
      expect(cached.engine, TranslationEngine.google);
      expect(freshGoogleAdapter.calls, 0);
      restartedService.close();
    });

    test('falls back Google 429 -> Edge translatetext (string array, no auth) -> MyMemory',
        () async {
      final googleAdapter = _ScriptedHttpAdapter((options, call) async {
        return _plainResponse('rate limited', status: 429);
      });

      var failEdge = false;
      final edgeAdapter = _ScriptedHttpAdapter((options, call) async {
        expect(options.method, 'POST');
        expect(options.uri.host, 'edge.microsoft.com');
        expect(options.uri.path, '/translate/translatetext');
        expect(options.headers.containsKey('Authorization'), isFalse);
        expect(options.queryParameters['to'], 'zh-Hans');
        // Body must be a JSON string array ["..."], not [{"Text": "..."}].
        expect(options.data, isA<List<dynamic>>());
        final bodyList = options.data as List<dynamic>;
        expect(bodyList, hasLength(1));
        expect(bodyList.first, isA<String>());

        if (failEdge) {
          return _plainResponse('edge limited', status: 429);
        }
        // Real Edge endpoint returns text/plain containing JSON array.
        return _plainResponse(
          jsonEncode([
            {
              'translations': [
                {'text': '微软译文结果', 'to': 'zh-Hans'},
              ],
            },
          ]),
        );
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

      // 1. Google returns 429 -> falls back directly to auth-free Edge translatetext.
      final first = await service.translateWithMeta('A dark mystery story.');
      expect(first.succeeded, isTrue);
      expect(first.text, '微软译文结果');
      expect(first.engine, TranslationEngine.microsoft);
      expect(first.sourceLabel, 'Microsoft 翻译');
      expect(googleAdapter.calls, 1);
      expect(edgeAdapter.calls, 1);
      expect(edgeAdapter.requests.first.queryParameters['from'], 'en');

      // 2. While Google is in cooldown, explicit sourceLang='auto' omits `from` on Edge.
      final second = await service.translateWithMeta(
        'Another VN review.',
        sourceLang: 'auto',
      );
      expect(second.succeeded, isTrue);
      expect(second.engine, TranslationEngine.microsoft);
      expect(googleAdapter.calls, 1); // still 1 (cooldown active)
      expect(edgeAdapter.calls, 2);
      expect(edgeAdapter.requests[1].queryParameters.containsKey('from'), isFalse);
      expect(edgeAdapter.requests[1].queryParameters['to'], 'zh-Hans');

      // 3. When Edge also fails, falls back cleanly to MyMemory.
      failEdge = true;
      final third = await service.translateWithMeta('Third fallback test.');
      expect(third.succeeded, isTrue);
      expect(third.text, '兜底 MyMemory 译文');
      expect(third.engine, TranslationEngine.mymemory);
      expect(myMemoryAdapter.calls, 1);

      service.close();
    });

    test('rejects partial MyMemory chunk failure without returning mixed text or caching',
        () async {
      final para1 = 'A' * 300;
      final para2 = 'B' * 300;
      final twoChunks = '$para1\n\n$para2';

      var failSecondChunk = true;
      final myMemoryAdapter = _ScriptedHttpAdapter((options, call) async {
        final q = options.queryParameters['q']?.toString() ?? '';
        if (q.startsWith('B') && failSecondChunk) {
          return _jsonResponse({
            'responseStatus': 200,
            'quotaFinished': true,
            'responseData': {
              'translatedText': 'MYMEMORY WARNING: QUOTA EXCEEDED',
            },
          });
        }
        return _jsonResponse({
          'responseStatus': 200,
          'responseData': {'translatedText': q.startsWith('A') ? '第一段' : '第二段'},
        });
      });

      final service = TranslationService(
        dio: Dio(BaseOptions(baseUrl: 'https://api.mymemory.translated.net'))
          ..httpClientAdapter = myMemoryAdapter,
        googleDio: Dio()..httpClientAdapter = _ScriptedHttpAdapter((_, __) async => _plainResponse('err', status: 500)),
        edgeDio: Dio()..httpClientAdapter = _ScriptedHttpAdapter((_, __) async => _plainResponse('err', status: 500)),
        engineResolver: () => TranslationEngine.mymemory,
      );

      // Partial chunk failure must fail the whole translation (not return mixed text) and not cache.
      final failedRes = await service.translateWithMeta(twoChunks);
      expect(failedRes.succeeded, isFalse);
      expect(failedRes.engine, isNull);
      expect(failedRes.sourceLabel, isNull);
      expect(failedRes.text, twoChunks);

      // Once all chunks succeed, retry must hit network (not cached) and return complete translation.
      failSecondChunk = false;
      final okRes = await service.translateWithMeta(twoChunks);
      expect(okRes.succeeded, isTrue);
      expect(okRes.engine, TranslationEngine.mymemory);
      expect(okRes.text, '第一段\n\n第二段');

      service.close();
    });

    test('marks translation failed (engine == null, sourceLabel == null) when all engines fail',
        () async {
      final failAdapter = _ScriptedHttpAdapter((_, __) async {
        return _plainResponse('service unavailable', status: 503);
      });

      final service = TranslationService(
        dio: Dio(BaseOptions(baseUrl: 'https://api.mymemory.translated.net'))
          ..httpClientAdapter = failAdapter,
        googleDio: Dio(BaseOptions(baseUrl: 'https://translate.googleapis.com'))
          ..httpClientAdapter = failAdapter,
        edgeDio: Dio()..httpClientAdapter = failAdapter,
        engineResolver: () => TranslationEngine.auto,
      );

      final result = await service.translateWithMeta('Untranslatable right now.');
      expect(result.succeeded, isFalse);
      expect(result.engine, isNull);
      expect(result.sourceLabel, isNull);
      expect(result.text, 'Untranslatable right now.');

      final descRes = await service.translateVnDescription(
        'v999999',
        'Untranslatable description.',
        useHumanTranslation: false,
      );
      expect(descRes.succeeded, isFalse);
      expect(descRes.humanTranslated, isFalse);
      expect(descRes.engine, isNull);
      expect(descRes.sourceLabel, isNull);

      // Failed result must not be cached — calling again retries the chain.
      final callsBeforeRetry = failAdapter.calls;
      await service.translateWithMeta('Untranslatable right now.');
      expect(failAdapter.calls, greaterThan(callsBeforeRetry));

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
      expect(res.succeeded, isTrue);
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

      // 62 * 2.5 = 155 <= 180 single-column cap, height = 88 * 2.5 = 220.
      final iconFinder = find.byIcon(Icons.image_outlined);
      final container = tester.widget<Container>(
        find.ancestor(of: iconFinder, matching: find.byType(Container)).first,
      );
      expect(container.constraints?.maxWidth, closeTo(155.0, 0.1));
      expect(container.constraints?.maxHeight, closeTo(220.0, 0.1));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'SettingsPage shows compact translation engine tile and bottom sheet picker on narrow phone',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appVersionProvider.overrideWith((_) async => '2.3.0'),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(seedColor: const Color(0xFFFF85B3)),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll down to the Language / Machine Translation Engine section.
      final engineTile = find.widgetWithText(ListTile, '机翻引擎');
      await tester.scrollUntilVisible(
        engineTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(engineTile, findsOneWidget);
      expect(find.byType(DropdownButton<TranslationEngine>), findsNothing);
      expect(
        find.descendant(of: engineTile, matching: find.text('自动')),
        findsOneWidget,
      );

      // Trailing indicator must remain compact so the title/subtitle have room.
      final trailingRow = find.descendant(
        of: engineTile,
        matching: find.byType(Row),
      );
      expect(tester.getSize(trailingRow).width, lessThan(90));

      // Tap tile to open the bottom sheet picker and switch to Microsoft.
      await tester.tap(engineTile);
      await tester.pumpAndSettle();

      expect(find.text('选择机翻引擎'), findsOneWidget);
      for (final engine in TranslationEngine.values) {
        expect(find.text(engine.label), findsOneWidget);
      }

      await tester.tap(find.text('Microsoft 翻译'));
      await tester.pumpAndSettle();

      expect(find.text('选择机翻引擎'), findsNothing);
      expect(
        find.descendant(of: engineTile, matching: find.text('Microsoft')),
        findsOneWidget,
      );
      expect(prefs.getString('translation_engine'), 'microsoft');
      expect(tester.takeException(), isNull);
    });
  });
}
