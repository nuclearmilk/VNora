import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/http_adapter_factory.dart';
import '../api/vndb_client.dart';
import '../constants/app_constants.dart';
import '../providers/cache_utils.dart';

/// A single recent vote row shown on a VN's VNDB stats block.
class VnRecentVote {
  const VnRecentVote({
    required this.userId,
    required this.username,
    required this.scoreText,
    required this.date,
  });

  final String userId;
  final String username;
  final String scoreText;
  final String date;
}

/// Vote distribution histogram (`10..1`) & recent votes parsed from `/<vid>`.
class VnVoteStatsData {
  const VnVoteStatsData({
    required this.buckets,
    required this.totalVotes,
    this.voteRank,
    this.averageScore,
    this.averageRank,
    this.recentVotes = const [],
    this.reviewCount = 0,
  });

  /// Map of score `1..10` -> vote count.
  final Map<int, int> buckets;
  final int totalVotes;
  final int? voteRank;
  final double? averageScore;
  final int? averageRank;
  final List<VnRecentVote> recentVotes;
  final int reviewCount;

  bool get hasVotes => totalVotes > 0;

  int get maxBucketCount =>
      buckets.values.fold<int>(0, (a, b) => a > b ? a : b);

  int get peakScore {
    var bestScore = 10;
    var bestCount = -1;
    for (var s = 10; s >= 1; s--) {
      final c = buckets[s] ?? 0;
      if (c > bestCount) {
        bestCount = c;
        bestScore = s;
      }
    }
    return bestScore;
  }
}

/// Summary row for a reading speed bucket on `/<vid>/lengthvotes`.
class LengthVoteSummaryRow {
  const LengthVoteSummaryRow({
    required this.speed,
    required this.median,
    required this.average,
    required this.stddev,
    required this.votes,
  });

  /// `'Slow'`, `'Normal'`, `'Fast'`, or `'Total'`.
  final String speed;
  final String median;
  final String average;
  final String stddev;
  final int votes;

  String get localizedSpeed => switch (speed.toLowerCase()) {
        'slow' => '较慢',
        'normal' => '正常',
        'fast' => '较快',
        'total' => '总计',
        _ => speed,
      };
}

/// A release tag attached to a public play time vote row.
class LengthVoteReleaseRef {
  const LengthVoteReleaseRef({
    required this.id,
    this.langCode,
    this.langTitle,
  });

  final String id;
  final String? langCode;
  final String? langTitle;
}

/// A single user's public length vote row on `/<vid>/lengthvotes`.
class PublicLengthVoteEntry {
  const PublicLengthVoteEntry({
    required this.date,
    required this.userId,
    required this.username,
    required this.timeText,
    required this.speed,
    this.releases = const [],
    this.notes = '',
  });

  final String date;
  final String userId;
  final String username;
  final String timeText;

  /// `'Slow'`, `'Normal'`, `'Fast'`, or `'-'`.
  final String speed;
  final List<LengthVoteReleaseRef> releases;
  final String notes;

  String get localizedSpeed => switch (speed.toLowerCase()) {
        'slow' => '较慢',
        'normal' => '正常',
        'fast' => '较快',
        '-' => '未计入',
        _ => speed,
      };
}

/// Parsed page from `/<vid>/lengthvotes?p=<page>&s=<sort>`.
class VnLengthVotesPageData {
  const VnLengthVotesPageData({
    this.summaryRows = const [],
    this.entries = const [],
    this.currentPage = 1,
    this.totalPages = 1,
    this.hasNext = false,
  });

  final List<LengthVoteSummaryRow> summaryRows;
  final List<PublicLengthVoteEntry> entries;
  final int currentPage;
  final int totalPages;
  final bool hasNext;
}

/// Sort codes supported by VNDB's `/<vid>/lengthvotes?s=<code>`.
enum LengthVoteSortField {
  date('日期', 'w', '0'),
  time('时长', '1w', '10'),
  speed('速度', '2w', '20'),
  user('用户', '3w', '30');

  const LengthVoteSortField(this.label, this.descCode, this.ascCode);

  final String label;
  final String descCode;
  final String ascCode;

  String code({required bool descending}) => descending ? descCode : ascCode;
}

/// Length filter options on VNDB's `/<vid>/reviews?l=...`.
enum ReviewLengthFilter {
  all('全部', null),
  short('短评', 0),
  medium('中评', 1),
  long('长评', 2);

  const ReviewLengthFilter(this.label, this.queryParam);

  final String label;
  final int? queryParam;
}

/// One user review card parsed from `/<vid>/reviews`.
class VnReviewItem {
  const VnReviewItem({
    required this.reviewId,
    required this.lengthLabel,
    required this.userId,
    required this.username,
    required this.date,
    this.releaseId,
    this.scoreText,
    this.hasSpoilers = false,
    required this.excerpt,
    this.isTruncated = false,
    this.commentCount = 0,
    this.points = 0,
  });

  /// Review ID such as `w6667`.
  final String reviewId;

  /// `'Short'`, `'Medium'`, or `'Long'`.
  final String lengthLabel;
  final String userId;
  final String username;
  final String date;
  final String? releaseId;
  final String? scoreText;
  final bool hasSpoilers;
  final String excerpt;
  final bool isTruncated;
  final int commentCount;
  final int points;

  String get localizedLength => switch (lengthLabel.toLowerCase()) {
        'short' => '短评',
        'medium' => '中评',
        'long' => '长评',
        _ => lengthLabel,
      };
}

