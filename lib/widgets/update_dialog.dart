import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_constants.dart';
import '../core/services/update_checker.dart';

/// User decision returned by [showUpdateAvailableDialog].
enum UpdateDialogAction {
  download,
  dismissOnce,
  snooze7Days,
  neverRemind,
}

/// Displays a Material 3 dialog notifying the user of a newer VNora release.
///
/// When [isAutoPrompt] is `true`, presents the three requested close options:
/// 仅本次关闭 / 7天内不提醒 / 永不提醒.
Future<UpdateDialogAction?> showUpdateAvailableDialog(
  BuildContext context,
  UpdateResult result, {
  bool isAutoPrompt = false,
  Future<void> Function()? onSnooze7Days,
  Future<void> Function()? onNeverRemind,
}) async {
  final targetUrl = (result.releaseUrl?.isNotEmpty == true)
      ? result.releaseUrl!
      : AppLinks.latestReleaseUrl;

  final action = await showDialog<UpdateDialogAction>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.system_update_rounded),
            SizedBox(width: 8),
            Expanded(child: Text('发现新版本')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前版本：v${result.currentVersion}'),
              Text(
                '最新版本：v${result.latestVersion}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
              if (result.releaseNotes != null &&
                  result.releaseNotes!.trim().isNotEmpty) ...[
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
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      result.releaseNotes!.trim(),
                      style: const TextStyle(fontSize: 12.5, height: 1.45),
                    ),
                  ),
                ),
              ],
              if (isAutoPrompt) ...[
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(ctx, UpdateDialogAction.dismissOnce),
                      child: const Text('仅本次关闭'),
                    ),
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(ctx, UpdateDialogAction.snooze7Days),
                      child: const Text('7天内不提醒'),
                    ),
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(ctx, UpdateDialogAction.neverRemind),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      child: const Text('永不提醒'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (!isAutoPrompt)
            TextButton(
              onPressed: () =>
                  Navigator.pop(ctx, UpdateDialogAction.dismissOnce),
              child: const Text('稍后'),
            ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, UpdateDialogAction.download),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('前往下载'),
          ),
        ],
      );
    },
  );

  if (action == UpdateDialogAction.download) {
    await launchUrl(
      Uri.parse(targetUrl),
      mode: LaunchMode.externalApplication,
    );
  } else if (action == UpdateDialogAction.snooze7Days) {
    await onSnooze7Days?.call();
  } else if (action == UpdateDialogAction.neverRemind) {
    await onNeverRemind?.call();
  }
  return action;
}
