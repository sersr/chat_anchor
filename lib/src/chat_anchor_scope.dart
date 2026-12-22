import 'package:flutter/widgets.dart';

import 'chat_anchor_controller.dart';

/// Default tint painted behind a message that was just jumped to.
const Color defaultChatHighlightColor = Color(0x262196F3);

/// Tells the message widgets which message should be highlighted right now.
///
/// [ChatMessageHighlight] listens to this object; the view calls [show] once a
/// jump has landed.
class ChatHighlightNotifier extends ChangeNotifier {
  Object? _messageId;
  int _token = 0;
  Duration _duration = const Duration(milliseconds: 1500);

  Object? get messageId => _messageId;

  /// Increases on every request, so the same message can be highlighted twice.
  int get token => _token;

  Duration get duration => _duration;

  void show(Object messageId, Duration duration) {
    _messageId = messageId;
    _duration = duration;
    _token++;
    notifyListeners();
  }
}

/// Exposes the enclosing [ChatAnchorView] to its messages.
class ChatAnchorScope extends InheritedWidget {
  const ChatAnchorScope({
    super.key,
    required this.handle,
    required this.highlight,
    required super.child,
  });

  final ChatAnchorHandle handle;

  final ChatHighlightNotifier highlight;

  static ChatAnchorScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ChatAnchorScope>();
  }

  @override
  bool updateShouldNotify(ChatAnchorScope oldWidget) {
    return !identical(handle, oldWidget.handle) ||
        !identical(highlight, oldWidget.highlight);
  }
}
