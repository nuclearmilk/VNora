import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Builds a scrollable list of VN cards arranged in 1, 2, or 4 columns.
///
/// Supports an inline retry footer ([errorText] + [onRetryMore]) when loading
/// page 2+ fails so lists never spin forever or loop on scroll.
class VnCardGridList extends StatelessWidget {
  const VnCardGridList({
    super.key,
    required this.itemCount,
    required this.columns,
    required this.itemBuilder,
    this.controller,
    this.padding,
    this.hasMore = false,
    this.scrollCacheExtent,
    this.errorText,
    this.onRetryMore,
  });

  final int itemCount;
  final int columns;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;
  final bool hasMore;
  final ScrollCacheExtent? scrollCacheExtent;
  final String? errorText;
  final VoidCallback? onRetryMore;

  Widget _buildFooter(BuildContext context) {
    if (errorText != null && onRetryMore != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Center(
          child: TextButton.icon(
            onPressed: onRetryMore,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text('$errorText · 点击重试'),
          ),
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: CircularProgressIndicator()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cols = columns <= 1 ? 1 : columns;
    final showFooter = hasMore || (errorText != null && onRetryMore != null);
    if (cols == 1) {
      return ListView.builder(
        controller: controller,
        scrollCacheExtent: scrollCacheExtent,
        padding: padding,
        itemCount: itemCount + (showFooter ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= itemCount) return _buildFooter(context);
          return itemBuilder(context, i);
        },
      );
    }

    final rowCount = (itemCount + cols - 1) ~/ cols;
    return ListView.builder(
      controller: controller,
      scrollCacheExtent: scrollCacheExtent,
      padding: padding,
      itemCount: rowCount + (showFooter ? 1 : 0),
      itemBuilder: (context, rowIndex) {
        if (rowIndex >= rowCount) return _buildFooter(context);
        final start = rowIndex * cols;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++)
                Expanded(
                  child: (start + c) < itemCount
                      ? RepaintBoundary(child: itemBuilder(context, start + c))
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Sliver variant of [VnCardGridList] for CustomScrollView pages.
class SliverVnCardGridList extends StatelessWidget {
  const SliverVnCardGridList({
    super.key,
    required this.itemCount,
    required this.columns,
    required this.itemBuilder,
  });

  final int itemCount;
  final int columns;
  final Widget Function(BuildContext context, int index) itemBuilder;

  @override
  Widget build(BuildContext context) {
    final cols = columns <= 1 ? 1 : columns;
    if (cols == 1) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverList.builder(
          itemCount: itemCount,
          itemBuilder: (context, i) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: itemBuilder(context, i),
          ),
        ),
      );
    }

    final rowCount = (itemCount + cols - 1) ~/ cols;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      sliver: SliverList.builder(
        itemCount: rowCount,
        itemBuilder: (context, rowIndex) {
          final start = rowIndex * cols;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++)
                Expanded(
                  child: (start + c) < itemCount
                      ? RepaintBoundary(child: itemBuilder(context, start + c))
                      : const SizedBox.shrink(),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Non-virtualized multi-column column widget for embedded VN sections.
class VnCardGridColumn extends StatelessWidget {
  const VnCardGridColumn({
    super.key,
    required this.itemCount,
    required this.columns,
    required this.itemBuilder,
  });

  final int itemCount;
  final int columns;
  final Widget Function(BuildContext context, int index) itemBuilder;

  @override
  Widget build(BuildContext context) {
    final cols = columns <= 1 ? 1 : columns;
    if (cols == 1) {
      return Column(
        children: [
          for (var i = 0; i < itemCount; i++) itemBuilder(context, i),
        ],
      );
    }

    final rowCount = (itemCount + cols - 1) ~/ cols;
    return Column(
      children: [
        for (var r = 0; r < rowCount; r++)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++)
                Expanded(
                  child: (r * cols + c) < itemCount
                      ? itemBuilder(context, r * cols + c)
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }
}
