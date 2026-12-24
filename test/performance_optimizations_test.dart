import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/character_endpoint.dart';
import 'package:vnora/core/api/endpoints/list_endpoint.dart';
import 'package:vnora/core/api/endpoints/tag_endpoint.dart';
import 'package:vnora/core/api/endpoints/user_endpoint.dart';
import 'package:vnora/core/api/endpoints/vn_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/constants/app_constants.dart';
import 'package:vnora/core/i18n/vndb_zh.dart';
import 'package:vnora/core/models/character.dart';
import 'package:vnora/core/models/image_ref.dart';
import 'package:vnora/core/models/list_entry.dart';
import 'package:vnora/core/models/user_info.dart';
import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/models/vndb_export_data.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/detail_providers.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/services/friend_service.dart';
import 'package:vnora/core/services/local_list_service.dart';
import 'package:vnora/core/services/translation_service.dart';
import 'package:vnora/core/services/vndb_web_data_service.dart';
import 'package:vnora/core/services/vndb_xml_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/characters/character_detail_page.dart';
import 'package:vnora/features/characters/character_list_page.dart';
import 'package:vnora/features/tags/tag_detail_page.dart';
import 'package:vnora/features/vn_detail/vn_reviews_tab.dart';
import 'package:vnora/widgets/glass_surface.dart';
import 'package:vnora/widgets/nsf_image.dart';
import 'package:vnora/widgets/vndb_rich_text.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options, int callCount)
      _handler;

  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    return _handler(options, calls);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(
  Object data, {
  int status = 200,
  Map<String, List<String>>? extraHeaders,
}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ...?extraHeaders,
    },
  );
}