/// Parsed review listing from `/<vid>/reviews`.
class VnReviewsPageData {
  const VnReviewsPageData({
    this.reviews = const [],
    this.shortCount = 0,
    this.mediumCount = 0,
    this.longCount = 0,
    this.allCount = 0,
  });

  final List<VnReviewItem> reviews;
  final int shortCount;
  final int mediumCount;
  final int longCount;
  final int allCount;

  int countFor(ReviewLengthFilter filter) => switch (filter) {
        ReviewLengthFilter.all => allCount,
        ReviewLengthFilter.short => shortCount,
        ReviewLengthFilter.medium => mediumCount,
        ReviewLengthFilter.long => longCount,
      };
}

/// Full review text parsed from `/w<id>`.
class VnFullReview {
  const VnFullReview({
    required this.reviewId,
    required this.body,
    this.vnId,
    this.vnTitle,
    this.userId,
    this.username,
    this.date,
    this.lastUpdated,
    this.voteText,
    this.helpfulness,
    this.hasSpoilers = false,
  });

  final String reviewId;
  final String body;
  final String? vnId;
  final String? vnTitle;
  final String? userId;
  final String? username;
  final String? date;
  final String? lastUpdated;
  final String? voteText;
  final int? helpfulness;
  final bool hasSpoilers;
}

/// Sort fields supported by VNDB's `/w` site-wide latest reviews table.
enum LatestReviewSortField {
  date('最新发布', 'id'),
  lastComment('最近回复', 'lastpost');

  const LatestReviewSortField(this.label, this.queryParam);

  final String label;
  final String queryParam;
}

/// One row from VNDB's `/w?t=review` site-wide latest reviews table.
class SiteReviewEntry {
  const SiteReviewEntry({
    required this.reviewId,
    required this.date,
    required this.userId,
    required this.username,
    required this.lengthLabel,
    required this.vnTitle,
    this.vnOriginalTitle,
    this.voteText,
    this.commentCount = 0,
    this.lastCommentUser,
    this.lastCommentTime,
  });

  final String reviewId;
  final String date;
  final String userId;
  final String username;
  final String lengthLabel;
  final String vnTitle;
  final String? vnOriginalTitle;
  final String? voteText;
  final int commentCount;
  final String? lastCommentUser;
  final String? lastCommentTime;

  String get localizedLength => switch (lengthLabel.toLowerCase()) {
        'short' => '短评',
        'medium' => '中评',
        'long' => '长评',
        _ => lengthLabel,
      };
}

/// Paginated site-wide reviews parsed from `/w`.
class SiteReviewsPageData {
  const SiteReviewsPageData({
    this.entries = const [],
    this.currentPage = 1,
    this.totalPages = 1,
    this.hasNext = false,
  });

  final List<SiteReviewEntry> entries;
  final int currentPage;
  final int totalPages;
  final bool hasNext;
}

/// Sort fields supported by VNDB's `/<vid>/votes?s=...&o=...`.
enum VnVotesSortField {
  date('日期', 'date'),
  vote('评分', 'vote'),
  user('用户', 'title');

  const VnVotesSortField(this.label, this.queryParam);

  final String label;
  final String queryParam;
}

/// A single vote row parsed from `/<vid>/votes`.
class VnPublicVoteRow {
  const VnPublicVoteRow({
    required this.date,
    required this.scoreText,
    this.userId = '',
    this.username = '',
    this.isHidden = false,
  });

  final String date;
  final String scoreText;
  final String userId;
  final String username;
  final bool isHidden;
}

/// Parsed paginated votes table from `/<vid>/votes`.
class VnAllVotesPageData {
  const VnAllVotesPageData({
    this.entries = const [],
    this.currentPage = 1,
    this.totalPages = 1,
    this.hasNext = false,
  });

  final List<VnPublicVoteRow> entries;
  final int currentPage;
  final int totalPages;
  final bool hasNext;
}

final _brTagRe = RegExp(r'<br\s*/?>', caseSensitive: false);
final _closePTagRe = RegExp(r'</p\s*>', caseSensitive: false);
final _htmlTagRe = RegExp(r'<[^>]+>');
final _htmlEntityRe = RegExp(r'&(?:#x([0-9a-fA-F]+)|#(\d+)|([a-zA-Z]+));');
final _multiBlankLineRe = RegExp(r'\n{3,}');
final _multiWhitespaceRe = RegExp(r'\s+');

const _namedHtmlEntities = <String, String>{
  'nbsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'rsquo': '’',
  'lsquo': '‘',
  'rdquo': '”',
  'ldquo': '“',
  'mdash': '—',
  'ndash': '–',
  'hellip': '…',
};

