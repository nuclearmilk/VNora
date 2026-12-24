import 'package:dio/dio.dart';

import '../api/endpoints/list_endpoint.dart';
import '../api/vndb_client.dart';
import '../constants/app_constants.dart';
import '../models/list_entry.dart';
import '../models/vndb_export_data.dart';
import 'vndb_web_length_service.dart';

/// Options for syncing a [VndbExportDocument] to a logged-in VNDB account.
class VndbImportOptions {
  const VndbImportOptions({
    this.conflictStrategy = ImportConflictStrategy.merge,
    this.syncReleases = true,
    this.syncLengthVotes = false,
    this.skipPrivate = false,
    this.vnDelay = const Duration(milliseconds: 150),
    this.lengthDelay = const Duration(milliseconds: 450),
  });

  final ImportConflictStrategy conflictStrategy;
  final bool syncReleases;
  final bool syncLengthVotes;
  final bool skipPrivate;
  final Duration vnDelay;
  final Duration lengthDelay;
}

/// Live progress snapshot emitted during a remote VNDB account import.
class VndbImportProgress {
  const VndbImportProgress({
    required this.phase,
    required this.current,
    required this.total,
    this.currentLabel = '',
    this.vnSucceeded = 0,
    this.vnSkipped = 0,
    this.vnFailed = 0,
    this.releaseSucceeded = 0,
    this.releaseFailed = 0,
    this.lengthSucceeded = 0,
    this.lengthSkipped = 0,
    this.lengthFailed = 0,
    this.warnings = const [],
    this.errors = const [],
    this.cancelled = false,
    this.done = false,
  });

  final String phase;
  final int current;
  final int total;
  final String currentLabel;
  final int vnSucceeded;
  final int vnSkipped;
  final int vnFailed;
  final int releaseSucceeded;
  final int releaseFailed;
  final int lengthSucceeded;
  final int lengthSkipped;
  final int lengthFailed;
  final List<String> warnings;
  final List<String> errors;
  final bool cancelled;
  final bool done;

  double get fraction => total <= 0 ? 0 : (current / total).clamp(0.0, 1.0);
}

/// Handles remote synchronization between [VndbExportDocument] and a logged-in
/// VNDB account via Kana API (`/ulist`, `/rlist`) plus optional web length
/// vote submission (`VndbWebLengthService`).
class VndbImportService {
  VndbImportService({
    required this.listEndpoint,
    required this.webLengthService,
  });

  final ListEndpoint listEndpoint;
  final VndbWebLengthService webLengthService;

