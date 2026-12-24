import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/vndb_web_data_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/vn_detail/length_votes_view_page.dart';
import 'package:vnora/features/vn_detail/vn_all_votes_page.dart';
import 'package:vnora/features/vn_detail/vn_reviews_tab.dart';
import 'package:vnora/features/vn_detail/vn_vote_stats_card.dart';

const _sampleVoteStatsHtml = '''
<article id="stats"><h1>User stats</h1><div class="votestats">
<table class="votegraph">
<thead><tr><td colspan="2">Vote stats</td></tr></thead>
<tfoot><tr><td colspan="2">4916 votes (rank 57)<br />8.47 average (rank 56)</td></tr></tfoot>
<tr><td class="number">10</td><td class="graph"><div style="width: 216px"> </div>1308</td></tr>
<tr><td class="number">9</td><td class="graph"><div style="width: 250px"> </div>1511</td></tr>
<tr><td class="number">8</td><td class="graph"><div style="width: 200px"> </div>1210</td></tr>
<tr><td class="number">7</td><td class="graph"><div style="width: 87px"> </div>527</td></tr>
<tr><td class="number">6</td><td class="graph"><div style="width: 29px"> </div>179</td></tr>
<tr><td class="number">5</td><td class="graph"><div style="width: 15px"> </div>93</td></tr>
<tr><td class="number">4</td><td class="graph"><div style="width: 6px"> </div>37</td></tr>
<tr><td class="number">3</td><td class="graph"><div style="width: 4px"> </div>25</td></tr>
<tr><td class="number">2</td><td class="graph"><div style="width: 2px"> </div>17</td></tr>
<tr><td class="number">1</td><td class="graph"><div style="width: 1px"> </div>9</td></tr>
</table>
<table class="recentvotes stripe">
<thead><tr><td colspan="3">Recent votes<span>(<a href="/v20424/votes">show all</a>)</span></td></tr></thead>
<tfoot><tr><td colspan="3"><a href="/v20424/reviews#review">40 reviews »</a></td></tr></tfoot>
<tr><td><a href="/u370670">haruto1919</a></td><td>10</td><td>2026-12-24</td></tr>
<tr><td><a href="/u279698">seadkoblue</a></td><td>9</td><td>2026-12-24</td></tr>
</table>
</div></article>
''';

const _sampleLengthVotesHtml = '''
<main><article><h1>Length votes for Summer Pockets</h1>
<table><thead><tr><td>Speed</td><td>Median</td><td>Average</td><td>Stddev</td><td># Votes</td></tr></thead>
<tr><td>Slow</td><td>82h<span class="small">44m</span></td><td>89h<span class="small">59m</span></td><td>34h<span class="small">4m</span></td><td>59</td></tr>
<tr><td>Normal</td><td>56h<span class="small">7m</span></td><td>59h<span class="small">28m</span></td><td>19h<span class="small">11m</span></td><td>201</td></tr>
<tr><td>Fast</td><td>37h<span class="small">42m</span></td><td>38h<span class="small">7m</span></td><td>12h<span class="small">46m</span></td><td>124</td></tr>
<tr><td>Total</td><td>51h<span class="small">48m</span></td><td>57h<span class="small">16m</span></td><td>26h<span class="small">37m</span></td><td>384</td></tr>
</table></article>
<nav><menu class="browsetabs"><li><a href="?p=1&amp;s=w" class="highlightselected">1</a></li><li><a href="?p=9&amp;s=w">9</a></li><li><a href="?p=2&amp;s=w" rel="next">next ›</a></li></menu></nav>
<article class="browse lengthlist"><table class="stripe">
<tr><td class="tc1">2026-12-12</td><td class="tc2"><a href="/u353227">AQE</a></td><td class="tc3">52h<span class="small">30m</span></td><td class="tc4">Normal</td><td class="tc5"><abbr class="icon-lang-zh-Hans" title="Chinese (simplified)"></abbr><a href="/r102263">r102263</a></td><td class="tc6">all steam achievements</td></tr>
<tr><td class="tc1">2026-12-19</td><td class="tc2"><a href="/u373274">piercechan</a></td><td class="tc3">68h</td><td class="tc4">-</td><td class="tc5"><abbr class="icon-lang-en" title="English"></abbr><a href="/r72801">r72801</a></td><td class="tc6"></td></tr>
</table></article></main>
''';

