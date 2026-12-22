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

  @override
  ScrollMetrics copyWith({
    double? minScrollExtent,
    double? maxScrollExtent,
    double? pixels,
    double? viewportDimension,
    AxisDirection? axisDirection,
    double? devicePixelRatio,
  }) {
    final overlay = _displayedPixels(pixels);
    return super.copyWith(
      minScrollExtent: minScrollExtent,
      maxScrollExtent: maxScrollExtent,
      pixels: overlay ?? pixels,
      viewportDimension: viewportDimension,
      axisDirection: axisDirection,
      devicePixelRatio: devicePixelRatio,
    );
  }

  /// Only parameterless snapshots are overridden: physics asks for hypothetical
  /// positions by passing [pixels], and those must stay truthful.
  double? _displayedPixels(double? pixels) {
    final display = displayPixels;
    if (display == null || pixels != null || !hasContentDimensions) {
      return null;
    }
    return display.clamp(minScrollExtent, maxScrollExtent);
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
