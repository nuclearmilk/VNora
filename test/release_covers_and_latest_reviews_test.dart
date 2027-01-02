import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/release_endpoint.dart';
import 'package:vnora/core/api/endpoints/vn_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/models/image_ref.dart';
import 'package:vnora/core/models/query_result.dart';
import 'package:vnora/core/models/release.dart';
import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/endpoints_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/translation_service.dart';
import 'package:vnora/core/services/vndb_web_data_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/core/theme/title_resolver.dart';
import 'package:vnora/features/releases/release_list_page.dart';
import 'package:vnora/features/reviews/latest_reviews_page.dart';
import 'package:vnora/features/vn_browse/vn_browse_page.dart';
import 'package:vnora/widgets/release_card.dart';

const _sampleSiteReviewsHtml = '''
<main><article><h1>Browse reviews</h1></article>
<nav><menu class="browsetabs"><li><a href="?o=d&amp;p=1&amp;s=id&amp;u=0" class="highlightselected">1</a></li><li><a href="?o=d&amp;p=328&amp;s=id&amp;u=0">328</a></li><li><a href="?o=d&amp;p=2&amp;s=id&amp;u=0" rel="next">next ›</a></li></menu></nav>
<article class="browse reviewlist"><table class="stripe">
<thead><tr><td class="tc1">Date</td><td class="tc2">By</td><td class="tc3">Vote</td><td class="tc4">Type</td><td class="tc5">Review</td><td class="tc7">C#</td><td class="tc8">Last comment</td></tr></thead>
<tr><td class="tc1">2027-01-02</td><td class="tc2"><a href="/u258543">ZeroInspiration</a></td><td class="tc3">8.5</td><td class="tc4">Long</td><td class="tc5"><a href="/w19468" lang="ja-Latn" title="魔法使いの夜">Mahoutsukai no Yoru</a></td><td class="tc7">3</td><td class="tc8"><a href="/u362401">SuperHeroX</a> @ <a href="/w19468.3#last">2027-01-02 at 12:30</a></td></tr>
<tr><td class="tc1">2027-01-01</td><td class="tc2"><a href="/u358649">redtatters</a></td><td class="tc3">-</td><td class="tc4">Short</td><td class="tc5"><a href="/w19461" title="Exodus Guilty">Exodus Guilty</a></td><td class="tc7">0</td><td class="tc8"></td></tr>
</table></article></main>
''';

const _sampleFullReviewWithSubjectHtml = '''
<main><article><h1>Review of Mahoutsukai no Yoru</h1>
<table class="fullreview">
<tr><td>Subject</td><td><a href="/v777" lang="ja-Latn" title="魔法使いの夜">Mahoutsukai no Yoru</a></td></tr>
<tr><td>By</td><td><span>Helpfulness: 14<br /><strong>Vote: 8.5</strong></span><a href="/u258543">ZeroInspiration</a> on 2027-01-02</td></tr>
<tr><td>Review</td><td>Stunning visuals and unforgettable atmosphere.</td></tr>
</table></article></main>
''';

class _RecordingReleaseEndpoint extends ReleaseEndpoint {
  _RecordingReleaseEndpoint() : super(VndbClient());

  final List<({String term, bool upcoming, int page})> calls = [];

  @override
  Future<QueryResult<Release>> search(
    String term, {
    int page = 1,
    int results = 20,
    bool upcoming = false,
    CancelToken? cancelToken,
  }) async {
    calls.add((term: term, upcoming: upcoming, page: page));
    return QueryResult<Release>(
      results: [
        Release(
          id: upcoming ? 'r200' : 'r100',
          title: upcoming ? 'Upcoming VN Release' : 'Chikan no Licence',
          released: upcoming ? '2027-03-01' : '2027-01-02',
          platforms: const ['win'],
          official: upcoming,
          patch: !upcoming,
          freeware: !upcoming,
          vns: const [
            ReleaseVn(
              id: 'v11084',
              title: 'Parent VN Title',
              rtype: 'complete',
              image: ImageRef(
                id: 'cv149296',
                url: 'https://t.vndb.org/cv/96/149296.jpg',
                thumbnail: 'https://t.vndb.org/cv.t/96/149296.jpg',
              ),
            ),
          ],
        ),
      ],
      more: false,
    );
  }
}

