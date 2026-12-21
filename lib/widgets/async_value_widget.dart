import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/vndb_client.dart';
import 'glass_surface.dart';

/// Renders an [AsyncValue] with loading/error/data states.
class AsyncValueWidget<T> extends StatelessWidget {
  const AsyncValueWidget({
    super.key,
    required this.value,
    required this.data,
    this.loading,
    this.errorRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final Widget? loading;
  final VoidCallback? errorRetry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: data,
      loading: () =>
          loading ?? const Center(child: CircularProgressIndicator()),
      error: (error, _) => VndbErrorView(
        error: error,
        onRetry: errorRetry,
      ),
    );
  }
}

/// Sliver version of [AsyncValueWidget] for use inside [CustomScrollView].
class SliverAsyncValueWidget<T> extends StatelessWidget {
  const SliverAsyncValueWidget({
    super.key,
    required this.value,
    required this.data,
    this.loading,
    this.errorRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final Widget? loading;
  final VoidCallback? errorRetry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: data,
      loading: () =>
          loading ??
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
      error: (error, _) => SliverToBoxAdapter(
        child: VndbErrorView(
          error: error,
          onRetry: errorRetry,
        ),
      ),
    );
  }
}

/// Reusable frosted-glass error card displaying friendly Chinese messages.
class VndbErrorView extends StatelessWidget {
  const VndbErrorView({
    super.key,
    required this.error,
    this.onRetry,
    this.compact = false,
  });

  final Object error;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apiError = error is VndbApiException ? error as VndbApiException : null;
    final isThrottled = apiError?.isThrottled == true;
    final isNetwork = apiError?.statusCode == 0 ||
        error.toString().toLowerCase().contains('failed host lookup') ||
        error.toString().toLowerCase().contains('socketexception') ||
        error.toString().toLowerCase().contains('timeout');

    final icon = isThrottled
        ? Icons.hourglass_bottom_rounded
        : (isNetwork ? Icons.wifi_off_rounded : Icons.error_outline_rounded);
    final title = isThrottled
        ? '请求过于频繁'
        : (isNetwork ? '网络连接异常' : '加载失败');
    final message = friendlyErrorMessage(error);

    final card = GlassCard(
      margin: EdgeInsets.symmetric(horizontal: compact ? 12 : 24, vertical: 16),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 22,
        vertical: compact ? 16 : 24,
      ),
      borderRadius: 24,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 44 : 54,
            height: compact ? 44 : 54,
            decoration: BoxDecoration(
              color: (isThrottled ? scheme.primary : scheme.error)
                  .withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: compact ? 22 : 26,
              color: isThrottled ? scheme.primary : scheme.error,
            ),
          ),
          SizedBox(height: compact ? 10 : 14),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: 1.45,
                ),
          ),
          if (onRetry != null) ...[
            SizedBox(height: compact ? 12 : 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ],
      ),
    );

    return compact ? card : Center(child: card);
  }
}
