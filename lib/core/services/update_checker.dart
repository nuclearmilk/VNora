import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/http_adapter_factory.dart';
import '../api/vndb_client.dart';
import '../constants/app_constants.dart';
import '../providers/prefs_provider.dart';

/// Metadata for a downloadable GitHub release asset.
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size = 0,
    this.sha256,
  });

  final String name;
  final String downloadUrl;
  final int size;
  final String? sha256;

  bool get isApk => name.toLowerCase().endsWith('.apk');

  static ReleaseAsset? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map =
        raw is Map<String, dynamic> ? raw : Map<String, dynamic>.from(raw);
    final name = (map['name'] as String? ?? '').trim();
    final url = (map['browser_download_url'] as String? ?? '').trim();
    if (name.isEmpty || url.isEmpty) return null;
    final sizeRaw = map['size'];
    final size = sizeRaw is int
        ? sizeRaw
        : sizeRaw is num
            ? sizeRaw.toInt()
            : 0;
    final digestRaw = (map['digest'] as String? ?? '').trim();
    String? sha256;
    if (digestRaw.toLowerCase().startsWith('sha256:')) {
      final hex = digestRaw.substring(7).trim().toLowerCase();
      if (hex.length == 64 && RegExp(r'^[0-9a-f]+$').hasMatch(hex)) {
        sha256 = hex;
      }
    }
    return ReleaseAsset(
      name: name,
      downloadUrl: url,
      size: size,
      sha256: sha256,
    );
  }
}

/// Result of an update check.
class UpdateResult {
  const UpdateResult({
    required this.hasUpdate,
    required this.latestVersion,
    required this.currentVersion,
    this.releaseUrl,
    this.releaseNotes,
    this.assets = const [],
    this.error,
  });

  final bool hasUpdate;
  final String latestVersion;
  final String currentVersion;
  final String? releaseUrl;
  final String? releaseNotes;
  final List<ReleaseAsset> assets;
  final String? error;

  bool get isError => error != null;
}

/// Checks GitHub releases for a newer app version.
class UpdateChecker {
  UpdateChecker(this._dio);

  final Dio _dio;

  static final _leadingVRe = RegExp(r'^[vV]');
  static final _suffixSplitRe = RegExp(r'[-+]');

  void close() => _dio.close(force: true);

  static List<int> _parseVersion(String v) {
    final cleaned = v
        .trim()
        .replaceAll(_leadingVRe, '')
        .split(_suffixSplitRe)
        .first;
    return cleaned.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  static int compareVersions(String a, String b) {
    final pa = _parseVersion(a);
    final pb = _parseVersion(b);
    final maxLen = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va - vb;
    }
    return 0;
  }

  static List<ReleaseAsset> parseAssets(dynamic rawAssets) {
    if (rawAssets is! List) return const [];
    final out = <ReleaseAsset>[];
    for (final item in rawAssets) {
      final parsed = ReleaseAsset.fromJson(item);
      if (parsed != null) out.add(parsed);
    }
    return List.unmodifiable(out);
  }

  Future<UpdateResult> check({CancelToken? cancelToken}) async {
    var current = '未知';
    try {
      current = (await PackageInfo.fromPlatform()).version;
      final response = await _dio.get<dynamic>(
        AppConstants.githubReleasesApi,
        cancelToken: cancelToken,
        options: Options(
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'VNora/$current',
          },
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final raw = response.data;
      if (raw is! Map) {
        return UpdateResult(
          hasUpdate: false,
          latestVersion: '',
          currentVersion: current,
          error: '更新服务返回了异常格式，请检查网络或代理',
        );
      }
      final data = raw is Map<String, dynamic>
          ? raw
          : Map<String, dynamic>.from(raw);
      final tag = data['tag_name'] as String? ?? '';
      final latest = tag.trim().replaceAll(_leadingVRe, '');
      final htmlUrl = data['html_url'] as String?;
      final body = data['body'] as String?;
      final assets = parseAssets(data['assets']);
      final hasUpdate = compareVersions(latest, current) > 0;
      return UpdateResult(
        hasUpdate: hasUpdate,
        latestVersion: latest,
        currentVersion: current,
        releaseUrl: htmlUrl,
        releaseNotes: body,
        assets: assets,
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final msg = switch (status) {
        404 => '尚未发布任何 Release',
        403 => 'GitHub API 请求频率受限，请稍后再试',
        _ => friendlyErrorMessage(e),
      };
      return UpdateResult(
        hasUpdate: false,
        latestVersion: '',
        currentVersion: current,
        error: msg,
      );
    } catch (e) {
      return UpdateResult(
        hasUpdate: false,
        latestVersion: '',
        currentVersion: current,
        error: friendlyErrorMessage(e),
      );
    }
  }
}

/// Provider for [UpdateChecker].
final updateCheckerProvider = Provider<UpdateChecker>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 10),
  ))
    ..httpClientAdapter = createAppHttpClientAdapter();
  final checker = UpdateChecker(dio);
  ref.onDispose(checker.close);
  return checker;
});