const _sampleReviewsHtml = '''
<main><article><h1>Reviews</h1><p class="browseopts"><a href="/v20424/reviews?l=0#review">Short (16)</a><a href="/v20424/reviews?l=1#review">Medium (13)</a><a href="/v20424/reviews?l=2#review">Long (11)</a><a href="/v20424/reviews#review" class="optselected">All (40)</a></p></article>
<div class="reviews">
<article><div><span>Long by <a href="/u146210">bamario</a> on 2023-05-19</span><a href="/r65665">r65665</a><span>2/10</span></div><div></div><div><span>&lt;<a href="/report/w6667">report</a>></span><label class="review_spoil"><input type="checkbox" class="hidden" /><div>Spoilers ahead.<br><br>Detailed critique... <a href="/w6667#review"> Read more »</a></div><span class="fake_link">This review contains spoilers, click to view.</span></label></div><div><a href="/w6667#threadstart">8 comments</a><span><span id="widget1"></span><small> 21 points</small></span></div></article>
<article><div><span>Short by <a href="/u174811">omegoa</a> on 2021-11-02</span><a href="/r69513">r69513</a><span>7/10</span></div><div></div><div><span>&lt;<a href="/report/w3083">report</a>></span>Great music &amp; art!</div><div><a href="/w3083#threadstart">2 comments</a><span><span id="widget2"></span><small> 15 points</small></span></div></article>
</div></main>
''';

const _sampleFullReviewHtml = '''
<main><article><h1>Review of Summer Pockets</h1>
<table class="fullreview">
<tr><td>By</td><td><span>Helpfulness: 21<br /><strong>Vote: 2</strong></span><a href="/u146210">bamario</a> on 2023-05-19<small> last updated on 2024-12-25</small></td></tr>
<tr class="reviewspoil"><td>Review</td><td>Paragraph one.<br><br>Paragraph two &amp; finale.</td></tr>
</table></article></main>
''';

const _sampleAllVotesHtml = '''
<main><article><h1>Votes for D.C. II</h1></article>
<nav><menu class="browsetabs"><li><a href="?o=d&amp;p=1&amp;s=date" class="highlightselected">1</a></li><li><a href="?o=d&amp;p=39&amp;s=date">39</a></li><li><a href="?o=d&amp;p=2&amp;s=date" rel="next">next ›</a></li></menu></nav>
<article class="browse votelist"><table class="stripe">
<tr><td class="tc1">2026-12-13</td><td class="tc2">7</td><td class="tc3"><a href="/u367371">wanhua111</a></td></tr>
<tr><td class="tc1">2026-12-02</td><td class="tc2">8.5</td><td class="tc3"><small>hidden</small></td></tr>
</table></article></main>
''';

class _FakeWebDataService extends VndbWebDataService {
  @override
  Future<VnLengthVotesPageData> fetchLengthVotes(
    String vnId, {
    int page = 1,
    LengthVoteSortField sort = LengthVoteSortField.date,
    bool descending = true,
    dynamic cancelToken,
  }) async {
    return parseVnLengthVotesHtml(_sampleLengthVotesHtml, requestedPage: page);
  }