class _FakeWebDataService extends VndbWebDataService {
  final List<({int page, LatestReviewSortField sort, bool descending})> calls =
      [];

  @override
  Future<SiteReviewsPageData> fetchLatestReviews({
    int page = 1,
    LatestReviewSortField sort = LatestReviewSortField.date,
    bool descending = true,
    CancelToken? cancelToken,
  }) async {
    calls.add((page: page, sort: sort, descending: descending));
    return parseSiteReviewsHtml(_sampleSiteReviewsHtml, requestedPage: page);
  }

  @override
  Future<VnFullReview?> fetchFullReview(
    String reviewId, {
    CancelToken? cancelToken,
  }) async {
    return parseFullReviewHtml(_sampleFullReviewWithSubjectHtml, reviewId);
  }
}

class _FakeTranslationService extends TranslationService {
  @override
  Future<MachineTranslationResult> translateWithMeta(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    TranslationEngine? engine,
    CancelToken? cancelToken,
  }) async {
    return const MachineTranslationResult(
      text: '令人惊叹的视觉表现与难忘的氛围。',
      engine: TranslationEngine.google,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Release cover fallback', () {
    test('prefers pkgfront > other release image > linked VN cover image', () {
      // 1. No release images -> falls back to linked VN image.
      final fallbackOnly = Release.fromJson({
        'id': 'r175260',
        'title': 'Higurashi no Naku Koro ni Sui',
        'images': const [],
        'vns': [
          {
            'id': 'v67',
            'title': 'Higurashi no Naku Koro ni',
            'rtype': 'complete',
            'image': {
              'id': 'cv75600',
              'url': 'https://t.vndb.org/cv/00/75600.jpg',
              'thumbnail': 'https://t.vndb.org/cv.t/00/75600.jpg',
            },
          },
        ],
      });
      expect(fallbackOnly.coverUrl, 'https://t.vndb.org/cv.t/00/75600.jpg');
      expect(fallbackOnly.primaryImage?.id, 'cv75600');

      // 2. Multiple release images -> prefers pkgfront over pkgback.
      final withPkgFront = Release.fromJson({
        'id': 'r999',
        'title': 'Boxed Release',
        'images': [
          {
            'id': 'ri1',
            'type': 'pkgback',
            'thumbnail': 'https://t.vndb.org/ri.t/01/1.jpg',
          },
          {
            'id': 'ri2',
            'type': 'pkgfront',
            'thumbnail': 'https://t.vndb.org/ri.t/02/2.jpg',
            'url': 'https://t.vndb.org/ri/02/2.jpg',
          },
        ],
        'vns': [
          {
            'id': 'v1',
            'title': 'Parent',
            'image': {'thumbnail': 'https://t.vndb.org/cv.t/01/1.jpg'},
          },
        ],
      });
      expect(withPkgFront.coverUrl, 'https://t.vndb.org/ri.t/02/2.jpg');
      expect(withPkgFront.primaryImage?.id, 'ri2');
    });
  });

  group('ReleaseListPage redesigned list format', () {
    testWidgets(
        'renders horizontal ReleaseListCard layout, Chinese title, and switches 刚刚发售/即将发售',
        (tester) async {
      final endpoint = _RecordingReleaseEndpoint();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [releaseEndpointProvider.overrideWithValue(endpoint)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const ReleaseListPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('发行版本'), findsOneWidget);
      expect(find.byType(ReleaseListCard), findsOneWidget);
      expect(find.text('Chikan no Licence'), findsOneWidget);
      expect(find.text('Parent VN Title'), findsOneWidget);
      expect(endpoint.calls.last.upcoming, isFalse);

      await tester.tap(find.text('即将发售'));
      await tester.pumpAndSettle();

      expect(endpoint.calls.last.upcoming, isTrue);
      expect(find.text('Upcoming VN Release'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('LatestReviewsPage & site-wide review parser', () {
    test('parseSiteReviewsHtml and parseFullReviewHtml extract all fields cleanly',
        () {
      final page = parseSiteReviewsHtml(_sampleSiteReviewsHtml);
      expect(page.totalPages, 328);
      expect(page.hasNext, isTrue);
      expect(page.entries, hasLength(2));

      final first = page.entries.first;
      expect(first.reviewId, 'w19468');
      expect(first.date, '2027-01-02');
      expect(first.userId, 'u258543');
      expect(first.username, 'ZeroInspiration');
      expect(first.voteText, '8.5');
      expect(first.localizedLength, '长评');
      expect(first.vnTitle, 'Mahoutsukai no Yoru');
      expect(first.vnOriginalTitle, '魔法使いの夜');
      expect(first.commentCount, 3);
      expect(first.lastCommentUser, 'SuperHeroX');
      expect(first.lastCommentTime, '2027-01-02 at 12:30');

      final second = page.entries[1];
      expect(second.voteText, isNull);
      expect(second.localizedLength, '短评');

      final full =
          parseFullReviewHtml(_sampleFullReviewWithSubjectHtml, 'w19468');
      expect(full, isNotNull);
      expect(full!.vnId, 'v777');
      expect(full.vnTitle, 'Mahoutsukai no Yoru');
      expect(full.voteText, '8.5');
      expect(full.helpfulness, 14);
      expect(full.body, 'Stunning visuals and unforgettable atmosphere.');
    });

    testWidgets(
        'LatestReviewsPage supports sorting, full review sheet auto-translate, and VN navigation',
        (tester) async {
      SharedPreferences.setMockInitialValues({'auto_translate': true});
      final prefs = await SharedPreferences.getInstance();
      final webSvc = _FakeWebDataService();
      final transSvc = _FakeTranslationService();
      addTearDown(webSvc.close);
      addTearDown(transSvc.close);

      final pushed = <String>[];
      final router = GoRouter(
        initialLocation: '/reviews',
        routes: [
          GoRoute(
            path: '/reviews',
            builder: (_, __) => const LatestReviewsPage(),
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
            vndbWebDataServiceProvider.overrideWithValue(webSvc),
            translationServiceProvider.overrideWithValue(transSvc),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('最新评测'), findsOneWidget);
      expect(find.text('Mahoutsukai no Yoru'), findsOneWidget);
      expect(find.text('魔法使いの夜'), findsOneWidget);
      expect(find.text('ZeroInspiration'), findsOneWidget);

      // Switch sort to 最近回复.
      await tester.tap(find.text('最近回复'));
      await tester.pumpAndSettle();
      expect(webSvc.calls.last.sort, LatestReviewSortField.lastComment);
      expect(webSvc.calls.last.descending, isTrue);

      // Open full review sheet -> auto-translates & exposes 查看作品详情 button.
      await tester.tap(find.text('Mahoutsukai no Yoru'));
      await tester.pumpAndSettle();
      expect(find.text('令人惊叹的视觉表现与难忘的氛围。'), findsOneWidget);
      expect(find.text('查看作品详情'), findsOneWidget);

      await tester.tap(find.text('查看作品详情'));
      await tester.pumpAndSettle();
      expect(pushed, ['/vn/v777']);
      expect(tester.takeException(), isNull);
    });
  });

  group('VnBrowsePage initial sort (Recent Changes More)', () {
    testWidgets('queries sort=id descending when initialSort is id',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vnEndpoint = _RecordingVnEndpoint();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            vnEndpointProvider.overrideWithValue(vnEndpoint),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const VnBrowsePage(initialSort: 'id'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(vnEndpoint.calls, hasLength(1));
      expect(vnEndpoint.calls.first.sort, 'id');
      expect(vnEndpoint.calls.first.reverse, isTrue);
      expect(find.text('Pentastory: Snow Burn'), findsOneWidget);
      expect(find.text('添加日期 (ID)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('TitleResolver release & original title display', () {
    test(
        'resolveRelease & secondaryRelease respect romanized/japanese/chinese and fall back to linked VN titles',
        () {
      final jpRelease = Release.fromJson({
        'id': 'r173213',
        'title': 'Mekakare Demo',
        'alttitle': '目隠彼-メカカレ- 体験版',
        'languages': [
          {'lang': 'ja', 'main': true, 'title': '目隠彼-メカカレ- 体験版'},
        ],
      });
      expect(
        TitleResolver.resolveRelease(jpRelease, TitleDisplayMode.japanese),
        '目隠彼-メカカレ- 体験版',
      );
      expect(
        TitleResolver.secondaryRelease(jpRelease, TitleDisplayMode.japanese),
        'Mekakare Demo',
      );
      expect(
        TitleResolver.resolveRelease(jpRelease, TitleDisplayMode.chinese),
        '目隠彼-メカカレ- 体験版',
      );
      expect(
        TitleResolver.resolveRelease(jpRelease, TitleDisplayMode.romanized),
        'Mekakare Demo',
      );

      // Localized English release with null alttitle -> resolves linked VN's original/Chinese title.
      final enPatchRelease = Release.fromJson({
        'id': 'r175260',
        'title': 'Higurashi no Naku Koro ni Sui',
        'alttitle': null,
        'languages': [
          {'lang': 'en', 'main': true, 'title': 'Higurashi no Naku Koro ni Sui'},
        ],
        'vns': [
          {
            'id': 'v67',
            'title': 'Higurashi no Naku Koro ni',
            'alttitle': 'ひぐらしのなく頃に',
            'titles': [
              {'lang': 'ja', 'main': true, 'title': 'ひぐらしのなく頃に'},
              {'lang': 'zh-Hans', 'main': false, 'title': '寒蝉鸣泣之时 出题篇'},
            ],
          },
        ],
      });
      expect(
        TitleResolver.resolveRelease(enPatchRelease, TitleDisplayMode.japanese),
        'ひぐらしのなく頃に',
      );
      expect(
        TitleResolver.secondaryRelease(
          enPatchRelease,
          TitleDisplayMode.japanese,
        ),
        'Higurashi no Naku Koro ni Sui',
      );
      expect(
        TitleResolver.resolveRelease(enPatchRelease, TitleDisplayMode.chinese),
        '寒蝉鸣泣之时 出题篇',
      );

      // English-original release -> no duplicate subtitle.
      final enOrigRelease = Release.fromJson({
        'id': 'r174577',
        'title': 'Love Love Netanyahu',
        'alttitle': null,
        'vns': [
          {
            'id': 'v72156',
            'title': 'Love Love Netanyahu',
            'alttitle': null,
            'titles': [
              {'lang': 'en', 'main': true, 'title': 'Love Love Netanyahu'},
            ],
          },
        ],
      });
      expect(
        TitleResolver.resolveRelease(enOrigRelease, TitleDisplayMode.japanese),
        'Love Love Netanyahu',
      );
      expect(
        TitleResolver.secondaryRelease(
          enOrigRelease,
          TitleDisplayMode.japanese,
        ),
        isNull,
      );
    });

    testWidgets(
        'ReleaseListCard and ReleaseCard render original title when titleDisplay is japanese',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_title_display': 'japanese',
      });
      final prefs = await SharedPreferences.getInstance();
      final release = Release.fromJson({
        'id': 'r173213',
        'title': 'Mekakare Demo',
        'alttitle': '目隠彼-メカカレ- 体験版',
        'released': '2027-01-03',
        'platforms': ['win'],
        'official': true,
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(width: 162, child: ReleaseCard(release: release)),
                  ReleaseListCard(release: release),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both ReleaseCard and ReleaseListCard display the original title.
      expect(find.text('目隠彼-メカカレ- 体験版'), findsNWidgets(2));
      // ReleaseListCard keeps the romanized title as subtitle.
      expect(find.text('Mekakare Demo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _RecordingVnEndpoint extends VnEndpoint {
  _RecordingVnEndpoint() : super(VndbClient());

  final List<({String? sort, bool reverse, int page})> calls = [];

  @override
  Future<QueryResult<Vn>> query({
    Object? filters,
    String fields = '',
    String? sort,
    bool reverse = false,
    int results = 20,
    int page = 1,
    String? user,
    bool count = false,
    bool compactFilters = false,
    bool normalizedFilters = false,
    CancelToken? cancelToken,
  }) async {
    calls.add((sort: sort, reverse: reverse, page: page));
    return QueryResult<Vn>(
      results: const [
        Vn(
          id: 'v99999',
          title: 'Pentastory: Snow Burn',
          released: '2027-01-01',
        ),
      ],
      more: false,
    );
  }
}