final _statsArticleRe = RegExp(
  r'<article\b[^>]*\bid="stats"[^>]*>([\s\S]*?)</article>',
  caseSensitive: false,
);
final _statsBarRowRe = RegExp(
  r'<tr>\s*<td\s+class="number">\s*(\d+)\s*</td>\s*<td\s+class="graph">[\s\S]*?</div>\s*(\d+)\s*</td>\s*</tr>',
  caseSensitive: false,
);
final _statsVotesRe = RegExp(
  r'(\d+)\s+votes?(?:\s*\(rank\s*(\d+)\))?',
  caseSensitive: false,
);
final _statsAvgRe = RegExp(
  r'(\d+(?:\.\d+)?)\s+average(?:\s*\(rank\s*(\d+)\))?',
  caseSensitive: false,
);
final _recentVotesTableRe = RegExp(
  r'<table\b[^>]*class="[^"]*recentvotes[^"]*"[^>]*>([\s\S]*?)</table>',
  caseSensitive: false,
);
final _recentVoteRowRe = RegExp(
  r'<tr>\s*<td><a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a></td>\s*<td>([^<]+)</td>\s*<td>([^<]+)</td>\s*</tr>',
  caseSensitive: false,
);
final _reviewCountRe = RegExp(
  r'/reviews#review"[^>]*>\s*(\d+)\s+review',
  caseSensitive: false,
);
final _lengthSummaryTableRe = RegExp(
  r'<h1>\s*Length votes for[\s\S]*?<table[^>]*>([\s\S]*?)</table>',
  caseSensitive: false,
);
final _lengthSummaryRowRe = RegExp(
  r'<tr>\s*<td>(Slow|Normal|Fast|Total)</td>\s*<td>([\s\S]*?)</td>\s*<td>([\s\S]*?)</td>\s*<td>([\s\S]*?)</td>\s*<td>(\d+)</td>\s*</tr>',
  caseSensitive: false,
);
final _browseTabsRe = RegExp(
  r'<menu\s+class="browsetabs">([\s\S]*?)</menu>',
  caseSensitive: false,
);
final _pageParamRe = RegExp(r'\bp=(\d+)');
final _lengthListArticleRe = RegExp(
  r'<article\s+class="[^"]*lengthlist[^"]*">([\s\S]*?)</article>',
  caseSensitive: false,
);
final _lengthRowRe = RegExp(
  r'<tr>\s*<td\s+class="tc1">([\s\S]*?)</td>\s*<td\s+class="tc2">([\s\S]*?)</td>\s*<td\s+class="tc3">([\s\S]*?)</td>\s*<td\s+class="tc4">([\s\S]*?)</td>\s*<td\s+class="tc5">([\s\S]*?)</td>\s*<td\s+class="tc6">([\s\S]*?)</td>\s*</tr>',
  caseSensitive: false,
);
final _userAnchorRe = RegExp(
  r'<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>',
  caseSensitive: false,
);
final _langIconRe = RegExp(
  r'class="icon-lang-([a-zA-Z0-9-]+)"(?:\s+title="([^"]*)")?',
);
final _releaseAnchorRe = RegExp(r'<a\s+href="/(r\d+)"[^>]*>');
final _voteListArticleRe = RegExp(
  r'<article\s+class="[^"]*votelist[^"]*">([\s\S]*?)</article>',
  caseSensitive: false,
);
final _voteRowRe = RegExp(
  r'<tr>\s*<td\s+class="tc1">([\s\S]*?)</td>\s*<td\s+class="tc2">([\s\S]*?)</td>\s*<td\s+class="tc3">([\s\S]*?)</td>\s*</tr>',
  caseSensitive: false,
);
final _compactDurationRe = RegExp(r'(\d+h)(\d+m)');
final _browseOptsRe = RegExp(
  r'<p\s+class="browseopts">([\s\S]*?)</p>',
  caseSensitive: false,
);
final _shortCountRe = RegExp(r'Short\s*\((\d+)\)', caseSensitive: false);
final _mediumCountRe = RegExp(r'Medium\s*\((\d+)\)', caseSensitive: false);
final _longCountRe = RegExp(r'Long\s*\((\d+)\)', caseSensitive: false);
final _allCountRe = RegExp(r'All\s*\((\d+)\)', caseSensitive: false);
final _reviewsContainerRe = RegExp(
  r'<div\s+class="reviews">([\s\S]*?)</div>\s*(?:</main>|<nav|<article|<footer|$)',
  caseSensitive: false,
);
final _reviewArticleRe = RegExp(r'<article>([\s\S]*?)</article>', caseSensitive: false);
final _reviewHeaderRe = RegExp(
  r'<span>\s*(Short|Medium|Long)\s+by\s+<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>\s+on\s+(\d{4}-\d{2}-\d{2})\s*</span>',
  caseSensitive: false,
);
final _reviewScoreRe = RegExp(r'<span>(\d+(?:\.\d+)?/10)</span>');
final _reviewIdRe = RegExp(r'/(w\d+)(?:[#"?]|$)');
final _reviewSpoilBodyRe = RegExp(
  r'<label\s+class="review_spoil">[\s\S]*?<div>([\s\S]*?)</div>\s*<span\s+class="fake_link">',
  caseSensitive: false,
);
final _reviewPlainBodyRe = RegExp(
  r'<div></div><div>(?:<span>&lt;<a\s+href="/report/w\d+"[^>]*>report</a>(?:&gt;|>)</span>)?([\s\S]*?)</div>\s*<div>',
  caseSensitive: false,
);
final _reviewReadMoreRe = RegExp(
  r'<a\s+href="/w\d+#review"[^>]*>[\s\S]*?</a>',
  caseSensitive: false,
);
final _reviewCommentsRe = RegExp(r'(\d+)\s+comments?', caseSensitive: false);
final _reviewPointsRe = RegExp(r'(-?\d+)\s+points?', caseSensitive: false);
final _fullReviewTableRe = RegExp(
  r'<table\s+class="fullreview">([\s\S]*?)</table>',
  caseSensitive: false,
);
final _fullReviewUserRe = RegExp(
  r'<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>\s+on\s+(\d{4}-\d{2}-\d{2})',
  caseSensitive: false,
);
final _fullReviewUpdatedRe = RegExp(
  r'last updated on\s+(\d{4}-\d{2}-\d{2})',
  caseSensitive: false,
);
final _fullReviewVoteRe = RegExp(
  r'Vote:\s*(\d+(?:\.\d+)?)',
  caseSensitive: false,
);
final _fullReviewHelpfulRe = RegExp(
  r'Helpfulness:\s*(-?\d+)',
  caseSensitive: false,
);
final _fullReviewBodyRe = RegExp(
  r'<td>\s*Review\s*</td>\s*<td>([\s\S]*?)</td>\s*</tr>',
  caseSensitive: false,
);

