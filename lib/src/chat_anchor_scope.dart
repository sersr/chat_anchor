import 'package:flutter/widgets.dart';

import 'chat_anchor_controller.dart';

/// Default tint painted behind a message that was just jumped to.
const Color defaultChatHighlightColor = Color.fromARGB(181, 117, 193, 255);

/// Tells the message widgets which message should be highlighted right now.
///
/// [ChatMessageHighlight] listens to this object; the view calls [show] once a
/// jump has landed.
class ChatHighlightNotifier extends ChangeNotifier {
  Object? _messageId;
  int _token = 0;
  bool _played = false;
  Duration _duration = const Duration(milliseconds: 1500);

  Object? get messageId => _messageId;

  /// Increases on every request, so the same message can be highlighted twice.
  int get token => _token;

  Duration get duration => _duration;

  /// Whether the current request has been played already.
  ///
  /// The message a jump lands on can leave the viewport and be built again
  /// later; a rebuild must not replay a highlight that already ran.
  bool get played => _played;

  /// Takes the current request, returning false when it was taken before.
  bool claim() {
    if (_played) {
      return false;
    }
    _played = true;
    return true;
  }

  void show(Object messageId, Duration duration) {
    _messageId = messageId;
    _duration = duration;
    _played = false;
    _token++;
    notifyListeners();
  }
}

/// Tells the messages of the enclosing list where to find [ChatHighlightNotifier].
///
/// Independent of [ChatAnchorScope], so a list that is not a scroll view can
/// still highlight the message it jumped to.
class ChatHighlightScope extends InheritedWidget {
  const ChatHighlightScope({
    super.key,
    required this.notifier,
    required super.child,
  });

  final ChatHighlightNotifier notifier;

  static ChatHighlightNotifier? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ChatHighlightScope>()
        ?.notifier;
  }

  @override
  bool updateShouldNotify(ChatHighlightScope oldWidget) {
    return !identical(notifier, oldWidget.notifier);
  }
}

/// Exposes the enclosing [ChatAnchorView] to its messages.
class ChatAnchorScope extends InheritedWidget {
  const ChatAnchorScope({
    super.key,
    required this.handle,
    required super.child,
  });

  final ChatAnchorHandle handle;

  static ChatAnchorScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ChatAnchorScope>();
  }

  @override
  bool updateShouldNotify(ChatAnchorScope oldWidget) {
    return !identical(handle, oldWidget.handle);
  }
}
