import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps an `autoDispose` provider alive for [duration] after its last
/// listener is removed, preventing redundant network fetches on rapid
/// page back-and-forth navigation.
void keepAliveFor(Ref ref, Duration duration) {
  final link = ref.keepAlive();
  Timer? timer;
  ref.onCancel(() {
    timer?.cancel();
    timer = Timer(duration, link.close);
  });
  ref.onResume(() {
    timer?.cancel();
    timer = null;
  });
  ref.onDispose(() {
    timer?.cancel();
  });
}

/// Runs [run] and ONLY retains the provider alive for [duration] after [run]
/// succeeds. Transient network/timeout/429 errors are never cached so closing
/// and re-opening a page retries cleanly immediately.
Future<T> keepAliveOnSuccess<T>(
  Ref ref,
  Duration duration,
  Future<T> Function() run,
) async {
  final value = await run();
  keepAliveFor(ref, duration);
  return value;
}

/// Optional process-wide file directory used to offload large JSON SWR caches
/// out of Android's monolithic `SharedPreferences` XML file.
///
/// Configured in `main()` via `getApplicationSupportDirectory()`. In unit tests
/// (where `cacheDir` is null), [SwrNotifier] seamlessly uses [SharedPreferences].
class SwrFileStore {
  SwrFileStore._();

  static Directory? cacheDir;

  static File? _fileFor(String key) {
    final dir = cacheDir;
    if (dir == null) return null;
    final safe = key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}swr_cache${Platform.pathSeparator}$safe.json');
  }

  static String? readSync(String key, SharedPreferences prefs) {
    final file = _fileFor(key);
    if (file != null) {
      try {
        if (file.existsSync()) {
          return file.readAsStringSync();
        }
      } catch (_) {}
      // One-time migration from legacy SharedPreferences JSON blob.
      final legacy = prefs.getString(key);
      if (legacy != null && legacy.isNotEmpty) {
        unawaited(writeAsync(key, legacy, prefs));
        return legacy;
      }
      return null;
    }
    return prefs.getString(key);
  }

  static Future<void> writeAsync(
    String key,
    String json,
    SharedPreferences prefs,
  ) async {
    final file = _fileFor(key);
    if (file != null) {
      try {
        final parent = file.parent;
        if (!await parent.exists()) {
          await parent.create(recursive: true);
        }
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(json, encoding: utf8, flush: false);
        await tmp.rename(file.path);
        // Clean up any legacy SharedPreferences blob so startup XML stays tiny.
        if (prefs.containsKey(key)) {
          await prefs.remove(key);
        }
        return;
      } catch (_) {
        // Fall back to SharedPreferences if file I/O fails.
      }
    }
    await prefs.setString(key, json);
  }
}

/// Stale-While-Revalidate (SWR) notifier with freshness TTL, content diffing,
/// and automatic offloading of large JSON payloads out of `SharedPreferences`.
class SwrNotifier<T> extends StateNotifier<AsyncValue<T>> {
  SwrNotifier({
    required SharedPreferences prefs,
    required String cacheKey,
    required Future<Map<String, dynamic>> Function() fetcher,
    required T Function(Map<String, dynamic> json) parser,
    T? initialData,
    Duration? staleAfter,
    bool Function(SharedPreferences prefs)? shouldSkipInitialRefresh,
    void Function(SharedPreferences prefs)? onCacheSaved,
  })  : _prefs = prefs,
        _cacheKey = cacheKey,
        _fetcher = fetcher,
        _parser = parser,
        _staleAfter = staleAfter,
        _onCacheSaved = onCacheSaved,
        super(
          initialData != null
              ? AsyncValue.data(initialData)
              : const AsyncValue.loading(),
        ) {
    if (initialData == null) {
      final initial = _readInitial(prefs, cacheKey, parser);
      _lastRawJson = initial.rawJson;
      if (initial.value.hasValue) {
        state = initial.value;
      }
    }
    final freshByTtl = _isFreshByTtl();
    final skip = (freshByTtl ||
            shouldSkipInitialRefresh?.call(prefs) == true) &&
        state.hasValue;
    if (!skip) {
      refresh();
    }
  }

  final SharedPreferences _prefs;
  final String _cacheKey;
  final Future<Map<String, dynamic>> Function() _fetcher;
  final T Function(Map<String, dynamic> json) _parser;
  final Duration? _staleAfter;
  final void Function(SharedPreferences prefs)? _onCacheSaved;

  Future<void>? _inFlight;
  String? _lastRawJson;

  String get _tsKey => '${_cacheKey}_ts';

  bool _isFreshByTtl() {
    final ttl = _staleAfter;
    if (ttl == null) return false;
    final savedAt = _prefs.getInt(_tsKey);
    if (savedAt == null) return false;
    final ageMs = DateTime.now().millisecondsSinceEpoch - savedAt;
    return ageMs >= 0 && ageMs < ttl.inMilliseconds;
  }

  static ({AsyncValue<T> value, String? rawJson}) _readInitial<T>(
    SharedPreferences prefs,
    String cacheKey,
    T Function(Map<String, dynamic> json) parser,
  ) {
    final raw = SwrFileStore.readSync(cacheKey, prefs);
    if (raw == null || raw.isEmpty) {
      return (value: const AsyncValue.loading(), rawJson: null);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return (value: AsyncValue.data(parser(decoded)), rawJson: raw);
      }
      if (decoded is Map) {
        return (
          value: AsyncValue.data(parser(Map<String, dynamic>.from(decoded))),
          rawJson: raw,
        );
      }
    } catch (_) {
      // Corrupt cache falls back to loading and will be overwritten on refresh.
    }
    return (value: const AsyncValue.loading(), rawJson: null);
  }

  /// Fetches fresh data from the network and updates state & cache.
  ///
  /// When [force] is false and the cached payload is still within [staleAfter],
  /// skips the redundant network call.
  Future<void> refresh({bool force = false}) {
    if (!force && state.hasValue && _isFreshByTtl()) {
      return Future<void>.value();
    }
    if (_inFlight != null) return _inFlight!;
    final future = _doRefresh();
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
    return future;
  }

  Future<void> _doRefresh() async {
    try {
      final raw = await _fetcher();
      final encoded = jsonEncode(raw);
      final unchanged = _lastRawJson != null &&
          _lastRawJson == encoded &&
          state.hasValue;
      try {
        if (!unchanged) {
          await SwrFileStore.writeAsync(_cacheKey, encoded, _prefs);
        }
        if (_staleAfter != null) {
          await _prefs.setInt(_tsKey, DateTime.now().millisecondsSinceEpoch);
        }
        _onCacheSaved?.call(_prefs);
      } catch (_) {
        // Cache persistence is best-effort.
      }
      if (!mounted) return;
      if (unchanged) return;
      _lastRawJson = encoded;
      state = AsyncValue.data(_parser(raw));
    } catch (e, st) {
      if (!mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }
}
