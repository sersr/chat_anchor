import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../chat_anchor_scope.dart';
import 'chat_list_activity.dart';
import 'chat_list_structure.dart';
import 'chat_list_types.dart';

export 'chat_list_types.dart';

part 'chat_list_element.dart';
part 'chat_list_render_object.dart';
part 'chat_list_band_layout.dart';

/// Parent data of a message or one of its layout blocks.
class ChatListParentData extends ContainerBoxParentData<RenderBox> {
  /// Index of the owning item in the window.
  int index = -1;

  /// Stable id of the owning item.
  int id = 0;

  /// Index of this block inside the owning item.
  int block = 0;

  /// Number of blocks the owning item had when this block was built.
  int blockCount = 1;

  /// Block content version the child was built against.
  int version = -1;
}

/// Describes a lazily built chat list and drives it from outside.
///
/// The list keeps only the band around the viewport alive, both ends are built
/// on demand and the pixels are owned by the render object, so nothing here is a
/// Flutter scroll view.
class ChatListController {
  ChatListViewState? _handle;

  void attachHandle(ChatListViewState handle) {
    _handle = handle;
  }

  void detachHandle(ChatListViewState handle) {
    if (identical(_handle, handle)) _handle = null;
  }

  bool get isAttached => _handle != null;

  ChatListRenderObject? get _render => _handle?.renderObject;

  double get pixels => _render?.pixels ?? 0;

  double get maxScrollExtent => _render?.maxScrollExtent ?? 0;

  bool get isAtEnd {
    final render = _render;
    if (render == null) return false;
    return render.pixels >= render.maxScrollExtent - 0.5;
  }

  /// Whether the reader is holding the list or an animation still drives it.
  bool get isMotionActive => _handle?._motionActive ?? false;

  int? get firstVisibleIndex => _render?.firstVisibleIndex;

  int? get lastVisibleIndex => _render?.lastVisibleIndex;

  /// Highlight requests of the list, so a caller can show its own.
  ChatHighlightNotifier? get highlight => _handle?.highlight;

  void jumpTo(double pixels) => _handle?.jumpTo(pixels);

  /// Places [id] inside the viewport without scrolling through what is between.
  ///
  /// [fraction] is where the message ends up: 0 is the top edge, 1 the bottom
  /// edge and 0.5 the middle. When [highlight] is set the list plays its
  /// highlight once the message has landed, exactly once per jump.
  bool jumpToId(
    int id, {
    double fraction = 0,
    bool highlight = true,
    bool animate = true,
  }) =>
      _handle?.jumpToId(
        id,
        fraction: fraction,
        highlight: highlight,
        animate: animate,
      ) ??
      false;
}

/// A message list that builds only what it shows, lazily on both ends.
///
/// Scales the fling velocity reported by the drag recognizer before it reaches
/// the ballistic simulation.
///
/// Flutter's gesture velocity feels stronger than Telegram Android's chat list:
/// a swipe coasts farther and faster. Scale it down to match the Android feel;
/// dragging itself stays 1:1 with the finger.
const double kChatListFlingVelocityScale = 1;

/// Items are ordered from the oldest to the newest. The list is not a scroll
/// view: it lays out only the visible band, keeps already built items cached
/// around it until they fall beyond the cache, and owns its own drag, fling and
/// wheel handling.
class ChatListView extends StatefulWidget {
  const ChatListView({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    required this.itemIdBuilder,
    required this.itemEstimateBuilder,
    this.windowVersion = 0,
    this.cacheItems = 8,
    this.cacheExtent = 500,
    this.initialAtEnd = false,
    this.preserveAnchorOnWindowChange = false,
    this.flingVelocityScale = kChatListFlingVelocityScale,
    this.padding = EdgeInsets.zero,
    this.highlightDuration = const Duration(milliseconds: 1500),
    this.rebuildVersion = 0,
    this.itemVersionOf,
    this.itemBlockVersionOf,
    this.itemBlockStructureVersionOf,
    this.onVisibleRangeChanged,
    this.onUserScrollStart,
    this.onUserScrollChanged,
    this.onMotionActiveChanged,
    this.itemVisibilityBuilder,
    this.itemBlockCountBuilder,
    this.itemBlockEstimateBuilder,
    this.itemBlockBuilder,
  });

