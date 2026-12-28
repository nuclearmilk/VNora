import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/constants/app_constants.dart';
import 'package:vnora/core/services/app_updater.dart';
import 'package:vnora/core/services/update_checker.dart';
import 'package:vnora/widgets/update_dialog.dart';

class _FakeAppUpdater extends AppUpdater {
  _FakeAppUpdater({
    this.matchedApk,
    this.cachedPath,
    this.installResult = const InstallResult.launched(),
    this.failWith,
  }) : super(Dio());

  final ReleaseAsset? matchedApk;
  final String? cachedPath;
  final InstallResult installResult;
  final String? failWith;

  Completer<String>? downloadCompleter;
  void Function(DownloadProgress)? lastOnProgress;
  void Function()? lastOnVerifying;
  int installCalls = 0;

  @override
  Future<ReleaseAsset?> findMatchingApk(UpdateResult result) async =>
      matchedApk;

  @override
  Future<String?> findCachedValidApk(ReleaseAsset asset) async => cachedPath;

  @override
  Future<String> downloadAndVerify(
    ReleaseAsset asset, {
    required CancelToken cancelToken,
    required void Function(DownloadProgress progress) onProgress,
    void Function()? onVerifying,
  }) async {
    lastOnProgress = onProgress;
    lastOnVerifying = onVerifying;
    final completer = Completer<String>();
    downloadCompleter = completer;
    cancelToken.whenCancel.then((e) {
      if (!completer.isCompleted) {
        completer.completeError(e);
      }
    });
    if (failWith != null) {
      throw AppUpdaterException(failWith!);
    }
    return completer.future;
  }

  @override
  Future<InstallResult> installApk(String filePath) async {
    installCalls++;
    return installResult;
  }
}

