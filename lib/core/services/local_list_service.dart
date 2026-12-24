import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../api/endpoints/vn_endpoint.dart';
import '../constants/app_constants.dart';
import '../models/list_entry.dart';
import '../models/vn.dart';
import '../models/vndb_export_data.dart';
import '../providers/endpoints_provider.dart';

/// Immutable snapshot of the local (guest/offline) VN list.
class LocalListState {
  LocalListState({
    this.loaded = false,
    this.entries = const {},
    this.labels = const [],
    this.lengthVotes = const {},
    this.reviewsRawXml = const [],
    this.lastUpdatedAt,
    this.sourceUserName,
    this.sourceUserUrl,
  });

  final bool loaded;
  final Map<String, LocalGuestEntry> entries;
  final List<VndbExportLabel> labels;
  final Map<String, List<VndbExportLengthVote>> lengthVotes;
  final List<String> reviewsRawXml;
  final String? lastUpdatedAt;
  final String? sourceUserName;
  final String? sourceUserUrl;

  int get totalCount => entries.length;
  int get lengthVoteCount =>
      lengthVotes.values.fold<int>(0, (sum, list) => sum + list.length);

  late final Map<int, String> labelNameMap = _buildLabelNameMap();

  Map<int, String> _buildLabelNameMap() {
    final map = <int, String>{
      for (final l in kDefaultVndbLabels) l.id: l.label,
    };
    for (final l in labels) {
      if (l.id != 0 && l.label.trim().isNotEmpty) {
        map[l.id] = l.label.trim();
      }
    }
    return map;
  }

  /// Cached label definitions with live counts (computed once per state).
  late final List<UlistLabelDef> labelDefsWithCounts = _buildLabelDefs();

  List<UlistLabelDef> _buildLabelDefs() {
    final labelMap = <int, VndbExportLabel>{
      for (final l in kDefaultVndbLabels) l.id: l,
    };
    for (final l in labels) {
      if (l.id == 0) continue;
      labelMap[l.id] = l;
    }

    final counts = <int, int>{};
    for (final item in entries.values) {
      final seen = <int>{};
      for (final l in item.entry.labels) {
        if (l.id == 0 || !seen.add(l.id)) continue;
        counts[l.id] = (counts[l.id] ?? 0) + 1;
      }
      if (item.entry.vote != null && seen.add(AppConstants.labelVoted)) {
        counts[AppConstants.labelVoted] =
            (counts[AppConstants.labelVoted] ?? 0) + 1;
      }
    }

    final defs = labelMap.values
        .map(
          (l) => UlistLabelDef(
            id: l.id,
            label: l.label,
            private: l.private,
            count: counts[l.id] ?? 0,
          ),
        )
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return List.unmodifiable(defs);
  }

  UlistEntry? getUlistEntry(String vnId) {
    final item = entries[vnId];
    if (item == null) return null;
    return item.toUlistEntry(labelNames: labelNameMap);
  }

  List<VndbExportLengthVote> lengthVotesFor(String vnId) =>
      lengthVotes[vnId] ?? const [];

  int totalLengthMinutesFor(String vnId) =>
      lengthVotesFor(vnId).fold<int>(0, (sum, v) => sum + v.minutes);