  final ChatListController controller;

  final int itemCount;

  final ChatListItemBuilder itemBuilder;

  /// Stable id of an item. It is the key of the child, so a trimmed window that
  /// shifts indices keeps every message it still shows.
  final int Function(int index) itemIdBuilder;

  /// Extent assumed for an item before it is laid out.
  final double Function(int index) itemEstimateBuilder;

  /// Bump whenever indices point at different items, for example after the
  /// window was replaced or trimmed. Measurements are carried over by item id
  /// and only newly inserted items ask for an estimate.
  final int windowVersion;

  /// Maximum number of already built items kept cached on each side of the
  /// viewport. Items are never built for this range; it only delays recycling.
  final int cacheItems;

  /// How far in logical pixels already built items are kept cached on each side
  /// of the viewport. Items are never built for this range; it only delays
  /// recycling until they fall beyond the cache.
  final double cacheExtent;

  /// Starts the list on the newest item instead of the oldest.
  final bool initialAtEnd;

  /// Keeps the visible item anchored when [windowVersion] changes instead of
  /// staying glued to the newest item. Used when a page is attached at idle:
  /// the new page must not pull the viewport toward the end it was added on.
  final bool preserveAnchorOnWindowChange;

  /// Multiplier applied to the drag gesture's fling velocity before the
  /// ballistic simulation starts. Defaults to [kChatListFlingVelocityScale].
  final double flingVelocityScale;

  /// Gap around the content, inside the list so it scrolls with the items.
  ///
  /// A [Padding] around the widget would inset the viewport instead: the first
  /// and the last message would be clipped against a frame the list does not
  /// own, and the gap below the newest message would never scroll away.
  final EdgeInsets padding;

  /// Length of the highlight played on the item a jump landed on.
  final Duration highlightDuration;

  /// Bump when the items themselves changed, for example after an edit.
  ///
  /// Rebuilding this widget does not rebuild the items that are already built:
  /// a parent that rebuilds for its own reasons, like showing a scroll button,
  /// would otherwise rebuild every item in the band on that frame and stall the
  /// scroll. Items entering the band always read the current [itemBuilder].
  final int rebuildVersion;

  /// Optional per-item content version. When provided, [rebuildVersion] only
  /// asks the list to re-evaluate this callback; only items whose version
  /// changed are rebuilt, while unchanged items keep their widget.
  ///
  /// Items outside the viewport are verified when they next enter the band.
  final int Function(int index)? itemVersionOf;

  /// Optional per-block content version. When provided, only the block whose
  /// version changed is rebuilt; the other blocks of a long item stay mounted.
  final ChatListItemBlockVersionBuilder? itemBlockVersionOf;

  /// Optional version of the item's block structure (block count and ranges).
  ///
  /// When provided, meta/reaction updates that keep the block structure keep
  /// all block elements and do not ask [itemBlockCountBuilder] again.
  final ChatListItemStructureVersionBuilder? itemBlockStructureVersionOf;

  /// Called after the visible range changes, so the caller can load or trim.
  ///
  /// Runs after the frame that produced the range, never during layout.
  final void Function(int first, int last)? onVisibleRangeChanged;

  /// Called when the user touches or scrolls the list, including a gesture
  /// that interrupts a programmatic animation without moving far enough to
  /// produce an offset update.
  final VoidCallback? onUserScrollStart;

  /// Called after a user-driven drag, wheel or fling offset movement.
  ///
  /// Programmatic jumps, new-message pinning and asynchronous height
  /// corrections do not invoke this callback.
  final VoidCallback? onUserScrollChanged;

  /// Reports the start and end of an interaction or scroll animation: pointer
  /// held, dragging, ballistic coasting and programmatic positioning all count
  /// as active. Callers use it to keep window membership frozen until idle.
  final ValueChanged<bool>? onMotionActiveChanged;

  /// Optionally wraps every item with its viewport visibility.
  final ChatListItemVisibilityBuilder? itemVisibilityBuilder;

  /// Optional number of layout blocks for each item.
  ///
  /// Items default to a single block and keep using [itemBuilder] and
  /// [itemEstimateBuilder] unchanged. Multi-block items are built one block at
  /// a time through [itemBlockBuilder] so blocks outside the viewport never
  /// enter layout.
  ///
  /// This callback is only invoked when an item enters the viewport/cache band
  /// (materialization), never for the whole window during structure setup.
  final ChatListBlockCountBuilder? itemBlockCountBuilder;

