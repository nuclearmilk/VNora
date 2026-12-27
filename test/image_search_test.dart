import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/vn_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/services/image_search_history_service.dart';
import 'package:vnora/core/services/image_search_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/search/image_search_page.dart';
import 'package:vnora/features/search/search_page.dart';

/// 1x1 transparent PNG bytes valid for [Image.memory] in widget tests.
final Uint8List _samplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this._handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Uint8List bodyBytes,
  ) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final builder = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
    }
    return _handler(options, builder.takeBytes());
  }

  @override
  void close({bool force = false}) {}
}

class _StubVndbClient extends VndbClient {
  _StubVndbClient(this._onPost);

  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic> body,
  ) _onPost;

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) =>
      _onPost(path, body);
}

class _StubImageSearchService extends ImageSearchService {
  _StubImageSearchService(this._onSearch);

  final Future<ImageSearchResult> Function(Uint8List bytes, String filename)
      _onSearch;

  @override
  Future<ImageSearchResult> searchByBytes(
    Uint8List bytes, {
    String filename = 'image.jpg',
    CancelToken? cancelToken,
  }) =>
      _onSearch(bytes, filename);
}

void main() {
  group('ImageSearchService', () {
    test('omits model field and aggregates multi-box results cleanly', () async {
      late RequestOptions capturedOptions;
      late String capturedMultipartBody;

      final dio = Dio(BaseOptions(
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 600,
      ));
      dio.httpClientAdapter = _FakeHttpAdapter((options, bodyBytes) async {
        capturedOptions = options;
        capturedMultipartBody = utf8.decode(bodyBytes, allowMalformed: true);
        return ResponseBody.fromString(
          jsonEncode({
            'code': 0,
            'ai': true,
            'trace_id': 'trace-123',
            'data': [
              {
                'not_confident': true,
                'character': [
                  {'work': 'Work A', 'character': 'Char 1'},
                  {'work': 'Work B', 'character': 'Char 2'},
                ],
              },
              {
                'not_confident': false,
                'character': [
                  {'work': 'Work B', 'character': 'Char 3'},
                  {'work': 'Work B', 'character': 'Char 2'},
                ],
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final service = ImageSearchService(dio: dio);
      final result = await service.searchByBytes(
        _samplePngBytes,
        filename: 'shot.png',
      );

      expect(capturedOptions.uri.toString(), ImageSearchService.apiUrl);
      expect(capturedMultipartBody, contains('name="is_multi"'));
      expect(capturedMultipartBody, contains('name="ai_detect"'));
      expect(capturedMultipartBody, contains('name="file"'));
      // Must NOT hardcode `model` so AnimeTrace always uses its default model.
      expect(capturedMultipartBody, isNot(contains('name="model"')));

      expect(result.aiGenerated, isTrue);
      expect(result.traceId, 'trace-123');
      expect(result.works, hasLength(2));

      // Work B matched 3 times (one confident box) -> sorted first.
      expect(result.works[0].name, 'Work B');
      expect(result.works[0].hitCount, 3);
      expect(result.works[0].confident, isTrue);
      expect(result.works[0].characters, ['Char 2', 'Char 3']);

      // Work A matched once in a not_confident box.
      expect(result.works[1].name, 'Work A');
      expect(result.works[1].hitCount, 1);
      expect(result.works[1].confident, isFalse);
      expect(result.works[1].characters, ['Char 1']);
    });

    test('rejects empty or oversized payloads before making HTTP calls',
        () async {
      var httpCalls = 0;
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((_, __) async {
        httpCalls++;
        return ResponseBody.fromString('{}', 200);
      });
      final service = ImageSearchService(dio: dio);

      await expectLater(
        service.searchByBytes(Uint8List(0)),
        throwsA(
          isA<ImageSearchException>()
              .having((e) => e.kind, 'kind', ImageSearchErrorKind.notImage),
        ),
      );
      await expectLater(
        service.searchByBytes(Uint8List(ImageSearchService.maxImageBytes + 1)),
        throwsA(
          isA<ImageSearchException>()
              .having((e) => e.kind, 'kind', ImageSearchErrorKind.tooLarge),
        ),
      );
      expect(httpCalls, 0);
    });

    test('maps documented and undocumented AnimeTrace error codes accurately',
        () {
      final cases = <(int?, int?, ImageSearchErrorKind)>[
        (17701, 413, ImageSearchErrorKind.tooLarge),
        (17702, 503, ImageSearchErrorKind.busy),
        (17704, 403, ImageSearchErrorKind.maintenance),
        (17705, 400, ImageSearchErrorKind.unsupportedFormat),
        (17708, 400, ImageSearchErrorKind.tooManyCharacters),
        (17724, 500, ImageSearchErrorKind.notImage),
        (17728, 200, ImageSearchErrorKind.usageLimit),
        (17731, 200, ImageSearchErrorKind.serverCrowded),
        (17737, 429, ImageSearchErrorKind.rateLimited),
        (17737, 200, ImageSearchErrorKind.rateLimited),
        (null, 429, ImageSearchErrorKind.rateLimited),
      ];

      for (final (code, status, expectedKind) in cases) {
        expect(
          () => ImageSearchService.parseResponse(
            code != null
                ? jsonEncode({'code': code, 'message': 'err'})
                : 'non-json',
            httpStatus: status,
          ),
          throwsA(
            isA<ImageSearchException>()
                .having((e) => e.kind, 'kind', expectedKind),
          ),
        );
      }
    });
  });

  group('ImageSearchPage & SearchPage integration', () {
    testWidgets('recognizes picked image, matches VNDB, and shows fallback',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final vndbCalls = <Map<String, dynamic>>[];
      final stubVndb = _StubVndbClient((path, body) async {
        vndbCalls.add(body);
        final filters = body['filters']?.toString() ?? '';
        if (filters.contains('Clover Day')) {
          return {
            'more': false,
            'results': [
              {
                'id': 'v13325',
                'title': "Clover Day's",
                'alttitle': "Clover Day's",
                'released': '2014-03-28',
                'rating': 76.5,
                'votecount': 420,
              },
            ],
          };
        }
        return {'more': false, 'results': []};
      });

      final stubSearch = _StubImageSearchService((_, __) async {
        return const ImageSearchResult(
          works: [
            RecognizedWork(
              name: "Clover Day's",
              characters: ['鷹倉杏璃'],
              hitCount: 2,
              confident: true,
            ),
            RecognizedWork(
              name: 'Unmatched Work',
              characters: ['Test Char'],
              hitCount: 1,
              confident: false,
            ),
          ],
          aiGenerated: false,
          traceId: 't-1',
        );
      });

      final navigatedRoutes = <String>[];
      final router = GoRouter(
        initialLocation: '/image-search',
        routes: [
          GoRoute(
            path: '/image-search',
            builder: (context, state) => ImageSearchPage(
              imagePickerOverride: () async => PickedSearchImage(
                bytes: _samplePngBytes,
                filename: 'sample.png',
              ),
            ),
          ),
          GoRoute(
            path: '/vn/:id',
            builder: (context, state) {
              navigatedRoutes.add(state.uri.toString());
              return Scaffold(body: Text('VN ${state.pathParameters['id']}'));
            },
          ),
          GoRoute(
            path: '/quick-search',
            builder: (context, state) {
              navigatedRoutes.add(state.uri.toString());
              return Scaffold(
                body: Text('Search ${state.uri.queryParameters['q']}'),
              );
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            imageSearchServiceProvider.overrideWithValue(stubSearch),
            vnEndpointProvider.overrideWithValue(VnEndpoint(stubVndb)),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );

      expect(find.text('选择图片'), findsOneWidget);
      await tester.tap(find.text('选择图片'));
      await tester.pumpAndSettle();

      expect(vndbCalls, hasLength(2));
      expect(find.text('识别到 2 部可能作品'), findsOneWidget);
      expect(find.text("Clover Day's"), findsWidgets);
      expect(find.text('角色：鷹倉杏璃'), findsOneWidget);
      expect(find.text('置信度较低'), findsOneWidget);
      expect(find.text('在 VNDB 中搜索「Unmatched Work」'), findsOneWidget);

      // Scroll down so the fallback button is inside the 800x600 test viewport.
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('在 VNDB 中搜索「Unmatched Work」'));
      await tester.pumpAndSettle();
      expect(navigatedRoutes.last, contains('/quick-search'));
      expect(find.text('Search Unmatched Work'), findsOneWidget);
    });

    testWidgets('shows rate-limit error and supports retry on existing image',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      var attempts = 0;
      final stubSearch = _StubImageSearchService((_, __) async {
        attempts += 1;
        if (attempts == 1) {
          throw const ImageSearchException(
            kind: ImageSearchErrorKind.rateLimited,
            code: 17737,
            httpStatus: 429,
            message: 'Too many requests',
          );
        }
        return const ImageSearchResult(
          works: [],
          aiGenerated: false,
          traceId: 't-2',
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            imageSearchServiceProvider.overrideWithValue(stubSearch),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: ImageSearchPage(
              imagePickerOverride: () async => PickedSearchImage(
                bytes: _samplePngBytes,
                filename: 'retry.png',
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('选择图片'));
      await tester.pumpAndSettle();

      expect(find.textContaining('请求过于频繁'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.textContaining('未识别到匹配作品'), findsOneWidget);
    });

    testWidgets('SearchPage places image search in AppBar only and handles initialQuery',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final queries = <Map<String, dynamic>>[];
      final stubVndb = _StubVndbClient((path, body) async {
        queries.add(body);
        return {'more': false, 'results': []};
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            vnEndpointProvider.overrideWithValue(VnEndpoint(stubVndb)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SearchPage(initialQuery: 'Steins;Gate'),
          ),
        ),
      );

      // SearchPage's GeminiGlowPill runs a repeating aurora animation, so pump
      // finite frames instead of pumpAndSettle().
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Exactly one image search entry lives in the top-right AppBar.
      expect(find.byIcon(Icons.image_search_rounded), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.image_search_rounded),
        ),
        findsOneWidget,
      );
      expect(queries, isNotEmpty);
      expect(queries.first['filters'].toString(), contains('Steins;Gate'));
    });

    test('ImageSearchHistoryNotifier persists image file, reloads, and cleans up',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('vnora_img_hist_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final notifier = ImageSearchHistoryNotifier(
        prefs,
        directoryResolver: () async => tempDir,
      );

      final entry = await notifier.record(
        imageBytes: _samplePngBytes,
        filename: 'shot.png',
        result: const ImageSearchResult(
          works: [
            RecognizedWork(
              name: "Clover Day's",
              characters: ['鷹倉杏璃'],
              hitCount: 1,
              confident: true,
            ),
          ],
          aiGenerated: false,
          traceId: 't-hist',
        ),
        matchedWorks: const [
          (
            work: RecognizedWork(
              name: "Clover Day's",
              characters: ['鷹倉杏璃'],
              hitCount: 1,
              confident: true,
            ),
            vns: [],
          ),
        ],
      );

      expect(notifier.state, hasLength(1));
      expect(File(entry.imagePath).existsSync(), isTrue);

      // Reload from SharedPreferences in a fresh notifier.
      final reloaded = ImageSearchHistoryNotifier(
        prefs,
        directoryResolver: () async => tempDir,
      );
      expect(reloaded.state, hasLength(1));
      expect(reloaded.state.first.works.first.name, "Clover Day's");
      final restoredBytes =
          await ImageSearchHistoryNotifier.readImageBytes(reloaded.state.first);
      expect(restoredBytes, _samplePngBytes);

      // Removing entry deletes the saved image file.
      await reloaded.remove(entry.id);
      expect(reloaded.state, isEmpty);
      expect(File(entry.imagePath).existsSync(), isFalse);
    });

    testWidgets('saves recognition to history and restores it from history sheet',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final historyNotifier = ImageSearchHistoryNotifier(
        prefs,
        // Throw synchronously so record() uses the metadata-only fallback
        // without blocking FakeAsync on real dart:io file handles.
        directoryResolver: () => Future.error(StateError('memory-only')),
      );

      final stubVndb = _StubVndbClient((path, body) async {
        return {
          'more': false,
          'results': [
            {
              'id': 'v13325',
              'title': "Clover Day's",
              'alttitle': "Clover Day's",
              'released': '2014-03-28',
              'rating': 76.5,
            },
          ],
        };
      });

      final stubSearch = _StubImageSearchService((_, __) async {
        return const ImageSearchResult(
          works: [
            RecognizedWork(
              name: "Clover Day's",
              characters: ['鷹倉杏璃'],
              hitCount: 1,
              confident: true,
            ),
          ],
          aiGenerated: false,
          traceId: 't-hist',
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            imageSearchHistoryProvider.overrideWith((_) => historyNotifier),
            imageSearchServiceProvider.overrideWithValue(stubSearch),
            vnEndpointProvider.overrideWithValue(VnEndpoint(stubVndb)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: ImageSearchPage(
              imagePickerOverride: () async => PickedSearchImage(
                bytes: _samplePngBytes,
                filename: 'hist.png',
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('选择图片'));
      await tester.pumpAndSettle();

      // Recognition was automatically persisted, and no red badge is shown on
      // the top-right history icon.
      expect(historyNotifier.state, hasLength(1));
      expect(find.byType(Badge), findsNothing);

      // Clear current view, then reopen from top-right History icon.
      await tester.tap(find.text('清除'));
      await tester.pumpAndSettle();
      expect(find.text('选择图片'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.history_rounded));
      await tester.pumpAndSettle();
      expect(find.text('识图历史'), findsOneWidget);
      expect(find.text("Clover Day's"), findsOneWidget);

      await tester.tap(find.text("Clover Day's"));
      await tester.pumpAndSettle();

      expect(find.textContaining('历史记录'), findsOneWidget);
      expect(find.text('角色：鷹倉杏璃'), findsOneWidget);
      expect(find.text("Clover Day's"), findsWidgets);
    });
  });
}
