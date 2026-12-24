import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Builds a scrollable list of VN cards arranged in 1, 2, or 4 columns.
///
/// Uses row-chunked [ListView.builder] when [columns] > 1 so cards with dynamic
/// cover scaling, wrapped tags, or multiline titles never clip or overflow.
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
  });

  final int itemCount;
  final int columns;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;
  final bool hasMore;
  final ScrollCacheExtent? scrollCacheExtent;

  @override
  Widget build(BuildContext context) {
    final cols = columns <= 1 ? 1 : columns;
    if (cols == 1) {
      return ListView.builder(
        controller: controller,
        scrollCacheExtent: scrollCacheExtent,
        padding: padding,
        itemCount: itemCount + (hasMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= itemCount) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return itemBuilder(context, i);
        },
      );
    }

    final rowCount = (itemCount + cols - 1) ~/ cols;
    return ListView.builder(
      controller: controller,
      scrollCacheExtent: scrollCacheExtent,
      padding: padding,
      itemCount: rowCount + (hasMore ? 1 : 0),
      itemBuilder: (context, rowIndex) {
        if (rowIndex >= rowCount) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final start = rowIndex * cols;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++)
                Expanded(
                  child: (start + c) < itemCount
                      ? itemBuilder(context, start + c)
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Sliver variant of [VnCardGridList] for CustomScrollView pages (e.g. Producer).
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
                      ? itemBuilder(context, start + c)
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
