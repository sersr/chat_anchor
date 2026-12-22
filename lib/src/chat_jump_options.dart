import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

/// How the viewport is replaced when the jump target is not on screen.
///
/// Every transition takes the same amount of time no matter how many messages
/// sit between the current position and the target: only the old view and the
/// new view take part in the animation.
enum ChatJumpTransition {
  /// Repositions the list immediately. No viewport frame is captured, so this
  /// is the cheapest option and the only one that works on platforms without a
  /// usable rasterizer.
  none,

  /// Fades the old viewport into the new one.
  fade,

  /// Slides both views as one strip, the way one page replaces the next in a
  /// page view: the old view leaves in the direction of travel while the new one
  /// arrives from the opposite side, and the seam between them sweeps across the
  /// viewport.
  slide,
}

/// Per-call overrides for [ChatAnchorController.jumpToMessage] and
/// [ChatAnchorController.jumpToIndex].
///
/// Every field is optional. `null` keeps the default configured on the
/// [ChatAnchorView].
@immutable
class ChatJumpOptions {
  const ChatJumpOptions({
    this.transition,
    this.duration,
    this.curve,
    this.alignment,
    this.highlight,
    this.animateWhenVisible,
  });

  /// How the two views are blended. Defaults to the view's `transition`.
  final ChatJumpTransition? transition;

  /// Length of the whole jump, including the transition. Defaults to the view's
  /// `duration`.
  final Duration? duration;

  /// Curve applied to the transition. Defaults to the view's `curve`.
  final Curve? curve;

  /// Final vertical position of the target, `0` is the top edge of the viewport
  /// and `1` is the bottom edge. Values below `0.5` leave context above the
  /// target. Defaults to the view's `alignment`.
  final double? alignment;

  /// Whether the target flashes after landing. Defaults to the view's
  /// `highlight`.
  final bool? highlight;

  /// Whether a transition is also played when the target is already fully
  /// visible. Defaults to the view's `animateWhenVisible`.
  final bool? animateWhenVisible;
}

/// Outcome of a single jump.
enum ChatJumpStatus {
  /// The list was repositioned and the target is (at least partially) visible.
  landed,

  /// No message with the requested id exists.
  notFound,

  /// Another jump started before this one finished.
  cancelled,
}

/// Result of [ChatAnchorController.jumpToMessage] and
/// [ChatAnchorController.jumpToIndex].
@immutable
class ChatJumpResult {
  const ChatJumpResult({
    required this.status,
    this.index,
    this.offset,
    this.exact = false,
    this.animated = false,
  });

  const ChatJumpResult.notFound() : this(status: ChatJumpStatus.notFound);

  const ChatJumpResult.cancelled() : this(status: ChatJumpStatus.cancelled);

  final ChatJumpStatus status;

  /// Index of the target message, when it was found.
  final int? index;

  /// Final scroll offset of the list.
  final double? offset;

  /// Whether the target could be placed exactly at the requested alignment.
  /// `false` means the list hit its scroll bounds first, which happens for
  /// messages too close to the beginning or the end of the conversation.
  final bool exact;

  /// Whether a transition was played.
  final bool animated;

  bool get landed => status == ChatJumpStatus.landed;

  @override
  String toString() =>
      'ChatJumpResult(status: ${status.name}, index: $index, '
      'offset: $offset, exact: $exact, animated: $animated)';
}
