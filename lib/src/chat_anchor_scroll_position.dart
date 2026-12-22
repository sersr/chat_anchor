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

  /// Metrics handed to scroll notifications.
  ///
  /// Only notifications are affected: the position itself, and everything the
  /// framework decides from it, keeps the real offset.
  ScrollMetrics _notificationMetrics() {
    final display = displayPixels;
    if (display == null || !hasContentDimensions) {
      return copyWith();
    }
    return copyWith(pixels: display.clamp(minScrollExtent, maxScrollExtent));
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