class _CapturingVndbClient extends VndbClient {
  _CapturingVndbClient(this._onPost);

  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic> body,
  ) _onPost;

  final List<({String path, Map<String, dynamic> body})> posts = [];

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    posts.add((path: path, body: body));
    return _onPost(path, body);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VndbClient networking optimizations', () {
    test('coalesces identical concurrent read POST requests', () async {
      final gate = Completer<void>();
      final adapter = _ScriptedAdapter((options, call) async {
        await gate.future;
        return _jsonBody({
          'results': [
            {'id': 'v17', 'title': 'Ever17'},
          ],
          'more': false,
        });
      });
      final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
        ..httpClientAdapter = adapter;
      final client = VndbClient(dio: dio);

      final f1 = client.post('/vn', body: {
        'filters': ['id', '=', 'v17'],
        'fields': 'title',
      });
      final f2 = client.post('/vn', body: {
        'filters': ['id', '=', 'v17'],
        'fields': 'title',
      });

      gate.complete();
      final results = await Future.wait([f1, f2]);
      expect(adapter.calls, 1);
      expect(results[0]['results'], hasLength(1));
      expect(results[1]['results'], hasLength(1));
    });

    test('429 without Retry-After throws immediately without blind retries and sets cooldown',
        () async {
      final adapter = _ScriptedAdapter((options, call) async {
        return _jsonBody({'message': 'Too many requests'}, status: 429);
      });
      final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
        ..httpClientAdapter = adapter;
      final client = VndbClient(dio: dio);

      await expectLater(
        client.get('/stats'),
        throwsA(
          isA<VndbApiException>().having((e) => e.isThrottled, 'isThrottled', true),
        ),
      );
      expect(adapter.calls, 1);
      expect(client.nextAvailableSlotDelay(), greaterThan(Duration.zero));
    });

    test('pre-cancelled token skips network adapter without consuming quota', () async {
      final adapter = _ScriptedAdapter((options, call) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'offline',
        );
      });
      final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
        ..httpClientAdapter = adapter;
      final client = VndbClient(dio: dio);

      final token = CancelToken()..cancel('abort');
      await expectLater(
        client.get('/stats', cancelToken: token),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.cancel),
        ),
      );
      expect(adapter.calls, 0);
      expect(client.nextAvailableSlotDelay(), isNull);
    });
  });

  group('SwrNotifier TTL & diff skip', () {
    test('skips initial network fetch when cache is fresh within staleAfter',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      SwrFileStore.cacheDir = null;

      await SwrFileStore.writeAsync(
        'test_swr_ttl',
        jsonEncode({'v': 42}),
        prefs,
      );
      await prefs.setInt(
        'test_swr_ttl_ts',
        DateTime.now().millisecondsSinceEpoch,
      );

      var fetchCalls = 0;
      final notifier = SwrNotifier<int>(
        prefs: prefs,
        cacheKey: 'test_swr_ttl',
        staleAfter: const Duration(minutes: 15),
        fetcher: () async {
          fetchCalls++;
          return {'v': 99};
        },
        parser: (j) => j['v'] as int,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.valueOrNull, 42);
      expect(fetchCalls, 0);

      // Unchanged payload on forced refresh does not emit duplicate state notification.
      final notifierSame = SwrNotifier<int>(
        prefs: prefs,
        cacheKey: 'test_swr_ttl',
        staleAfter: const Duration(minutes: 15),
        fetcher: () async => {'v': 42},
        parser: (j) => j['v'] as int,
      );
      var sameNotifications = 0;
      final removeSame = notifierSame.addListener(
        (_) => sameNotifications++,
        fireImmediately: false,
      );
      await notifierSame.refresh(force: true);
      expect(sameNotifications, 0);

      removeSame();
      notifier.dispose();
      notifierSame.dispose();
    });
  });

  group('VndbZh flat search index', () {
    test('ranks exact/prefix Chinese tag and trait hits cleanly', () {
      final tagIds = VndbZh.searchTagIdsByZh('傲娇', limit: 10);
      expect(tagIds, isNotEmpty);
      expect(VndbZh.tag(tagIds.first), contains('傲娇'));

      final traitIds = VndbZh.searchTraitIdsByZh('红发', limit: 10);
      expect(traitIds, isNotEmpty);

      // Second call hits LRU cache and returns identical order.
      expect(VndbZh.searchTagIdsByZh('傲娇', limit: 10), equals(tagIds));
    });
  });

  group('FriendsState O(1) index & incremental sync', () {
    test('preserves cached vnIndex & rosterSummaries across syncingFriendIds updates',
        () {
      const friend = FollowedFriend(
        id: 'u2',
        username: 'Yorhel',
        addedAt: 1000,
      );
      const playingEntry = UlistEntry(
        id: 'v17',
        vote: 90,
        lastmod: 2000,
        labels: [UlistLabel(id: AppConstants.labelPlaying, label: 'Playing')],
        vn: Vn(id: 'v17', title: 'Ever17'),
      );
      const finishedEntry = UlistEntry(
        id: 'v11',
        vote: 80,
        lastmod: 3000,
        labels: [UlistLabel(id: AppConstants.labelFinished, label: 'Finished')],
        vn: Vn(id: 'v11', title: 'Clannad'),
      );

      final state = FriendsState(
        friends: [friend],
        cachedEntries: {
          'u2': [playingEntry, finishedEntry],
        },
      );

      final recordsA = state.recordsForVn('v17');
      final summaryA = state.summaryFor('u2');
      expect(recordsA, hasLength(1));
      expect(summaryA.playing.map((e) => e.id), ['v17']);
      expect(summaryA.latest?.id, 'v11');
      expect(summaryA.averageVote, closeTo(8.5, 0.001));

      // Mutating only syncingFriendIds keeps cached index & summary intact.
      final nextState = state.copyWith(syncingFriendIds: {'u2'});
      expect(identical(nextState.recordsForVn('v17'), recordsA), isTrue);
      expect(identical(nextState.summaryFor('u2'), summaryA), isTrue);
    });

    test('fetchUserPublicListSnapshot incremental sync stops early and merges existing',
        () async {
      final client = _CapturingVndbClient((path, body) async {
        return {
          'results': [
            {
              'id': 'v100',
              'lastmod': 5000,
              'vote': 95,
              'labels': [
                {'id': 2, 'label': 'Finished'},
              ],
            },
            {
              'id': 'v50',
              'lastmod': 1000, // older than sinceEpochSec=3000 -> stops pagination
              'vote': 80,
              'labels': [
                {'id': 2, 'label': 'Finished'},
              ],
            },
          ],
          'more': true,
        };
      });
      final endpoint = ListEndpoint(client);
      final existing = [
        const UlistEntry(id: 'v50', lastmod: 1000, vote: 80),
        const UlistEntry(id: 'v10', lastmod: 500, vote: 70),
      ];

      final merged = await fetchUserPublicListSnapshot(
        endpoint,
        'u2',
        maxPages: 5,
        sinceEpochSec: 3000,
        existingEntries: existing,
      );

      expect(client.posts, hasLength(1));
      expect(merged.map((e) => e.id).toSet(), {'v100', 'v50', 'v10'});
    });
  });

  group('LocalGuestEntry & LocalListState caching', () {
    test('hasLabelId and labelDefsWithCounts stay consistent', () {
      final g1 = LocalGuestEntry(
        entry: const VndbExportVn(
          id: 'v1',
          title: 'Test 1',
          labels: [VndbExportLabel(id: 1, label: 'Playing')],
          vote: 85,
        ),
      );
      final g2 = LocalGuestEntry(
        entry: const VndbExportVn(
          id: 'v2',
          title: 'Test 2',
          labels: [VndbExportLabel(id: 2, label: 'Finished')],
        ),
      );
      expect(g1.hasLabelId(1), isTrue);
      expect(g1.hasLabelId(2), isFalse);

      final state = LocalListState(
        loaded: true,
        entries: {'v1': g1, 'v2': g2},
      );
      final defs = state.labelDefsWithCounts;
      final playing = defs.firstWhere((d) => d.id == 1);
      final finished = defs.firstWhere((d) => d.id == 2);
      expect(playing.count, 1);
      expect(finished.count, 1);
      expect(identical(state.labelDefsWithCounts, defs), isTrue);
    });
  });

  group('VndbWebDataService entity decode & cancel', () {
    test('single-pass HTML entity decoder does not double-decode &amp;lt;', () {
      expect(
        decodeHtmlText('<p>A &amp;lt; B &amp; &quot;C&quot; &#39;D&#x27;</p>'),
        'A &lt; B & "C" \'D\'',
      );
    });

    test('fetchVoteStats rethrows DioExceptionType.cancel instead of returning null',
        () async {
      final adapter = _ScriptedAdapter((options, call) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = VndbWebDataService(dio: dio);

      await expectLater(
        service.fetchVoteStats('v17', cancelToken: CancelToken()),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.cancel),
        ),
      );
      service.close();
    });
  });

  group('TranslationService guards & LRU caching', () {
    test('rejects MyMemory quota warning and caches valid translations',
        () async {
      var mode = 'quota';
      final adapter = _ScriptedAdapter((options, call) async {
        if (mode == 'quota') {
          return _jsonBody({
            'responseStatus': 200,
            'quotaFinished': true,
            'responseData': {
              'translatedText':
                  'MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY.',
            },
          });
        }
        return _jsonBody({
          'responseStatus': 200,
          'quotaFinished': false,
          'responseData': {'translatedText': '你好世界'},
        });
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = TranslationService(dio: dio);

      // Quota-exhausted response must fall back to original text without caching warning.
      final quotaFallback = await service.translate(
        'Hello world',
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(quotaFallback, 'Hello world');
      expect(quotaFallback, isNot(contains('MYMEMORY WARNING')));

      mode = 'ok';
      final first = await service.translate(
        'Hello world',
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(first, '你好世界');
      final callsAfterFirst = adapter.calls;

      // Second identical call returns cached result with 0 extra HTTP calls.
      final second = await service.translate(
        'Hello world',
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(second, '你好世界');
      expect(adapter.calls, callsAfterFirst);
      service.close();
    });
  });

  group('Widget regression tests (P0 pagination & single Scaffold)', () {
    testWidgets('TagDetailPage renders a single Scaffold without nested AppBar',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _CapturingVndbClient((path, body) async {
        if (path == '/tag') {
          return {
            'results': [
              {
                'id': 'g1',
                'name': 'Science Fiction',
                'category': 'cont',
                'vn_count': 100,
                'description': 'Sci-fi stories',
              },
            ],
            'more': false,
          };
        }
        return {
          'results': [
            {'id': 'v17', 'title': 'Ever17'},
          ],
          'more': false,
        };
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            tagEndpointProvider.overrideWithValue(TagEndpoint(client)),
            vnEndpointProvider.overrideWithValue(VnEndpoint(client)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(
              seedColor: const Color(0xFFFF85B3),
              glassOpacity: 0.72,
            ),
            home: const TagDetailPage(id: 'g1'),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('Ever17'), findsOneWidget);
    });

    testWidgets('CharacterListPage increments page on loadMore instead of looping page 1',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final requestedPages = <int>[];
      final client = _CapturingVndbClient((path, body) async {
        final page = (body['page'] as num?)?.toInt() ?? 1;
        requestedPages.add(page);
        return {
          'results': [
            for (var i = 0; i < 20; i++)
              {
                'id': 'c${page * 100 + i}',
                'name': 'Char $page-$i',
              },
          ],
          'more': page < 2,
        };
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            characterEndpointProvider.overrideWithValue(CharacterEndpoint(client)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(
              seedColor: const Color(0xFFFF85B3),
              glassOpacity: 0.72,
            ),
            home: const CharacterListPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(requestedPages, [1]);

      // Drag down to trigger pagination near the bottom.
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(requestedPages, [1, 2]);
    });
  });

  group('Isolate sendability & full-res image regression tests', () {
    test('buildVndbExportXmlAsync and parseVndbExportXmlAsync round-trip >100 VNs in Isolate',
        () async {
      final doc = VndbExportDocument(
        labels: kDefaultVndbLabels,
        vns: [
          for (var i = 1; i <= 120; i++)
            VndbExportVn(
              id: 'v$i',
              title: 'Visual Novel #$i',
              labels: const [VndbExportLabel(id: 2, label: 'Finished')],
              vote: 80 + (i % 20),
              notes: 'Note for visual novel $i with plenty of text to exceed 16KB',
            ),
        ],
      );

      final xml = await buildVndbExportXmlAsync(doc);
      expect(xml.length, greaterThan(16384));
      expect(xml, contains('id="v120"'));

      final reparsed = await parseVndbExportXmlAsync(xml);
      expect(reparsed.vns, hasLength(120));
      expect(reparsed.vns.last.id, 'v120');
    });

    test('VndbWebDataService large HTML (>16KB) parses off main isolate without capturing Dio',
        () async {
      final padding = '<!-- ${'x' * 18000} -->';
      final html = '''
<main>$padding<article class="browse votelist"><table class="stripe">
<tr><td class="tc1">2026-12-24</td><td class="tc2">9</td><td class="tc3"><a href="/u42">Tester</a></td></tr>
</table></article></main>''';
      final adapter = _ScriptedAdapter((options, call) async {
        return ResponseBody.fromString(
          html,
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });
      final dio = Dio(BaseOptions(responseType: ResponseType.plain))
        ..httpClientAdapter = adapter;
      final service = VndbWebDataService(dio: dio);

      final page = await service.fetchAllVotes('v17', page: 2);
      expect(page.currentPage, 2);
      expect(page.entries, hasLength(1));
      expect(page.entries.first.username, 'Tester');
      service.close();
    });

    test('LocalListNotifier persists & reloads >90 entries off main isolate cleanly',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('vnora_iso_test_');
      try {
        final file = File('${tmpDir.path}${Platform.pathSeparator}local.json');
        final notifier = LocalListNotifier(fileResolver: () async => file);
        final doc = VndbExportDocument(
          labels: kDefaultVndbLabels,
          vns: [
            for (var i = 1; i <= 110; i++)
              VndbExportVn(
                id: 'v$i',
                title: 'Local Game Title Number $i with extra padding text',
                labels: const [VndbExportLabel(id: 2, label: 'Finished')],
                vote: 85,
                notes: 'Long note ' * 30,
              ),
          ],
        );
        await notifier.importDocument(doc);
        expect(await file.exists(), isTrue);
        final rawLen = (await file.readAsString()).length;
        expect(rawLen, greaterThan(32768));

        final reloaded = LocalListNotifier(fileResolver: () async => file);
        await reloaded.load();
        expect(reloaded.state.totalCount, 110);
        notifier.dispose();
        reloaded.dispose();
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('nsfImageFromRef prefers full-resolution url over thumbnail', () {
      const ref = ImageRef(
        id: 'cv1',
        url: 'https://t.vndb.org/cv/full.jpg',
        thumbnail: 'https://t.vndb.org/cv.t/small.jpg',
      );
      final widget = nsfImageFromRef(ref);
      expect(widget.imageUrl, 'https://t.vndb.org/cv/full.jpg');
    });

    test('FriendService exports & imports portable JSON backup with alias merge and dedup',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _CapturingVndbClient((path, body) async => const {});
      final tmpDir = await Directory.systemTemp.createTemp('vnora_friends_bak_');
      try {
        final cacheFile = File('${tmpDir.path}${Platform.pathSeparator}f.json');
        final exporter = FriendService(
          UserEndpoint(client),
          ListEndpoint(client),
          prefs,
          cacheFileResolver: () async => cacheFile,
        );
        await exporter.follow(
          const UserRecord(id: 'u2', username: 'Yorhel'),
          alias: '站长',
          autoSync: false,
        );
        await exporter.follow(
          const UserRecord(id: 'u42', username: 'Alice'),
          autoSync: false,
        );

        final jsonStr = exporter.exportFriendsBackupJson();
        expect(jsonStr, contains('"vnora-friends-backup"'));
        expect(jsonStr, contains('"站长"'));

        // Import into a fresh device that already has u2 without alias.
        SharedPreferences.setMockInitialValues({});
        final freshPrefs = await SharedPreferences.getInstance();
        final importer = FriendService(
          UserEndpoint(client),
          ListEndpoint(client),
          freshPrefs,
          cacheFileResolver: () async => cacheFile,
        );
        await importer.follow(
          const UserRecord(id: 'u2', username: 'Yorhel'),
          autoSync: false,
        );

        final res = await importer.importFriendsBackupJson(
          jsonStr,
          syncAfter: false,
        );
        expect(res.added, 1); // u42
        expect(res.updated, 1); // u2 alias filled
        expect(res.skipped, 0);
        expect(importer.state.friends, hasLength(2));
        expect(importer.state.findFriend('u2')?.alias, '站长');
        expect(importer.state.findFriend('u42')?.username, 'Alice');

        // Re-importing the same backup skips both cleanly.
        final res2 = await importer.importFriendsBackupJson(
          jsonStr,
          syncAfter: false,
        );
        expect(res2.added, 0);
        expect(res2.updated, 0);
        expect(res2.skipped, 2);

        // Invalid JSON throws FormatException.
        await expectLater(
          importer.importFriendsBackupJson('{not valid'),
          throwsFormatException,
        );

        exporter.dispose();
        importer.dispose();
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('VN detail scroll freeze, spoiler style, review & character UX regressions', () {
    testWidgets(
      'VndbRichText inside PageStorageKey ListView never restores parent offset or locks vertical scroll after fast upward fling',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFFFF85B3)),
            home: DefaultTabController(
              length: 2,
              child: Scaffold(
                body: NestedScrollView(
                  headerSliverBuilder: (context, inner) => const [
                    SliverAppBar(pinned: true, title: Text('VN')),
                    SliverToBoxAdapter(child: SizedBox(height: 220)),
                    SliverToBoxAdapter(
                      child: TabBar(
                        tabs: [Tab(text: '概况'), Tab(text: '角色')],
                      ),
                    ),
                  ],
                  body: TabBarView(
                    children: [
                      ListView(
                        // Intentionally keep a PageStorageKey on the ancestor
                        // ListView to verify VndbRichText stays completely
                        // immune even when a parent scrollable uses one.
                        key: const PageStorageKey('repro_vn_overview'),
                        padding: const EdgeInsets.all(16),
                        children: [
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: VndbRichText(
                                text: 'Line 1 of a long visual novel description '
                                    'that will unmount when scrolled far down.\n\n'
                                    'Line 2 with extra text so SelectableText covers '
                                    'most of the viewport when scrolling back up. '
                                    'Line 3 continuing the story in detail.',
                              ),
                            ),
                          ),
                          for (var i = 0; i < 30; i++)
                            SizedBox(height: 80, child: Text('Row $i')),
                        ],
                      ),
                      const Center(child: Text('Chars')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll far down until VndbRichText unmounts beyond cacheExtent.
        for (var i = 0; i < 5; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -500));
          await tester.pumpAndSettle();
        }
        expect(find.byType(VndbRichText), findsNothing);

        // Fast upward fling back to the top.
        await tester.fling(find.byType(ListView), const Offset(0, 3500), 4000);
        await tester.pump(const Duration(milliseconds: 50));

        // Verify SelectableText's internal Scrollable stays pinned at 0.0 (no jelly bounce).
        final selScrollFinder = find.descendant(
          of: find.byType(SelectableText),
          matching: find.byType(Scrollable),
        );
        expect(selScrollFinder, findsOneWidget);
        expect(
          tester.state<ScrollableState>(selScrollFinder).position.pixels,
          0.0,
        );

        await tester.pumpAndSettle();

        // Verify subsequent vertical dragging still scrolls smoothly (no freeze).
        await tester.dragFrom(const Offset(200, 500), const Offset(0, -300));
        await tester.pumpAndSettle();
        final outerPx =
            tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
        expect(outerPx, greaterThan(100.0));
      },
    );

    testWidgets('VndbRichText spoiler placeholder and revealed text have no solid background box',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(seedColor: const Color(0xFFFF85B3)),
          home: const Scaffold(
            body: VndbRichText(
              text: 'Before [spoiler]secret plot[/spoiler] after',
            ),
          ),
        ),
      );

      final st = tester.widget<SelectableText>(find.byType(SelectableText));
      final spans = st.textSpan!.children!.whereType<TextSpan>().toList();
      final spoilerSpan = spans.firstWhere((s) => s.text == '【剧透，点击显示】');
      expect(spoilerSpan.style?.backgroundColor, isNull);
    });

    testWidgets('VnReviewsTab uses TranslatePillButton with translate icon & pill decoration',
        (tester) async {
      const page = VnReviewsPageData(
        allCount: 1,
        shortCount: 1,
        mediumCount: 0,
        longCount: 0,
        reviews: [
          VnReviewItem(
            reviewId: 'w1',
            username: 'Reviewer',
            userId: 'u1',
            date: '2026-12-24',
            lengthLabel: 'Short',
            excerpt: 'Great visual novel with memorable music.',
            points: 5,
            commentCount: 1,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vnReviewsProvider.overrideWith((ref, query) async => page),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFFFF85B3)),
            home: const Scaffold(body: VnReviewsTab(vnId: 'v17')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TranslatePillButton), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TranslatePillButton),
          matching: find.byIcon(Icons.translate_rounded),
        ),
        findsOneWidget,
      );
      expect(find.text('翻译'), findsOneWidget);
    });

    test('groupCharacterTraits orders categories in VNDB official sequence', () {
      const traits = [
        CharacterTrait(id: 'i10', name: 'Gaming Console', groupId: 'i240', groupName: 'Items'),
        CharacterTrait(id: 'i11', name: 'Shy', groupId: 'i200', groupName: 'Personality'),
        CharacterTrait(id: 'i12', name: 'Twin Tails', groupId: 'i1', groupName: 'Hair'),
        CharacterTrait(id: 'i13', name: 'Cyan', groupId: 'i2', groupName: 'Eyes'),
        CharacterTrait(id: 'i14', name: 'School Uniform', groupId: 'i100', groupName: 'Clothes'),
        CharacterTrait(id: 'i15', name: 'Slim', groupId: 'i50', groupName: 'Body'),
        CharacterTrait(id: 'i16', name: 'Misc', groupName: null),
      ];

      final groups = groupCharacterTraits(traits);
      expect(
        groups.map((g) => g.rawName).toList(),
        ['Hair', 'Eyes', 'Body', 'Clothes', 'Items', 'Personality', 'None'],
      );
      expect(
        groups.map((g) => g.displayName).toList(),
        ['发型', '眼睛', '身体', '服饰', '物品', '性格', '其他'],
      );
    });

    testWidgets(
      'CharacterDetailPage groups traits by category without redundant suffixes and translates character description only',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final vndbClient = _CapturingVndbClient((path, body) async {
          return {
            'results': [
              {
                'id': 'c100',
                'name': 'Kousaka Harukaze',
                'original': '香坂 春風',
                'description': 'Timid and docile senpai at school.',
                'traits': [
                  {
                    'id': 'i300',
                    'name': 'School Uniform',
                    'group_id': 'i100',
                    'group_name': 'Clothes',
                  },
                  {
                    'id': 'i301',
                    'name': 'Cyan',
                    'group_id': 'i2',
                    'group_name': 'Eyes',
                  },
                ],
                'vns': [
                  {'id': 'v23740', 'title': '9-nine-', 'role': 'primary'},
                ],
              },
            ],
            'more': false,
          };
        });
        final translateDio = Dio(
          BaseOptions(baseUrl: 'https://api.mymemory.translated.net'),
        )..httpClientAdapter = _ScriptedAdapter((options, call) async {
            return ResponseBody.fromString(
              jsonEncode({
                'responseStatus': 200,
                'responseData': {'translatedText': '学校里害羞又温顺的学姐。'},
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json; charset=utf-8'],
              },
            );
          });
        final translationService = TranslationService(dio: translateDio);
        addTearDown(translationService.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              characterEndpointProvider
                  .overrideWithValue(CharacterEndpoint(vndbClient)),
              voiceActorsByCharacterProvider
                  .overrideWith((ref, id) async => const []),
              translationServiceProvider.overrideWithValue(translationService),
            ],
            child: MaterialApp(
              theme: AppTheme.light(seedColor: const Color(0xFFFF85B3)),
              home: const CharacterDetailPage(id: 'c100'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Grouped trait headers appear cleanly, and chips do not repeat "(服饰)".
        expect(find.text('眼睛'), findsOneWidget);
        expect(find.text('服饰'), findsOneWidget);
        expect(find.textContaining('(服饰)'), findsNothing);

        // Exactly one TranslatePillButton appears (on the description block only).
        expect(find.byType(TranslatePillButton), findsOneWidget);
        expect(find.text('Timid and docile senpai at school.'), findsOneWidget);

        await tester.tap(find.byType(TranslatePillButton));
        await tester.pumpAndSettle();

        expect(find.text('学校里害羞又温顺的学姐。'), findsOneWidget);
        expect(find.text('原文'), findsOneWidget);

        // Toggle back to original text without re-requesting.
        await tester.tap(find.byType(TranslatePillButton));
        await tester.pumpAndSettle();
        expect(find.text('Timid and docile senpai at school.'), findsOneWidget);
      },
    );
  });
}
