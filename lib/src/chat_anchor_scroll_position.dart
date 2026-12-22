import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A [ScrollPosition] that can report an offset other than the one it is
/// actually scrolled to.
///
/// A jump moves the list to the target before the transition has slid there.
/// Reporting [pixels] unchanged would make scrollbars and every other scroll
/// listener show the target immediately, so while [displayPixels] is set every
/// snapshot handed to a notification reports that offset instead. The list
/// itself keeps painting the real offset.
class ChatAnchorScrollPosition extends ScrollPositionWithSingleContext {
  ChatAnchorScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  /// Offset reported to scroll listeners instead of [pixels] while set.
  double? displayPixels;

  double? _reportedMaxScrollExtent;

  /// Content extent handed to scroll listeners.
  ///
  /// A lazily built list revises its estimate of the extent as it scrolls, and
  /// every revision moves a scrollbar thumb backwards for a frame. Following
  /// the revisions instead of jumping to them keeps the thumb steady. A change
  /// bigger than a viewport is a real one, so it is taken as is.
  double reportMaxScrollExtent(double real, double viewport) {
    final previous = _reportedMaxScrollExtent;
    final jumpSize = previous == null ? 0.0 : (real - previous).abs();
    if (previous == null || jumpSize > math.max(viewport, real * 0.15)) {
      return _reportedMaxScrollExtent = real;
    }
    return _reportedMaxScrollExtent = previous + (real - previous) * 0.08;
  }

  /// Drops the smoothed extent so the next report uses the real one.
  void resetReportedMaxScrollExtent() {
    _reportedMaxScrollExtent = null;
  }

  /// Metrics handed to scroll notifications.
  ///
  /// Only notifications are affected: the position itself, and everything the
  /// framework decides from it, keeps the real offset.
  ScrollMetrics _notificationMetrics() {
    if (!hasContentDimensions) {
      return copyWith();
    }
    final real = copyWith();
    final metrics = real.copyWith(
      maxScrollExtent: reportMaxScrollExtent(
        real.maxScrollExtent,
        real.viewportDimension,
      ),
    );
    final display = displayPixels;
    if (display == null) {
      return metrics;
    }
    return metrics.copyWith(
      pixels: display.clamp(metrics.minScrollExtent, metrics.maxScrollExtent),
    );
  }

  @override
  void didStartScroll() {
    final notificationContext = context.notificationContext;
    if (notificationContext == null) {
      return;
    }
    activity!.dispatchScrollStartNotification(
      _notificationMetrics(),
      notificationContext,
    );
  }

  @override
  void didUpdateScrollPositionBy(double delta) {
    final notificationContext = context.notificationContext;
    if (notificationContext == null) {
      return;
    }
    activity!.dispatchScrollUpdateNotification(
      _notificationMetrics(),
      notificationContext,
      delta,
    );
  }

  @override
  void didEndScroll() {
    final notificationContext = context.notificationContext;
    if (notificationContext == null) {
      return;
    }
    activity!.dispatchScrollEndNotification(
      _notificationMetrics(),
      notificationContext,
    );
  }
}

/// [ScrollController] that creates [ChatAnchorScrollPosition]s.
class ChatAnchorScrollController extends ScrollController {
  ChatAnchorScrollController({super.debugLabel});

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return ChatAnchorScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}