/// Reads the installed application's version generated from pubspec.yaml.
final appVersionProvider = FutureProvider<String>((ref) async {
  return (await PackageInfo.fromPlatform()).version;
});

/// Persisted preferences controlling silent startup auto-update checks.
class AutoUpdatePrefs {
  const AutoUpdatePrefs({
    this.enabled = true,
    this.snoozeUntilMs,
    this.lastCheckMs,
  });

  static const Duration autoCheckCooldown = Duration(hours: 12);

  final bool enabled;
  final int? snoozeUntilMs;
  final int? lastCheckMs;

  bool isSnoozed([DateTime? now]) {
    if (snoozeUntilMs == null) return false;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return current < snoozeUntilMs!;
  }

  bool isWithinCooldown([DateTime? now]) {
    if (lastCheckMs == null) return false;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return current - lastCheckMs! < autoCheckCooldown.inMilliseconds;
  }

  bool shouldAutoCheck([DateTime? now]) =>
      enabled && !isSnoozed(now) && !isWithinCooldown(now);

  @override
  bool operator ==(Object other) =>
      other is AutoUpdatePrefs &&
      other.enabled == enabled &&
      other.snoozeUntilMs == snoozeUntilMs &&
      other.lastCheckMs == lastCheckMs;

  @override
  int get hashCode => Object.hash(enabled, snoozeUntilMs, lastCheckMs);
}

/// Manages auto-update check preferences (`enabled` + 7-day snooze + 12h cooldown).
class AutoUpdatePrefsNotifier extends StateNotifier<AutoUpdatePrefs> {
  AutoUpdatePrefsNotifier(this._prefs) : super(_readInitial(_prefs));

  final SharedPreferences _prefs;

  static AutoUpdatePrefs _readInitial(SharedPreferences prefs) {
    final enabled = prefs.getBool(AppConstants.autoCheckUpdateKey) ?? true;
    final snoozeUntilMs = prefs.getInt(AppConstants.autoUpdateSnoozeUntilKey);
    final lastCheckMs = prefs.getInt(AppConstants.autoUpdateLastCheckKey);
    return AutoUpdatePrefs(
      enabled: enabled,
      snoozeUntilMs: snoozeUntilMs,
      lastCheckMs: lastCheckMs,
    );
  }

  Future<void> recordAutoCheck([DateTime? now]) async {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await _prefs.setInt(AppConstants.autoUpdateLastCheckKey, ts);
    state = AutoUpdatePrefs(
      enabled: state.enabled,
      snoozeUntilMs: state.snoozeUntilMs,
      lastCheckMs: ts,
    );
  }

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(AppConstants.autoCheckUpdateKey, value);
    if (value) {
      await _prefs.remove(AppConstants.autoUpdateSnoozeUntilKey);
      state = AutoUpdatePrefs(
        enabled: true,
        snoozeUntilMs: null,
        lastCheckMs: state.lastCheckMs,
      );
    } else {
      state = AutoUpdatePrefs(
        enabled: false,
        snoozeUntilMs: state.snoozeUntilMs,
        lastCheckMs: state.lastCheckMs,
      );
    }
  }

  Future<void> snoozeForDays(int days, {DateTime? now}) async {
    final until = (now ?? DateTime.now())
        .add(Duration(days: days))
        .millisecondsSinceEpoch;
    await _prefs.setInt(AppConstants.autoUpdateSnoozeUntilKey, until);
    state = AutoUpdatePrefs(
      enabled: state.enabled,
      snoozeUntilMs: until,
      lastCheckMs: state.lastCheckMs,
    );
  }

  Future<void> clearSnooze() async {
    await _prefs.remove(AppConstants.autoUpdateSnoozeUntilKey);
    state = AutoUpdatePrefs(
      enabled: state.enabled,
      snoozeUntilMs: null,
      lastCheckMs: state.lastCheckMs,
    );
  }
}

final autoUpdatePrefsProvider =
    StateNotifierProvider<AutoUpdatePrefsNotifier, AutoUpdatePrefs>((ref) {
  return AutoUpdatePrefsNotifier(ref.watch(sharedPreferencesProvider));
});
