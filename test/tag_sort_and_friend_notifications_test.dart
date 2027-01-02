import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/character_endpoint.dart';
import 'package:vnora/core/api/endpoints/list_endpoint.dart';
import 'package:vnora/core/api/endpoints/release_endpoint.dart';
import 'package:vnora/core/api/endpoints/stats_endpoint.dart';
import 'package:vnora/core/api/endpoints/tag_endpoint.dart';
import 'package:vnora/core/api/endpoints/user_endpoint.dart';
import 'package:vnora/core/api/endpoints/vn_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/constants/app_constants.dart';
import 'package:vnora/core/models/query_result.dart';
import 'package:vnora/core/models/tag.dart';
import 'package:vnora/core/models/user_info.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/services/follow_service.dart';
import 'package:vnora/core/services/friend_service.dart';
import 'package:vnora/core/services/friend_taste_analyzer.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/home/home_page.dart';
import 'package:vnora/features/notifications/notifications_page.dart';
import 'package:vnora/features/tags/tag_list_page.dart';

class _RecordingTagEndpoint extends TagEndpoint {
  _RecordingTagEndpoint() : super(VndbClient());

  final List<({String sort, bool reverse, String? category, int page})> calls =
      [];

  @override
  Future<QueryResult<Tag>> list({
    int page = 1,
    int results = 50,
    String sort = 'name',
    bool reverse = false,
    String? category,
    CancelToken? cancelToken,
  }) async {
    calls.add((sort: sort, reverse: reverse, category: category, page: page));
    final tags = reverse
        ? const [
            Tag(id: 'g1', name: 'High Count Tag', category: 'cont', vnCount: 5000),
            Tag(id: 'g2', name: 'Low Count Tag', category: 'cont', vnCount: 10),
          ]
        : const [
            Tag(id: 'g2', name: 'Low Count Tag', category: 'cont', vnCount: 10),
            Tag(id: 'g1', name: 'High Count Tag', category: 'cont', vnCount: 5000),
          ];
    return QueryResult<Tag>(results: tags, more: false);
  }
}

class _FakeVndbClient extends VndbClient {
  _FakeVndbClient({required this.ulistHandler});

