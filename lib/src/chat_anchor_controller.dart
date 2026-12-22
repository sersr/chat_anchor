import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'chat_jump_options.dart';
import 'chat_anchor_scroll_position.dart';

/// Contract between [ChatAnchorController] and the view that owns the
/// scrollable. Implemented by `ChatAnchorViewState`.
abstract class ChatAnchorHandle {
  bool get isAttached;

  bool get isJumping;

  Future<ChatJumpResult> jumpToMessage(
    Object messageId, {
    ChatJumpOptions? options,
  });

  Future<ChatJumpResult> jumpToIndex(int index, {ChatJumpOptions? options});
}

/// Drives a [ChatAnchorView].
///
/// The controller owns the [ScrollController] handed to the list, so add scroll
/// listeners to [scrollController] rather than creating a second one.
class ChatAnchorController {
  ChatAnchorController({ScrollController? scrollController})
    : scrollController = scrollController ?? ChatAnchorScrollController(),
      _ownsScrollController = scrollController == null;

  /// Controller attached to the message list.
  final ScrollController scrollController;

  final bool _ownsScrollController;
  ChatAnchorHandle? _handle;

  /// Whether the controller is bound to a mounted `ChatAnchorView`.
  bool get isAttached => _handle?.isAttached ?? false;

  /// Whether a jump is in progress.
  bool get isJumping => _handle?.isJumping ?? false;

  /// Jumps to the message whose [ChatAnchorView.itemIdBuilder] value equals
  /// [messageId].
  ///
  /// Returns [ChatJumpResult.notFound] when no message matches, and
  /// [ChatJumpResult.cancelled] when another jump supersedes this one.
  Future<ChatJumpResult> jumpToMessage(
    Object messageId, {
    ChatJumpOptions? options,
  }) {
    final handle = _requireHandle();
    return handle.jumpToMessage(messageId, options: options);
  }

  /// Jumps to the message at [index].
  Future<ChatJumpResult> jumpToIndex(int index, {ChatJumpOptions? options}) {
    final handle = _requireHandle();
    return handle.jumpToIndex(index, options: options);
  }

  ChatAnchorHandle _requireHandle() {
    final handle = _handle;
    if (handle == null || !handle.isAttached) {
      throw StateError(
        'ChatAnchorController is not attached to a ChatAnchorView. '
        'Build the view before jumping, and keep the view alive while jumping.',
      );
    }
    return handle;
  }

  @internal
  void attachHandle(ChatAnchorHandle handle) {
    assert(
      _handle == null || identical(_handle, handle),
      'A ChatAnchorController can only drive one ChatAnchorView at a time.',
    );
    _handle = handle;
  }

  @internal
  void detachHandle(ChatAnchorHandle handle) {
    if (identical(_handle, handle)) {
      _handle = null;
    }
  }

  void dispose() {
    _handle = null;
    if (_ownsScrollController) {
      scrollController.dispose();
    }
  }
}