  /// Optional extent estimate for one block of a multi-block item.
  ///
  /// Only queried for items whose block structure was materialized.
  final ChatListBlockEstimateBuilder? itemBlockEstimateBuilder;

  /// Builds one block of a multi-block item.
  final ChatListItemBlockBuilder? itemBlockBuilder;

  @override
  ChatListViewState createState() => ChatListViewState();
}

class ChatListViewState extends State<ChatListView>
    with TickerProviderStateMixin
    implements ChatListActivityDelegate {
  final GlobalKey _bodyKey = GlobalKey();

  final ChatHighlightNotifier _highlight = ChatHighlightNotifier();

  late ChatListActivity _activity;
  final Set<int> _heldPointers = <int>{};
  bool _dragging = false;
  bool _motionActive = false;
  bool _motionNotifyScheduled = false;

  bool get _hasMotion =>
      _heldPointers.isNotEmpty ||
      _dragging ||
      _activity is! IdleChatListActivity;

  bool get isMotionActive => _hasMotion;

  int _lastFirst = -1;
  int _lastLast = -1;

  ChatHighlightNotifier get highlight => _highlight;

  ChatListRenderObject? get renderObject =>
      _bodyKey.currentContext?.findRenderObject() as ChatListRenderObject?;

  @override
  TickerProvider get vsync => this;

  @override
  double get pixels => renderObject?.pixels ?? 0;

  @override
  double get maxScrollExtent => renderObject?.maxScrollExtent ?? 0;

  @override
  void setPixels(double value) => renderObject?.setPixels(value);

  @override
  void applyUserOffset(double delta) => renderObject?.applyUserOffset(delta);

  @override
  void pinToEnd() => renderObject?.pinToEnd();

  /// Hands the list over to [activity], disposing whatever was running.
  void beginActivity(ChatListActivity activity) {
    if (identical(activity, _activity)) return;
    final previous = _activity;
    _activity = activity;
    previous.dispose();
    _scheduleMotionNotification();
  }

  void _scheduleMotionNotification() {
    if (_motionNotifyScheduled) return;
    _motionNotifyScheduled = true;
    // Activity changes can happen while layout is finishing (for example a
    // jump starts in layout), so report once the current stack unwinds.
    scheduleMicrotask(() {
      _motionNotifyScheduled = false;
      if (!mounted) return;
      final active = _hasMotion;
      if (active == _motionActive) return;
      _motionActive = active;
      widget.onMotionActiveChanged?.call(active);
    });
  }

  @override
  void goIdle() {
    if (_activity is IdleChatListActivity) return;
    beginActivity(IdleChatListActivity(this));
  }

  @override
  void goBallistic(double velocity) {
    final render = renderObject;
    final scaledVelocity = velocity * widget.flingVelocityScale;
    if (render == null || scaledVelocity.abs() < 30) {
      goIdle();
      return;
    }
    final atOldestEdge = render.pixels <= 0.0 && scaledVelocity < 0;
    final atNewestEdge =
        render.pixels >= render.maxScrollExtent - 0.5 && scaledVelocity > 0;
    if (atOldestEdge || atNewestEdge) {
      goIdle();
      return;
    }
    beginActivity(
      BallisticChatListActivity(
        this,
        ClampingScrollSimulation(
          position: render.pixels,
          velocity: scaledVelocity,
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _activity = IdleChatListActivity(this);
    widget.controller.attachHandle(this);
  }

  @override
  void didUpdateWidget(ChatListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.detachHandle(this);
      widget.controller.attachHandle(this);
    }
    if (oldWidget.windowVersion != widget.windowVersion) {
      final render = renderObject;
      if (widget.preserveAnchorOnWindowChange) {
        render?.prepareForWindowChange(preserveAnchor: true);
      }
      if (_activity is! IdleChatListActivity) {
        // A window membership change invalidates the layout a running activity
        // was travelling over. Never let it continue into items that were not
        // in the window when the motion began.
        goIdle();
      }
    } else if (widget.itemCount == 0 && _activity is! IdleChatListActivity) {
      goIdle();
    }
  }

  @override
  void dispose() {
    _activity.dispose();
    _highlight.dispose();
    widget.controller.detachHandle(this);
    super.dispose();
  }

  void jumpTo(double pixels) {
    goIdle();
    renderObject?.jumpTo(pixels);
  }

  bool jumpToId(
    int id, {
    double fraction = 0,
    bool highlight = true,
    bool animate = true,
  }) =>
      renderObject?.jumpToId(
        id,
        fraction: fraction,
        highlight: highlight,
        animate: animate,
      ) ??
      false;

  /// Called from layout once the offset the slide starts from is laid out,
  /// together with the offset the target should end on. The slide covers one
  /// screen, so the messages in between are never built.
  void _startJump(int id, double target) {
    final render = renderObject;
    if (render == null) return;
    final from = render.pixels;
    if ((target - from).abs() < 0.5) {
      goIdle();
      render.setPixels(target);
      _handleJumpLanded(id);
      return;
    }
    beginActivity(
      DrivenChatListActivity(
        this,
        chatListJumpSimulation(from, target),
        onSettled: () => _highlight.show(id, widget.highlightDuration),
      ),
    );
  }

  void _handleJumpLanded(int id) {
    // The landing happens while the list lays out, where notifying listeners
    // that rebuild widgets is not allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _highlight.show(id, widget.highlightDuration);
    });
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    goIdle();
    widget.onUserScrollStart?.call();
    applyUserOffset(event.scrollDelta.dy);
  }

  void _handlePointerDown(PointerDownEvent event) {
    _heldPointers.add(event.pointer);
    _scheduleMotionNotification();
    goIdle();
    widget.onUserScrollStart?.call();
  }

  void _handlePointerUp(PointerUpEvent event) {
    _heldPointers.remove(event.pointer);
    _scheduleMotionNotification();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _heldPointers.remove(event.pointer);
    _scheduleMotionNotification();
  }

  void _handleDragStart(DragStartDetails details) {
    _dragging = true;
    _scheduleMotionNotification();
    goIdle();
  }

  void _handleDragUpdate(DragUpdateDetails details) =>
      applyUserOffset(-details.delta.dy);

  void _handleDragEnd(DragEndDetails details) {
    _dragging = false;
    goBallistic(-details.velocity.pixelsPerSecond.dy);
  }

  void _handleDragCancel() {
    _dragging = false;
    goIdle();
  }

  void _handleVisibleRange(int first, int last) {
    if (first == _lastFirst && last == _lastLast) return;
    _lastFirst = first;
    _lastLast = last;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final element = _bodyKey.currentContext;
      if (element is _ChatListViewElement) {
        element.updateVisibility(first, last);
      }
      widget.onVisibleRangeChanged?.call(first, last);
    });
  }

  void _handleUserScrollChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onUserScrollChanged?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ChatHighlightScope(
      notifier: _highlight,
      child: Listener(
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        onPointerSignal: _handlePointerSignal,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            VerticalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  VerticalDragGestureRecognizer
                >(() => VerticalDragGestureRecognizer(debugOwner: this), (
                  VerticalDragGestureRecognizer instance,
                ) {
                  instance
                    ..onStart = _handleDragStart
                    ..onUpdate = _handleDragUpdate
                    ..onEnd = _handleDragEnd
                    ..onCancel = _handleDragCancel;
                }),
          },
          child: _ChatListBody(
            key: _bodyKey,
            itemCount: widget.itemCount,
            windowVersion: widget.windowVersion,
            cacheItems: widget.cacheItems,
            cacheExtent: widget.cacheExtent,
            initialAtEnd: widget.initialAtEnd,
            padding: widget.padding,
            itemBuilder: widget.itemBuilder,
            itemVisibilityBuilder: widget.itemVisibilityBuilder,
            itemIdOf: widget.itemIdBuilder,
            estimateOf: widget.itemEstimateBuilder,
            rebuildVersion: widget.rebuildVersion,
            itemVersionOf: widget.itemVersionOf,
            itemBlockVersionOf: widget.itemBlockVersionOf,
            itemBlockStructureVersionOf: widget.itemBlockStructureVersionOf,
            onJumpLanded: _handleJumpLanded,
            onJumpPrepared: _startJump,
            onVisibleRangeChanged: _handleVisibleRange,
            onUserScrollChanged: _handleUserScrollChanged,
            itemBlockCountBuilder: widget.itemBlockCountBuilder,
            itemBlockEstimateBuilder: widget.itemBlockEstimateBuilder,
            itemBlockBuilder: widget.itemBlockBuilder,
          ),
        ),
      ),
    );
  }
}

