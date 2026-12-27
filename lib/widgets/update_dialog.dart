import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_constants.dart';
import '../core/services/app_updater.dart';
import '../core/services/update_checker.dart';

/// User decision returned by [showUpdateAvailableDialog].
enum UpdateDialogAction {
  download,
  dismissOnce,
  snooze7Days,
  neverRemind,
}

enum _UpdatePhase {
  idle,
  downloading,
  verifying,
  ready,
  needsPermission,
  error,
}

/// Displays a Material 3 dialog notifying the user of a newer VNora release.
///
/// On Android, when [updater] is provided and a matching ABI APK asset is
/// available in [result.assets], supports in-app download with real-time
/// progress, speed, SHA-256 verification, and system installer launch, while
/// always offering a button to jump to GitHub for manual download.
///
/// When [isAutoPrompt] is `true`, presents the three dismiss options:
/// 仅本次关闭 / 7天内不提醒 / 永不提醒.
Future<UpdateDialogAction?> showUpdateAvailableDialog(
  BuildContext context,
  UpdateResult result, {
  bool isAutoPrompt = false,
  AppUpdater? updater,
  Future<void> Function()? onSnooze7Days,
  Future<void> Function()? onNeverRemind,
}) async {
  final targetUrl = (result.releaseUrl?.isNotEmpty == true)
      ? result.releaseUrl!
      : AppLinks.latestReleaseUrl;

  ReleaseAsset? matchedAsset;
  String? cachedApkPath;
  if (updater != null && result.assets.isNotEmpty) {
    matchedAsset = await updater.findMatchingApk(result);
    if (matchedAsset != null) {
      cachedApkPath = await updater.findCachedValidApk(matchedAsset);
    }
  }

  if (!context.mounted) return null;

  final action = await showDialog<UpdateDialogAction>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _UpdateAvailableDialog(
      result: result,
      targetUrl: targetUrl,
      isAutoPrompt: isAutoPrompt,
      updater: updater,
      matchedAsset: matchedAsset,
      initialApkPath: cachedApkPath,
    ),
  );

  if (action == UpdateDialogAction.snooze7Days) {
    await onSnooze7Days?.call();
  } else if (action == UpdateDialogAction.neverRemind) {
    await onNeverRemind?.call();
  }
  return action;
}

class _UpdateAvailableDialog extends StatefulWidget {
  const _UpdateAvailableDialog({
    required this.result,
    required this.targetUrl,
    required this.isAutoPrompt,
    required this.updater,
    required this.matchedAsset,
    required this.initialApkPath,
  });

  final UpdateResult result;
  final String targetUrl;
  final bool isAutoPrompt;
  final AppUpdater? updater;
  final ReleaseAsset? matchedAsset;
  final String? initialApkPath;

  @override
  State<_UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<_UpdateAvailableDialog>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.idle;
  DownloadProgress _progress = const DownloadProgress(
    received: 0,
    total: 0,
    bytesPerSecond: 0,
  );
  CancelToken? _cancelToken;
  String? _downloadedPath;
  String? _errorMessage;
  bool _waitingPermissionResume = false;

  bool get _canInAppUpdate =>
      widget.updater != null && widget.matchedAsset != null;