void main() {
  group('ReleaseAsset parsing', () {
    test('parses size and sha256 digest from GitHub release JSON', () {
      const sha =
          'f02bb17643a4a2e5ca265d48316b1d94238d3e08e4c22287963bbac7c84b35bf';
      final assets = UpdateChecker.parseAssets([
        {
          'name': 'VNora-v2.5.1-android-arm64-v8a.apk',
          'browser_download_url':
              'https://github.com/nuclearmilk/VNora/releases/download/v2.5.1/VNora-v2.5.1-android-arm64-v8a.apk',
          'size': 23308737,
          'digest': 'sha256:$sha',
        },
        {
          'name': 'VNora-v2.5.1-src.zip',
          'browser_download_url':
              'https://github.com/nuclearmilk/VNora/releases/download/v2.5.1/VNora-v2.5.1-src.zip',
          'size': 12180916,
          'digest': 'md5:invalid',
        },
        {'name': 'missing-url.apk'},
      ]);

      expect(assets.length, 2);
      expect(assets.first.isApk, isTrue);
      expect(assets.first.size, 23308737);
      expect(assets.first.sha256, sha);
      expect(assets.last.isApk, isFalse);
      expect(assets.last.sha256, isNull);
    });
  });

  group('AppUpdater helpers', () {
    const assets = [
      ReleaseAsset(
        name: 'VNora-v2.5.1-android-apks.zip',
        downloadUrl: 'https://example.com/all.zip',
      ),
      ReleaseAsset(
        name: 'VNora-v2.5.1-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
      ),
      ReleaseAsset(
        name: 'VNora-v2.5.1-android-armeabi-v7a.apk',
        downloadUrl: 'https://example.com/v7a.apk',
      ),
      ReleaseAsset(
        name: 'VNora-v2.5.1-android-x86-64.apk',
        downloadUrl: 'https://example.com/x64.apk',
      ),
    ];

    test('matches arm64-v8a and normalizes x86_64 to x86-64', () {
      expect(
        AppUpdater.pickBestApkAsset(assets, ['arm64-v8a', 'armeabi-v7a'])?.name,
        'VNora-v2.5.1-android-arm64-v8a.apk',
      );
      expect(
        AppUpdater.pickBestApkAsset(assets, ['x86_64', 'x86'])?.name,
        'VNora-v2.5.1-android-x86-64.apk',
      );
      // Plain x86 must not accidentally match x86-64.
      expect(
        AppUpdater.pickBestApkAsset(assets, ['x86']),
        isNull,
      );
    });

    test('falls back to single universal apk only when ABI-agnostic', () {
      const universal = [
        ReleaseAsset(
          name: 'VNora-v2.5.1.apk',
          downloadUrl: 'https://example.com/universal.apk',
        ),
      ];
      expect(
        AppUpdater.pickBestApkAsset(universal, ['arm64-v8a'])?.name,
        'VNora-v2.5.1.apk',
      );
      const wrongAbi = [
        ReleaseAsset(
          name: 'VNora-v2.5.1-android-armeabi-v7a.apk',
          downloadUrl: 'https://example.com/v7a.apk',
        ),
      ];
      expect(AppUpdater.pickBestApkAsset(wrongAbi, ['arm64-v8a']), isNull);
    });

    test('formats byte sizes and speeds concisely', () {
      expect(AppUpdater.formatBytes(0), '0 B');
      expect(AppUpdater.formatBytes(512 * 1024), '512 KB');
      expect(AppUpdater.formatBytes(23308737), '22.2 MB');
      expect(AppUpdater.formatSpeed(2 * 1024 * 1024), '2.0 MB/s');
      expect(AppUpdater.formatSpeed(0), '');
    });
  });

  group('AutoUpdatePrefsNotifier', () {
    test('defaults to enabled and shouldAutoCheck true', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = AutoUpdatePrefsNotifier(prefs);

      expect(notifier.state.enabled, isTrue);
      expect(notifier.state.isSnoozed(), isFalse);
      expect(notifier.state.shouldAutoCheck(), isTrue);
      notifier.dispose();
    });

    test('snoozeForDays suppresses auto-check until expiry', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = AutoUpdatePrefsNotifier(prefs);
      final base = DateTime(2026, 12, 22, 12, 0);

      await notifier.snoozeForDays(7, now: base);
      expect(notifier.state.enabled, isTrue);
      expect(
          notifier.state.shouldAutoCheck(base.add(const Duration(days: 6))),
          isFalse);
      expect(
          notifier.state.shouldAutoCheck(base.add(const Duration(days: 7))),
          isTrue);

      // Re-enabling clears snooze.
      await notifier.setEnabled(false);
      expect(
          notifier.state.shouldAutoCheck(base.add(const Duration(days: 10))),
          isFalse);
      expect(prefs.getBool(AppConstants.autoCheckUpdateKey), isFalse);

      await notifier.setEnabled(true);
      expect(notifier.state.enabled, isTrue);
      expect(notifier.state.snoozeUntilMs, isNull);
      expect(notifier.state.shouldAutoCheck(base), isTrue);
      notifier.dispose();
    });
  });

  group('showUpdateAvailableDialog', () {
    const sampleResult = UpdateResult(
      hasUpdate: true,
      currentVersion: '2.1.0',
      latestVersion: '2.2.0',
      releaseNotes: '新增 XML 导入导出与词典补全',
    );

    const apkAsset = ReleaseAsset(
      name: 'VNora-v2.2.0-android-arm64-v8a.apk',
      downloadUrl: 'https://example.com/VNora-v2.2.0-android-arm64-v8a.apk',
      size: 20 * 1024 * 1024,
    );

    const resultWithApk = UpdateResult(
      hasUpdate: true,
      currentVersion: '2.1.0',
      latestVersion: '2.2.0',
      releaseUrl: 'https://github.com/nuclearmilk/VNora/releases/tag/v2.2.0',
      releaseNotes: '新增应用内更新',
      assets: [apkAsset],
    );

    testWidgets('shows all three dismiss options in auto prompt mode',
        (tester) async {
      bool snoozed = false;
      bool never = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  sampleResult,
                  isAutoPrompt: true,
                  onSnooze7Days: () async => snoozed = true,
                  onNeverRemind: () async => never = true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('仅本次关闭'), findsOneWidget);
      expect(find.text('7天内不提醒'), findsOneWidget);
      expect(find.text('永不提醒'), findsOneWidget);
      expect(find.text('前往下载'), findsOneWidget);

      await tester.tap(find.text('7天内不提醒'));
      await tester.pumpAndSettle();
      expect(snoozed, isTrue);
      expect(never, isFalse);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永不提醒'));
      await tester.pumpAndSettle();
      expect(never, isTrue);
    });

    testWidgets('shows download progress, speed, GitHub fallback and ready state',
        (tester) async {
      final fakeUpdater = _FakeAppUpdater(matchedApk: apkAsset);
      addTearDown(fakeUpdater.close);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  resultWithApk,
                  isAutoPrompt: false,
                  updater: fakeUpdater,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('立即更新'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);

      await tester.tap(find.text('立即更新'));
      await tester.pump();
      expect(find.text('正在下载更新'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);

      fakeUpdater.lastOnProgress!(const DownloadProgress(
        received: 10 * 1024 * 1024,
        total: 20 * 1024 * 1024,
        bytesPerSecond: 2 * 1024 * 1024,
      ));
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('10.0 MB / 20.0 MB'), findsOneWidget);
      expect(find.text('下载速度：2.0 MB/s'), findsOneWidget);

      fakeUpdater.lastOnVerifying!();
      await tester.pump();
      expect(find.text('正在校验安装包'), findsOneWidget);

      fakeUpdater.downloadCompleter!.complete('/tmp/fake.apk');
      await tester.pumpAndSettle();
      expect(find.text('安装包已就绪'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);
      expect(fakeUpdater.installCalls, 1);
    });

    testWidgets('shows retry and GitHub download on error', (tester) async {
      final fakeUpdater = _FakeAppUpdater(
        matchedApk: apkAsset,
        failWith: '网络超时，请检查代理',
      );
      addTearDown(fakeUpdater.close);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  resultWithApk,
                  isAutoPrompt: false,
                  updater: fakeUpdater,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();

      expect(find.text('更新失败'), findsOneWidget);
      expect(find.text('网络超时，请检查代理'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);
    });

    testWidgets('shows instant install button when cached APK is valid',
        (tester) async {
      final fakeUpdater = _FakeAppUpdater(
        matchedApk: apkAsset,
        cachedPath: '/tmp/VNora-v2.2.0-android-arm64-v8a.apk',
        installResult: const InstallResult.needsPermission(),
      );
      addTearDown(fakeUpdater.close);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  resultWithApk,
                  isAutoPrompt: false,
                  updater: fakeUpdater,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('立即安装'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);

      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();
      expect(find.text('需要安装权限'), findsOneWidget);
      expect(find.text('去授权'), findsOneWidget);
      expect(fakeUpdater.installCalls, 1);
    });
  });
}