/// Decodes common HTML entities and strips HTML tags cleanly while optionally
/// preserving `<br>` paragraph breaks.
String decodeHtmlText(String raw, {bool preserveLineBreaks = false}) {
  var text = raw;
  if (preserveLineBreaks) {
    text = text.replaceAll(_brTagRe, '\n');
    text = text.replaceAll(_closePTagRe, '\n\n');
  }
  text = text.replaceAll(_htmlTagRe, '');
  if (text.contains('&')) {
    text = text.replaceAllMapped(_htmlEntityRe, (m) {
      final hex = m.group(1);
      if (hex != null) {
        final code = int.tryParse(hex, radix: 16);
        return code != null ? String.fromCharCode(code) : m.group(0)!;
      }
      final dec = m.group(2);
      if (dec != null) {
        final code = int.tryParse(dec);
        return code != null ? String.fromCharCode(code) : m.group(0)!;
      }
      final name = m.group(3);
      return _namedHtmlEntities[name] ?? m.group(0)!;
    });
  }

  if (preserveLineBreaks) {
    final lines = text
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((line) => line.trim())
        .toList();
    return lines.join('\n').replaceAll(_multiBlankLineRe, '\n\n').trim();
  }
  return text.replaceAll(_multiWhitespaceRe, ' ').trim();
}

/// Parses `<article id="stats">` (vote histogram + recent votes + review count)
/// from a VNDB visual novel HTML page (`https://vndb.org/v<id>`).
VnVoteStatsData? parseVnVoteStatsHtml(String html) {
  final statsMatch = _statsArticleRe.firstMatch(html);
  if (statsMatch == null) return null;
  final section = statsMatch.group(1)!;

  final buckets = <int, int>{for (var i = 1; i <= 10; i++) i: 0};
  var sumFromBars = 0;
  for (final m in _statsBarRowRe.allMatches(section)) {
    final score = int.tryParse(m.group(1) ?? '');
    final count = int.tryParse(m.group(2) ?? '');
    if (score != null && score >= 1 && score <= 10 && count != null) {
      buckets[score] = count;
      sumFromBars += count;
    }
  }

  int totalVotes = sumFromBars;
  int? voteRank;
  final votesMatch = _statsVotesRe.firstMatch(section);
  if (votesMatch != null) {
    totalVotes = int.tryParse(votesMatch.group(1) ?? '') ?? totalVotes;
    voteRank = int.tryParse(votesMatch.group(2) ?? '');
  }

  double? averageScore;
  int? averageRank;
  final avgMatch = _statsAvgRe.firstMatch(section);
  if (avgMatch != null) {
    averageScore = double.tryParse(avgMatch.group(1) ?? '');
    averageRank = int.tryParse(avgMatch.group(2) ?? '');
  }

  final recentVotes = <VnRecentVote>[];
  final recentTableMatch = _recentVotesTableRe.firstMatch(section);
  if (recentTableMatch != null) {
    final tableBody = recentTableMatch.group(1)!;
    for (final m in _recentVoteRowRe.allMatches(tableBody)) {
      recentVotes.add(
        VnRecentVote(
          userId: m.group(1)!.toLowerCase(),
          username: decodeHtmlText(m.group(2)!),
          scoreText: decodeHtmlText(m.group(3)!),
          date: decodeHtmlText(m.group(4)!),
        ),
      );
    }
  }

  var reviewCount = 0;
  final reviewCountMatch = _reviewCountRe.firstMatch(section);
  if (reviewCountMatch != null) {
    reviewCount = int.tryParse(reviewCountMatch.group(1) ?? '') ?? 0;
  }

  return VnVoteStatsData(
    buckets: buckets,
    totalVotes: totalVotes,
    voteRank: voteRank,
    averageScore: averageScore,
    averageRank: averageRank,
    recentVotes: recentVotes,
    reviewCount: reviewCount,
  );
}

