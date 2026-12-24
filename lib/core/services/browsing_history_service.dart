import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../providers/cache_utils.dart';
import '../providers/prefs_provider.dart';

/// A browsing history entry: a VN id plus the timestamp it was viewed.
class HistoryEntry {
  const HistoryEntry({
    required this.vnId,
    required this.viewedAt,
  });

  final String vnId;
  final int viewedAt;

  Map<String, dynamic> toJson() => {
        'vnId': vnId,
        'viewedAt': viewedAt,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) {
    return HistoryEntry(
      vnId: json['vnId'] as String? ?? '',
      viewedAt: json['viewedAt'] as int? ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryEntry &&
      other.vnId == vnId &&
      other.viewedAt == viewedAt;

  @override
  int get hashCode => Object.hash(vnId, viewedAt);
}

/// State notifier that owns the browsing history list.
///
/// Offloads JSON persistence to [SwrFileStore] (separate file outside Android's
/// `SharedPreferences` XML) and debounces rapid consecutive recordings.
class BrowsingHistoryService extends StateNotifier<List<HistoryEntry>> {
  BrowsingHistoryService(this._prefs) : super(_readInitial(_prefs));

  final SharedPreferences _prefs;
  Timer? _persistTimer;

  static List<HistoryEntry> _readInitial(SharedPreferences prefs) {
    final raw = SwrFileStore.readSync(AppConstants.browsingHistoryKey, prefs);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await SwrFileStore.writeAsync(
      AppConstants.browsingHistoryKey,
      jsonEncode(state.map((e) => e.toJson()).toList()),
      _prefs,
    );
  }

  @override
  void dispose() {
    if (_persistTimer?.isActive == true) {
      _persistTimer!.cancel();
      unawaited(
        SwrFileStore.writeAsync(
          AppConstants.browsingHistoryKey,
          jsonEncode(state.map((e) => e.toJson()).toList()),
          _prefs,
        ),
      );
    }
    super.dispose();
  }

  /// Records a VN view, moving it to the front of the history list.
  /// Short-circuits redundant rewrites when the same VN was just viewed.
  Future<void> record(String vnId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (state.isNotEmpty &&
        state.first.vnId == vnId &&
        now - state.first.viewedAt < 30000) {
      return;
    }
    final filtered =
        state.where((e) => e.vnId != vnId).toList(growable: true);
    filtered.insert(0, HistoryEntry(vnId: vnId, viewedAt: now));
    if (filtered.length > AppConstants.browsingHistoryLimit) {
      filtered.removeRange(
        AppConstants.browsingHistoryLimit,
        filtered.length,
      );
    }
    state = filtered;
    _schedulePersist();
  }

  /// Removes a single entry from the history.
  Future<void> remove(String vnId) async {
    state = state.where((e) => e.vnId != vnId).toList();
    await _persistNow();
  }

  /// Clears the entire history.
  Future<void> clear() async {
    state = const [];
    await _persistNow();
  }
}

final browsingHistoryProvider =
    StateNotifierProvider<BrowsingHistoryService, List<HistoryEntry>>((ref) {
  return BrowsingHistoryService(ref.watch(sharedPreferencesProvider));
});