  /// Queries local entries with label pre-filtering (before `toUlistEntry()`)
  /// and precomputed sort keys (Schwartzian transform).
  List<UlistEntry> queryEntries({
    int? labelId,
    String searchTerm = '',
    String sort = 'vote',
    bool reverse = true,
  }) {
    final names = labelNameMap;
    final needle = searchTerm.trim().toLowerCase();

    final list = <UlistEntry>[];
    for (final item in entries.values) {
      if (labelId != null && !item.hasLabelId(labelId)) {
        continue;
      }
      final u = item.toUlistEntry(labelNames: names);
      if (needle.isNotEmpty) {
        final vn = u.vn;
        var matched = u.id.toLowerCase().contains(needle) ||
            item.entry.title.toLowerCase().contains(needle) ||
            (item.entry.originalTitle?.toLowerCase().contains(needle) ?? false) ||
            (vn?.title.toLowerCase().contains(needle) ?? false) ||
            (vn?.alttitle?.toLowerCase().contains(needle) ?? false) ||
            (u.notes?.toLowerCase().contains(needle) ?? false);
        if (!matched && vn != null) {
          for (final t in vn.titles) {
            if (t.title.toLowerCase().contains(needle)) {
              matched = true;
              break;
            }
          }
        }
        if (!matched) continue;
      }
      list.add(u);
    }

    int compareNullableNum(num? a, num? b) {
      if (a == null && b == null) return 0;
      if (a == null) return 1;
      if (b == null) return -1;
      return reverse ? b.compareTo(a) : a.compareTo(b);
    }

    int compareNullableStr(String a, String b) {
      if (a.isEmpty && b.isEmpty) return 0;
      if (a.isEmpty) return 1;
      if (b.isEmpty) return -1;
      return reverse ? b.compareTo(a) : a.compareTo(b);
    }

    if (sort == 'id' ||
        sort == 'title' ||
        sort == 'released' ||
        sort == 'started' ||
        sort == 'finished') {
      final keyed = <({UlistEntry entry, num? numKey, String strKey})>[
        for (final u in list)
          (
            entry: u,
            numKey: sort == 'id'
                ? int.tryParse(u.id.startsWith('v') ? u.id.substring(1) : u.id)
                : null,
            strKey: switch (sort) {
              'title' => (u.vn?.title ?? u.id).trim().toLowerCase(),
              'released' => (u.vn?.released ?? '').trim().toLowerCase(),
              'started' => (u.started ?? '').trim().toLowerCase(),
              'finished' => (u.finished ?? '').trim().toLowerCase(),
              _ => '',
            },
          ),
      ];
      keyed.sort((a, b) {
        final primary = sort == 'id'
            ? compareNullableNum(a.numKey, b.numKey)
            : compareNullableStr(a.strKey, b.strKey);
        if (primary != 0) return primary;
        return a.entry.id.compareTo(b.entry.id);
      });
      return [for (final k in keyed) k.entry];
    }

    list.sort((a, b) {
      final primary = switch (sort) {
        'vote' => compareNullableNum(a.vote, b.vote),
        'rating' => compareNullableNum(a.vn?.rating, b.vn?.rating),
        'votecount' => compareNullableNum(a.vn?.votecount, b.vn?.votecount),
        'added' => compareNullableNum(a.added, b.added),
        'lastmod' => compareNullableNum(a.lastmod, b.lastmod),
        _ => compareNullableNum(a.vote, b.vote),
      };
      if (primary != 0) return primary;
      return a.id.compareTo(b.id);
    });

    return list;
  }

  LocalListState copyWith({
    bool? loaded,
    Map<String, LocalGuestEntry>? entries,
    List<VndbExportLabel>? labels,
    Map<String, List<VndbExportLengthVote>>? lengthVotes,
    List<String>? reviewsRawXml,
    String? lastUpdatedAt,
    String? sourceUserName,
    String? sourceUserUrl,
    bool clearSourceUser = false,
  }) {
    return LocalListState(
      loaded: loaded ?? this.loaded,
      entries: entries ?? this.entries,
      labels: labels ?? this.labels,
      lengthVotes: lengthVotes ?? this.lengthVotes,
      reviewsRawXml: reviewsRawXml ?? this.reviewsRawXml,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      sourceUserName:
          clearSourceUser ? null : (sourceUserName ?? this.sourceUserName),
      sourceUserUrl:
          clearSourceUser ? null : (sourceUserUrl ?? this.sourceUserUrl),
    );
  }
}

/// Summary returned after importing a [VndbExportDocument] into local storage.
class LocalImportResult {
  const LocalImportResult({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.lengthVotesImported,
    required this.reviewsImported,
  });

  final int added;
  final int updated;
  final int skipped;
  final int lengthVotesImported;
  final int reviewsImported;
}

/// Persists the guest/offline VN list in a JSON file (`guest_ulist.json`).
///
/// Works completely offline without requiring a VNDB account, and can export
/// back to the standard VNDB XML format (`<vndb-export version="1.0">`).
class LocalListNotifier extends StateNotifier<LocalListState> {
  LocalListNotifier({
    Future<File> Function()? fileResolver,
    bool autoLoad = true,
  })  : _fileResolver = fileResolver ?? _defaultFileResolver,
        super(LocalListState()) {
    if (autoLoad) {
      Future.microtask(load);
    }
  }

  final Future<File> Function() _fileResolver;
  Future<void>? _loadingFuture;