/// Parses `/<vid>/lengthvotes` HTML into structured summary table + paginated votes.
VnLengthVotesPageData parseVnLengthVotesHtml(
  String html, {
  int requestedPage = 1,
}) {
  final summaryRows = <LengthVoteSummaryRow>[];
  final summaryTableMatch = _lengthSummaryTableRe.firstMatch(html);
  if (summaryTableMatch != null) {
    final tableHtml = summaryTableMatch.group(1)!;
    for (final m in _lengthSummaryRowRe.allMatches(tableHtml)) {
      summaryRows.add(
        LengthVoteSummaryRow(
          speed: decodeHtmlText(m.group(1)!),
          median: _formatCompactDuration(decodeHtmlText(m.group(2)!)),
          average: _formatCompactDuration(decodeHtmlText(m.group(3)!)),
          stddev: _formatCompactDuration(decodeHtmlText(m.group(4)!)),
          votes: int.tryParse(m.group(5) ?? '') ?? 0,
        ),
      );
    }
  }

  var totalPages = requestedPage;
  var hasNext = false;
  final tabsMatch = _browseTabsRe.firstMatch(html);
  if (tabsMatch != null) {
    final tabsHtml = tabsMatch.group(1)!;
    hasNext = tabsHtml.contains('rel="next"');
    for (final m in _pageParamRe.allMatches(tabsHtml)) {
      final p = int.tryParse(m.group(1) ?? '') ?? 1;
      if (p > totalPages) totalPages = p;
    }
  }

  final entries = <PublicLengthVoteEntry>[];
  final listArticleMatch = _lengthListArticleRe.firstMatch(html);
  if (listArticleMatch != null) {
    final tableHtml = listArticleMatch.group(1)!;
    for (final m in _lengthRowRe.allMatches(tableHtml)) {
      final date = decodeHtmlText(m.group(1)!);
      final userCell = m.group(2)!;
      final userMatch = _userAnchorRe.firstMatch(userCell);
      final userId = userMatch?.group(1)?.toLowerCase() ?? '';
      final username = userMatch != null
          ? decodeHtmlText(userMatch.group(2)!)
          : decodeHtmlText(userCell);

      final timeText = _formatCompactDuration(decodeHtmlText(m.group(3)!));
      final speed = decodeHtmlText(m.group(4)!);

      final relCell = m.group(5)!;
      final langMatch = _langIconRe.firstMatch(relCell);
      final langCode = langMatch?.group(1);
      final langTitle = langMatch?.group(2);
      final releases = <LengthVoteReleaseRef>[];
      for (final rm in _releaseAnchorRe.allMatches(relCell)) {
        releases.add(
          LengthVoteReleaseRef(
            id: rm.group(1)!.toLowerCase(),
            langCode: langCode,
            langTitle: langTitle,
          ),
        );
      }

      final notes = decodeHtmlText(m.group(6)!);

      entries.add(
        PublicLengthVoteEntry(
          date: date,
          userId: userId,
          username: username,
          timeText: timeText,
          speed: speed,
          releases: releases,
          notes: notes,
        ),
      );
    }
  }

  return VnLengthVotesPageData(
    summaryRows: summaryRows,
    entries: entries,
    currentPage: requestedPage,
    totalPages: totalPages,
    hasNext: hasNext,
  );
}

/// Parses `/<vid>/votes` HTML into paginated public vote rows.
VnAllVotesPageData parseVnAllVotesHtml(
  String html, {
  int requestedPage = 1,
}) {
  var totalPages = requestedPage;
  var hasNext = false;
  final tabsMatch = _browseTabsRe.firstMatch(html);
  if (tabsMatch != null) {
    final tabsHtml = tabsMatch.group(1)!;
    hasNext = tabsHtml.contains('rel="next"');
    for (final m in _pageParamRe.allMatches(tabsHtml)) {
      final p = int.tryParse(m.group(1) ?? '') ?? 1;
      if (p > totalPages) totalPages = p;
    }
  }

  final entries = <VnPublicVoteRow>[];
  final listArticleMatch = _voteListArticleRe.firstMatch(html);
  if (listArticleMatch != null) {
    final tableHtml = listArticleMatch.group(1)!;
    for (final m in _voteRowRe.allMatches(tableHtml)) {
      final date = decodeHtmlText(m.group(1)!);
      final scoreText = decodeHtmlText(m.group(2)!);
      final userCell = m.group(3)!;
      final userMatch = _userAnchorRe.firstMatch(userCell);
      if (userMatch != null) {
        entries.add(
          VnPublicVoteRow(
            date: date,
            scoreText: scoreText,
            userId: userMatch.group(1)!.toLowerCase(),
            username: decodeHtmlText(userMatch.group(2)!),
            isHidden: false,
          ),
        );
      } else {
        final rawUser = decodeHtmlText(userCell);
        final hidden = rawUser.isEmpty || rawUser.toLowerCase() == 'hidden';
        entries.add(
          VnPublicVoteRow(
            date: date,
            scoreText: scoreText,
            username: hidden ? '' : rawUser,
            isHidden: hidden,
          ),
        );
      }
    }
  }

  return VnAllVotesPageData(
    entries: entries,
    currentPage: requestedPage,
    totalPages: totalPages,
    hasNext: hasNext,
  );
}

String _formatCompactDuration(String raw) {
  return raw.replaceAllMapped(
    _compactDurationRe,
    (m) => '${m.group(1)} ${m.group(2)}',
  );
}