  bool get _isBusy =>
      _phase == _UpdatePhase.downloading || _phase == _UpdatePhase.verifying;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _downloadedPath = widget.initialApkPath;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _waitingPermissionResume &&
        _phase == _UpdatePhase.needsPermission) {
      _waitingPermissionResume = false;
      _recheckPermissionAndInstall();
    }
  }

  Future<void> _recheckPermissionAndInstall() async {
    final updater = widget.updater;
    final path = _downloadedPath;
    if (updater == null || path == null) return;
    final allowed = await updater.canRequestPackageInstalls();
    if (!mounted) return;
    if (allowed) {
      setState(() => _phase = _UpdatePhase.ready);
      await _triggerInstall(path);
    }
  }

  Future<void> _openGithubDownload() async {
    if (_isBusy) {
      _cancelToken?.cancel('switch_to_browser');
      _cancelToken = null;
    }
    await launchUrl(
      Uri.parse(widget.targetUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!mounted) return;
    if (_canInAppUpdate && _phase == _UpdatePhase.downloading) {
      setState(() => _phase = _UpdatePhase.idle);
    } else if (!_canInAppUpdate) {
      Navigator.pop(context, UpdateDialogAction.download);
    }
  }

  Future<void> _startInAppUpdate() async {
    final updater = widget.updater;
    final asset = widget.matchedAsset;
    if (updater == null || asset == null) {
      await _openGithubDownload();
      return;
    }

    if (_downloadedPath != null) {
      await _triggerInstall(_downloadedPath!);
      return;
    }

    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _errorMessage = null;
      _progress = DownloadProgress(
        received: 0,
        total: asset.size,
        bytesPerSecond: 0,
      );
    });

    try {
      final path = await updater.downloadAndVerify(
        asset,
        cancelToken: token,
        onProgress: (p) {
          if (!mounted || token.isCancelled) return;
          setState(() => _progress = p);
        },
        onVerifying: () {
          if (!mounted || token.isCancelled) return;
          setState(() => _phase = _UpdatePhase.verifying);
        },
      );
      if (!mounted || token.isCancelled) return;
      _cancelToken = null;
      setState(() {
        _downloadedPath = path;
        _phase = _UpdatePhase.ready;
      });
      await _triggerInstall(path);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (!mounted) return;
        setState(() => _phase = _UpdatePhase.idle);
        return;
      }
      if (!mounted) return;
      setState(() {
        _cancelToken = null;
        _phase = _UpdatePhase.error;
        _errorMessage = e.message ?? '下载失败，请检查网络或前往 GitHub 手动下载';
      });
    } on AppUpdaterException catch (e) {
      if (!mounted) return;
      setState(() {
        _cancelToken = null;
        _phase = _UpdatePhase.error;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cancelToken = null;
        _phase = _UpdatePhase.error;
        _errorMessage = '下载失败：$e';
      });
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel('user_cancelled');
    _cancelToken = null;
    if (mounted) {
      setState(() {
        _phase = _UpdatePhase.idle;
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    final updater = widget.updater;
    if (updater == null) return;
    final installResult = await updater.installApk(path);
    if (!mounted) return;
    switch (installResult.outcome) {
      case InstallOutcome.launched:
        setState(() {
          _phase = _UpdatePhase.ready;
          _errorMessage = null;
        });
      case InstallOutcome.needsPermission:
        setState(() {
          _phase = _UpdatePhase.needsPermission;
          _errorMessage = null;
        });
      case InstallOutcome.failed:
        setState(() {
          _phase = _UpdatePhase.error;
          _errorMessage = installResult.message ?? '拉起系统安装器失败';
        });
    }
  }

  Future<void> _openPermissionSettings() async {
    final updater = widget.updater;
    if (updater == null) return;
    _waitingPermissionResume = true;
    final ok = await updater.openInstallPermissionSettings();
    if (!ok && mounted) {
      _waitingPermissionResume = false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开系统设置，请手动在应用信息中开启“安装未知应用”')),
      );
    }
  }

  String _titleForPhase() => switch (_phase) {
        _UpdatePhase.idle => '发现新版本',
        _UpdatePhase.downloading => '正在下载更新',
        _UpdatePhase.verifying => '正在校验安装包',
        _UpdatePhase.ready => '安装包已就绪',
        _UpdatePhase.needsPermission => '需要安装权限',
        _UpdatePhase.error => '更新失败',
      };

  IconData _iconForPhase() => switch (_phase) {
        _UpdatePhase.idle => Icons.system_update_rounded,
        _UpdatePhase.downloading => Icons.downloading_rounded,
        _UpdatePhase.verifying => Icons.verified_user_outlined,
        _UpdatePhase.ready => Icons.check_circle_outline_rounded,
        _UpdatePhase.needsPermission => Icons.admin_panel_settings_outlined,
        _UpdatePhase.error => Icons.error_outline_rounded,
      };

  Widget _buildAssetMeta(ColorScheme scheme) {
    final asset = widget.matchedAsset;
    if (asset == null) return const SizedBox.shrink();
    final sizeText = asset.size > 0 ? AppUpdater.formatBytes(asset.size) : '';
    final label = sizeText.isNotEmpty
        ? '${asset.name} ($sizeText)'
        : asset.name;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.android_rounded, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressSection(ColorScheme scheme) {
    final fraction = _progress.fraction;
    final percentText =
        fraction != null ? '${(fraction * 100).round()}%' : null;
    final receivedText = AppUpdater.formatBytes(_progress.received);
    final totalText =
        _progress.total > 0 ? AppUpdater.formatBytes(_progress.total) : null;
    final speedText = AppUpdater.formatSpeed(_progress.bytesPerSecond);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  totalText != null ? '$receivedText / $totalText' : receivedText,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (percentText != null)
                Text(
                  percentText,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 8,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          if (speedText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '下载速度：$speedText',
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusBox(
    ColorScheme scheme, {
    required IconData icon,
    required String text,
    Color? color,
    bool showSpinner = false,
  }) {
    final tint = color ?? scheme.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tint.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSpinner)
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: tint),
            )
          else
            Icon(icon, size: 18, color: tint),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, height: 1.45, color: tint),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActions(ColorScheme scheme) {
    if (!_canInAppUpdate) {
      return [
        if (!widget.isAutoPrompt)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, UpdateDialogAction.dismissOnce),
            child: const Text('稍后'),
          ),
        FilledButton.icon(
          onPressed: _openGithubDownload,
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: const Text('前往下载'),
        ),
      ];
    }

    return switch (_phase) {
      _UpdatePhase.idle => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
          if (!widget.isAutoPrompt)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, UpdateDialogAction.dismissOnce),
              child: const Text('稍后'),
            ),
          FilledButton.icon(
            onPressed: _startInAppUpdate,
            icon: Icon(
              _downloadedPath != null
                  ? Icons.install_mobile_rounded
                  : Icons.download_rounded,
              size: 17,
            ),
            label: Text(_downloadedPath != null ? '立即安装' : '立即更新'),
          ),
        ],
      _UpdatePhase.downloading => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
          FilledButton.tonal(
            onPressed: _cancelDownload,
            child: const Text('取消'),
          ),
        ],
      _UpdatePhase.verifying => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
        ],
      _UpdatePhase.ready => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, UpdateDialogAction.dismissOnce),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            onPressed: () {
              final path = _downloadedPath;
              if (path != null) _triggerInstall(path);
            },
            icon: const Icon(Icons.install_mobile_rounded, size: 17),
            label: const Text('立即安装'),
          ),
        ],
      _UpdatePhase.needsPermission => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, UpdateDialogAction.dismissOnce),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: _openPermissionSettings,
            icon: const Icon(Icons.settings_rounded, size: 17),
            label: const Text('去授权'),
          ),
        ],
      _UpdatePhase.error => [
          TextButton.icon(
            onPressed: _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('GitHub 下载'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, UpdateDialogAction.dismissOnce),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            onPressed: _startInAppUpdate,
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('重试'),
          ),
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notes = widget.result.releaseNotes?.trim() ?? '';

    return PopScope(
      canPop: !_isBusy,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              _iconForPhase(),
              color: _phase == _UpdatePhase.error ? scheme.error : null,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(_titleForPhase())),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前版本：v${widget.result.currentVersion}'),
              Text(
                '最新版本：v${widget.result.latestVersion}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
              if (_canInAppUpdate) _buildAssetMeta(scheme),
              if (_phase == _UpdatePhase.idle) ...[
                if (_downloadedPath != null) ...[
                  const SizedBox(height: 12),
                  _buildStatusBox(
                    scheme,
                    icon: Icons.check_circle_outline_rounded,
                    text: '已检测到本地缓存且校验通过的安装包，点击“立即安装”即可更新。',
                  ),
                ],
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    '更新内容：',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 220),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color:
                          scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        notes,
                        style: const TextStyle(fontSize: 12.5, height: 1.45),
                      ),
                    ),
                  ),
                ],
                if (widget.isAutoPrompt) ...[
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          UpdateDialogAction.dismissOnce,
                        ),
                        child: const Text('仅本次关闭'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          UpdateDialogAction.snooze7Days,
                        ),
                        child: const Text('7天内不提醒'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          UpdateDialogAction.neverRemind,
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.error,
                        ),
                        child: const Text('永不提醒'),
                      ),
                    ],
                  ),
                ],
              ] else if (_phase == _UpdatePhase.downloading) ...[
                const SizedBox(height: 14),
                _buildProgressSection(scheme),
                const SizedBox(height: 8),
                Text(
                  '如直连速度较慢，可随时点击下方“GitHub 下载”跳转到浏览器手动下载。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ] else if (_phase == _UpdatePhase.verifying) ...[
                const SizedBox(height: 14),
                _buildStatusBox(
                  scheme,
                  icon: Icons.verified_user_outlined,
                  text: '下载完成，正在校验安装包完整性…',
                  showSpinner: true,
                ),
              ] else if (_phase == _UpdatePhase.ready) ...[
                const SizedBox(height: 14),
                _buildStatusBox(
                  scheme,
                  icon: Icons.check_circle_outline_rounded,
                  text: '安装包已通过校验并调起系统安装器。如果安装界面未自动弹出，请点击“立即安装”。',
                ),
              ] else if (_phase == _UpdatePhase.needsPermission) ...[
                const SizedBox(height: 14),
                _buildStatusBox(
                  scheme,
                  icon: Icons.admin_panel_settings_outlined,
                  text: 'Android 需要先授予“安装未知应用”权限才能应用内更新。授权后返回本页面将自动继续安装。',
                  color: scheme.tertiary,
                ),
              ] else if (_phase == _UpdatePhase.error) ...[
                const SizedBox(height: 14),
                _buildStatusBox(
                  scheme,
                  icon: Icons.error_outline_rounded,
                  text: _errorMessage ?? '更新失败，请重试或前往 GitHub 手动下载。',
                  color: scheme.error,
                ),
              ],
            ],
          ),
        ),
        actions: _buildActions(scheme),
      ),
    );
  }
}
