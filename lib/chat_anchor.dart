/// Jump from a quoted message to its original, with a fixed-length two-view
/// transition instead of a distance-proportional scroll.
library;

export 'src/chat_anchor_controller.dart';
export 'src/chat_anchor_scroll_position.dart'
    show ChatAnchorScrollController, ChatAnchorScrollPosition;
export 'src/chat_anchor_scope.dart'
    show ChatHighlightNotifier, ChatHighlightScope, defaultChatHighlightColor;
export 'src/chat_anchor_view.dart' show ChatAnchorView, ChatAnchorViewState;
export 'src/chat_jump_options.dart';
export 'src/chat_list/chat_list_activity.dart'
    show
        BallisticChatListActivity,
        ChatListActivity,
        ChatListActivityDelegate,
        DrivenChatListActivity,
        IdleChatListActivity,
        chatListJumpSimulation;
export 'src/chat_list/chat_list_view.dart'
    show
        ChatListController,
        ChatListRenderObject,
        ChatListView,
        ChatListViewState,
        kChatListFlingVelocityScale;
export 'src/chat_list/chat_list_window.dart' show ChatListWindow;
export 'src/chat_message_highlight.dart';