/// Parses `/<vid>/reviews` HTML into filter counts and review items.
VnReviewsPageData parseVnReviewsHtml(String html) {
  var shortCount = 0;
  var mediumCount = 0;
  var longCount = 0;
  var allCount = 0;

  final optsMatch = _browseOptsRe.firstMatch(html);
  if (optsMatch != null) {
    final opts = optsMatch.group(1)!;
    shortCount = int.tryParse(_shortCountRe.firstMatch(opts)?.group(1) ?? '') ?? 0;
    mediumCount =
        int.tryParse(_mediumCountRe.firstMatch(opts)?.group(1) ?? '') ?? 0;
    longCount = int.tryParse(_longCountRe.firstMatch(opts)?.group(1) ?? '') ?? 0;
    allCount = int.tryParse(_allCountRe.firstMatch(opts)?.group(1) ?? '') ??
        (shortCount + mediumCount + longCount);
  }

  final reviews = <VnReviewItem>[];
  final containerMatch = _reviewsContainerRe.firstMatch(html);
  final reviewsBlock = containerMatch?.group(1) ?? '';
  if (reviewsBlock.isEmpty) {
    return VnReviewsPageData(
      shortCount: shortCount,
      mediumCount: mediumCount,
      longCount: longCount,
      allCount: allCount,
    );
  }

  for (final am in _reviewArticleRe.allMatches(reviewsBlock)) {
    final card = am.group(1)!;

    final headerMatch = _reviewHeaderRe.firstMatch(card);
    if (headerMatch == null) continue;

    final lengthLabel = headerMatch.group(1)!;
    final userId = headerMatch.group(2)!.toLowerCase();
    final username = decodeHtmlText(headerMatch.group(3)!);
    final date = headerMatch.group(4)!;

    final firstDivEnd = card.indexOf('</div>');
    final firstDiv = firstDivEnd > 0 ? card.substring(0, firstDivEnd) : card;
    final relMatch = _releaseAnchorRe.firstMatch(firstDiv);
    final releaseId = relMatch?.group(1)?.toLowerCase();
    final scoreMatch = _reviewScoreRe.firstMatch(firstDiv);
    final scoreText = scoreMatch?.group(1);

    final idMatch = _reviewIdRe.firstMatch(card);
    final reviewId = idMatch?.group(1)?.toLowerCase() ?? '';

    final hasSpoilers = card.contains('class="review_spoil"');
    var rawBody = '';
    if (hasSpoilers) {
      rawBody = _reviewSpoilBodyRe.firstMatch(card)?.group(1) ?? '';
    } else {
      rawBody = _reviewPlainBodyRe.firstMatch(card)?.group(1) ?? '';
    }

    final isTruncated = rawBody.contains('Read more');
    rawBody = rawBody.replaceAll(_reviewReadMoreRe, '');
    final excerpt = decodeHtmlText(rawBody, preserveLineBreaks: true);

    final commentCount =
        int.tryParse(_reviewCommentsRe.firstMatch(card)?.group(1) ?? '') ?? 0;
    final points =
        int.tryParse(_reviewPointsRe.firstMatch(card)?.group(1) ?? '') ?? 0;

    reviews.add(
      VnReviewItem(
        reviewId: reviewId,
        lengthLabel: lengthLabel,
        userId: userId,
        username: username,
        date: date,
        releaseId: releaseId,
        scoreText: scoreText,
        hasSpoilers: hasSpoilers,
        excerpt: excerpt,
        isTruncated: isTruncated,
        commentCount: commentCount,
        points: points,
      ),
    );
  }

  return VnReviewsPageData(
    reviews: reviews,
    shortCount: shortCount,
    mediumCount: mediumCount,
    longCount: longCount,
    allCount: allCount > 0 ? allCount : reviews.length,
  );
}

final _fullReviewSubjectRe = RegExp(
  r'<td>\s*Subject\s*</td>\s*<td>[\s\S]*?<a\s+href="/(v\d+)"[^>]*>([\s\S]*?)</a>',
  caseSensitive: false,
);
final _siteReviewsArticleRe = RegExp(
  r'<article[^>]*class="[^"]*reviewlist[^"]*"[^>]*>([\s\S]*?)</article>',
  caseSensitive: false,
);
final _siteReviewRowRe = RegExp(
  r'<tr>\s*<td\s+class="tc1">([\s\S]*?)</td>\s*<td\s+class="tc2">([\s\S]*?)</td>\s*<td\s+class="tc3">([\s\S]*?)</td>\s*<td\s+class="tc4">([\s\S]*?)</td>\s*<td\s+class="tc5">([\s\S]*?)</td>\s*<td\s+class="tc7">([\s\S]*?)</td>\s*<td\s+class="tc8">([\s\S]*?)</td>\s*</tr>',
  caseSensitive: false,
);
final _siteReviewLinkRe = RegExp(
  r'<a\s+href="/(w\d+)"([^>]*)>([\s\S]*?)</a>',
  caseSensitive: false,
);
final _htmlTitleAttrRe = RegExp(r'title="([^"]*)"', caseSensitive: false);
final _lastCommentTimeRe = RegExp(
  r'<a\s+href="/w\d+\.\d+#last"[^>]*>([\s\S]*?)</a>',
  caseSensitive: false,
);

/// Parses a standalone full review page (`https://vndb.org/w<id>`).
VnFullReview? parseFullReviewHtml(String html, String reviewId) {
  final tableMatch = _fullReviewTableRe.firstMatch(html);
  if (tableMatch == null) return null;
  final table = tableMatch.group(1)!;

  final hasSpoilers = table.contains('class="reviewspoil"') ||
      html.contains('id="reviewspoil"');

  final subjectMatch = _fullReviewSubjectRe.firstMatch(table);
  final userMatch = _fullReviewUserRe.firstMatch(table);
  final updatedMatch = _fullReviewUpdatedRe.firstMatch(table);
  final voteMatch = _fullReviewVoteRe.firstMatch(table);
  final helpfulMatch = _fullReviewHelpfulRe.firstMatch(table);
  final bodyMatch = _fullReviewBodyRe.firstMatch(table);
  if (bodyMatch == null) return null;

  final body = decodeHtmlText(bodyMatch.group(1)!, preserveLineBreaks: true);
  return VnFullReview(
    reviewId: reviewId,
    body: body,
    vnId: subjectMatch?.group(1)?.toLowerCase(),
    vnTitle:
        subjectMatch != null ? decodeHtmlText(subjectMatch.group(2)!) : null,
    userId: userMatch?.group(1)?.toLowerCase(),
    username: userMatch != null ? decodeHtmlText(userMatch.group(2)!) : null,
    date: userMatch?.group(3),
    lastUpdated: updatedMatch?.group(1),
    voteText: voteMatch?.group(1),
    helpfulness: int.tryParse(helpfulMatch?.group(1) ?? ''),
    hasSpoilers: hasSpoilers,
  );
}

