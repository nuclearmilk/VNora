import 'dart:math' as math;

import '../constants/app_constants.dart';
import '../models/list_entry.dart';

/// Filter categories for the friend activity feed.
enum FriendActivityFilter {
  all('全部'),
  playing('在玩'),
  finished('已通关'),
  voted('有评分'),
  notes('有短评'),
  wishlist('愿望单');

  const FriendActivityFilter(this.label);
  final String label;
}

/// High-level action type inferred from a VNDB ulist entry's labels and timestamps.
enum FriendActivityKind {
  playing,
  finished,
  voted,
  wishlist,
  stalled,
  dropped,
  updated,
}

/// Translates VNDB's predefined English label names into Chinese while keeping
/// custom user-defined label names intact.
String translateListLabel(int id, String fallback) {
  return switch (id) {
    AppConstants.labelPlaying => '在玩',
    AppConstants.labelFinished => '已通关',
    AppConstants.labelStalled => '搁置',
    AppConstants.labelDropped => '弃坑',
    AppConstants.labelWishlist => '愿望单',
    6 => '黑名单',
    AppConstants.labelVoted => '已评分',
    _ => fallback.trim().isEmpty ? '标签 $id' : fallback.trim(),
  };
}

/// Infers the most meaningful activity kind for a single [UlistEntry]
/// without allocating a temporary `Set<int>`.
FriendActivityKind inferActivityKind(UlistEntry entry) {
  var hasFinished = false;
  var hasWishlist = false;
  var hasStalled = false;
  var hasDropped = false;
  for (final l in entry.labels) {
    switch (l.id) {
      case AppConstants.labelPlaying:
        return FriendActivityKind.playing;
      case AppConstants.labelFinished:
        hasFinished = true;
      case AppConstants.labelWishlist:
        hasWishlist = true;
      case AppConstants.labelStalled:
        hasStalled = true;
      case AppConstants.labelDropped:
        hasDropped = true;
    }
  }
  if (hasFinished) return FriendActivityKind.finished;
  if (hasWishlist) return FriendActivityKind.wishlist;
  if (hasStalled) return FriendActivityKind.stalled;
  if (hasDropped) return FriendActivityKind.dropped;
  if (entry.vote != null) return FriendActivityKind.voted;
  return FriendActivityKind.updated;
}

/// Short Chinese badge text for [FriendActivityKind].
String activityKindLabel(FriendActivityKind kind) {
  return switch (kind) {
    FriendActivityKind.playing => '正在玩',
    FriendActivityKind.finished => '已通关',
    FriendActivityKind.voted => '已评分',
    FriendActivityKind.wishlist => '想玩',
    FriendActivityKind.stalled => '搁置中',
    FriendActivityKind.dropped => '已弃坑',
    FriendActivityKind.updated => '更新列表',
  };
}

/// Effective activity timestamp (Unix seconds) for sorting feed items.
int effectiveEntryTimestamp(UlistEntry entry) {
  return entry.lastmod ?? entry.voted ?? entry.added ?? 0;
}