  final Future<Map<String, dynamic>> Function(Map<String, dynamic> body)
      ulistHandler;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic cancelToken,
  }) async {
    if (path == '/stats') {
      return {
        'vn': 69625,
        'chars': 176414,
        'tags': 3020,
        'releases': 166374,
        'producers': 31861,
        'staff': 56775,
        'traits': 3338,
      };
    }
    if (path == '/user') {
      return {
        'u42': {
          'id': 'u42',
          'username': 'Alice',
          'lengthvotes': 3,
          'lengthvotes_sum': 180,
        },
      };
    }
    if (path == '/ulist_labels') {
      return {
        'labels': [
          {'id': 1, 'label': 'Playing', 'private': false, 'count': 1},
          {'id': 2, 'label': 'Finished', 'private': false, 'count': 1},
        ],
      };
    }
    return const {};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) async {
    if (path == '/ulist') {
      return ulistHandler(body);
    }
    return const {'results': [], 'more': false};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TagListPage count sort direction', () {
    testWidgets(
        'defaults 数量 sort to 从高到低 and toggles cleanly between 从高到低 and 从低到高',
        (tester) async {
      final endpoint = _RecordingTagEndpoint();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [tagEndpointProvider.overrideWithValue(endpoint)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const TagListPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initial load sorts by name ascending, direction toggle hidden.
      expect(endpoint.calls, hasLength(1));
      expect(endpoint.calls.last.sort, 'name');
      expect(endpoint.calls.last.reverse, isFalse);
      expect(find.text('从高到低'), findsNothing);
      expect(find.text('从低到高'), findsNothing);

      // Tap 数量 -> defaults to 从高到低 (reverse: true).
      await tester.tap(find.text('数量'));
      await tester.pumpAndSettle();

      expect(endpoint.calls, hasLength(2));
      expect(endpoint.calls.last.sort, 'vn_count');
      expect(endpoint.calls.last.reverse, isTrue);
      expect(find.text('从高到低'), findsOneWidget);

      // Tap 从高到低 pill -> switches to 从低到高 (reverse: false).
      await tester.tap(find.text('从高到低'));
      await tester.pumpAndSettle();

      expect(endpoint.calls, hasLength(3));
      expect(endpoint.calls.last.sort, 'vn_count');
      expect(endpoint.calls.last.reverse, isFalse);
      expect(find.text('从低到高'), findsOneWidget);

      // Tapping 数量 again also flips direction back to 从高到低.
      await tester.tap(find.text('数量'));
      await tester.pumpAndSettle();

      expect(endpoint.calls, hasLength(4));
      expect(endpoint.calls.last.sort, 'vn_count');
      expect(endpoint.calls.last.reverse, isTrue);
      expect(find.text('从高到低'), findsOneWidget);

      // Switching back to 名称 hides direction pill and resets reverse=false.
      await tester.tap(find.text('名称'));
      await tester.pumpAndSettle();

      expect(endpoint.calls, hasLength(5));
      expect(endpoint.calls.last.sort, 'name');
      expect(endpoint.calls.last.reverse, isFalse);
      expect(find.text('从高到低'), findsNothing);
      expect(find.text('从低到高'), findsNothing);
    });
  });

  group('FriendService activity notifications', () {
    test(
        'skips initial baseline spam, emits notifications on new/updated friend entries, deduplicates, persists, and cleans up on unfollow',
        () async {
      SwrFileStore.cacheDir = null;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tmpDir = await Directory.systemTemp.createTemp('vnora_fnotif_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final cacheFile = File('${tmpDir.path}/friends_cache.json');

      var phase = 1;
      final client = _FakeVndbClient(
        ulistHandler: (_) async {
          if (phase == 1) {
            return {
              'more': false,
              'results': [
                {
                  'id': 'v17',
                  'lastmod': 1700000100,
                  'vote': 85,
                  'labels': [
                    {'id': 2, 'label': 'Finished'},
                  ],
                  'vn': {'id': 'v17', 'title': 'Ever17'},
                },
              ],
            };
          }
          if (phase == 2) {
            return {
              'more': false,
              'results': [
                {
                  'id': 'v17',
                  'lastmod': 1700000900,
                  'vote': 95,
                  'notes': 'Masterpiece ending!',
                  'labels': [
                    {'id': 2, 'label': 'Finished'},
                  ],
                  'vn': {'id': 'v17', 'title': 'Ever17'},
                },
                {
                  'id': 'v20424',
                  'lastmod': 1700001200,
                  'labels': [
                    {'id': 1, 'label': 'Playing'},
                  ],
                  'vn': {'id': 'v20424', 'title': 'Summer Pockets'},
                },
              ],
            };
          }
          return {'more': false, 'results': []};
        },
      );

      final service = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        cacheFileResolver: () async => cacheFile,
      );
      await service.ensureCacheLoaded();

      // Follow + initial sync establishes baseline -> 0 notifications.
      await service.follow(
        const UserRecord(id: 'u42', username: 'Alice'),
        autoSync: false,
      );
      await service.syncFriend('u42', force: true);
      expect(service.state.notifications, isEmpty);
      expect(service.state.unreadNotificationCount, 0);

      // Phase 2: Alice updates v17 vote/notes and starts playing v20424.
      phase = 2;
      await service.syncFriend('u42', force: true);
      expect(service.state.notifications, hasLength(2));
      expect(service.state.unreadNotificationCount, 2);
      expect(service.state.notifications.first.vnId, 'v20424');
      expect(service.state.notifications.first.kind, FriendActivityKind.playing);
      expect(service.state.notifications[1].vnId, 'v17');
      expect(service.state.notifications[1].vote, 95);
      expect(service.state.notifications[1].notes, 'Masterpiece ending!');

      // Syncing again with identical entries must not duplicate notifications.
      await service.syncFriend('u42', force: true);
      expect(service.state.notifications, hasLength(2));

      // Persists across restart.
      final reloaded = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        cacheFileResolver: () async => cacheFile,
      );
      expect(reloaded.state.notifications, hasLength(2));
      expect(reloaded.state.unreadNotificationCount, 2);

      // Mark one read, then mark all read.
      await reloaded.markNotificationRead(reloaded.state.notifications.first.id);
      expect(reloaded.state.unreadNotificationCount, 1);

      await reloaded.markAllNotificationsRead();
      expect(reloaded.state.unreadNotificationCount, 0);

      // Unfollowing clears that friend's notifications cleanly.
      await reloaded.unfollow('u42');
      expect(reloaded.state.notifications, isEmpty);

      service.dispose();
      reloaded.dispose();
    });
  });

  group('Home bell badge & unified NotificationsPage', () {
    testWidgets(
        'HomePage bell badge sums producer + friend unread counts and NotificationsPage shows & filters both',
        (tester) async {
      SwrFileStore.cacheDir = null;
      final producerNotifJson = jsonEncode([
        const ProducerNotification(
          id: 'pnotif_v1_p1',
          producerId: 'p1',
          producerName: 'Key',
          vnId: 'v1',
          vnTitle: 'New Key Title',
          released: '2027-01-01',
          createdAt: 1700000500000,
          read: false,
        ).toJson(),
      ]);
      final friendNotifJson = jsonEncode([
        const FriendActivityNotification(
          id: 'fnotif_u42_v20424',
          friendId: 'u42',
          friendName: 'Alice',
          vnId: 'v20424',
          vnTitle: 'Summer Pockets',
          kind: FriendActivityKind.playing,
          vote: 90,
          notes: 'Loving Shiroha route',
          activityAt: 1700001000000,
          createdAt: 1700001000000,
          read: false,
        ).toJson(),
      ]);

      SharedPreferences.setMockInitialValues({
        AppConstants.producerNotificationsKey: producerNotifJson,
        AppConstants.friendNotificationsKey: friendNotifJson,
      });
      final prefs = await SharedPreferences.getInstance();
      final client = _FakeVndbClient(
        ulistHandler: (_) async => {'more': false, 'results': []},
      );
      final followService = FollowService(VnEndpoint(client), prefs);
      final friendService = FriendService(
        UserEndpoint(client),
        ListEndpoint(client),
        prefs,
        autoLoadCache: false,
      );

      final pushed = <String>[];
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const HomePage(),
          ),
          GoRoute(
            path: '/notifications',
            builder: (_, __) => const NotificationsPage(),
          ),
          GoRoute(
            path: '/vn/:id',
            builder: (_, state) {
              final id = state.pathParameters['id']!;
              pushed.add('/vn/$id');
              return Scaffold(body: Text('VN:$id'));
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            followServiceProvider.overrideWith((_) => followService),
            friendServiceProvider.overrideWith((_) => friendService),
            statsEndpointProvider.overrideWithValue(StatsEndpoint(client)),
            vnEndpointProvider.overrideWithValue(VnEndpoint(client)),
            releaseEndpointProvider.overrideWithValue(ReleaseEndpoint(client)),
            characterEndpointProvider
                .overrideWithValue(CharacterEndpoint(client)),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      addTearDown(() async {
        await tester.pump(const Duration(seconds: 4));
      });

      // Bell badge shows combined unread count = 2 (1 producer + 1 friend).
      expect(find.text('2'), findsOneWidget);

      // Tap bell icon to open 消息中心.
      await tester.tap(find.byTooltip('消息'));
      await tester.pumpAndSettle();

      expect(find.text('消息中心'), findsOneWidget);
      expect(find.text('全部 (2)'), findsOneWidget);
      expect(find.text('好友动态 (1)'), findsOneWidget);
      expect(find.text('制作商新作 (1)'), findsOneWidget);
      expect(find.text('Alice · 正在玩'), findsOneWidget);
      expect(find.text('Summer Pockets'), findsOneWidget);
      expect(find.text('★ 9.0'), findsOneWidget);
      expect(find.text('New Key Title'), findsOneWidget);

      // Filter to 好友动态 only.
      await tester.tap(find.text('好友动态 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Summer Pockets'), findsOneWidget);
      expect(find.text('New Key Title'), findsNothing);

      // Tap the friend notification -> marks friend notif read and navigates to /vn/v20424.
      await tester.tap(find.text('Summer Pockets'));
      await tester.pumpAndSettle();
      expect(pushed, ['/vn/v20424']);
      expect(friendService.state.unreadNotificationCount, 0);
      // Producer notification remains unread until read.
      expect(followService.state.unreadCount, 1);

      // Go back to 消息中心 and tap 全部标为已读.
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('全部标为已读'));
      await tester.pumpAndSettle();
      expect(followService.state.unreadCount, 0);
      expect(friendService.state.unreadNotificationCount, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
