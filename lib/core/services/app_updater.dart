import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../api/http_adapter_factory.dart';
import '../api/vndb_client.dart';
import 'update_checker.dart';

/// Current state of an in-app Android APK installation attempt.
enum InstallOutcome {
  launched,
  needsPermission,
  failed,
}

class InstallResult {
  const InstallResult._(this.outcome, [this.message]);

  const InstallResult.launched() : this._(InstallOutcome.launched);
  const InstallResult.needsPermission()
      : this._(InstallOutcome.needsPermission);
  const InstallResult.failed(String message)
      : this._(InstallOutcome.failed, message);

  final InstallOutcome outcome;
  final String? message;
}

/// Progress snapshot emitted during APK download.
class DownloadProgress {
  const DownloadProgress({
    required this.received,
    required this.total,
    required this.bytesPerSecond,
  });

  final int received;
  final int total;
  final double bytesPerSecond;

  double? get fraction =>
      total > 0 ? (received / total).clamp(0.0, 1.0) : null;
}

/// Handles matching, downloading, verifying, and installing Android APK updates
/// through the native `vnora/app_updater` [MethodChannel].
class AppUpdater {
  AppUpdater(this._dio);

  static const MethodChannel channel = MethodChannel('vnora/app_updater');
  static const String cacheSubdir = 'apk_updates';

  static final List<String> _knownAbiTokens = <String>[
    'arm64-v8a',
    'armeabi-v7a',
    'x86-64',
    'mips64',
    'armeabi',
    'arm64',
    'x86',
    'mips',
  ];

  final Dio _dio;

  void close() => _dio.close(force: true);

  /// Normalizes an ABI string (`x86_64` -> `x86-64`, lowercase).
  static String normalizeAbi(String abi) =>
      abi.trim().toLowerCase().replaceAll('_', '-');

  /// Formats byte sizes into concise human-readable strings (e.g. `22.2 MB`).
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  /// Formats transfer speed into concise strings (e.g. `3.4 MB/s`).
  static String formatSpeed(double bytesPerSecond) {
    if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '';
    return '${formatBytes(bytesPerSecond.round())}/s';
  }

  /// Selects the best matching APK asset for [supportedAbis].
  ///
  /// Matches ABI names case-insensitively with `_` normalized to `-`, so
  /// Android's `x86_64` matches release asset `VNora-v2.5.1-android-x86-64.apk`.
  static ReleaseAsset? pickBestApkAsset(
    List<ReleaseAsset> assets,
    List<String> supportedAbis,
  ) {
    final apks = assets.where((a) => a.isApk).toList();
    if (apks.isEmpty) return null;

    final assetAbis = <ReleaseAsset, String?>{
      for (final asset in apks) asset: _extractAbiToken(asset.name),
    };

    for (final rawAbi in supportedAbis) {
      final abi = normalizeAbi(rawAbi);
      if (abi.isEmpty) continue;
      for (final asset in apks) {
        if (assetAbis[asset] == abi) {
          return asset;
        }
      }
    }

    // Fallback: only pick a universal APK when there is exactly one APK and
    // it does not advertise a different specific ABI.
    if (apks.length == 1 && assetAbis[apks.first] == null) {
      return apks.first;
    }

    return null;
  }

  /// Extracts the most specific known ABI token from an APK filename.
  /// `_knownAbiTokens` is ordered longest-first so `x86-64` wins over `x86`
  /// and `arm64-v8a` wins over `arm64`.
  static String? _extractAbiToken(String rawName) {
    final name = normalizeAbi(rawName);
    for (final token in _knownAbiTokens) {
      final pattern = RegExp(
        '(^|[^a-z0-9])${RegExp.escape(token)}([^a-z0-9]|\$)',
      );
      if (pattern.hasMatch(name)) {
        return token;
      }
    }
    return null;
  }

