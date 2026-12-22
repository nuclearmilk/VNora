import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../providers/prefs_provider.dart';

/// Result of an update check.
class UpdateResult {
  const UpdateResult({
    required this.hasUpdate,
    required this.latestVersion,
    required this.currentVersion,
    this.releaseUrl,
    this.releaseNotes,
    this.error,
  });

  /// Whether a newer version is available.
  final bool hasUpdate;

  /// Latest version tag from GitHub (e.g. "1.3.11").
  final String latestVersion;

  /// Current installed version (e.g. "1.3.11").
  final String currentVersion;

  /// HTML URL of the release page.
  final String? releaseUrl;

  /// Release notes / body text.
  final String? releaseNotes;

  /// Error message if the check failed.
  final String? error;

  bool get isError => error != null;
}

/// Checks GitHub releases for a newer app version.
class UpdateChecker {
  UpdateChecker(this._dio);

  final Dio _dio;

  /// Normalize a version string by stripping leading `v`/`V`, pre-release/build
  /// suffixes (e.g. `-mod`, `+16`), and splitting numeric segments on `.`.
  static List<int> _parseVersion(String v) {
    final cleaned = v
        .trim()
        .replaceAll(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[-+]'))
        .first;
    return cleaned.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  /// Compare two version strings.
  /// Returns >0 if a > b, 0 if equal, <0 if a < b.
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

  /// Fetches the latest release from GitHub and compares to the current version.
  Future<UpdateResult> check() async {
    var current = '未知';
    try {
      current = (await PackageInfo.fromPlatform()).version;
      final response = await _dio.get<dynamic>(
        AppConstants.githubReleasesApi,
        options: Options(
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'VNora/$current',
          },
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final data = response.data as Map<String, dynamic>;
      final tag = data['tag_name'] as String? ?? '';
      final latest = tag.trim().replaceAll(RegExp(r'^[vV]'), '');
      final htmlUrl = data['html_url'] as String?;
      final body = data['body'] as String?;
      final hasUpdate = compareVersions(latest, current) > 0;
      return UpdateResult(
        hasUpdate: hasUpdate,
        latestVersion: latest,
        currentVersion: current,
        releaseUrl: htmlUrl,
        releaseNotes: body,
      );
    } on DioException catch (e) {
      final msg = e.response?.statusCode == 404
          ? '尚未发布任何 Release'
          : '网络错误: ${e.message ?? e.type.name}';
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
        error: '检查失败: $e',
      );
    }
  }
}

/// Provider for [UpdateChecker].
final updateCheckerProvider = Provider<UpdateChecker>((ref) {
  // Reuse a dedicated Dio instance (no auth needed for GitHub API).
  return UpdateChecker(Dio(BaseOptions(
    baseUrl: '',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 10),
  )));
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
  });

  /// Defaults to `true` so new versions are checked silently on launch.
  final bool enabled;

  /// Epoch milliseconds until which auto-update popups are snoozed.
  final int? snoozeUntilMs;

  bool isSnoozed([DateTime? now]) {
    if (snoozeUntilMs == null) return false;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return current < snoozeUntilMs!;
  }

  bool shouldAutoCheck([DateTime? now]) => enabled && !isSnoozed(now);
}

/// Manages auto-update check preferences (`enabled` + 7-day snooze).
class AutoUpdatePrefsNotifier extends StateNotifier<AutoUpdatePrefs> {
  AutoUpdatePrefsNotifier(this._prefs) : super(_readInitial(_prefs));

  final SharedPreferences _prefs;

  static AutoUpdatePrefs _readInitial(SharedPreferences prefs) {
    final enabled = prefs.getBool(AppConstants.autoCheckUpdateKey) ?? true;
    final snoozeUntilMs = prefs.getInt(AppConstants.autoUpdateSnoozeUntilKey);
    return AutoUpdatePrefs(enabled: enabled, snoozeUntilMs: snoozeUntilMs);
  }

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(AppConstants.autoCheckUpdateKey, value);
    if (value) {
      await _prefs.remove(AppConstants.autoUpdateSnoozeUntilKey);
      state = const AutoUpdatePrefs(enabled: true, snoozeUntilMs: null);
    } else {
      state = AutoUpdatePrefs(
        enabled: false,
        snoozeUntilMs: state.snoozeUntilMs,
      );
    }
  }

  Future<void> snoozeForDays(int days, {DateTime? now}) async {
    final until = (now ?? DateTime.now())
        .add(Duration(days: days))
        .millisecondsSinceEpoch;
    await _prefs.setInt(AppConstants.autoUpdateSnoozeUntilKey, until);
    state = AutoUpdatePrefs(enabled: state.enabled, snoozeUntilMs: until);
  }

  Future<void> clearSnooze() async {
    await _prefs.remove(AppConstants.autoUpdateSnoozeUntilKey);
    state = AutoUpdatePrefs(enabled: state.enabled, snoozeUntilMs: null);
  }
}

final autoUpdatePrefsProvider =
    StateNotifierProvider<AutoUpdatePrefsNotifier, AutoUpdatePrefs>((ref) {
  return AutoUpdatePrefsNotifier(ref.watch(sharedPreferencesProvider));
});