class _ChatListBody extends RenderObjectWidget {
  const _ChatListBody({
    super.key,
    required this.itemCount,
    required this.windowVersion,
    required this.cacheItems,
    required this.cacheExtent,
    required this.initialAtEnd,
    required this.padding,
    required this.itemBuilder,
    this.itemVisibilityBuilder,
    required this.itemIdOf,
    required this.estimateOf,
    this.rebuildVersion = 0,
    this.itemVersionOf,
    this.itemBlockVersionOf,
    this.itemBlockStructureVersionOf,
    required this.onVisibleRangeChanged,
    this.onUserScrollChanged,
    required this.onJumpLanded,
    required this.onJumpPrepared,
    this.itemBlockCountBuilder,
    this.itemBlockEstimateBuilder,
    this.itemBlockBuilder,
  });

  final int itemCount;
  final int windowVersion;
  final int cacheItems;
  final double cacheExtent;
  final bool initialAtEnd;
  final EdgeInsets padding;
  final ChatListItemBuilder itemBuilder;
  final ChatListItemVisibilityBuilder? itemVisibilityBuilder;
  final int Function(int index) itemIdOf;
  final double Function(int index) estimateOf;
  final int rebuildVersion;
  final int Function(int index)? itemVersionOf;
  final ChatListItemBlockVersionBuilder? itemBlockVersionOf;
  final ChatListItemStructureVersionBuilder? itemBlockStructureVersionOf;
  final void Function(int first, int last) onVisibleRangeChanged;
  final VoidCallback? onUserScrollChanged;
  final void Function(int id) onJumpLanded;
  final void Function(int id, double target) onJumpPrepared;
  final ChatListBlockCountBuilder? itemBlockCountBuilder;
  final ChatListBlockEstimateBuilder? itemBlockEstimateBuilder;
  final ChatListItemBlockBuilder? itemBlockBuilder;