  static Future<File> _defaultFileResolver() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/guest_ulist.json');
  }

  Future<void> ensureLoaded() async {
    if (state.loaded) return;
    await (_loadingFuture ??= load());
  }

  Future<void> _writeChain = Future<void>.value();

  static LocalListState _decodeLocalListJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final entriesJson =
        decoded['entries'] as Map<String, dynamic>? ?? const {};
    final entries = <String, LocalGuestEntry>{};
    entriesJson.forEach((key, value) {
      if (value is Map) {
        entries[key] = LocalGuestEntry.fromJson(
          Map<String, dynamic>.from(value),
        );
      }
    });

    final labels = (decoded['labels'] as List? ?? [])
        .whereType<Map>()
        .map((e) => VndbExportLabel.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final lvJson =
        decoded['lengthVotes'] as Map<String, dynamic>? ?? const {};
    final lengthVotes = <String, List<VndbExportLengthVote>>{};
    lvJson.forEach((key, value) {
      if (value is List) {
        lengthVotes[key] = value
            .whereType<Map>()
            .map((e) => VndbExportLengthVote.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList();
      }
    });

    final reviews = (decoded['reviewsRawXml'] as List? ?? [])
        .map((e) => e.toString())
        .toList();

    return LocalListState(
      loaded: true,
      entries: entries,
      labels: labels,
      lengthVotes: lengthVotes,
      reviewsRawXml: reviews,
      lastUpdatedAt: decoded['lastUpdatedAt']?.toString(),
      sourceUserName: decoded['sourceUserName']?.toString(),
      sourceUserUrl: decoded['sourceUserUrl']?.toString(),
    );
  }

  static Future<LocalListState> _decodeOffMain(String raw) {
    if (raw.length <= 32768) {
      return Future<LocalListState>.value(_decodeLocalListJson(raw));
    }
    return Isolate.run(() => _decodeLocalListJson(raw));
  }

  static Future<String> _encodeOffMain(
    Map<String, dynamic> payload, {
    required bool offload,
  }) {
    if (!offload) return Future<String>.value(jsonEncode(payload));
    return Isolate.run(() => jsonEncode(payload));
  }

  Future<void> load() async {
    try {
      final file = await _fileResolver();
      if (!await file.exists()) {
        if (!mounted) return;
        state = state.copyWith(loaded: true);
        return;
      }
      final raw = await file.readAsString(encoding: utf8);
      if (raw.trim().isEmpty) {
        if (!mounted) return;
        state = state.copyWith(loaded: true);
        return;
      }
      final parsed = await _decodeOffMain(raw);
      if (!mounted) return;
      state = parsed;
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> _persist() {
    final snapshot = state;
    _writeChain = _writeChain.then((_) async {
      try {
        final file = await _fileResolver();
        await file.parent.create(recursive: true);
        final payload = <String, dynamic>{
          'schemaVersion': 1,
          'lastUpdatedAt': snapshot.lastUpdatedAt,
          if (snapshot.sourceUserName != null)
            'sourceUserName': snapshot.sourceUserName,
          if (snapshot.sourceUserUrl != null)
            'sourceUserUrl': snapshot.sourceUserUrl,
          'labels': snapshot.labels.map((l) => l.toJson()).toList(),
          'entries': snapshot.entries.map((k, v) => MapEntry(k, v.toJson())),
          'lengthVotes': snapshot.lengthVotes.map(
            (k, v) => MapEntry(k, v.map((e) => e.toJson()).toList()),
          ),
          'reviewsRawXml': snapshot.reviewsRawXml,
        };
        final encoded = await _encodeOffMain(
          payload,
          offload: snapshot.entries.length > 80,
        );
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(encoded, encoding: utf8);
        await tmp.rename(file.path);
      } catch (_) {
        // Best-effort persistence.
      }
    });
    return _writeChain;
  }

  String _nowIso() => '${DateTime.now().toUtc().toIso8601String().split('.').first}Z';

  /// Creates or updates a single VN entry in the local list.
  Future<void> upsertEntry(
    String vnId, {
    int? vote,
    bool removeVote = false,
    String? notes,
    bool clearNotes = false,
    String? started,
    bool clearStarted = false,
    String? finished,
    bool clearFinished = false,
    List<int>? labels,
    List<int>? labelsSet,
    List<int>? labelsUnset,
    bool? private,
    Vn? vnSnapshot,
  }) async {
    await ensureLoaded();
    final now = _nowIso();
    final existing = state.entries[vnId];
    final prev = existing?.entry;
    final labelNames = state.labelNameMap;

    // Resolve labels.
    final nextLabelIds = <int>{
      if (prev != null)
        ...prev.labels.map((l) => l.id).where((id) => id != 0 && id != 7),
    };
    if (labels != null) {
      nextLabelIds
        ..clear()
        ..addAll(labels.where((id) => id != 0 && id != 7));
    } else {
      if (labelsSet != null) {
        nextLabelIds.addAll(labelsSet.where((id) => id != 0 && id != 7));
      }
      if (labelsUnset != null) {
        nextLabelIds.removeAll(labelsUnset);
      }
    }

    final nextVote = removeVote ? null : (vote ?? prev?.vote);
    final nextVoteTs = removeVote
        ? null
        : (vote != null ? now : prev?.voteTimestamp);

    final nextLabels = nextLabelIds.toList()..sort();
    final labelObjs = [
      for (final id in nextLabels)
        VndbExportLabel(id: id, label: labelNames[id] ?? 'Label $id'),
      if (nextVote != null)
        VndbExportLabel(
          id: AppConstants.labelVoted,
          label: labelNames[AppConstants.labelVoted] ?? 'Voted',
        ),
    ];

    final nextNotes = clearNotes ? null : (notes ?? prev?.notes);
    final nextStarted = clearStarted ? null : (started ?? prev?.started);
    final nextFinished = clearFinished ? null : (finished ?? prev?.finished);

    final resolvedTitle = (vnSnapshot?.title.isNotEmpty == true)
        ? vnSnapshot!.title
        : (prev?.title ?? vnId);
    final resolvedAlt = vnSnapshot?.alttitle ?? prev?.originalTitle;

    final nextEntry = VndbExportVn(
      id: vnId,
      private: private ?? prev?.private ?? false,
      title: resolvedTitle,
      originalTitle: resolvedAlt,
      labels: labelObjs,
      added: prev?.added ?? now,
      modified: now,
      vote: nextVote,
      voteTimestamp: nextVoteTs,
      started: nextStarted,
      finished: nextFinished,
      notes: nextNotes,
      releases: prev?.releases ?? const [],
    );

    final nextMap = Map<String, LocalGuestEntry>.from(state.entries);
    nextMap[vnId] = LocalGuestEntry(
      entry: nextEntry,
      cachedVnJson: vnSnapshot != null
          ? _vnToMinimalJson(vnSnapshot)
          : existing?.cachedVnJson,
    );

    state = state.copyWith(
      entries: nextMap,
      lastUpdatedAt: now,
    );
    await _persist();
  }

  /// Removes a VN (and its local length votes) from the local list.
  Future<void> removeEntry(String vnId) async {
    await ensureLoaded();
    if (!state.entries.containsKey(vnId) &&
        !state.lengthVotes.containsKey(vnId)) {
      return;
    }
    final nextEntries = Map<String, LocalGuestEntry>.from(state.entries)
      ..remove(vnId);
    final nextLv =
        Map<String, List<VndbExportLengthVote>>.from(state.lengthVotes)
          ..remove(vnId);
    state = state.copyWith(
      entries: nextEntries,
      lengthVotes: nextLv,
      lastUpdatedAt: _nowIso(),
    );
    await _persist();
  }

  /// Adds or replaces local play time records for [vnId].
  Future<void> setLengthVotes(
    String vnId,
    List<VndbExportLengthVote> votes,
  ) async {
    await ensureLoaded();
    final nextLv =
        Map<String, List<VndbExportLengthVote>>.from(state.lengthVotes);
    final valid = votes.where((v) => v.minutes > 0).toList();
    if (valid.isEmpty) {
      nextLv.remove(vnId);
    } else {
      nextLv[vnId] = valid;
    }
    state = state.copyWith(
      lengthVotes: nextLv,
      lastUpdatedAt: _nowIso(),
    );
    await _persist();
  }

  /// Appends a single local play time record for [vnId].
  Future<void> addLengthVote(VndbExportLengthVote vote) async {
    if (vote.minutes <= 0) return;
    await ensureLoaded();
    final existing = List<VndbExportLengthVote>.from(
      state.lengthVotes[vote.vnId] ?? const [],
    )..add(vote);
    await setLengthVotes(vote.vnId, existing);
  }

  /// Removes a local play time record at [index] for [vnId].
  Future<void> removeLengthVoteAt(String vnId, int index) async {
    await ensureLoaded();
    final existing = List<VndbExportLengthVote>.from(
      state.lengthVotes[vnId] ?? const [],
    );
    if (index < 0 || index >= existing.length) return;
    existing.removeAt(index);
    await setLengthVotes(vnId, existing);
  }

  /// Imports a parsed [VndbExportDocument] into the local guest list.
  Future<LocalImportResult> importDocument(
    VndbExportDocument doc, {
    ImportConflictStrategy strategy = ImportConflictStrategy.merge,
    bool importLengthVotes = true,
    bool importReviews = true,
  }) async {
    await ensureLoaded();

    final labelMap = <int, VndbExportLabel>{
      for (final l in kDefaultVndbLabels) l.id: l,
      for (final l in state.labels) l.id: l,
    };
    for (final l in doc.labels) {
      if (l.id == 0) continue;
      labelMap[l.id] = l;
    }

    final nextEntries = Map<String, LocalGuestEntry>.from(state.entries);
    int added = 0;
    int updated = 0;
    int skipped = 0;

    for (final vn in doc.vns) {
      final existing = nextEntries[vn.id];
      if (existing == null) {
        nextEntries[vn.id] = LocalGuestEntry(entry: vn);
        added++;
        continue;
      }

      if (strategy == ImportConflictStrategy.skipExisting) {
        skipped++;
        continue;
      }

      if (strategy == ImportConflictStrategy.overwrite) {
        nextEntries[vn.id] = LocalGuestEntry(
          entry: vn,
          cachedVnJson: existing.cachedVnJson,
        );
        updated++;
        continue;
      }

      // Merge: combine labels & releases, fill/update explicitly present fields.
      final prev = existing.entry;
      final mergedLabelMap = <int, VndbExportLabel>{
        for (final l in prev.labels)
          if (l.id != 0 && l.id != 7) l.id: l,
        for (final l in vn.labels)
          if (l.id != 0 && l.id != 7) l.id: l,
      };
      final mergedVote = vn.vote ?? prev.vote;
      final mergedLabels = mergedLabelMap.values.toList()
        ..sort((a, b) => a.id.compareTo(b.id));
      if (mergedVote != null) {
        mergedLabels.add(
          VndbExportLabel(
            id: AppConstants.labelVoted,
            label: labelMap[AppConstants.labelVoted]?.label ?? 'Voted',
          ),
        );
      }

      final relMap = <String, VndbExportRelease>{
        for (final r in prev.releases) r.id: r,
        for (final r in vn.releases) r.id: r,
      };

      final mergedEntry = VndbExportVn(
        id: vn.id,
        private: vn.private || prev.private,
        title: vn.title.isNotEmpty ? vn.title : prev.title,
        originalTitle: vn.originalTitle ?? prev.originalTitle,
        labels: mergedLabels,
        added: prev.added ?? vn.added,
        modified: vn.modified ?? prev.modified,
        vote: mergedVote,
        voteTimestamp: vn.vote != null
            ? (vn.voteTimestamp ?? prev.voteTimestamp)
            : prev.voteTimestamp,
        started: vn.started ?? prev.started,
        finished: vn.finished ?? prev.finished,
        notes: vn.notes ?? prev.notes,
        releases: relMap.values.toList(),
      );

      nextEntries[vn.id] = existing.copyWith(entry: mergedEntry);
      updated++;
    }

    int lvImported = 0;
    final nextLv =
        Map<String, List<VndbExportLengthVote>>.from(state.lengthVotes);
    if (importLengthVotes && doc.lengthVotes.isNotEmpty) {
      for (final lv in doc.lengthVotes) {
        final list = List<VndbExportLengthVote>.from(
          nextLv[lv.vnId] ?? const [],
        );
        final isDup = list.any(
          (e) =>
              e.minutes == lv.minutes &&
              e.speed == lv.speed &&
              (e.notes ?? '').trim() == (lv.notes ?? '').trim() &&
              e.releases.map((r) => r.id).join(',') ==
                  lv.releases.map((r) => r.id).join(','),
        );
        if (!isDup) {
          list.add(lv);
          nextLv[lv.vnId] = list;
          lvImported++;
        }
      }
    }

    final nextReviews = List<String>.from(state.reviewsRawXml);
    int reviewsImported = 0;
    if (importReviews && doc.reviewsRawXml.isNotEmpty) {
      final existingSet = nextReviews.toSet();
      for (final r in doc.reviewsRawXml) {
        if (existingSet.add(r)) {
          nextReviews.add(r);
          reviewsImported++;
        }
      }
    }

    state = state.copyWith(
      entries: nextEntries,
      labels: labelMap.values.toList()..sort((a, b) => a.id.compareTo(b.id)),
      lengthVotes: nextLv,
      reviewsRawXml: nextReviews,
      lastUpdatedAt: _nowIso(),
      sourceUserName: doc.userName ?? state.sourceUserName,
      sourceUserUrl: doc.userUrl ?? state.sourceUserUrl,
    );
    await _persist();

    return LocalImportResult(
      added: added,
      updated: updated,
      skipped: skipped,
      lengthVotesImported: lvImported,
      reviewsImported: reviewsImported,
    );
  }

  /// Fetches VN cover art / languages / platforms / ratings anonymously via
  /// `POST /vn` in batches of up to 100 IDs for entries missing cached metadata.
  /// Persists any fetched batches in `finally` so partial progress isn't lost.
  Future<int> fetchMissingMetadata(
    VnEndpoint vnEndpoint, {
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    await ensureLoaded();
    final ids = state.entries.values
        .where((e) => forceRefresh || e.cachedVnJson == null)
        .map((e) => e.entry.id)
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return 0;

    final updated = Map<String, LocalGuestEntry>.from(state.entries);
    int fetched = 0;

    try {
      for (var i = 0; i < ids.length; i += 100) {
        if (cancelToken?.isCancelled == true) break;
        final chunk = ids.sublist(i, (i + 100).clamp(0, ids.length));
        final Object filters = chunk.length == 1
            ? ['id', '=', chunk.first]
            : ['or', ...chunk.map((id) => ['id', '=', id])];
        final res = await vnEndpoint.query(
          filters: filters,
          fields: VnEndpoint.listFields,
          sort: 'id',
          results: chunk.length,
          page: 1,
          cancelToken: cancelToken,
        );
        for (final vn in res.results) {
          final item = updated[vn.id];
          if (item == null) continue;
          updated[vn.id] = item.copyWith(cachedVnJson: _vnToMinimalJson(vn));
          fetched++;
        }
      }
    } finally {
      if (fetched > 0 && mounted) {
        state = state.copyWith(
          entries: updated,
          lastUpdatedAt: _nowIso(),
        );
        await _persist();
      }
    }
    return fetched;
  }

  /// Builds a [VndbExportDocument] from the local guest list.
  VndbExportDocument toExportDocument({
    String? userName,
    String? userUrl,
  }) {
    final sortedVns = state.entries.values.map((e) => e.entry).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final allLengthVotes = <VndbExportLengthVote>[
      for (final list in state.lengthVotes.values) ...list,
    ];
    return VndbExportDocument(
      version: '1.0',
      date: _nowIso(),
      userName: userName ?? state.sourceUserName,
      userUrl: userUrl ?? state.sourceUserUrl,
      labels: state.labels.isEmpty ? kDefaultVndbLabels : state.labels,
      vns: sortedVns,
      lengthVotes: allLengthVotes,
      reviewsRawXml: state.reviewsRawXml,
    );
  }

  Future<void> clearAll() async {
    await ensureLoaded();
    state = LocalListState(loaded: true);
    await _persist();
  }

  static Map<String, dynamic> _vnToMinimalJson(Vn vn) => {
        'id': vn.id,
        'title': vn.title,
        if (vn.alttitle != null) 'alttitle': vn.alttitle,
        'titles': vn.titles
            .map((t) => {
                  'lang': t.lang,
                  'title': t.title,
                  'main': t.main,
                })
            .toList(),
        if (vn.released != null) 'released': vn.released,
        if (vn.image != null)
          'image': {
            'id': vn.image!.id,
            if (vn.image!.url != null) 'url': vn.image!.url,
            if (vn.image!.thumbnail != null) 'thumbnail': vn.image!.thumbnail,
            if (vn.image!.thumbnailDims != null)
              'thumbnail_dims': vn.image!.thumbnailDims,
            if (vn.image!.sexual != null) 'sexual': vn.image!.sexual,
            if (vn.image!.violence != null) 'violence': vn.image!.violence,
          },
        'languages': vn.languages,
        'platforms': vn.platforms,
        'devstatus': vn.devstatus,
        if (vn.rating != null) 'rating': vn.rating,
        'votecount': vn.votecount,
        if (vn.length != null) 'length': vn.length,
        if (vn.lengthMinutes != null) 'length_minutes': vn.lengthMinutes,
      };
}

final localListServiceProvider =
    StateNotifierProvider<LocalListNotifier, LocalListState>((ref) {
  return LocalListNotifier();
});

/// Helper to fetch missing metadata using the shared [VnEndpoint].
Future<int> syncLocalGuestMetadata(WidgetRef ref, {bool force = false}) {
  return ref
      .read(localListServiceProvider.notifier)
      .fetchMissingMetadata(ref.read(vnEndpointProvider), forceRefresh: force);
}
