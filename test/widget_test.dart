import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/list_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/models/user_info.dart';
import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/auth_provider.dart';
import 'package:vnora/core/providers/cache_utils.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/update_checker.dart';
import 'package:vnora/core/services/vndb_web_length_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/core/theme/title_resolver.dart';
import 'package:vnora/widgets/glass_surface.dart';
import 'package:vnora/widgets/themed_background.dart';
import 'package:vnora/widgets/vndb_rich_text.dart';

class _FakeVndbClient extends VndbClient {
  _FakeVndbClient(this._handler, {this.onPatch});

  final Future<Map<String, dynamic>> Function(String path) _handler;
  final void Function(String path, Map<String, dynamic> body)? onPatch;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic cancelToken,
  }) {
    return _handler(path);
  }

  @override
  Future<void> patch(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) async {
    onPatch?.call(path, body);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(secureChannel, (call) async => null);

  group('TitleResolver.resolve', () {
    const vn = Vn(
      id: 'v1',
      title: 'Subahibi',
      alttitle: '素晴らしき日々',
      titles: [
        VnTitle(lang: 'en', title: 'Wonderful Everyday', main: false),
        VnTitle(lang: 'ja', title: '素晴らしき日々', main: true),
        VnTitle(lang: 'zh-Hans', title: '美好的每一天', main: false),
      ],
    );

    test('respects romanized mode even when Chinese title exists', () {
      expect(
        TitleResolver.resolve(vn, TitleDisplayMode.romanized),
        'Subahibi',
      );
    });

    test('respects japanese mode even when Chinese title exists', () {
      expect(
        TitleResolver.resolve(vn, TitleDisplayMode.japanese),
        '素晴らしき日々',
      );
    });

    test('returns Chinese title in chinese mode', () {
      expect(
        TitleResolver.resolve(vn, TitleDisplayMode.chinese),
        '美好的每一天',
      );
    });
  });

  group('SwrNotifier', () {
    test('emits cached data synchronously and updates after refresh', () async {
      SharedPreferences.setMockInitialValues({
        'test_key': '{"value":"stale"}',
      });
      final prefs = await SharedPreferences.getInstance();

      final notifier = SwrNotifier<String>(
        prefs: prefs,
        cacheKey: 'test_key',
        fetcher: () async => {'value': 'fresh'},
        parser: (json) => json['value'] as String,
      );

      expect(notifier.state.valueOrNull, 'stale');
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.valueOrNull, 'fresh');
      expect(prefs.getString('test_key'), '{"value":"fresh"}');
      notifier.dispose();
    });

    test('keeps cached data when refresh fails', () async {
      SharedPreferences.setMockInitialValues({
        'test_key': '{"value":"cached"}',
      });
      final prefs = await SharedPreferences.getInstance();

      final notifier = SwrNotifier<String>(
        prefs: prefs,
        cacheKey: 'test_key',
        fetcher: () async => throw VndbApiException(500, 'Server error'),
        parser: (json) => json['value'] as String,
      );

      expect(notifier.state.valueOrNull, 'cached');
      await notifier.refresh();
      expect(notifier.state.hasValue, isTrue);
      expect(notifier.state.valueOrNull, 'cached');
      notifier.dispose();
    });
  });

  group('AuthNotifier optimistic startup', () {
    test('starts authenticated immediately from PreloadedAuth and keeps session on non-401 error', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _FakeVndbClient(
        (_) async => throw VndbApiException(0, 'Network timeout'),
      );
      const preloaded = PreloadedAuth(
        token: 'tok-123',
        user: UserInfo(
          id: 'u1',
          username: 'tester',
          permissions: ['listread', 'listwrite'],
        ),
      );

      final notifier = AuthNotifier(client, prefs, preloaded);
      expect(notifier.state.status, AuthStatus.authenticated);
      expect(notifier.state.isAuthenticated, isTrue);
      expect(notifier.state.user?.id, 'u1');
      expect(client.token, 'tok-123');

      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.status, AuthStatus.authenticated);
      expect(notifier.state.isAuthenticated, isTrue);
      notifier.dispose();
    });

    test('clears session when background /authinfo returns 401', () async {
      SharedPreferences.setMockInitialValues({
        'vndb_user_id': 'u1',
        'vndb_username': 'tester',
      });
      final prefs = await SharedPreferences.getInstance();
      final client = _FakeVndbClient(
        (_) async => throw VndbApiException(401, 'Unauthorized'),
      );
      const preloaded = PreloadedAuth(
        token: 'bad-tok',
        user: UserInfo(id: 'u1', username: 'tester', permissions: ['listread']),
      );

      final notifier = AuthNotifier(client, prefs, preloaded);
      expect(notifier.state.status, AuthStatus.authenticated);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(notifier.state.status, AuthStatus.unauthenticated);
      expect(notifier.state.isAuthenticated, isFalse);
      expect(client.token, isNull);
      expect(prefs.getString('vndb_user_id'), isNull);
      notifier.dispose();
    });
  });

  group('VndbWebLengthService helpers', () {
    test('formatVndbIntDate formats partial and TBA dates', () {
      expect(formatVndbIntDate(20200131), '2020-01-31');
      expect(formatVndbIntDate(20200599), '2020-05');
      expect(formatVndbIntDate(20209999), '2020');
      expect(formatVndbIntDate(99999999), 'TBA');
      expect(formatVndbIntDate(0), 'TBA');
      expect(formatVndbIntDate(null), 'TBA');
    });

    test('parseLengthVoteHtml extracts VNLengthVote payload from pagevars', () {
      const sampleHtml = '''
<html><head><title>Edit play time</title></head><body>
<div id="widget1"></div>
<script type="application/json" id="pagevars">{"widget":{"VNLengthVote":[[1,{"vid":"v23740","title":"9-nine-","maycount":true,"votes":[{"id":123,"rid":["r66012"],"lang":["zh-Hans"],"length":630,"speed":1,"private":false,"notes":"all routes"}],"releases":[{"id":"r66012","title":"9-nine- Episode 1","alttitle":"","released":20200131,"rtype":"complete","lang":["zh-Hans","en"],"platforms":["win"]}]}]]}}</script>
</body></html>
''';
      final parsed = parseLengthVoteHtml(sampleHtml);
      expect(parsed, isNotNull);
      expect(parsed!.vid, 'v23740');
      expect(parsed.maycount, isTrue);
      expect(parsed.votes, hasLength(1));
      expect(parsed.votes.first.id, 123);
      expect(parsed.votes.first.hours, 10);
      expect(parsed.votes.first.minutes, 30);
      expect(parsed.votes.first.speed, 1);
      expect(parsed.releases, hasLength(1));
      expect(parsed.releases.first.formattedDate, '2020-01-31');

      expect(
        parseLengthVoteHtml('<html><body>No widget</body></html>'),
        isNull,
      );
    });

    test('LengthVoteEntry.toSubmitJson clears speed when private', () {
      const privateEntry = LengthVoteEntry(
        id: -1,
        rid: ['r1'],
        lang: ['ja'],
        length: 120,
        speed: 1,
        private: true,
        notes: 'secret',
      );
      expect(privateEntry.toSubmitJson()['speed'], isNull);
      expect(privateEntry.toSubmitJson()['private'], isTrue);

      const countedEntry = LengthVoteEntry(
        id: 10,
        rid: ['r1'],
        lang: ['ja'],
        length: 120,
        speed: 2,
        private: false,
        notes: 'fast',
      );
      expect(countedEntry.toSubmitJson()['speed'], 2);
      expect(countedEntry.toSubmitJson()['private'], isFalse);
    });

    test('extractAuthCookieFromHeaders parses vndb_auth cleanly', () {
      final cookie = extractAuthCookieFromHeaders([
        'vndb_samesite=1; Path=/; HttpOnly',
        'vndb_auth=0123456789abcdef0123456789abcdef01234567.u123; Path=/; Secure; HttpOnly',
      ]);
      expect(
        cookie,
        '0123456789abcdef0123456789abcdef01234567.u123',
      );
      expect(extractAuthCookieFromHeaders(['other=1']), isNull);
    });
  });

  group('UpdateChecker.compareVersions', () {
    test('compares semantic versions with optional prefixes and suffixes', () {
      expect(UpdateChecker.compareVersions('1.3.11', '1.3.10'), greaterThan(0));
      expect(
        UpdateChecker.compareVersions('v1.3.11-mod', '1.3.10'),
        greaterThan(0),
      );
      expect(UpdateChecker.compareVersions('1.3.11', 'v1.3.11+16'), 0);
      expect(UpdateChecker.compareVersions('1.3.9', '1.3.10'), lessThan(0));
    });
  });

  group('MD3 Expressive theme & glass widgets', () {
    test('AppTheme exposes AppGlassTheme for light and dark modes', () {
      final light = AppTheme.light(seedColor: const Color(0xFF3B82F6));
      final dark = AppTheme.dark(seedColor: const Color(0xFF06B6D4));

      final lightGlass = light.extension<AppGlassTheme>();
      final darkGlass = dark.extension<AppGlassTheme>();

      expect(lightGlass, isNotNull);
      expect(darkGlass, isNotNull);
      expect(lightGlass!.isLight, isTrue);
      expect(darkGlass!.isLight, isFalse);
      expect(light.scaffoldBackgroundColor, Colors.transparent);
      expect(dark.scaffoldBackgroundColor, Colors.transparent);

      final zeroGlass = AppTheme.light(
        seedColor: const Color(0xFF3B82F6),
        glassOpacity: 0.0,
      ).extension<AppGlassTheme>()!;
      expect(zeroGlass.glassSurface, Colors.transparent);
      expect(zeroGlass.glassBorder.a, greaterThan(0.0));
      expect(zeroGlass.hairlineDivider.a, greaterThan(0.0));

      final zeroGlassHiddenBorder = AppTheme.light(
        seedColor: const Color(0xFF3B82F6),
        glassOpacity: 0.0,
        hideCardBorder: true,
      ).extension<AppGlassTheme>()!;
      expect(zeroGlassHiddenBorder.glassSurface, Colors.transparent);
      expect(zeroGlassHiddenBorder.glassBorder, Colors.transparent);
      expect(zeroGlassHiddenBorder.hairlineDivider.a, greaterThan(0.0));
    });

    test('ThemeNotifier persists auroraFlow and glassOpacity preferences',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.auroraFlow, isTrue);
      expect(notifier.state.glassOpacity, closeTo(0.54, 0.001));

      await notifier.setAuroraFlow(false);
      expect(notifier.state.auroraFlow, isFalse);
      expect(prefs.getBool('theme_aurora_flow'), isFalse);

      await notifier.setGlassOpacity(0.35);
      expect(notifier.state.glassOpacity, closeTo(0.35, 0.001));
      expect(prefs.getDouble('theme_glass_opacity'), closeTo(0.35, 0.001));

      await notifier.setGlassOpacity(0.0); // 0% fully transparent allowed
      expect(notifier.state.glassOpacity, closeTo(0.0, 0.001));

      expect(notifier.state.showAvatar, isTrue);
      await notifier.setShowAvatar(false);
      expect(notifier.state.showAvatar, isFalse);
      expect(prefs.getBool('theme_show_avatar'), isFalse);

      final customOrder = [
        HomeModule.stats,
        HomeModule.menuGrid,
        HomeModule.recentChanges,
      ];
      await notifier.setHomeModuleOrder(customOrder);
      expect(notifier.state.homeModuleOrder.first, HomeModule.stats);
      expect(notifier.state.homeModuleOrder[1], HomeModule.menuGrid);
      expect(
        notifier.state.homeModuleOrder.length,
        HomeModule.values.length,
      );

      await notifier.resetHomeModuleOrder();
      expect(notifier.state.homeModuleOrder, HomeModule.values);
      notifier.dispose();
    });

    testWidgets('GlassCard, GlassGroupCard, GeminiGlowPill, and ScallopedBadge render cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_background': 'none',
        'theme_mode': 'light',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const ThemedBackground(
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      GeminiGlowPill(
                        animate: false,
                        child: Text('搜索视觉小说'),
                      ),
                      GlassCard(
                        child: Text('单层磨砂卡片'),
                      ),
                      GlassGroupCard(
                        children: [
                          ListTile(title: Text('设置项 A')),
                          ListTile(title: Text('设置项 B')),
                        ],
                      ),
                      ScallopedBadge(
                        child: Text('9.0'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('搜索视觉小说'), findsOneWidget);
      expect(find.text('单层磨砂卡片'), findsOneWidget);
      expect(find.text('设置项 A'), findsOneWidget);
      expect(find.text('设置项 B'), findsOneWidget);
      expect(find.text('9.0'), findsOneWidget);
    });

    testWidgets(
        'GlassChip is transparent when unselected at 0% opacity and uses theme primary when selected',
        (tester) async {
      final theme = AppTheme.dark(
        seedColor: const Color(0xFF10B981),
        glassOpacity: 0.0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Wrap(
              children: [
                GlassChip(
                  key: const ValueKey('unselected_chip'),
                  label: '未选中标签',
                  onTap: () {},
                ),
                GlassChip(
                  key: const ValueKey('selected_chip'),
                  label: '已选中标签',
                  selected: true,
                  showCheckmark: true,
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      );

      final unselectedContainer = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('unselected_chip')),
          matching: find.byType(Container),
        ),
      );
      final unselectedDeco =
          unselectedContainer.decoration! as BoxDecoration;
      expect(unselectedDeco.color, Colors.transparent);
      expect(unselectedDeco.border, isNull);

      final selectedContainer = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(const ValueKey('selected_chip')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final selectedDeco = selectedContainer.decoration! as BoxDecoration;
      expect(selectedDeco.color, theme.colorScheme.primary);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    test(
        'ThemeNotifier persists swipe mode, autoCollapse, list tab order, and per-sort directions',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.horizontalSwipeMode, HorizontalSwipeMode.innerTabs);
      expect(notifier.state.mode, ThemeMode.light);
      expect(notifier.state.backgroundId, 'none');
      expect(notifier.state.autoCollapseTopBar, false);
      expect(notifier.state.listTabOrder, ListTabDef.defaultKeys);
      expect(notifier.state.listSortField, 'vote');
      expect(notifier.state.isListSortReverse('vote'), true);

      await notifier.setHorizontalSwipeMode(HorizontalSwipeMode.mainPages);
      await notifier.setAutoCollapseTopBar(true);
      await notifier.setListTabOrder(['5', '1', 'all']);
      await notifier.setListSort('finished', reverse: false);
      await notifier.setListSort('rating', reverse: true);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.horizontalSwipeMode, HorizontalSwipeMode.mainPages);
      expect(reloaded.state.autoCollapseTopBar, true);
      expect(reloaded.state.listTabOrder.take(3).toList(), ['5', '1', 'all']);
      expect(
        reloaded.state.listTabOrder.length,
        ListTabDef.defaultKeys.length,
      );
      expect(reloaded.state.listSortField, 'rating');
      expect(reloaded.state.isListSortReverse('finished'), false);
      expect(reloaded.state.isListSortReverse('rating'), true);

      await reloaded.resetListTabOrder();
      expect(reloaded.state.listTabOrder, ListTabDef.defaultKeys);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets('SlidingPillTabStrip renders and switches tabs smoothly',
        (tester) async {
      int selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(seedColor: const Color(0xFF3B82F6)),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SlidingPillTabStrip(
                items: const [
                  SlidingPillTabItem(label: '全部'),
                  SlidingPillTabItem(label: '在玩'),
                  SlidingPillTabItem(label: '已完成'),
                ],
                selectedIndex: selected,
                onSelected: (i) => setState(() => selected = i),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('在玩'));
      await tester.pumpAndSettle();
      expect(selected, 1);

      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(selected, 2);
    });

    testWidgets(
        'SlidingPillTabStrip interpolates capsule synchronously with TabController animation',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(seedColor: const Color(0xFFFF5C9E)),
          home: DefaultTabController(
            length: 3,
            child: Builder(
              builder: (context) {
                final controller = DefaultTabController.of(context);
                return Scaffold(
                  body: Column(
                    children: [
                      SlidingPillTabStrip(
                        items: const [
                          SlidingPillTabItem(label: '全部'),
                          SlidingPillTabItem(label: '在玩'),
                          SlidingPillTabItem(label: '已完成'),
                        ],
                        selectedIndex: controller.index,
                        positionAnimation: controller.animation,
                        onSelected: controller.animateTo,
                      ),
                      Expanded(
                        child: TabBarView(
                          controller: controller,
                          children: const [
                            Center(child: Text('A')),
                            Center(child: Text('B')),
                            Center(child: Text('C')),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Simulate mid-swipe fractional offset on TabController (halfway 0 -> 1).
      final tabCtx = tester.element(find.byType(TabBarView));
      final controller = DefaultTabController.of(tabCtx);
      final initialLeft = tester
          .widget<Positioned>(find.byType(Positioned).first)
          .left!;
      controller.offset = 0.5;
      await tester.pump();
      final midLeft = tester
          .widget<Positioned>(find.byType(Positioned).first)
          .left!;
      expect(midLeft, greaterThan(initialLeft));
    });
  });

  group('VNora fixes & VndbRichText', () {
    test('ListEndpoint.patchList sends explicit null when clearing fields', () async {
      String? capturedPath;
      Map<String, dynamic>? capturedBody;
      final client = _FakeVndbClient(
        (_) async => const {},
        onPatch: (path, body) {
          capturedPath = path;
          capturedBody = body;
        },
      );
      final endpoint = ListEndpoint(client);

      await endpoint.patchList(
        'v17',
        clearNotes: true,
        clearStarted: true,
        clearFinished: true,
      );

      expect(capturedPath, '/ulist/v17');
      expect(capturedBody!.containsKey('notes'), isTrue);
      expect(capturedBody!['notes'], isNull);
      expect(capturedBody!.containsKey('started'), isTrue);
      expect(capturedBody!['started'], isNull);
      expect(capturedBody!.containsKey('finished'), isTrue);
      expect(capturedBody!['finished'], isNull);
    });

    testWidgets('VndbRichText renders BBCode and reveals spoiler on tap',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(seedColor: const Color(0xFFFF5C9E)),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: VndbRichText(
                text: 'Intro [b]bold[/b] and [spoiler]secret ending[/spoiler].',
              ),
            ),
          ),
        ),
      );

      final richText = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(richText.textSpan!.toPlainText(), contains('bold'));
      expect(richText.textSpan!.toPlainText(), contains('【剧透，点击显示】'));
      expect(richText.textSpan!.toPlainText(), isNot(contains('secret ending')));
    });

    test('friendlyErrorMessage converts network and HTTP errors to Chinese', () {
      expect(
        friendlyErrorMessage(
          VndbApiException(0, "Network error: Failed host lookup: 'api.vndb.org'"),
        ),
        contains('无法连接到 VNDB 服务器'),
      );
      expect(
        friendlyErrorMessage(VndbApiException(401, 'Unauthorized')),
        contains('重新登录'),
      );
      expect(
        friendlyErrorMessage(VndbApiException(503, 'Service Unavailable')),
        contains('503'),
      );
    });

    test('ThemeNotifier persists listDateDisplay setting', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.listDateDisplay, ListDateDisplay.playDates);
      await notifier.setListDateDisplay(ListDateDisplay.releaseDate);
      expect(prefs.getString('list_date_display'), 'releaseDate');

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.listDateDisplay, ListDateDisplay.releaseDate);

      await reloaded.setListDateDisplay(ListDateDisplay.none);
      expect(ThemeNotifier(prefs).state.listDateDisplay, ListDateDisplay.none);

      notifier.dispose();
      reloaded.dispose();
    });
  });
}
