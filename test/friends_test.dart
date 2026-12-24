import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/list_endpoint.dart';
import 'package:vnora/core/api/endpoints/user_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/constants/app_constants.dart';
import 'package:vnora/core/models/list_entry.dart';
import 'package:vnora/core/models/user_info.dart';
import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/services/friend_service.dart';
import 'package:vnora/core/services/friend_taste_analyzer.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/friends/friends_page.dart';
import 'package:vnora/features/friends/user_profile_page.dart';
import 'package:vnora/features/users/user_search_page.dart';

class _MockVndbClient extends VndbClient {
  _MockVndbClient({
    this.onGet,
    this.onPost,
  });

  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic>? queryParameters,
  )? onGet;

  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic> body,
  )? onPost;

  final List<({String path, Map<String, dynamic>? params})> getCalls = [];
  final List<({String path, Map<String, dynamic> body})> postCalls = [];

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic cancelToken,
  }) async {
    getCalls.add((path: path, params: queryParameters));
    if (onGet != null) {
      return onGet!(path, queryParameters);
    }
    return const {};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) async {
    postCalls.add((path: path, body: body));
    if (onPost != null) {
      return onPost!(path, body);
    }
    return const {'results': [], 'more': false};
  }
}

UlistEntry _entry({
  required String id,
  required String title,
  int? vote,
  int? lastmod,
  List<UlistLabel> labels = const [],
  String? notes,
  String? started,
  String? finished,
  num? rating,
}) {
  return UlistEntry(
    id: id,
    vote: vote,
    lastmod: lastmod,
    labels: labels,
    notes: notes,
    started: started,
    finished: finished,
    vn: Vn(id: id, title: title, rating: rating),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UserEndpoint lookup & normalization', () {
    test('normalizeQuery parses usernames, UIDs, and VNDB profile URLs', () {
      expect(UserEndpoint.normalizeQuery('  yorhel  '), 'yorhel');
      expect(UserEndpoint.normalizeQuery('U42'), 'u42');
      expect(UserEndpoint.normalizeQuery('https://vndb.org/u2'), 'u2');
      expect(UserEndpoint.normalizeQuery('https://vndb.org/u12345/ulist'), 'u12345');
      expect(UserEndpoint.normalizeQuery('vndb.org/u99?foo=bar'), 'u99');
      expect(UserEndpoint.normalizeQuery('   '), '');
    });

    test('lookup sends all queries in q parameter instead of overwriting', () async {
      final client = _MockVndbClient(
        onGet: (path, params) async => {
          'u2': {'id': 'u2', 'username': 'Yorhel', 'lengthvotes': 10, 'lengthvotes_sum': 600},
          'u3': {'id': 'u3', 'username': 'ayo'},
        },
      );
      final endpoint = UserEndpoint(client);

      final result = await endpoint.lookup(
        ['u2', 'https://vndb.org/u3'],
        fields: UserEndpoint.defaultFields,
      );

      expect(client.getCalls, hasLength(1));
      expect(client.getCalls.first.path, '/user');
      expect(client.getCalls.first.params?['q'], ['u2', 'u3']);
      expect(client.getCalls.first.params?['fields'], UserEndpoint.defaultFields);
      expect(result['u2']?.username, 'Yorhel');
      expect(result['u2']?.lengthvotesSum, 600);
      expect(result['u3']?.username, 'ayo');
    });
  });

  group('FriendTasteAnalyzer', () {
    test('computes histogram, compatibility, diff, and unplayed >=8.5 picks', () {
      final friendEntries = [
        _entry(
          id: 'v1',
          title: 'White Album 2',
          vote: 95,
          rating: 90,
          labels: const [UlistLabel(id: 2, label: 'Finished')],
        ),
        _entry(
          id: 'v2',
          title: 'Steins;Gate',
          vote: 90,
          rating: 89,
          labels: const [UlistLabel(id: 2, label: 'Finished')],
        ),
        _entry(
          id: 'v3',
          title: 'Clannad',
          vote: 80,
          rating: 85,
          labels: const [UlistLabel(id: 2, label: 'Finished')],
        ),
        _entry(
          id: 'v4',
          title: 'Muv-Luv Alternative',
          vote: 92,
          rating: 91,
          labels: const [UlistLabel(id: 2, label: 'Finished')],
        ),
        // Blacklisted entry should be excluded from topPicks / recommendations
        _entry(
          id: 'v5',
          title: 'Blacklisted Title',
          vote: 90,
          labels: const [UlistLabel(id: 6, label: 'Blacklist')],
        ),
      ];

      final myEntries = [
        _entry(id: 'v1', title: 'White Album 2', vote: 90),
        _entry(id: 'v2', title: 'Steins;Gate', vote: 88),
        _entry(id: 'v3', title: 'Clannad', vote: 75),
      ];

      final summary = FriendTasteAnalyzer.analyze(
        friendEntries: friendEntries,
        myEntries: myEntries,
      );

      expect(summary.totalPublicEntries, 5);
      expect(summary.votedCount, 5);
      expect(summary.averageVote, closeTo(8.94, 0.01));
      expect(summary.voteBuckets[10], 1); // 95 rounds to 10
      expect(summary.voteBuckets[9], 3); // 90, 92, 90 round to 9
      expect(summary.voteBuckets[8], 1); // 80 rounds to 8
      expect(summary.sharedEntries, hasLength(3));
      expect(summary.sharedVoted, hasLength(3));
      expect(summary.compatibilityPercent, isNotNull);
      expect(summary.compatibilityPercent!, greaterThanOrEqualTo(85));
      expect(summary.meanVoteDiff, closeTo(0.4, 0.05));
      expect(summary.diffSummaryText, contains('偏宽容'));
      // v4 is >= 85, not blacklisted, and not in myEntries
      expect(summary.recommendations.map((e) => e.id).toList(), ['v4']);
      // topPicks excludes v5 (blacklisted)
      expect(summary.topPicks.map((e) => e.id).contains('v5'), isFalse);
    });

    test('returns null compatibility when fewer than 2 shared votes exist', () {
      final summary = FriendTasteAnalyzer.analyze(
        friendEntries: [_entry(id: 'v1', title: 'Only One', vote: 85)],
        myEntries: [_entry(id: 'v1', title: 'Only One', vote: 80)],
      );
      expect(summary.sharedVoted, hasLength(1));
      expect(summary.compatibilityPercent, isNull);
    });
  });

  group('FriendService persistence, sync & local lookup', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('vnora_friends_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('follows, syncs in batch, caches to disk, and supports 0-request VN lookup',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final cacheFile = File('${tempDir.path}/friends_cache.json');

      final client = _MockVndbClient(
        onGet: (path, params) async {
          if (path == '/user') {
            return {
              'u2': {
                'id': 'u2',
                'username': 'Yorhel',
                'lengthvotes': 10,
                'lengthvotes_sum': 10239,
              },
              'u3': {
                'id': 'u3',
                'username': 'PrivateUser',
              },
            };
          }
          if (path == '/ulist_labels') {
            final uid = params?['user'];
            if (uid == 'u2') {
              return {
                'labels': [
                  {'id': 1, 'label': 'Playing', 'private': false, 'count': 1},
                  {'id': 2, 'label': 'Finished', 'private': false, 'count': 1},
                ],
              };
            }
            return {
              'labels': [
                {'id': 7, 'label': 'Voted', 'private': false, 'count': 0},
              ],
            };
          }
          return const {};
        },
        onPost: (path, body) async {
          if (path == '/ulist') {
            if (body['user'] == 'u2') {
              return {
                'more': false,
                'results': [
                  {
                    'id': 'v100',
                    'lastmod': 1767815893,
                    'started': '2026-01-07',
                    'labels': [
                      {'id': 1, 'label': 'Playing'},
                    ],
                    'vn': {'id': 'v100', 'title': 'Active VN'},
                  },
                  {
                    'id': 'v200',
                    'lastmod': 1767454908,
                    'vote': 90,
                    'voted': 1767454908,
                    'finished': '2026-01-03',
                    'notes': '神作必推',
                    'labels': [
                      {'id': 2, 'label': 'Finished'},
                      {'id': 7, 'label': 'Voted'},
                    ],
                    'vn': {'id': 'v200', 'title': 'Masterpiece VN'},
                  },
                ],
              };
            }
            return {'more': false, 'results': []};
          }
          return const {'more': false, 'results': []};
        },
      );

      final service = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        cacheFileResolver: () async => cacheFile,
        autoLoadCache: false,
      );

      await service.follow(
        const UserRecord(id: 'u2', username: 'Yorhel'),
        autoSync: false,
      );
      await service.follow(
        const UserRecord(id: 'u3', username: 'PrivateUser'),
        alias: '神秘好友',
        autoSync: false,
      );

      final synced = await service.syncAll(force: true);
      expect(synced, 2);

      // Single batched GET /user call for both friends
      final userGetCalls =
          client.getCalls.where((c) => c.path == '/user').toList();
      expect(userGetCalls, hasLength(1));

      // Verify state & privacy detection
      final u2 = service.state.findFriend('u2')!;
      final u3 = service.state.findFriend('u3')!;
      expect(u2.totalPublicCount, 2);
      expect(u2.isPrivateOrEmpty, isFalse);
      expect(u3.displayName, '神秘好友');
      expect(u3.isPrivateOrEmpty, isTrue);

      // Zero-request lookup for VN detail page
      final beforeCalls = client.getCalls.length + client.postCalls.length;
      final vnRecords = service.state.recordsForVn('v200');
      expect(vnRecords, hasLength(1));
      expect(vnRecords.first.friend.id, 'u2');
      expect(vnRecords.first.entry.vote, 90);
      expect(vnRecords.first.entry.notes, '神作必推');
      expect(client.getCalls.length + client.postCalls.length, beforeCalls);

      // Activity feed filtering
      expect(
        service.state.buildActivityFeed(filter: FriendActivityFilter.playing),
        hasLength(1),
      );
      expect(
        service.state.buildActivityFeed(filter: FriendActivityFilter.notes),
        hasLength(1),
      );
      expect(
        service.state.buildActivityFeed(filter: FriendActivityFilter.finished),
        hasLength(1),
      );

      // Cooldown prevents duplicate syncAll when force=false
      final secondSync = await service.syncAll(force: false);
      expect(secondSync, 0);

      // Rehydrating a new service restores both roster and cached entries
      final reloaded = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        cacheFileResolver: () async => cacheFile,
        autoLoadCache: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(reloaded.state.friends, hasLength(2));
      expect(reloaded.state.recordsForVn('v200'), hasLength(1));

      // Alias update & unfollow cleanup
      await reloaded.setAlias('u2', '站长');
      expect(reloaded.state.findFriend('u2')!.displayName, '站长');
      await reloaded.unfollow('u2');
      expect(reloaded.state.isFollowing('u2'), isFalse);
      expect(reloaded.state.recordsForVn('v200'), isEmpty);

      service.dispose();
      reloaded.dispose();
    });
  });

  group('Friends UI widget tests', () {
    testWidgets('FriendsPage displays roster card and switches to activity feed',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _MockVndbClient();
      final service = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        autoLoadCache: false,
      );

      // Seed state directly to keep test fast & deterministic.
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      service.state = FriendsState(
        friends: [
          FollowedFriend(
            id: 'u2',
            username: 'Yorhel',
            alias: '老朋友',
            addedAt: DateTime.now().millisecondsSinceEpoch,
            lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
            totalPublicCount: 2,
          ),
        ],
        cachedEntries: {
          'u2': [
            _entry(
              id: 'v100',
              title: 'Z.A.T.O.',
              lastmod: nowSec - 120,
              labels: const [
                UlistLabel(id: AppConstants.labelPlaying, label: 'Playing'),
              ],
            ),
            _entry(
              id: 'v200',
              title: 'Shiei no Sona-Nyl',
              vote: 85,
              lastmod: nowSec - 3600,
              notes: '氛围无敌',
              labels: const [
                UlistLabel(id: AppConstants.labelFinished, label: 'Finished'),
              ],
            ),
          ],
        },
        lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
        cacheLoaded: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            friendServiceProvider.overrideWith((_) => service),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF10B981)),
            home: const FriendsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('好友 (1)'), findsOneWidget);
      expect(find.text('老朋友'), findsOneWidget);
      expect(find.text('正在玩'), findsOneWidget);
      expect(find.text('Z.A.T.O.'), findsWidgets);

      // Switch to activity feed tab
      await tester.tap(find.text('动态'));
      await tester.pumpAndSettle();

      expect(find.text('有短评'), findsOneWidget);
      expect(find.text('“氛围无敌”'), findsOneWidget);

      // Filter by notes only
      await tester.tap(find.text('有短评'));
      await tester.pumpAndSettle();
      expect(find.text('Shiei no Sona-Nyl'), findsOneWidget);
      expect(find.text('Z.A.T.O.'), findsNothing);
    });

    testWidgets('UserSearchPage shows not-found message and allows follow toggle',
        (tester) async {
      SharedPreferences.setMockInitialValues({'theme_aurora_flow': false});
      final prefs = await SharedPreferences.getInstance();
      final client = _MockVndbClient(
        onGet: (path, params) async {
          if (path == '/user') {
            final q = params?['q'];
            if (q == 'u2') {
              return {
                'u2': {
                  'id': 'u2',
                  'username': 'Yorhel',
                  'lengthvotes': 10,
                  'lengthvotes_sum': 6000,
                },
              };
            }
            return {'$q': null};
          }
          return const {};
        },
      );
      final userEp = UserEndpoint(client);
      final listEp = ListEndpoint(client);
      final service = FriendService(
        userEp,
        listEp,
        prefs,
        autoLoadCache: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            userEndpointProvider.overrideWithValue(userEp),
            listEndpointProvider.overrideWithValue(listEp),
            friendServiceProvider.overrideWith((_) => service),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF10B981)),
            home: const UserSearchPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search non-existent user -> clear not-found message
      await tester.enterText(find.byType(TextField), 'nobody_xyz');
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();
      expect(find.text('未找到用户「nobody_xyz」'), findsOneWidget);

      // Search by profile URL -> finds Yorhel & allows one-tap follow
      await tester.enterText(find.byType(TextField), 'https://vndb.org/u2');
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Yorhel'), findsOneWidget);
      expect(find.text('关注'), findsOneWidget);

      await tester.tap(find.text('关注'));
      await tester.pumpAndSettle();
      expect(service.isFollowing('u2'), isTrue);
      expect(find.text('已关注'), findsOneWidget);
    });

    testWidgets('UserProfilePage renders header, follow button, and 3 tabs cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _MockVndbClient(
        onGet: (path, params) async {
          if (path == '/user') {
            return {
              'u2': {
                'id': 'u2',
                'username': 'Yorhel',
                'lengthvotes': 2,
                'lengthvotes_sum': 1200,
              },
            };
          }
          if (path == '/ulist_labels') {
            return {
              'labels': [
                {'id': 2, 'label': 'Finished', 'private': false, 'count': 1},
                {'id': 7, 'label': 'Voted', 'private': false, 'count': 1},
              ],
            };
          }
          return const {};
        },
        onPost: (path, body) async => {
          'more': false,
          'results': [
            {
              'id': 'v17',
              'vote': 90,
              'lastmod': 1767454908,
              'labels': [
                {'id': 2, 'label': 'Finished'},
              ],
              'vn': {'id': 'v17', 'title': 'Ever17'},
            },
          ],
        },
      );

      final userEp = UserEndpoint(client);
      final listEp = ListEndpoint(client);
      final service = FriendService(
        userEp,
        listEp,
        prefs,
        autoLoadCache: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            userEndpointProvider.overrideWithValue(userEp),
            listEndpointProvider.overrideWithValue(listEp),
            friendServiceProvider.overrideWith((_) => service),
            myTasteEntriesProvider.overrideWith((_) async => const []),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF10B981)),
            home: const UserProfilePage(userId: 'u2'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Yorhel'), findsWidgets);
      expect(find.text('关注好友'), findsOneWidget);
      expect(find.text('Ever17'), findsOneWidget);

      // Switching to TA 的评分 / 评分时间 must send ['label', '=', 7] so only
      // rated VNs appear at the top (preventing PostgreSQL NULLS FIRST).
      await tester.tap(find.text('TA 的评分'));
      await tester.pumpAndSettle();
      final voteSortCall = client.postCalls.lastWhere(
        (c) => c.path == '/ulist' && c.body['sort'] == 'vote',
      );
      expect(voteSortCall.body['filters'], ['label', '=', AppConstants.labelVoted]);

      await tester.tap(find.text('评分时间'));
      await tester.pumpAndSettle();
      final votedTimeCall = client.postCalls.lastWhere(
        (c) => c.path == '/ulist' && c.body['sort'] == 'voted',
      );
      expect(votedTimeCall.body['filters'], ['label', '=', AppConstants.labelVoted]);

      // Switch to 品味 tab
      await tester.tap(find.text('品味'));
      await tester.pumpAndSettle();
      expect(find.text('TA 的评分画像'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('TA 的高分代表作 (≥ 8.5)'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('TA 的高分代表作 (≥ 8.5)'), findsOneWidget);
    });
  });
}
