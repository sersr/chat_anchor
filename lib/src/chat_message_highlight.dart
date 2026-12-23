import 'package:flutter/widgets.dart';

import 'chat_anchor_scope.dart';

/// Paints a fading highlight behind one message whenever a jump lands on
/// [messageId].
///
/// Each jump plays it once: a message that scrolls out of the viewport and is
/// built again later keeps the already played state.
///
/// Wrap the bubble (not the whole row) of every message that can be a jump
/// target. When no [ChatAnchorScope] is present the child is returned
/// unchanged, so the widget is safe to use outside the list.
class ChatMessageHighlight extends StatefulWidget {
  const ChatMessageHighlight({
    super.key,
    required this.messageId,
    required this.child,
    this.color = defaultChatHighlightColor,
    this.borderRadius,
  });

  final Object messageId;

  final Widget child;

  final Color color;

  /// Radius of the highlight. Match the bubble radius for a seamless look.
  final BorderRadius? borderRadius;

  @override
  State<ChatMessageHighlight> createState() => _ChatMessageHighlightState();
}

class _ChatMessageHighlightState extends State<ChatMessageHighlight>
    with SingleTickerProviderStateMixin {
  // Always listening, even before the first highlight: the message a jump lands
  // on is usually built after the request, so the animation has to be able to
  // start without a rebuild of this widget.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  ChatHighlightNotifier? _notifier;
  int _seenToken = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final notifier = ChatAnchorScope.maybeOf(context)?.highlight;
    if (identical(notifier, _notifier)) {
      return;
    }
    _notifier?.removeListener(_handleHighlight);
    _notifier = notifier;
    _notifier?.addListener(_handleHighlight);
    _handleHighlight();
  }

  void _handleHighlight() {
    final notifier = _notifier;
    if (notifier == null || notifier.token == _seenToken) {
      return;
    }
    _seenToken = notifier.token;
    if (notifier.messageId != widget.messageId) {
      return;
    }
    if (!notifier.claim()) {
      return;
    }
    _controller.duration = notifier.duration;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _notifier?.removeListener(_handleHighlight);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (BuildContext context, Widget? child) {
        final playing = _controller.isAnimating || _controller.value > 0;
        if (!playing) {
          return child!;
        }
        final fade = Curves.easeOut.transform(_controller.value);
        final alpha = widget.color.a * (1 - fade);
        if (alpha <= 0.001) {
          return child!;
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            color: widget.color.withValues(alpha: alpha),
            borderRadius: widget.borderRadius,
          ),
          child: child,
        );
      },
    );
  }
}