  @override
  RenderObjectElement createElement() => _ChatListViewElement(this);

  @override
  ChatListRenderObject createRenderObject(BuildContext context) {
    final element = context as _ChatListViewElement;
    return ChatListRenderObject(
      ensureChild: element.ensureChild,
      removeChild: element.removeChild,
      itemIdOf: itemIdOf,
      estimateOf: estimateOf,
      itemVersionOf: itemVersionOf,
      itemBlockVersionOf: itemBlockVersionOf,
      itemBlockStructureVersionOf: itemBlockStructureVersionOf,
      itemCount: itemCount,
      cacheItems: cacheItems,
      cacheExtent: cacheExtent,
      initialAtEnd: initialAtEnd,
      padding: padding,
      onVisibleRangeChanged: onVisibleRangeChanged,
      onUserScrollChanged: onUserScrollChanged,
      onJumpLanded: onJumpLanded,
      onJumpPrepared: onJumpPrepared,
      rekey: element.rekeyChildren,
      blockCountOf: itemBlockCountBuilder,
      blockEstimateOf: itemBlockEstimateBuilder,
      hasBlockBuilder: itemBlockBuilder != null,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    ChatListRenderObject renderObject,
  ) {
    renderObject
      ..itemIdOf = itemIdOf
      ..estimateOf = estimateOf
      ..itemVersionOf = itemVersionOf
      ..blockVersionOf = itemBlockVersionOf
      ..structureVersionOf = itemBlockStructureVersionOf
      ..padding = padding
      ..windowVersion = windowVersion
      ..itemCount = itemCount
      ..cacheItems = cacheItems
      ..cacheExtent = cacheExtent
      ..onJumpLanded = onJumpLanded
      ..onJumpPrepared = onJumpPrepared
      ..onUserScrollChanged = onUserScrollChanged
      ..blockCountOf = itemBlockCountBuilder
      ..blockEstimateOf = itemBlockEstimateBuilder
      ..hasBlockBuilder = itemBlockBuilder != null;
  }
}
