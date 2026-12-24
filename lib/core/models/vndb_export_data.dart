import 'list_entry.dart';
import 'vn.dart';

/// Standard VNDB release list status conversions (XML string <-> Kana API int).
class VndbReleaseStatus {
  VndbReleaseStatus._();

  static int toCode(String? status) {
    final normalized = (status ?? '').trim().toLowerCase();
    switch (normalized) {
      case 'pending':
        return 1;
      case 'obtained':
        return 2;
      case 'on loan':
      case 'on_loan':
      case 'onloan':
        return 3;
      case 'deleted':
        return 4;
      default:
        return 0;
    }
  }

  static String toLabel(int code) {
    switch (code) {
      case 1:
        return 'Pending';
      case 2:
        return 'Obtained';
      case 3:
        return 'On loan';
      case 4:
        return 'Deleted';
      default:
        return 'Unknown';
    }
  }
}

/// VNDB reading speed conversions (XML string <-> VNLengthVote int).
class VndbLengthSpeed {
  VndbLengthSpeed._();

  static int? toCode(String? speed) {
    switch ((speed ?? '').trim().toLowerCase()) {
      case 'slow':
        return 0;
      case 'normal':
        return 1;
      case 'fast':
        return 2;
      default:
        return null;
    }
  }

  static String? toXmlString(int? code) {
    switch (code) {
      case 0:
        return 'slow';
      case 1:
        return 'normal';
      case 2:
        return 'fast';
      default:
        return null;
    }
  }

  static String label(int? code) {
    switch (code) {
      case 0:
        return '慢速 (slow)';
      case 1:
        return '正常 (normal)';
      case 2:
        return '快速 (fast)';
      default:
        return '不计入均速';
    }
  }
}

/// Default VNDB system labels (IDs 1..6 plus virtual label 7=Voted).
const List<VndbExportLabel> kDefaultVndbLabels = [
  VndbExportLabel(id: 1, label: 'Playing'),
  VndbExportLabel(id: 2, label: 'Finished'),
  VndbExportLabel(id: 3, label: 'Stalled'),
  VndbExportLabel(id: 4, label: 'Dropped'),
  VndbExportLabel(id: 5, label: 'Wishlist'),
  VndbExportLabel(id: 6, label: 'Blacklist'),
  VndbExportLabel(id: 7, label: 'Voted'),
];

/// Full representation of a VNDB `<vndb-export version="1.0">` XML document.
class VndbExportDocument {
  VndbExportDocument({
    this.version = '1.0',
    this.date,
    this.userName,
    this.userUrl,
    this.labels = const [],
    this.vns = const [],
    this.lengthVotes = const [],
    this.reviewsRawXml = const [],
  });

  final String version;
  final String? date;
  final String? userName;
  final String? userUrl;
  final List<VndbExportLabel> labels;
  final List<VndbExportVn> vns;
  final List<VndbExportLengthVote> lengthVotes;

  /// Raw XML fragments of `<review>` nodes preserved for lossless re-export.
  final List<String> reviewsRawXml;

  bool get hasUserData =>
      (userName != null && userName!.trim().isNotEmpty) ||
      (userUrl != null && userUrl!.trim().isNotEmpty);

  /// Single-pass cached summary metrics (avoids 7 repeated O(N) scans per build).
  late final ({
    int privateVns,
    int voted,
    int started,
    int finished,
    int notes,
    int releases,
  }) _summary = _computeSummary();

  ({
    int privateVns,
    int voted,
    int started,
    int finished,
    int notes,
    int releases,
  }) _computeSummary() {
    var privateVns = 0;
    var voted = 0;
    var started = 0;
    var finished = 0;
    var notes = 0;
    var releases = 0;
    for (final v in vns) {
      if (v.private) privateVns++;
      if (v.vote != null) voted++;
      if (v.started != null && v.started!.isNotEmpty) started++;
      if (v.finished != null && v.finished!.isNotEmpty) finished++;
      if (v.notes != null && v.notes!.isNotEmpty) notes++;
      releases += v.releases.length;
    }
    return (
      privateVns: privateVns,
      voted: voted,
      started: started,
      finished: finished,
      notes: notes,
      releases: releases,
    );
  }

  int get privateVnCount => _summary.privateVns;
  int get votedCount => _summary.voted;
  int get startedCount => _summary.started;
  int get finishedCount => _summary.finished;
  int get notesCount => _summary.notes;
  int get releaseCount => _summary.releases;

  late final List<VndbExportLabel> customLabels =
      List.unmodifiable(labels.where((l) => l.id > 7));
}

/// A `<label>` definition inside `<labels>`.
class VndbExportLabel {
  const VndbExportLabel({
    required this.id,
    required this.label,
    this.private = false,
  });