/// Formats a Unix timestamp (seconds) as a concise Chinese relative time string.
String formatRelativeUnixTime(int? unixSeconds, {DateTime? now}) {
  if (unixSeconds == null || unixSeconds <= 0) return '';
  final current = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  final diff = current.difference(dt);
  if (diff.inSeconds < 60) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  if (diff.inDays < 365) return '${diff.inDays ~/ 30} 个月前';
  final y = dt.year.toString();
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Formats total play time in minutes from `GET /user` (`lengthvotes_sum`).
String formatPlaytimeMinutes(int? minutes) {
  if (minutes == null || minutes <= 0) return '';
  if (minutes < 60) return '$minutes 分钟';
  final hours = minutes / 60.0;
  if (hours >= 100) {
    return '${hours.round()} 小时';
  }
  return '${hours.toStringAsFixed(1)} 小时';
}

/// One shared VN appearing in both the current user's and a friend's lists.
class SharedVnComparison {
  const SharedVnComparison({
    required this.vnId,
    required this.myEntry,
    required this.friendEntry,
  });

  final String vnId;
  final UlistEntry myEntry;
  final UlistEntry friendEntry;

  bool get bothVoted => myEntry.vote != null && friendEntry.vote != null;

  /// `friendVote - myVote` on VNDB's 10-100 scale (positive means friend rated higher).
  int? get voteDiff =>
      bothVoted ? (friendEntry.vote! - myEntry.vote!) : null;
}

/// Taste profile & compatibility breakdown computed purely client-side.
class FriendTasteSummary {
  const FriendTasteSummary({
    required this.totalPublicEntries,
    required this.votedCount,
    this.averageVote,
    required this.voteBuckets,
    required this.topPicks,
    required this.sharedEntries,
    required this.sharedVoted,
    this.compatibilityPercent,
    this.meanVoteDiff,
    required this.recommendations,
  });

  final int totalPublicEntries;
  final int votedCount;

  /// Average vote on a 1.0 - 10.0 scale, or null when no public votes exist.
  final double? averageVote;

  /// Vote histogram keyed by rounded integer score `1..10`.
  final Map<int, int> voteBuckets;

  /// Friend's favorite high-rated entries (`vote >= 85`).
  final List<UlistEntry> topPicks;

  /// All VNs present in both users' lists.
  final List<SharedVnComparison> sharedEntries;

  /// Subset of [sharedEntries] where both users cast a vote.
  final List<SharedVnComparison> sharedVoted;

  /// 0..100 taste compatibility percentage, or null if `< 2` shared voted VNs.
  final int? compatibilityPercent;

  /// Mean `(friendVote - myVote) / 10.0` across [sharedVoted].
  final double? meanVoteDiff;

  /// Friend's high-rated VNs (`vote >= 85`) not yet in the current user's list.
  final List<UlistEntry> recommendations;

  /// Friendly one-line description of rating strictness relative to the user.
  String? get diffSummaryText {
    final diff = meanVoteDiff;
    if (diff == null) return null;
    if (diff.abs() < 0.25) return '你们的打分尺度几乎一致';
    if (diff > 0) {
      return 'TA 平均比你高 ${diff.toStringAsFixed(1)} 分（偏宽容）';
    }
    return 'TA 平均比你低 ${diff.abs().toStringAsFixed(1)} 分（偏严苛）';
  }
}

/// Pure client-side analyzer for friend taste stats, shared VNs, and picks.
class FriendTasteAnalyzer {
  FriendTasteAnalyzer._();

  /// Minimum friend vote (8.5 / 10.0) to qualify as a top pick / recommendation.
  static const int highScoreThreshold = 85;

  /// Minimum number of shared voted VNs required before reporting compatibility %.
  static const int minSharedVotesForCompatibility = 2;

  static FriendTasteSummary analyze({
    required List<UlistEntry> friendEntries,
    required List<UlistEntry> myEntries,
  }) {
    final buckets = <int, int>{for (var i = 1; i <= 10; i++) i: 0};
    var voteSum = 0;
    var votedCount = 0;

    final friendById = <String, UlistEntry>{};
    for (final entry in friendEntries) {
      if (entry.id.isEmpty) continue;
      friendById[entry.id] = entry;
      if (entry.vote != null && entry.vote! > 0) {
        votedCount++;
        voteSum += entry.vote!;
        final bucket = (entry.vote! / 10.0).round().clamp(1, 10);
        buckets[bucket] = (buckets[bucket] ?? 0) + 1;
      }
    }

    final averageVote =
        votedCount > 0 ? (voteSum / votedCount) / 10.0 : null;

    int compareFavorite(UlistEntry a, UlistEntry b) {
      final voteCmp = (b.vote ?? 0).compareTo(a.vote ?? 0);
      if (voteCmp != 0) return voteCmp;
      final ratingCmp = (b.vn?.rating ?? 0).compareTo(a.vn?.rating ?? 0);
      if (ratingCmp != 0) return ratingCmp;
      return effectiveEntryTimestamp(b).compareTo(effectiveEntryTimestamp(a));
    }

    bool isBlacklisted(UlistEntry e) => e.labels.any((l) => l.id == 6);

    final topPicks = friendById.values
        .where(
          (e) => (e.vote ?? 0) >= highScoreThreshold && !isBlacklisted(e),
        )
        .toList()
      ..sort(compareFavorite);

    final myById = <String, UlistEntry>{
      for (final e in myEntries)
        if (e.id.isNotEmpty) e.id: e,
    };

    final sharedEntries = <SharedVnComparison>[];
    for (final entry in friendById.values) {
      final mine = myById[entry.id];
      if (mine != null) {
        sharedEntries.add(
          SharedVnComparison(
            vnId: entry.id,
            myEntry: mine,
            friendEntry: entry,
          ),
        );
      }
    }

    sharedEntries.sort((a, b) {
      final aBoth = a.bothVoted ? 1 : 0;
      final bBoth = b.bothVoted ? 1 : 0;
      if (aBoth != bBoth) return bBoth.compareTo(aBoth);
      final aScore = (a.friendEntry.vote ?? 0) + (a.myEntry.vote ?? 0);
      final bScore = (b.friendEntry.vote ?? 0) + (b.myEntry.vote ?? 0);
      return bScore.compareTo(aScore);
    });

    final sharedVoted = sharedEntries.where((s) => s.bothVoted).toList();

    int? compatibilityPercent;
    double? meanVoteDiff;
    if (sharedVoted.isNotEmpty) {
      final n = sharedVoted.length;
      var sumDiff = 0.0;
      var sumAbsDiff = 0.0;
      var sumX = 0.0;
      var sumY = 0.0;
      for (final s in sharedVoted) {
        final x = s.myEntry.vote!.toDouble();
        final y = s.friendEntry.vote!.toDouble();
        final diff = (y - x) / 10.0;
        sumDiff += diff;
        sumAbsDiff += diff.abs();
        sumX += x;
        sumY += y;
      }
      meanVoteDiff = sumDiff / n;

      if (n >= minSharedVotesForCompatibility) {
        final mad = sumAbsDiff / n;
        // MAD of 0.0 -> 1.0, MAD of 4.5+ -> 0.0
        final diffScore = (1.0 - (mad / 4.5)).clamp(0.0, 1.0);

        double? pearson;
        if (n >= 3) {
          final meanX = sumX / n;
          final meanY = sumY / n;
          var num = 0.0;
          var denX = 0.0;
          var denY = 0.0;
          for (final s in sharedVoted) {
            final dx = s.myEntry.vote!.toDouble() - meanX;
            final dy = s.friendEntry.vote!.toDouble() - meanY;
            num += dx * dy;
            denX += dx * dx;
            denY += dy * dy;
          }
          if (denX > 0 && denY > 0) {
            pearson = (num / math.sqrt(denX * denY)).clamp(-1.0, 1.0);
          }
        }

        final blended = pearson == null
            ? diffScore
            : (0.65 * diffScore + 0.35 * ((pearson + 1.0) / 2.0));
        compatibilityPercent = (blended * 100).round().clamp(0, 100);
      }
    }

    final recommendations = topPicks
        .where((e) => !myById.containsKey(e.id))
        .toList();

    return FriendTasteSummary(
      totalPublicEntries: friendById.length,
      votedCount: votedCount,
      averageVote: averageVote,
      voteBuckets: buckets,
      topPicks: topPicks,
      sharedEntries: sharedEntries,
      sharedVoted: sharedVoted,
      compatibilityPercent: compatibilityPercent,
      meanVoteDiff: meanVoteDiff,
      recommendations: recommendations,
    );
  }
}