/// Parses VNDB's site-wide latest reviews table (`/w?t=review`).
SiteReviewsPageData parseSiteReviewsHtml(
  String html, {
  int requestedPage = 1,
}) {
  var totalPages = requestedPage;
  var hasNext = false;
  final tabsMatch = _browseTabsRe.firstMatch(html);
  if (tabsMatch != null) {
    final tabsHtml = tabsMatch.group(1)!;
    hasNext = tabsHtml.contains('rel="next"');
    for (final m in _pageParamRe.allMatches(tabsHtml)) {
      final p = int.tryParse(m.group(1) ?? '') ?? 1;
      if (p > totalPages) totalPages = p;
    }
  }

  final entries = <SiteReviewEntry>[];
  final articleMatch = _siteReviewsArticleRe.firstMatch(html);
  if (articleMatch != null) {
    final tableHtml = articleMatch.group(1)!;
    for (final m in _siteReviewRowRe.allMatches(tableHtml)) {
      final date = decodeHtmlText(m.group(1)!);
      final userCell = m.group(2)!;
      final userMatch = _userAnchorRe.firstMatch(userCell);
      final userId = userMatch?.group(1)?.toLowerCase() ?? '';
      final username = userMatch != null
          ? decodeHtmlText(userMatch.group(2)!)
          : decodeHtmlText(userCell);

      final rawVote = decodeHtmlText(m.group(3)!);
      final voteText =
          (rawVote.isEmpty || rawVote == '-') ? null : rawVote;
      final lengthLabel = decodeHtmlText(m.group(4)!);

      final reviewCell = m.group(5)!;
      final linkMatch = _siteReviewLinkRe.firstMatch(reviewCell);
      if (linkMatch == null) continue;
      final reviewId = linkMatch.group(1)!.toLowerCase();
      final attrs = linkMatch.group(2) ?? '';
      final vnTitle = decodeHtmlText(linkMatch.group(3)!);
      final titleAttrMatch = _htmlTitleAttrRe.firstMatch(attrs);
      final vnOriginalTitle = titleAttrMatch != null
          ? decodeHtmlText(titleAttrMatch.group(1)!)
          : null;

      final commentCount = int.tryParse(decodeHtmlText(m.group(6)!)) ?? 0;
      final lastCell = m.group(7)!;
      final lastUserMatch = _userAnchorRe.firstMatch(lastCell);
      final lastTimeMatch = _lastCommentTimeRe.firstMatch(lastCell);
      final lastCommentUser = lastUserMatch != null
          ? decodeHtmlText(lastUserMatch.group(2)!)
          : null;
      final lastCommentTime = lastTimeMatch != null
          ? decodeHtmlText(lastTimeMatch.group(1)!)
          : null;

      entries.add(
        SiteReviewEntry(
          reviewId: reviewId,
          date: date,
          userId: userId,
          username: username,
          lengthLabel: lengthLabel,
          vnTitle: vnTitle,
          vnOriginalTitle: vnOriginalTitle,
          voteText: voteText,
          commentCount: commentCount,
          lastCommentUser: lastCommentUser,
          lastCommentTime: lastCommentTime,
        ),
      );
    }
  }

  return SiteReviewsPageData(
    entries: entries,
    currentPage: requestedPage,
    totalPages: totalPages,
    hasNext: hasNext,
  );
}

Future<T> _parseHtmlOffload<T>(String html, T Function(String) parser) {
  if (html.length <= 16384) {
    return Future<T>.value(parser(html));
  }
  return Isolate.run(() => parser(html));
}

Future<T> _parseHtmlOffload2<T, A>(
  String html,
  A arg,
  T Function(String, A) parser,
) {
  if (html.length <= 16384) {
    return Future<T>.value(parser(html, arg));
  }
  return Isolate.run(() => parser(html, arg));
}

VnLengthVotesPageData _parseLengthVotesWithPage(String raw, int page) =>
    parseVnLengthVotesHtml(raw, requestedPage: page);

VnAllVotesPageData _parseAllVotesWithPage(String raw, int page) =>
    parseVnAllVotesHtml(raw, requestedPage: page);

SiteReviewsPageData _parseSiteReviewsWithPage(String raw, int page) =>
    parseSiteReviewsHtml(raw, requestedPage: page);

/// Fetches public HTML-only VNDB datasets (VN vote histogram & recent votes,
/// public length votes table, and user reviews) with resilient retries.
class VndbWebDataService {
  VndbWebDataService({Dio? dio})
      : _dio = dio ??
            (Dio(
              BaseOptions(
                baseUrl: AppConstants.siteBaseUrl,
                connectTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                headers: const {
                  'User-Agent': 'VNora-Flutter/VNDB-Web',
                  'Accept': 'text/html,application/xhtml+xml',
                },
                responseType: ResponseType.plain,
              ),
            )
              ..httpClientAdapter = createAppHttpClientAdapter());