  final int id;
  final String label;
  final bool private;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'private': private,
      };

  factory VndbExportLabel.fromJson(Map<String, dynamic> json) =>
      VndbExportLabel(
        id: (json['id'] as num?)?.toInt() ?? 0,
        label: json['label']?.toString() ?? '',
        private: json['private'] as bool? ?? false,
      );
}

/// A `<vn>` entry inside `<vns>`.
class VndbExportVn {
  const VndbExportVn({
    required this.id,
    this.private = false,
    this.title = '',
    this.originalTitle,
    this.labels = const [],
    this.added,
    this.modified,
    this.vote,
    this.voteTimestamp,
    this.started,
    this.finished,
    this.notes,
    this.releases = const [],
  });

  final String id;
  final bool private;
  final String title;
  final String? originalTitle;
  final List<VndbExportLabel> labels;
  final String? added;
  final String? modified;

  /// Scaled integer vote `10..100` (e.g. `85` for `8.5`).
  final int? vote;
  final String? voteTimestamp;
  final String? started;
  final String? finished;
  final String? notes;
  final List<VndbExportRelease> releases;

  /// Label IDs excluding virtual `0` (No label) and `7` (Voted).
  List<int> get writableLabelIds => labels
      .map((l) => l.id)
      .where((id) => id != 0 && id != 7)
      .toSet()
      .toList();

  Map<String, dynamic> toJson() => {
        'id': id,
        'private': private,
        'title': title,
        if (originalTitle != null) 'originalTitle': originalTitle,
        'labels': labels.map((l) => l.toJson()).toList(),
        if (added != null) 'added': added,
        if (modified != null) 'modified': modified,
        if (vote != null) 'vote': vote,
        if (voteTimestamp != null) 'voteTimestamp': voteTimestamp,
        if (started != null) 'started': started,
        if (finished != null) 'finished': finished,
        if (notes != null) 'notes': notes,
        'releases': releases.map((r) => r.toJson()).toList(),
      };