  @override
  Future<VnAllVotesPageData> fetchAllVotes(
    String vnId, {
    int page = 1,
    VnVotesSortField sort = VnVotesSortField.date,
    bool descending = true,
    dynamic cancelToken,
  }) async {
    return parseVnAllVotesHtml(_sampleAllVotesHtml, requestedPage: page);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VNDB web HTML parsers', () {
    test('parseVnVoteStatsHtml extracts histogram, ranks, recent votes & review count',
        () {
      final stats = parseVnVoteStatsHtml(_sampleVoteStatsHtml);
      expect(stats, isNotNull);
      expect(stats!.totalVotes, 4916);
      expect(stats.voteRank, 57);
      expect(stats.averageScore, closeTo(8.47, 0.001));
      expect(stats.averageRank, 56);
      expect(stats.buckets[10], 1308);
      expect(stats.buckets[9], 1511);
      expect(stats.buckets[1], 9);
      expect(stats.peakScore, 9);
      expect(stats.reviewCount, 40);
      expect(stats.recentVotes, hasLength(2));
      expect(stats.recentVotes.first.userId, 'u370670');
      expect(stats.recentVotes.first.username, 'haruto1919');
      expect(stats.recentVotes.first.scoreText, '10');
    });

    test('parseVnLengthVotesHtml extracts summary table, pagination & user rows',
        () {
      final data = parseVnLengthVotesHtml(_sampleLengthVotesHtml);
      expect(data.summaryRows, hasLength(4));
      expect(data.summaryRows.first.speed, 'Slow');
      expect(data.summaryRows.first.median, '82h 44m');
      expect(data.summaryRows.last.speed, 'Total');
      expect(data.summaryRows.last.votes, 384);
      expect(data.totalPages, 9);
      expect(data.hasNext, isTrue);

      expect(data.entries, hasLength(2));
      expect(data.entries.first.username, 'AQE');
      expect(data.entries.first.userId, 'u353227');
      expect(data.entries.first.timeText, '52h 30m');
      expect(data.entries.first.speed, 'Normal');
      expect(data.entries.first.releases.first.id, 'r102263');
      expect(data.entries.first.releases.first.langCode, 'zh-Hans');
      expect(data.entries.first.notes, 'all steam achievements');
      expect(data.entries[1].localizedSpeed, '未计入');
    });

    test('parseVnReviewsHtml extracts counts, spoiler flag, truncation & bodies',
        () {
      final data = parseVnReviewsHtml(_sampleReviewsHtml);
      expect(data.shortCount, 16);
      expect(data.mediumCount, 13);
      expect(data.longCount, 11);
      expect(data.allCount, 40);
      expect(data.reviews, hasLength(2));

      final first = data.reviews.first;
      expect(first.reviewId, 'w6667');
      expect(first.lengthLabel, 'Long');
      expect(first.userId, 'u146210');
      expect(first.username, 'bamario');
      expect(first.releaseId, 'r65665');
      expect(first.scoreText, '2/10');
      expect(first.hasSpoilers, isTrue);
      expect(first.isTruncated, isTrue);
      expect(first.commentCount, 8);
      expect(first.points, 21);

      final second = data.reviews[1];
      expect(second.hasSpoilers, isFalse);
      expect(second.isTruncated, isFalse);
      expect(second.excerpt, 'Great music & art!');
    });

    test('parseFullReviewHtml extracts full review body and metadata', () {
      final full = parseFullReviewHtml(_sampleFullReviewHtml, 'w6667');
      expect(full, isNotNull);
      expect(full!.username, 'bamario');
      expect(full.date, '2023-05-19');
      expect(full.lastUpdated, '2024-12-25');
      expect(full.voteText, '2');
      expect(full.helpfulness, 21);
      expect(full.hasSpoilers, isTrue);
      expect(full.body, 'Paragraph one.\n\nParagraph two & finale.');
    });

    test('parseVnAllVotesHtml extracts paginated public & hidden votes', () {
      final data = parseVnAllVotesHtml(_sampleAllVotesHtml);
      expect(data.totalPages, 39);
      expect(data.hasNext, isTrue);
      expect(data.entries, hasLength(2));
      expect(data.entries.first.userId, 'u367371');
      expect(data.entries.first.username, 'wanhua111');
      expect(data.entries.first.scoreText, '7');
      expect(data.entries.first.isHidden, isFalse);
      expect(data.entries[1].scoreText, '8.5');
      expect(data.entries[1].isHidden, isTrue);
    });
  });

  group('ThemeNotifier.showDetailReviewsTab default & persistence', () {
    test('defaults to false and persists changes', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.showDetailReviewsTab, isFalse);

      await notifier.setShowDetailReviewsTab(true);
      expect(notifier.state.showDetailReviewsTab, isTrue);
      expect(prefs.getBool('show_detail_reviews_tab'), isTrue);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.showDetailReviewsTab, isTrue);

      notifier.dispose();
      reloaded.dispose();
    });
  });

  group('New VN detail widgets', () {
    testWidgets('VnVoteStatsSection renders theme-colored chart and responds to bar tap',
        (tester) async {
      final stats = parseVnVoteStatsHtml(_sampleVoteStatsHtml)!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vnVoteStatsProvider('v20424').overrideWith((_) async => stats),
          ],
          child: MaterialApp(
            theme: AppTheme.light(
              seedColor: const Color(0xFFFF5C9E),
              glassOpacity: 0.0,
            ),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: VnVoteStatsSection(vnId: 'v20424'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('投票分布'), findsOneWidget);
      expect(find.text('8.47'), findsOneWidget);
      expect(find.text('共 4916 票'), findsOneWidget);
      expect(find.textContaining('最多 9 分'), findsOneWidget);
      expect(find.text('haruto1919'), findsOneWidget);

      // Tap score 10 row to inspect it interactively
      await tester.tap(find.text('1308'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 10 分'), findsOneWidget);
    });

    testWidgets('VnReviewsTab hides spoiler until tapped and shows filter counts',
        (tester) async {
      final page = parseVnReviewsHtml(_sampleReviewsHtml);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vnReviewsProvider((
              vnId: 'v20424',
              filter: ReviewLengthFilter.all,
            )).overrideWith((_) async => page),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF10B981)),
            home: const Scaffold(
              body: VnReviewsTab(vnId: 'v20424'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部 (40)'), findsOneWidget);
      expect(find.text('短评 (16)'), findsOneWidget);
      expect(find.text('该评论包含剧透，点击查看'), findsOneWidget);
      expect(find.text('Great music & art!'), findsOneWidget);

      // Tap spoiler shield to reveal content
      await tester.tap(find.text('该评论包含剧透，点击查看'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Detailed critique'), findsOneWidget);
      expect(find.text('阅读全文'), findsOneWidget);
    });

    testWidgets('LengthVotesViewPage renders summary table and user vote cards',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeSvc = _FakeWebDataService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            vndbWebDataServiceProvider.overrideWithValue(fakeSvc),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFFFF5C9E)),
            home: const LengthVotesViewPage(
              vnId: 'v20424',
              vnTitle: 'Summer Pockets',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('游玩时长分布汇总'), findsOneWidget);
      expect(find.text('共 384 票'), findsOneWidget);
      expect(find.text('51h 48m'), findsOneWidget);
      expect(find.text('AQE'), findsOneWidget);
      expect(find.text('52h 30m'), findsOneWidget);
      expect(find.text('all steam achievements'), findsOneWidget);
    });

    testWidgets('VnAllVotesPage renders sort bar, public voters, and hidden users',
        (tester) async {
      final fakeSvc = _FakeWebDataService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vndbWebDataServiceProvider.overrideWithValue(fakeSvc),
            vnVoteStatsProvider('v266').overrideWith((_) async => null),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFFFF5C9E)),
            home: const VnAllVotesPage(
              vnId: 'v266',
              vnTitle: 'D.C.II',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部投票'), findsOneWidget);
      expect(find.text('wanhua111'), findsOneWidget);
      expect(find.text('★ 7'), findsOneWidget);
      expect(find.text('隐藏用户'), findsOneWidget);
      expect(find.text('★ 8.5'), findsOneWidget);
      expect(find.text('加载第 2 页'), findsOneWidget);
    });
  });
}