  final Dio _dio;
  final math.Random _rng = math.Random();

  void close() => _dio.close(force: true);

  Future<String> _getHtml(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    const maxRetries = 2;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: path),
          reason: 'cancelled',
        );
      }
      try {
        final response = await _dio.get<String>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
        return response.data ?? '';
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        final status = e.response?.statusCode;
        final retryable = status == 502 ||
            status == 503 ||
            status == 504 ||
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.connectionError ||
            e.error is SocketException ||
            e.error is HttpException ||
            e.error is HandshakeException;
        if (!retryable || attempt == maxRetries) {
          throw VndbApiException(
            status ?? 0,
            friendlyErrorMessage(e),
          );
        }
        final jitter = 0.65 + _rng.nextDouble() * 0.70;
        final delay = Duration(milliseconds: (400 * (1 << attempt) * jitter).round());
        if (cancelToken != null) {
          await Future.any<void>([
            Future<void>.delayed(delay),
            cancelToken.whenCancel.then((_) {}),
          ]);
        } else {
          await Future<void>.delayed(delay);
        }
      }
    }
    throw VndbApiException(0, '加载失败，请稍后重试');
  }

  /// Fetches vote distribution (`10..1`) & recent votes for [vnId].
  Future<VnVoteStatsData?> fetchVoteStats(
    String vnId, {
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml('/$vnId', cancelToken: cancelToken);
    return _parseHtmlOffload(html, parseVnVoteStatsHtml);
  }

  /// Fetches the public play time votes summary & paginated list for [vnId].
  Future<VnLengthVotesPageData> fetchLengthVotes(
    String vnId, {
    int page = 1,
    LengthVoteSortField sort = LengthVoteSortField.date,
    bool descending = true,
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml(
      '/$vnId/lengthvotes',
      queryParameters: {
        'p': page,
        's': sort.code(descending: descending),
      },
      cancelToken: cancelToken,
    );
    return _parseHtmlOffload2(html, page, _parseLengthVotesWithPage);
  }

  /// Fetches the paginated all-votes table (`/<vid>/votes`) for [vnId].
  Future<VnAllVotesPageData> fetchAllVotes(
    String vnId, {
    int page = 1,
    VnVotesSortField sort = VnVotesSortField.date,
    bool descending = true,
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml(
      '/$vnId/votes',
      queryParameters: {
        'p': page,
        's': sort.queryParam,
        'o': descending ? 'd' : 'a',
      },
      cancelToken: cancelToken,
    );
    return _parseHtmlOffload2(html, page, _parseAllVotesWithPage);
  }

  /// Fetches user reviews for [vnId], optionally filtered by [lengthFilter].
  Future<VnReviewsPageData> fetchReviews(
    String vnId, {
    ReviewLengthFilter lengthFilter = ReviewLengthFilter.all,
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml(
      '/$vnId/reviews',
      queryParameters: {
        if (lengthFilter.queryParam != null) 'l': lengthFilter.queryParam,
      },
      cancelToken: cancelToken,
    );
    return _parseHtmlOffload(html, parseVnReviewsHtml);
  }

  /// Fetches the paginated site-wide latest reviews (`/w?t=review`).
  Future<SiteReviewsPageData> fetchLatestReviews({
    int page = 1,
    LatestReviewSortField sort = LatestReviewSortField.date,
    bool descending = true,
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml(
      '/w',
      queryParameters: {
        'p': page,
        's': sort.queryParam,
        'o': descending ? 'd' : 'a',
        'u': 0,
      },
      cancelToken: cancelToken,
    );
    return _parseHtmlOffload2(html, page, _parseSiteReviewsWithPage);
  }

  /// Fetches the complete text of a single review (e.g. `w6667`).
  Future<VnFullReview?> fetchFullReview(
    String reviewId, {
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml('/$reviewId', cancelToken: cancelToken);
    return _parseHtmlOffload2(html, reviewId, parseFullReviewHtml);
  }
}

final vndbWebDataServiceProvider = Provider<VndbWebDataService>((ref) {
  final service = VndbWebDataService();
  ref.onDispose(service.close);
  return service;
});

/// Cached VN vote histogram & recent votes for a visual novel detail page.
final vnVoteStatsProvider =
    FutureProvider.autoDispose.family<VnVoteStatsData?, String>((ref, vnId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 10),
    () => ref
        .watch(vndbWebDataServiceProvider)
        .fetchVoteStats(vnId, cancelToken: token),
  );
});

/// Query key for [vnReviewsProvider].
typedef VnReviewsQuery = ({String vnId, ReviewLengthFilter filter});

/// Cached VN user reviews list for a given VN and length filter.
final vnReviewsProvider = FutureProvider.autoDispose
    .family<VnReviewsPageData, VnReviewsQuery>((ref, query) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 10),
    () => ref.watch(vndbWebDataServiceProvider).fetchReviews(
          query.vnId,
          lengthFilter: query.filter,
          cancelToken: token,
        ),
  );
});

/// Cached full review body for a standalone review ID (`wXXXX`).
final vnFullReviewProvider =
    FutureProvider.autoDispose.family<VnFullReview?, String>((ref, reviewId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 15),
    () => ref
        .watch(vndbWebDataServiceProvider)
        .fetchFullReview(reviewId, cancelToken: token),
  );
});