  factory VndbExportVn.fromJson(Map<String, dynamic> json) => VndbExportVn(
        id: json['id']?.toString() ?? '',
        private: json['private'] as bool? ?? false,
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        labels: (json['labels'] as List? ?? [])
            .whereType<Map>()
            .map((e) => VndbExportLabel.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        added: json['added']?.toString(),
        modified: json['modified']?.toString(),
        vote: (json['vote'] as num?)?.toInt(),
        voteTimestamp: json['voteTimestamp']?.toString(),
        started: json['started']?.toString(),
        finished: json['finished']?.toString(),
        notes: json['notes']?.toString(),
        releases: (json['releases'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                VndbExportRelease.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// A `<release>` entry inside `<vns><vn>` or `<length-votes><vn>`.
class VndbExportRelease {
  const VndbExportRelease({
    required this.id,
    this.title = '',
    this.originalTitle,
    this.releaseDate,
    this.status,
    this.added,
  });

  final String id;
  final String title;
  final String? originalTitle;
  final String? releaseDate;
  final String? status;
  final String? added;

  int get statusCode => VndbReleaseStatus.toCode(status);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (originalTitle != null) 'originalTitle': originalTitle,
        if (releaseDate != null) 'releaseDate': releaseDate,
        if (status != null) 'status': status,
        if (added != null) 'added': added,
      };

  factory VndbExportRelease.fromJson(Map<String, dynamic> json) =>
      VndbExportRelease(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        releaseDate: json['releaseDate']?.toString(),
        status: json['status']?.toString(),
        added: json['added']?.toString(),
      );
}

/// A `<vn>` entry inside `<length-votes>`.
class VndbExportLengthVote {
  const VndbExportLengthVote({
    required this.vnId,
    this.private = false,
    this.title = '',
    this.originalTitle,
    this.date,
    required this.minutes,
    this.speed,
    this.notes,
    this.releases = const [],
  });

  final String vnId;
  final bool private;
  final String title;
  final String? originalTitle;
  final String? date;
  final int minutes;

  /// `0` = slow, `1` = normal, `2` = fast, `null` = uncounted/unspecified.
  final int? speed;
  final String? notes;
  final List<VndbExportRelease> releases;

  int get hours => minutes ~/ 60;
  int get remainingMinutes => minutes % 60;

  String get formattedDuration {
    if (minutes <= 0) return '0 分钟';
    if (hours == 0) return '$remainingMinutes 分钟';
    if (remainingMinutes == 0) return '$hours 小时';
    return '$hours 小时 $remainingMinutes 分钟';
  }

  Map<String, dynamic> toJson() => {
        'vnId': vnId,
        'private': private,
        'title': title,
        if (originalTitle != null) 'originalTitle': originalTitle,
        if (date != null) 'date': date,
        'minutes': minutes,
        if (speed != null) 'speed': speed,
        if (notes != null) 'notes': notes,
        'releases': releases.map((r) => r.toJson()).toList(),
      };

  factory VndbExportLengthVote.fromJson(Map<String, dynamic> json) =>
      VndbExportLengthVote(
        vnId: json['vnId']?.toString() ?? '',
        private: json['private'] as bool? ?? false,
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        date: json['date']?.toString(),
        minutes: (json['minutes'] as num?)?.toInt() ?? 0,
        speed: (json['speed'] as num?)?.toInt(),
        notes: json['notes']?.toString(),
        releases: (json['releases'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                VndbExportRelease.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// Conflict strategy when importing entries that already exist in target list.
enum ImportConflictStrategy {
  /// Merge labels & fill missing fields / update explicitly present fields.
  merge,

  /// Do not touch VNs that already exist in the target list.
  skipExisting,

  /// Overwrite labels and fields from the XML export.
  overwrite,
}

/// Local guest list entry combining export fields and optional cached [Vn] metadata.
class LocalGuestEntry {
  LocalGuestEntry({
    required this.entry,
    this.cachedVnJson,
  });

  final VndbExportVn entry;
  final Map<String, dynamic>? cachedVnJson;

  /// Parsed once on first access instead of re-running `Vn.fromJson` on every
  /// `queryEntries()` call.
  late final Vn? cachedVn = _parseCachedVn();
  late final int? _addedSec = _parseIsoSeconds(entry.added);
  late final int? _votedSec = _parseIsoSeconds(entry.voteTimestamp);
  late final int? _modifiedSec = _parseIsoSeconds(entry.modified);
  late final List<UlistRelease> _ulistReleases = entry.releases.isEmpty
      ? const []
      : List.unmodifiable([
          for (final r in entry.releases)
            UlistRelease(id: r.id, listStatus: r.statusCode, title: r.title),
        ]);

  Vn? _parseCachedVn() {
    if (cachedVnJson == null) return null;
    try {
      return Vn.fromJson(cachedVnJson!);
    } catch (_) {
      return null;
    }
  }

  /// Fast pre-check before allocating a [UlistEntry].
  bool hasLabelId(int labelId) {
    if (labelId == 7 && entry.vote != null) return true;
    for (final l in entry.labels) {
      if (l.id == labelId) return true;
    }
    return false;
  }

  /// Builds a synthetic [UlistEntry] so existing VNora list/detail widgets work seamlessly.
  UlistEntry toUlistEntry({Map<int, String>? labelNames}) {
    final labels = <UlistLabel>[];
    final seen = <int>{};
    for (final l in entry.labels) {
      if (l.id == 0 || !seen.add(l.id)) continue;
      final name = l.label.isNotEmpty
          ? l.label
          : (labelNames?[l.id] ?? 'Label ${l.id}');
      labels.add(UlistLabel(id: l.id, label: name));
    }
    if (entry.vote != null && seen.add(7)) {
      labels.add(UlistLabel(id: 7, label: labelNames?[7] ?? 'Voted'));
    }

    Vn? vn = cachedVn;
    if (vn == null && (entry.title.isNotEmpty || entry.originalTitle != null)) {
      vn = Vn(
        id: entry.id,
        title: entry.title.isNotEmpty
            ? entry.title
            : (entry.originalTitle ?? entry.id),
        alttitle: entry.originalTitle,
      );
    }

    return UlistEntry(
      id: entry.id,
      added: _addedSec,
      voted: _votedSec,
      lastmod: _modifiedSec,
      vote: entry.vote,
      started: entry.started,
      finished: entry.finished,
      notes: entry.notes,
      labels: labels,
      vn: vn,
      releases: _ulistReleases,
    );
  }

  static int? _parseIsoSeconds(String? iso) {
    if (iso == null || iso.trim().isEmpty) return null;
    final dt = DateTime.tryParse(iso.trim());
    if (dt == null) return null;
    return dt.millisecondsSinceEpoch ~/ 1000;
  }

  LocalGuestEntry copyWith({
    VndbExportVn? entry,
    Map<String, dynamic>? cachedVnJson,
  }) {
    return LocalGuestEntry(
      entry: entry ?? this.entry,
      cachedVnJson: cachedVnJson ?? this.cachedVnJson,
    );
  }

  Map<String, dynamic> toJson() => {
        'entry': entry.toJson(),
        if (cachedVnJson != null) 'cachedVn': cachedVnJson,
      };

  factory LocalGuestEntry.fromJson(Map<String, dynamic> json) =>
      LocalGuestEntry(
        entry: VndbExportVn.fromJson(
          Map<String, dynamic>.from(json['entry'] as Map? ?? const {}),
        ),
        cachedVnJson: json['cachedVn'] is Map
            ? Map<String, dynamic>.from(json['cachedVn'] as Map)
            : null,
      );
}