  /// Imports [doc] into the authenticated account [userId].
  Future<VndbImportProgress> importToAccount({
    required String userId,
    required VndbExportDocument doc,
    required VndbImportOptions options,
    required void Function(VndbImportProgress progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    final warnings = <String>[];
    final errors = <String>[];

    final vnsToProcess = options.skipPrivate
        ? doc.vns.where((v) => !v.private).toList()
        : doc.vns;

    final releasesToProcess = <VndbExportRelease>[];
    if (options.syncReleases) {
      final seenRel = <String>{};
      for (final vn in vnsToProcess) {
        for (final r in vn.releases) {
          if (r.id.isNotEmpty && seenRel.add(r.id)) {
            releasesToProcess.add(r);
          }
        }
      }
    }

    final lengthGroups = <String, List<VndbExportLengthVote>>{};
    if (options.syncLengthVotes) {
      for (final lv in doc.lengthVotes) {
        if (options.skipPrivate && lv.private) continue;
        if (lv.minutes <= 0) continue;
        lengthGroups.putIfAbsent(lv.vnId, () => []).add(lv);
      }
    }

    final totalSteps = vnsToProcess.length +
        releasesToProcess.length +
        lengthGroups.length;

    int step = 0;
    int vnOk = 0, vnSkip = 0, vnFail = 0;
    int relOk = 0, relFail = 0;
    int lvOk = 0, lvSkip = 0, lvFail = 0;

    List<String> cachedWarnings = const [];
    List<String> cachedErrors = const [];
    var lastWarnLen = 0;
    var lastErrLen = 0;

    void emit(String phase, String label, {bool done = false, bool cancelled = false}) {
      if (warnings.length != lastWarnLen) {
        cachedWarnings = List.unmodifiable(warnings);
        lastWarnLen = warnings.length;
      }
      if (errors.length != lastErrLen) {
        cachedErrors = List.unmodifiable(errors);
        lastErrLen = errors.length;
      }
      onProgress(
        VndbImportProgress(
          phase: phase,
          current: step,
          total: totalSteps,
          currentLabel: label,
          vnSucceeded: vnOk,
          vnSkipped: vnSkip,
          vnFailed: vnFail,
          releaseSucceeded: relOk,
          releaseFailed: relFail,
          lengthSucceeded: lvOk,
          lengthSkipped: lvSkip,
          lengthFailed: lvFail,
          warnings: cachedWarnings,
          errors: cachedErrors,
          cancelled: cancelled,
          done: done,
        ),
      );
    }

    // 1. Validate labels against target account to avoid dangling label IDs.
    emit('检查标签与现有列表…', '正在读取账号标签定义');
    Set<int> validLabelIds = {1, 2, 3, 4, 5, 6};
    try {
      final remoteLabels = await listEndpoint.getLabels(userId);
      validLabelIds = remoteLabels
          .map((l) => l.id)
          .where((id) => id != 0 && id != AppConstants.labelVoted)
          .toSet();
      final missingCustom = doc.customLabels
          .where((l) => !validLabelIds.contains(l.id))
          .toList();
      if (missingCustom.isNotEmpty) {
        warnings.add(
          '目标账号缺少 ${missingCustom.length} 个自定义标签（'
          '${missingCustom.map((l) => '${l.id}:${l.label}').join('、')}'
          '），已自动跳过这些标签 ID 以避免产生隐藏脏数据。',
        );
      }
    } catch (e) {
      warnings.add('无法读取目标账号标签列表（仅同步系统标签 1~6）：${friendlyErrorMessage(e)}');
    }

    // 2. Fetch existing entries for merge / skipExisting checks using slim fields.
    final existingIds = <String, UlistEntry>{};
    if (options.conflictStrategy != ImportConflictStrategy.overwrite) {
      emit('检查现有列表…', '正在拉取目标账号已有条目');
      final checkFields =
          options.conflictStrategy == ImportConflictStrategy.skipExisting
              ? 'id'
              : ListEndpoint.entryFields;
      try {
        int page = 1;
        while (!isCancelled()) {
          final res = await listEndpoint.getList(
            userId,
            sort: 'id',
            reverse: false,
            page: page,
            results: 100,
            fields: checkFields,
          );
          for (final item in res.results) {
            existingIds[item.id] = item;
          }
          if (!res.more) break;
          page++;
        }
      } catch (e) {
        warnings.add('拉取现有列表失败，将按直接写入处理：${friendlyErrorMessage(e)}');
      }
    }

    if (doc.reviewsRawXml.isNotEmpty) {
      warnings.add(
        '检测到 ${doc.reviewsRawXml.length} 条评测（<reviews>），VNDB Kana API 暂不支持写入评测，已跳过。',
      );
    }

    // Adaptive inter-request pacing for huge imports (>180 requests) so we ride
    // smoothly inside VNDB's 200 req / 300s sliding window instead of spiking 429s.
    final effectiveVnDelay =
        (vnsToProcess.length + releasesToProcess.length) > 180 &&
                options.vnDelay.inMilliseconds < 1550
            ? const Duration(milliseconds: 1550)
            : options.vnDelay;

    // 3. Sync VN entries via PATCH /ulist/<id>.
    for (final vn in vnsToProcess) {
      if (isCancelled()) {
        emit('已取消', '用户中止同步', cancelled: true, done: true);
        return _snapshot(
          phase: '已取消',
          step: step,
          total: totalSteps,
          vnOk: vnOk,
          vnSkip: vnSkip,
          vnFail: vnFail,
          relOk: relOk,
          relFail: relFail,
          lvOk: lvOk,
          lvSkip: lvSkip,
          lvFail: lvFail,
          warnings: warnings,
          errors: errors,
          cancelled: true,
        );
      }

      final display = vn.title.isNotEmpty ? vn.title : vn.id;
      emit('同步作品列表 (${step + 1}/$totalSteps)', display);

      final existing = existingIds[vn.id];
      if (existing != null &&
          options.conflictStrategy == ImportConflictStrategy.skipExisting) {
        vnSkip++;
        step++;
        continue;
      }

      final filteredLabelIds = vn.writableLabelIds
          .where((id) => validLabelIds.contains(id))
          .toList();

      // In merge mode, diff against existing server entry and skip no-op PATCHes.
      if (existing != null &&
          options.conflictStrategy == ImportConflictStrategy.merge) {
        final existingLabelSet = existing.labels.map((l) => l.id).toSet();
        final newLabels = filteredLabelIds
            .where((id) => !existingLabelSet.contains(id))
            .toList();
        final voteDiff = vn.vote != null && vn.vote != existing.vote;
        final notesDiff = vn.notes != null && vn.notes != existing.notes;
        final startedDiff =
            vn.started != null && vn.started != existing.started;
        final finishedDiff =
            vn.finished != null && vn.finished != existing.finished;
        if (!voteDiff &&
            !notesDiff &&
            !startedDiff &&
            !finishedDiff &&
            newLabels.isEmpty) {
          vnSkip++;
          step++;
          continue;
        }
      }

      try {
        await _runWithRateRetry(
          () {
            if (options.conflictStrategy == ImportConflictStrategy.overwrite) {
              return listEndpoint.patchList(
                vn.id,
                vote: vn.vote,
                removeVote: vn.vote == null,
                notes: vn.notes,
                clearNotes: vn.notes == null,
                started: vn.started,
                clearStarted: vn.started == null,
                finished: vn.finished,
                clearFinished: vn.finished == null,
                labels: filteredLabelIds,
              );
            }
            return listEndpoint.patchList(
              vn.id,
              vote: vn.vote,
              notes: vn.notes,
              started: vn.started,
              finished: vn.finished,
              labelsSet: filteredLabelIds.isNotEmpty ? filteredLabelIds : null,
            );
          },
          isCancelled: isCancelled,
          onWaiting: (sec) => emit('限流保护，等待 $sec 秒后继续…', display),
        );
        vnOk++;
      } catch (e) {
        if (isCancelled()) break;
        vnFail++;
        errors.add('作品 $display (${vn.id}) 同步失败：${friendlyErrorMessage(e)}');
      }

      step++;
      if (effectiveVnDelay > Duration.zero) {
        await _cancellableDelay(effectiveVnDelay, isCancelled);
      }
    }

    // 4. Sync releases via PATCH /rlist/<id>.
    for (final rel in releasesToProcess) {
      if (isCancelled()) {
        emit('已取消', '用户中止同步', cancelled: true, done: true);
        return _snapshot(
          phase: '已取消',
          step: step,
          total: totalSteps,
          vnOk: vnOk,
          vnSkip: vnSkip,
          vnFail: vnFail,
          relOk: relOk,
          relFail: relFail,
          lvOk: lvOk,
          lvSkip: lvSkip,
          lvFail: lvFail,
          warnings: warnings,
          errors: errors,
          cancelled: true,
        );
      }

      final display = rel.title.isNotEmpty ? rel.title : rel.id;
      emit('同步发售版本 (${step + 1}/$totalSteps)', display);

      try {
        await _runWithRateRetry(
          () => listEndpoint.patchRelease(rel.id, status: rel.statusCode),
          isCancelled: isCancelled,
        );
        relOk++;
      } catch (e) {
        relFail++;
        errors.add('版本 $display (${rel.id}) 同步失败：${friendlyErrorMessage(e)}');
      }

      step++;
      if (options.vnDelay > Duration.zero) {
        await Future<void>.delayed(options.vnDelay);
      }
    }

    // 5. Optional: sync length votes via web session (VNLengthVote.json).
    bool webAuthFailed = false;
    for (final entry in lengthGroups.entries) {
      if (isCancelled()) {
        emit('已取消', '用户中止同步', cancelled: true, done: true);
        return _snapshot(
          phase: '已取消',
          step: step,
          total: totalSteps,
          vnOk: vnOk,
          vnSkip: vnSkip,
          vnFail: vnFail,
          relOk: relOk,
          relFail: relFail,
          lvOk: lvOk,
          lvSkip: lvSkip,
          lvFail: lvFail,
          warnings: warnings,
          errors: errors,
          cancelled: true,
        );
      }

      final vnId = entry.key;
      final xmlVotes = entry.value;
      final display =
          xmlVotes.first.title.isNotEmpty ? xmlVotes.first.title : vnId;

      if (webAuthFailed) {
        lvSkip += xmlVotes.length;
        step++;
        continue;
      }

      emit('同步游玩时长 (${step + 1}/$totalSteps)', display);

      try {
        final form = await webLengthService.fetchForm(vnId);
        final eligibleById = {for (final r in form.releases) r.id: r};
        final mergedVotes = List<LengthVoteEntry>.from(form.votes);
        int tempId = -1;
        bool hasNew = false;

        for (final lv in xmlVotes) {
          final targetRids = lv.releases
              .map((r) => r.id)
              .where((id) => eligibleById.containsKey(id))
              .toList();
          if (targetRids.isEmpty) {
            lvSkip++;
            warnings.add(
              '时长 $display ($vnId, ${lv.formattedDuration}) 关联的版本未在可投票列表中，已跳过。',
            );
            continue;
          }

          final matchedRel = eligibleById[targetRids.first]!;
          final langs = matchedRel.lang.isNotEmpty
              ? [matchedRel.lang.first]
              : const <String>[];
          if (langs.isEmpty) {
            lvSkip++;
            warnings.add(
              '时长 $display ($vnId) 无法推断版本 ${matchedRel.id} 的语言，已跳过。',
            );
            continue;
          }

          final xmlNotes = (lv.notes ?? '').trim();
          final dup = form.votes.any(
            (existing) =>
                existing.length == lv.minutes &&
                existing.rid.toSet().containsAll(targetRids),
          );
          if (dup) {
            lvSkip++;
            continue;
          }

          mergedVotes.add(
            LengthVoteEntry(
              id: tempId--,
              rid: targetRids,
              lang: langs,
              length: lv.minutes.clamp(1, 26159),
              speed: lv.private ? null : lv.speed,
              private: lv.private,
              notes: xmlNotes,
            ),
          );
          hasNew = true;
          lvOk++;
        }

        if (hasNew) {
          await webLengthService.submitVotes(vnId, mergedVotes);
        }
      } on VndbWebAuthRequiredException catch (e) {
        webAuthFailed = true;
        lvFail += xmlVotes.length;
        errors.add('游玩时长同步已中止：${e.message}（请先在任意作品的「游玩时长」页面完成网页登录）');
      } on VndbLengthVoteUnavailableException catch (e) {
        lvSkip += xmlVotes.length;
        warnings.add('时长 $display ($vnId) 不可投票：${e.message}');
      } catch (e) {
        lvFail += xmlVotes.length;
        errors.add('时长 $display ($vnId) 同步失败：$e');
      }

      step++;
      if (options.lengthDelay > Duration.zero) {
        await Future<void>.delayed(options.lengthDelay);
      }
    }

    final result = _snapshot(
      phase: '同步完成',
      step: totalSteps,
      total: totalSteps,
      vnOk: vnOk,
      vnSkip: vnSkip,
      vnFail: vnFail,
      relOk: relOk,
      relFail: relFail,
      lvOk: lvOk,
      lvSkip: lvSkip,
      lvFail: lvFail,
      warnings: warnings,
      errors: errors,
      done: true,
    );
    onProgress(result);
    return result;
  }

  /// Exports the authenticated user's remote list into a [VndbExportDocument].
  Future<VndbExportDocument> exportFromAccount({
    required String userId,
    String? userName,
    Map<String, List<VndbExportLengthVote>>? localLengthVotes,
    void Function(String status)? onStatus,
  }) async {
    onStatus?.call('正在读取标签定义…');
    final remoteLabels = await listEndpoint.getLabels(userId);
    final labels = remoteLabels
        .map(
          (l) => VndbExportLabel(
            id: l.id,
            label: l.label,
            private: l.private,
          ),
        )
        .toList();

    final vns = <VndbExportVn>[];
    int page = 1;
    while (true) {
      onStatus?.call('正在读取第 $page 页列表…');
      final res = await listEndpoint.getList(
        userId,
        sort: 'id',
        reverse: false,
        page: page,
        results: 100,
        fields: ListEndpoint.exportFields,
      );
      for (final e in res.results) {
        vns.add(
          VndbExportVn(
            id: e.id,
            private: false,
            title: e.vn?.title ?? e.id,
            originalTitle: e.vn?.alttitle,
            labels: e.labels
                .map((l) => VndbExportLabel(id: l.id, label: l.label))
                .toList(),
            added: _unixToIso(e.added),
            modified: _unixToIso(e.lastmod),
            vote: e.vote,
            voteTimestamp: _unixToIso(e.voted),
            started: e.started,
            finished: e.finished,
            notes: e.notes,
            releases: e.releases
                .map(
                  (r) => VndbExportRelease(
                    id: r.id,
                    title: r.title,
                    status: r.statusLabel,
                  ),
                )
                .toList(),
          ),
        );
      }
      if (!res.more) break;
      page++;
    }

    final lengthVotes = <VndbExportLengthVote>[
      if (localLengthVotes != null)
        for (final list in localLengthVotes.values) ...list,
    ];

    return VndbExportDocument(
      version: '1.0',
      date: _unixToIso(DateTime.now().millisecondsSinceEpoch ~/ 1000),
      userName: userName,
      userUrl: 'https://vndb.org/$userId',
      labels: labels.isEmpty ? kDefaultVndbLabels : labels,
      vns: vns,
      lengthVotes: lengthVotes,
    );
  }

  static final _waitSecondsRe = RegExp(r'(\d+)\s*秒');

  Future<void> _cancellableDelay(
    Duration duration,
    bool Function() isCancelled, {
    void Function(int remainingSec)? onWaiting,
  }) async {
    var remainingMs = duration.inMilliseconds;
    while (remainingMs > 0 && !isCancelled()) {
      if (onWaiting != null) {
        onWaiting((remainingMs / 1000).ceil());
      }
      final stepMs = remainingMs > 500 ? 500 : remainingMs;
      await Future<void>.delayed(Duration(milliseconds: stepMs));
      remainingMs -= stepMs;
    }
  }

  Future<void> _runWithRateRetry(
    Future<void> Function() action, {
    required bool Function() isCancelled,
    void Function(int remainingSec)? onWaiting,
  }) async {
    const maxRetries = 3;
    for (int attempt = 0; attempt <= maxRetries; attempt++) {
      if (isCancelled()) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'cancelled',
        );
      }
      await listEndpoint.client.waitForRateLimitSlot(
        isCancelled: isCancelled,
        onWaiting: onWaiting,
      );
      if (isCancelled()) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'cancelled',
        );
      }
      try {
        await action();
        return;
      } on VndbApiException catch (e) {
        if (!e.isThrottled || attempt == maxRetries || isCancelled()) {
          rethrow;
        }
        // Respect full rate-limit window (up to 305s) in cancellable 500ms ticks
        // instead of clamping to 65s which caused cascading failures past item #200.
        final clientDelay = listEndpoint.client.nextAvailableSlotDelay();
        final match = _waitSecondsRe.firstMatch(e.message);
        final parsedSec = int.tryParse(match?.group(1) ?? '');
        final waitSec = (clientDelay?.inSeconds ?? parsedSec ?? 15).clamp(3, 305);
        await _cancellableDelay(
          Duration(seconds: waitSec),
          isCancelled,
          onWaiting: onWaiting,
        );
      }
    }
  }

  VndbImportProgress _snapshot({
    required String phase,
    required int step,
    required int total,
    required int vnOk,
    required int vnSkip,
    required int vnFail,
    required int relOk,
    required int relFail,
    required int lvOk,
    required int lvSkip,
    required int lvFail,
    required List<String> warnings,
    required List<String> errors,
    bool cancelled = false,
    bool done = false,
  }) {
    return VndbImportProgress(
      phase: phase,
      current: step,
      total: total,
      vnSucceeded: vnOk,
      vnSkipped: vnSkip,
      vnFailed: vnFail,
      releaseSucceeded: relOk,
      releaseFailed: relFail,
      lengthSucceeded: lvOk,
      lengthSkipped: lvSkip,
      lengthFailed: lvFail,
      warnings: List.unmodifiable(warnings),
      errors: List.unmodifiable(errors),
      cancelled: cancelled,
      done: done,
    );
  }

  static String? _unixToIso(int? seconds) {
    if (seconds == null || seconds <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$y-$m-${d}T$h:$min:${s}Z';
  }
}
