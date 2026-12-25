import 'dart:async';

import 'package:flutter/widgets.dart';

/// Pull-to-refresh wrapper that triggers [onRefresh] silently on a top
/// overscroll drag without rendering Material's circular loading indicator.
class SilentPullToRefresh extends StatefulWidget {
  const SilentPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.triggerOffset = 56.0,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final double triggerOffset;
  final ScrollNotificationPredicate notificationPredicate;

  @override
  State<SilentPullToRefresh> createState() => _SilentPullToRefreshState();
}

class _SilentPullToRefreshState extends State<SilentPullToRefresh> {
  bool _armed = false;
  bool _refreshing = false;
  bool _triggeredInGesture = false;
  double _dragOffset = 0;

  bool _handleScrollNotification(ScrollNotification notification) {
    if (!widget.notificationPredicate(notification)) {
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }

    if (notification is ScrollStartNotification) {
      _dragOffset = 0;
      _armed = false;
      _triggeredInGesture = false;
      return false;
    }

    if (notification is ScrollEndNotification) {
      if (_armed && !_triggeredInGesture && !_refreshing) {
        unawaited(_triggerRefresh());
      }
      _dragOffset = 0;
      _armed = false;
      _triggeredInGesture = false;
      return false;
    }

    if (_refreshing || _triggeredInGesture) {
      return false;
    }

    if (notification is OverscrollNotification) {
      // React only to manual top-edge drags, never ballistic momentum hits.
      if (notification.dragDetails != null &&
          notification.overscroll < 0 &&
          notification.metrics.extentBefore <= 0) {
        _dragOffset += -notification.overscroll;
        if (_dragOffset >= widget.triggerOffset) {
          _armed = true;
        }
      } else if (notification.overscroll > 0) {
        _dragOffset = 0;
        _armed = false;
      }
    } else if (notification is ScrollUpdateNotification) {
      if (notification.metrics.pixels < notification.metrics.minScrollExtent) {
        if (notification.dragDetails != null) {
          final pull =
              notification.metrics.minScrollExtent - notification.metrics.pixels;
          if (pull > _dragOffset) {
            _dragOffset = pull;
          }
          if (_dragOffset >= widget.triggerOffset) {
            _armed = true;
          }
        }
      } else if (notification.metrics.pixels >
          notification.metrics.minScrollExtent) {
        _dragOffset = 0;
        _armed = false;
      }
    }

    return false;
  }

  Future<void> _triggerRefresh() async {
    if (_refreshing) return;
    _triggeredInGesture = true;
    _refreshing = true;
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) {
        _refreshing = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _handleScrollNotification,
      child: widget.child,
    );
  }
}
