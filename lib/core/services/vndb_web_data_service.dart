import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  final String? userId;
  final String? username;
  final String? date;
  final String? lastUpdated;
  final String? voteText;
  final int? helpfulness;
  final bool hasSpoilers;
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

/// Decodes common HTML entities and strips HTML tags cleanly while optionally
/// preserving `<br>` paragraph breaks.
String decodeHtmlText(String raw, {bool preserveLineBreaks = false}) {
  var text = raw;
  if (preserveLineBreaks) {
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n\n');
  }
  text = text.replaceAll(RegExp(r'<[^>]+>'), '');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&rsquo;', '’')
      .replaceAll('&lsquo;', '‘')
      .replaceAll('&rdquo;', '”')
      .replaceAll('&ldquo;', '“')
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–')
      .replaceAll('&hellip;', '…');

  text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    return code != null ? String.fromCharCode(code) : m.group(0)!;
  });
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    return code != null ? String.fromCharCode(code) : m.group(0)!;
  });

  if (preserveLineBreaks) {
    // Normalize excessive blank lines & per-line leading spaces.
    final lines = text
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((line) => line.trim())
        .toList();
    return lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Parses `<article id="stats">` (vote histogram + recent votes + review count)
/// from a VNDB visual novel HTML page (`https://vndb.org/v<id>`).
VnVoteStatsData? parseVnVoteStatsHtml(String html) {
  final statsMatch = RegExp(
    r'<article\b[^>]*\bid="stats"[^>]*>([\s\S]*?)</article>',
    caseSensitive: false,
  ).firstMatch(html);
  if (statsMatch == null) return null;
  final section = statsMatch.group(1)!;

  final buckets = <int, int>{for (var i = 1; i <= 10; i++) i: 0};
  final rowRe = RegExp(
    r'<tr>\s*<td\s+class="number">\s*(\d+)\s*</td>\s*<td\s+class="graph">[\s\S]*?</div>\s*(\d+)\s*</td>\s*</tr>',
    caseSensitive: false,
  );
  var sumFromBars = 0;
  for (final m in rowRe.allMatches(section)) {
    final score = int.tryParse(m.group(1) ?? '');
    final count = int.tryParse(m.group(2) ?? '');
    if (score != null && score >= 1 && score <= 10 && count != null) {
      buckets[score] = count;
      sumFromBars += count;
    }
  }

  int totalVotes = sumFromBars;
  int? voteRank;
  final votesMatch = RegExp(
    r'(\d+)\s+votes?(?:\s*\(rank\s*(\d+)\))?',
    caseSensitive: false,
  ).firstMatch(section);
  if (votesMatch != null) {
    totalVotes = int.tryParse(votesMatch.group(1) ?? '') ?? totalVotes;
    voteRank = int.tryParse(votesMatch.group(2) ?? '');
  }

  double? averageScore;
  int? averageRank;
  final avgMatch = RegExp(
    r'(\d+(?:\.\d+)?)\s+average(?:\s*\(rank\s*(\d+)\))?',
    caseSensitive: false,
  ).firstMatch(section);
  if (avgMatch != null) {
    averageScore = double.tryParse(avgMatch.group(1) ?? '');
    averageRank = int.tryParse(avgMatch.group(2) ?? '');
  }

  final recentVotes = <VnRecentVote>[];
  final recentTableMatch = RegExp(
    r'<table\b[^>]*class="[^"]*recentvotes[^"]*"[^>]*>([\s\S]*?)</table>',
    caseSensitive: false,
  ).firstMatch(section);
  if (recentTableMatch != null) {
    final tableBody = recentTableMatch.group(1)!;
    final recentRowRe = RegExp(
      r'<tr>\s*<td><a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a></td>\s*<td>([^<]+)</td>\s*<td>([^<]+)</td>\s*</tr>',
      caseSensitive: false,
    );
    for (final m in recentRowRe.allMatches(tableBody)) {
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
  final reviewCountMatch = RegExp(
    r'/reviews#review"[^>]*>\s*(\d+)\s+review',
    caseSensitive: false,
  ).firstMatch(section);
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
  // 1. Parse summary table (Slow / Normal / Fast / Total)
  final summaryRows = <LengthVoteSummaryRow>[];
  final summaryTableMatch = RegExp(
    r'<h1>\s*Length votes for[\s\S]*?<table[^>]*>([\s\S]*?)</table>',
    caseSensitive: false,
  ).firstMatch(html);
  if (summaryTableMatch != null) {
    final tableHtml = summaryTableMatch.group(1)!;
    final rowRe = RegExp(
      r'<tr>\s*<td>(Slow|Normal|Fast|Total)</td>\s*<td>([\s\S]*?)</td>\s*<td>([\s\S]*?)</td>\s*<td>([\s\S]*?)</td>\s*<td>(\d+)</td>\s*</tr>',
      caseSensitive: false,
    );
    for (final m in rowRe.allMatches(tableHtml)) {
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

  // 2. Parse pagination
  var totalPages = requestedPage;
  var hasNext = false;
  final tabsMatch = RegExp(
    r'<menu\s+class="browsetabs">([\s\S]*?)</menu>',
    caseSensitive: false,
  ).firstMatch(html);
  if (tabsMatch != null) {
    final tabsHtml = tabsMatch.group(1)!;
    hasNext = tabsHtml.contains('rel="next"');
    for (final m in RegExp(r'\bp=(\d+)').allMatches(tabsHtml)) {
      final p = int.tryParse(m.group(1) ?? '') ?? 1;
      if (p > totalPages) totalPages = p;
    }
  }

  // 3. Parse individual user length vote rows
  final entries = <PublicLengthVoteEntry>[];
  final listArticleMatch = RegExp(
    r'<article\s+class="[^"]*lengthlist[^"]*">([\s\S]*?)</article>',
    caseSensitive: false,
  ).firstMatch(html);
  if (listArticleMatch != null) {
    final tableHtml = listArticleMatch.group(1)!;
    final rowRe = RegExp(
      r'<tr>\s*<td\s+class="tc1">([\s\S]*?)</td>\s*<td\s+class="tc2">([\s\S]*?)</td>\s*<td\s+class="tc3">([\s\S]*?)</td>\s*<td\s+class="tc4">([\s\S]*?)</td>\s*<td\s+class="tc5">([\s\S]*?)</td>\s*<td\s+class="tc6">([\s\S]*?)</td>\s*</tr>',
      caseSensitive: false,
    );
    for (final m in rowRe.allMatches(tableHtml)) {
      final date = decodeHtmlText(m.group(1)!);
      final userCell = m.group(2)!;
      final userMatch = RegExp(
        r'<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>',
        caseSensitive: false,
      ).firstMatch(userCell);
      final userId = userMatch?.group(1)?.toLowerCase() ?? '';
      final username = userMatch != null
          ? decodeHtmlText(userMatch.group(2)!)
          : decodeHtmlText(userCell);

      final timeText = _formatCompactDuration(decodeHtmlText(m.group(3)!));
      final speed = decodeHtmlText(m.group(4)!);

      // Parse release links + optional preceding language icon
      final relCell = m.group(5)!;
      final langMatch = RegExp(
        r'class="icon-lang-([a-zA-Z0-9-]+)"(?:\s+title="([^"]*)")?',
      ).firstMatch(relCell);
      final langCode = langMatch?.group(1);
      final langTitle = langMatch?.group(2);
      final releases = <LengthVoteReleaseRef>[];
      for (final rm in RegExp(r'<a\s+href="/(r\d+)"[^>]*>').allMatches(relCell)) {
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
  final tabsMatch = RegExp(
    r'<menu\s+class="browsetabs">([\s\S]*?)</menu>',
    caseSensitive: false,
  ).firstMatch(html);
  if (tabsMatch != null) {
    final tabsHtml = tabsMatch.group(1)!;
    hasNext = tabsHtml.contains('rel="next"');
    for (final m in RegExp(r'\bp=(\d+)').allMatches(tabsHtml)) {
      final p = int.tryParse(m.group(1) ?? '') ?? 1;
      if (p > totalPages) totalPages = p;
    }
  }

  final entries = <VnPublicVoteRow>[];
  final listArticleMatch = RegExp(
    r'<article\s+class="[^"]*votelist[^"]*">([\s\S]*?)</article>',
    caseSensitive: false,
  ).firstMatch(html);
  if (listArticleMatch != null) {
    final tableHtml = listArticleMatch.group(1)!;
    final rowRe = RegExp(
      r'<tr>\s*<td\s+class="tc1">([\s\S]*?)</td>\s*<td\s+class="tc2">([\s\S]*?)</td>\s*<td\s+class="tc3">([\s\S]*?)</td>\s*</tr>',
      caseSensitive: false,
    );
    for (final m in rowRe.allMatches(tableHtml)) {
      final date = decodeHtmlText(m.group(1)!);
      final scoreText = decodeHtmlText(m.group(2)!);
      final userCell = m.group(3)!;
      final userMatch = RegExp(
        r'<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>',
        caseSensitive: false,
      ).firstMatch(userCell);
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
  // Add a clean space between "52h" and "30m" -> "52h 30m".
  return raw.replaceAllMapped(
    RegExp(r'(\d+h)(\d+m)'),
    (m) => '${m.group(1)} ${m.group(2)}',
  );
}

/// Parses `/<vid>/reviews` HTML into filter counts and review items.
VnReviewsPageData parseVnReviewsHtml(String html) {
  var shortCount = 0;
  var mediumCount = 0;
  var longCount = 0;
  var allCount = 0;

  final optsMatch = RegExp(
    r'<p\s+class="browseopts">([\s\S]*?)</p>',
    caseSensitive: false,
  ).firstMatch(html);
  if (optsMatch != null) {
    final opts = optsMatch.group(1)!;
    shortCount = int.tryParse(
            RegExp(r'Short\s*\((\d+)\)', caseSensitive: false)
                    .firstMatch(opts)
                    ?.group(1) ??
                '') ??
        0;
    mediumCount = int.tryParse(
            RegExp(r'Medium\s*\((\d+)\)', caseSensitive: false)
                    .firstMatch(opts)
                    ?.group(1) ??
                '') ??
        0;
    longCount = int.tryParse(
            RegExp(r'Long\s*\((\d+)\)', caseSensitive: false)
                    .firstMatch(opts)
                    ?.group(1) ??
                '') ??
        0;
    allCount = int.tryParse(
            RegExp(r'All\s*\((\d+)\)', caseSensitive: false)
                    .firstMatch(opts)
                    ?.group(1) ??
                '') ??
        (shortCount + mediumCount + longCount);
  }

  final reviews = <VnReviewItem>[];
  final containerMatch = RegExp(
    r'<div\s+class="reviews">([\s\S]*?)</div>\s*(?:</main>|<nav|<article|<footer|$)',
    caseSensitive: false,
  ).firstMatch(html);
  final reviewsBlock = containerMatch?.group(1) ?? '';
  if (reviewsBlock.isEmpty) {
    return VnReviewsPageData(
      shortCount: shortCount,
      mediumCount: mediumCount,
      longCount: longCount,
      allCount: allCount,
    );
  }

  final articleRe = RegExp(r'<article>([\s\S]*?)</article>', caseSensitive: false);
  for (final am in articleRe.allMatches(reviewsBlock)) {
    final card = am.group(1)!;

    // Header: `<span>Long by <a href="/u146210">bamario</a> on 2023-05-19</span>`
    final headerMatch = RegExp(
      r'<span>\s*(Short|Medium|Long)\s+by\s+<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>\s+on\s+(\d{4}-\d{2}-\d{2})\s*</span>',
      caseSensitive: false,
    ).firstMatch(card);
    if (headerMatch == null) continue;

    final lengthLabel = headerMatch.group(1)!;
    final userId = headerMatch.group(2)!.toLowerCase();
    final username = decodeHtmlText(headerMatch.group(3)!);
    final date = headerMatch.group(4)!;

    // Release link & score inside first div
    final firstDivEnd = card.indexOf('</div>');
    final firstDiv = firstDivEnd > 0 ? card.substring(0, firstDivEnd) : card;
    final relMatch = RegExp(r'<a\s+href="/(r\d+)"[^>]*>').firstMatch(firstDiv);
    final releaseId = relMatch?.group(1)?.toLowerCase();
    final scoreMatch =
        RegExp(r'<span>(\d+(?:\.\d+)?/10)</span>').firstMatch(firstDiv);
    final scoreText = scoreMatch?.group(1);

    // Review ID (`w6667`) from report / read-more / threadstart links
    final idMatch = RegExp(r'/(w\d+)(?:[#"?]|$)').firstMatch(card);
    final reviewId = idMatch?.group(1)?.toLowerCase() ?? '';

    // Extract body (3rd div, starts after `<div></div><div>`)
    final hasSpoilers = card.contains('class="review_spoil"');
    var rawBody = '';
    if (hasSpoilers) {
      final spoilMatch = RegExp(
        r'<label\s+class="review_spoil">[\s\S]*?<div>([\s\S]*?)</div>\s*<span\s+class="fake_link">',
        caseSensitive: false,
      ).firstMatch(card);
      rawBody = spoilMatch?.group(1) ?? '';
    } else {
      final bodyMatch = RegExp(
        r'<div></div><div>(?:<span>&lt;<a\s+href="/report/w\d+"[^>]*>report</a>(?:&gt;|>)</span>)?([\s\S]*?)</div>\s*<div>',
        caseSensitive: false,
      ).firstMatch(card);
      rawBody = bodyMatch?.group(1) ?? '';
    }

    final isTruncated = rawBody.contains('Read more');
    rawBody = rawBody.replaceAll(
      RegExp(r'<a\s+href="/w\d+#review"[^>]*>[\s\S]*?</a>', caseSensitive: false),
      '',
    );
    final excerpt = decodeHtmlText(rawBody, preserveLineBreaks: true);

    final commentMatch = RegExp(
      r'(\d+)\s+comments?',
      caseSensitive: false,
    ).firstMatch(card);
    final commentCount = int.tryParse(commentMatch?.group(1) ?? '') ?? 0;

    final pointsMatch = RegExp(
      r'(-?\d+)\s+points?',
      caseSensitive: false,
    ).firstMatch(card);
    final points = int.tryParse(pointsMatch?.group(1) ?? '') ?? 0;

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

/// Parses a standalone full review page (`https://vndb.org/w<id>`).
VnFullReview? parseFullReviewHtml(String html, String reviewId) {
  final tableMatch = RegExp(
    r'<table\s+class="fullreview">([\s\S]*?)</table>',
    caseSensitive: false,
  ).firstMatch(html);
  if (tableMatch == null) return null;
  final table = tableMatch.group(1)!;

  final hasSpoilers = table.contains('class="reviewspoil"') ||
      html.contains('id="reviewspoil"');

  final userMatch = RegExp(
    r'<a\s+href="/(u\d+)"[^>]*>([\s\S]*?)</a>\s+on\s+(\d{4}-\d{2}-\d{2})',
    caseSensitive: false,
  ).firstMatch(table);
  final updatedMatch = RegExp(
    r'last updated on\s+(\d{4}-\d{2}-\d{2})',
    caseSensitive: false,
  ).firstMatch(table);
  final voteMatch = RegExp(
    r'Vote:\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  ).firstMatch(table);
  final helpfulMatch = RegExp(
    r'Helpfulness:\s*(-?\d+)',
    caseSensitive: false,
  ).firstMatch(table);

  final bodyMatch = RegExp(
    r'<td>\s*Review\s*</td>\s*<td>([\s\S]*?)</td>\s*</tr>',
    caseSensitive: false,
  ).firstMatch(table);
  if (bodyMatch == null) return null;

  final body = decodeHtmlText(bodyMatch.group(1)!, preserveLineBreaks: true);
  return VnFullReview(
    reviewId: reviewId,
    body: body,
    userId: userMatch?.group(1)?.toLowerCase(),
    username: userMatch != null ? decodeHtmlText(userMatch.group(2)!) : null,
    date: userMatch?.group(3),
    lastUpdated: updatedMatch?.group(1),
    voteText: voteMatch?.group(1),
    helpfulness: int.tryParse(helpfulMatch?.group(1) ?? ''),
    hasSpoilers: hasSpoilers,
  );
}

/// Fetches public HTML-only VNDB datasets (VN vote histogram & recent votes,
/// public length votes table, and user reviews) with resilient retries.
class VndbWebDataService {
  VndbWebDataService({Dio? dio})
      : _dio = dio ??
            Dio(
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
            )..transformer = BackgroundTransformer();

  final Dio _dio;

  void close() => _dio.close(force: true);

  Future<String> _getHtml(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    const maxRetries = 2;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final response = await _dio.get<String>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
        return response.data ?? '';
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final retryable = e.type != DioExceptionType.cancel &&
            (status == 502 ||
                status == 503 ||
                status == 504 ||
                e.type == DioExceptionType.connectionTimeout ||
                e.type == DioExceptionType.receiveTimeout ||
                e.type == DioExceptionType.connectionError ||
                e.error is SocketException ||
                e.error is HttpException ||
                e.error is HandshakeException);
        if (!retryable || attempt == maxRetries) {
          throw VndbApiException(
            status ?? 0,
            friendlyErrorMessage(e),
          );
        }
        await Future<void>.delayed(Duration(milliseconds: 400 * (1 << attempt)));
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
    return parseVnVoteStatsHtml(html);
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
    return parseVnLengthVotesHtml(html, requestedPage: page);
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
    return parseVnAllVotesHtml(html, requestedPage: page);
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
    return parseVnReviewsHtml(html);
  }

  /// Fetches the complete text of a single review (e.g. `w6667`).
  Future<VnFullReview?> fetchFullReview(
    String reviewId, {
    CancelToken? cancelToken,
  }) async {
    final html = await _getHtml('/$reviewId', cancelToken: cancelToken);
    return parseFullReviewHtml(html, reviewId);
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
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref.watch(vndbWebDataServiceProvider).fetchVoteStats(vnId);
});

/// Query key for [vnReviewsProvider].
typedef VnReviewsQuery = ({String vnId, ReviewLengthFilter filter});

/// Cached VN user reviews list for a given VN and length filter.
final vnReviewsProvider = FutureProvider.autoDispose
    .family<VnReviewsPageData, VnReviewsQuery>((ref, query) {
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref
      .watch(vndbWebDataServiceProvider)
      .fetchReviews(query.vnId, lengthFilter: query.filter);
});

/// Cached full review body for a standalone review ID (`wXXXX`).
final vnFullReviewProvider =
    FutureProvider.autoDispose.family<VnFullReview?, String>((ref, reviewId) {
  keepAliveFor(ref, const Duration(minutes: 15));
  return ref.watch(vndbWebDataServiceProvider).fetchFullReview(reviewId);
});