  static String sanitizeFileName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'vnora-update.apk';
    }
    return cleaned;
  }

  Future<bool> get isSupported async =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<List<String>> getSupportedAbis() async {
    if (!await isSupported) return const [];
    try {
      final raw = await channel.invokeListMethod<String>('getSupportedAbis');
      return raw ?? const [];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// Resolves the best APK asset for the current Android device, or `null`
  /// when running on non-Android platforms or if no compatible APK is listed.
  Future<ReleaseAsset?> findMatchingApk(UpdateResult result) async {
    if (!await isSupported) return null;
    final abis = await getSupportedAbis();
    if (abis.isEmpty) return null;
    return pickBestApkAsset(result.assets, abis);
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!await isSupported) return false;
    try {
      final allowed =
          await channel.invokeMethod<bool>('canRequestPackageInstalls');
      return allowed ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openInstallPermissionSettings() async {
    if (!await isSupported) return false;
    try {
      final ok =
          await channel.invokeMethod<bool>('openInstallPermissionSettings');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<String?> computeSha256(String path) async {
    if (!await isSupported) return null;
    try {
      return await channel.invokeMethod<String>(
        'sha256File',
        <String, String>{'path': path},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<Directory> _ensureCacheDir() async {
    final tempDir = await getTemporaryDirectory();
    final dir = Directory('${tempDir.path}/$cacheSubdir');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _cleanupOldFiles(Directory dir, Set<String> keepPaths) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && !keepPaths.contains(entity.path)) {
          try {
            await entity.delete();
          } catch (_) {
            // Best-effort cleanup of stale update files.
          }
        }
      }
    } catch (_) {
      // Ignore directory listing failures.
    }
  }

  Future<bool> _verifyFile(File file, ReleaseAsset asset) async {
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length <= 0) return false;
    if (asset.size > 0 && length != asset.size) return false;
    final expectedHash = asset.sha256?.toLowerCase();
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actual = await computeSha256(file.path);
      if (actual == null) return false;
      return actual.toLowerCase() == expectedHash;
    }
    return true;
  }

  /// Returns an already-downloaded and verified APK path for [asset], if any.
  Future<String?> findCachedValidApk(ReleaseAsset asset) async {
    if (!await isSupported) return null;
    try {
      final dir = await _ensureCacheDir();
      final target = File('${dir.path}/${sanitizeFileName(asset.name)}');
      if (await _verifyFile(target, asset)) {
        return target.path;
      }
    } catch (_) {
      // Ignore cache lookup errors and fall back to fresh download.
    }
    return null;
  }

  /// Downloads [asset] to cache, verifies size & SHA-256 (when available), and
  /// returns the final APK file path.
  Future<String> downloadAndVerify(
    ReleaseAsset asset, {
    required CancelToken cancelToken,
    required void Function(DownloadProgress progress) onProgress,
    void Function()? onVerifying,
  }) async {
    final dir = await _ensureCacheDir();
    final finalPath = '${dir.path}/${sanitizeFileName(asset.name)}';
    final partPath = '$finalPath.part';
    final finalFile = File(finalPath);
    final partFile = File(partPath);

    await _cleanupOldFiles(dir, <String>{finalPath, partPath});

    if (await _verifyFile(finalFile, asset)) {
      final size = await finalFile.length();
      onProgress(DownloadProgress(
        received: size,
        total: asset.size > 0 ? asset.size : size,
        bytesPerSecond: 0,
      ));
      return finalPath;
    }

    if (await partFile.exists()) {
      await partFile.delete();
    }

    var lastEmitMs = 0;
    var lastBytes = 0;
    var lastSampleMs = DateTime.now().millisecondsSinceEpoch;
    var smoothedSpeed = 0.0;

    try {
      await _dio.download(
        asset.downloadUrl,
        partPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          maxRedirects: 10,
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(minutes: 10),
          headers: const {
            'Accept': 'application/octet-stream, application/vnd.android.package-archive, */*',
          },
        ),
        onReceiveProgress: (received, total) {
          final resolvedTotal = total > 0 ? total : asset.size;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final elapsedMs = nowMs - lastSampleMs;
          if (elapsedMs >= 250) {
            final deltaBytes = received - lastBytes;
            if (deltaBytes >= 0) {
              final instant = deltaBytes * 1000.0 / elapsedMs;
              smoothedSpeed = smoothedSpeed <= 0
                  ? instant
                  : (smoothedSpeed * 0.65 + instant * 0.35);
            }
            lastBytes = received;
            lastSampleMs = nowMs;
          }

          final isDone = resolvedTotal > 0 && received >= resolvedTotal;
          if (isDone || nowMs - lastEmitMs >= 80) {
            lastEmitMs = nowMs;
            onProgress(DownloadProgress(
              received: received,
              total: resolvedTotal,
              bytesPerSecond: smoothedSpeed,
            ));
          }
        },
      );
    } on DioException catch (e) {
      await _safeDelete(partFile);
      if (CancelToken.isCancel(e)) rethrow;
      throw AppUpdaterException(friendlyErrorMessage(e));
    } catch (e) {
      await _safeDelete(partFile);
      if (e is AppUpdaterException) rethrow;
      throw AppUpdaterException(friendlyErrorMessage(e));
    }

    onVerifying?.call();

    final ok = await _verifyFile(partFile, asset);
    if (!ok) {
      await _safeDelete(partFile);
      throw const AppUpdaterException('安装包校验失败（文件不完整或哈希不匹配），请重试或前往 GitHub 手动下载');
    }

    if (await finalFile.exists()) {
      await _safeDelete(finalFile);
    }
    await partFile.rename(finalPath);
    return finalPath;
  }

  Future<InstallResult> installApk(String filePath) async {
    if (!await isSupported) {
      return const InstallResult.failed('当前平台不支持应用内安装 APK');
    }
    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      return const InstallResult.needsPermission();
    }
    try {
      await channel.invokeMethod<bool>(
        'installApk',
        <String, String>{'path': filePath},
      );
      return const InstallResult.launched();
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_REQUIRED') {
        return const InstallResult.needsPermission();
      }
      return InstallResult.failed(e.message ?? '无法拉起系统安装器');
    } on MissingPluginException {
      return const InstallResult.failed('当前客户端版本缺少原生安装组件');
    }
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Ignore cleanup errors.
    }
  }
}

class AppUpdaterException implements Exception {
  const AppUpdaterException(this.message);
  final String message;

  @override
  String toString() => message;
}

final appUpdaterProvider = Provider<AppUpdater>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '',
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(minutes: 10),
  ))
    ..httpClientAdapter = createAppHttpClientAdapter();
  final updater = AppUpdater(dio);
  ref.onDispose(updater.close);
  return updater;
});
