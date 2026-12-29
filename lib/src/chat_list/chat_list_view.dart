import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'chat_list_activity.dart';
import 'chat_list_extents.dart';
import '../chat_anchor_scope.dart';

/// Creates a block child and returns its render object.
typedef ChatListEnsureChild =
    RenderBox Function(
      int index,
      int block,
      int id,
      int blockCount,
      int version,
    );

/// Builds the widget of the item at [index].
typedef ChatListItemBuilder = Widget Function(BuildContext context, int index);

/// Number of layout blocks of the item at [index].
///
/// A long message can be divided into independent blocks so the list lays out
/// only the blocks that intersect the viewport instead of the whole message.
typedef ChatListBlockCountBuilder = int Function(int index);

/// Extent assumed for one block of an item before it is laid out.
typedef ChatListBlockEstimateBuilder = double Function(int index, int block);

/// Builds one block of a multi-block item.
typedef ChatListItemBlockBuilder =
    Widget Function(BuildContext context, int index, int block);

/// Wraps a built item and reports whether it is inside the viewport.
///
/// The same [ValueListenable] stays attached to the item while it is cached,
/// so pausing work for cached offscreen items does not rebuild the list.
typedef ChatListItemVisibilityBuilder =
    Widget Function(
      BuildContext context,
      int index,
      ValueListenable<bool> visible,
      Widget child,
    );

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

  /// Item content version the child was built against.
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
const double kChatListFlingVelocityScale = 0.65;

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
    this.flingVelocityScale = kChatListFlingVelocityScale,
    this.padding = EdgeInsets.zero,
    this.highlightDuration = const Duration(milliseconds: 1500),
    this.rebuildVersion = 0,
    this.itemVersionOf,
    this.onVisibleRangeChanged,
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
  /// window was replaced or trimmed. Measurements are dropped when it changes.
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

  /// Called after the visible range changes, so the caller can load or trim.
  ///
  /// Runs after the frame that produced the range, never during layout.
  final void Function(int first, int last)? onVisibleRangeChanged;

  /// Optionally wraps every item with its viewport visibility.
  final ChatListItemVisibilityBuilder? itemVisibilityBuilder;

  /// Optional number of layout blocks for each item.
  ///
  /// Items default to a single block and keep using [itemBuilder] and
  /// [itemEstimateBuilder] unchanged. Multi-block items are built one block at
  /// a time through [itemBlockBuilder] so blocks outside the viewport never
  /// enter layout.
  final ChatListBlockCountBuilder? itemBlockCountBuilder;

  /// Optional extent estimate for one block of a multi-block item.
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
    if (oldWidget.itemCount != widget.itemCount ||
        oldWidget.windowVersion != widget.windowVersion) {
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
    applyUserOffset(event.scrollDelta.dy);
  }

  void _handleDragStart(DragStartDetails details) => goIdle();

  void _handleDragUpdate(DragUpdateDetails details) =>
      applyUserOffset(-details.delta.dy);

  void _handleDragEnd(DragEndDetails details) =>
      goBallistic(-details.velocity.pixelsPerSecond.dy);

  void _handleDragCancel() => goIdle();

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

  @override
  Widget build(BuildContext context) {
    return ChatHighlightScope(
      notifier: _highlight,
      child: Listener(
        onPointerDown: (_) => goIdle(),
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
            onJumpLanded: _handleJumpLanded,
            onJumpPrepared: _startJump,
            onVisibleRangeChanged: _handleVisibleRange,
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
    required this.onVisibleRangeChanged,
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
  final void Function(int first, int last) onVisibleRangeChanged;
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
      itemCount: itemCount,
      cacheItems: cacheItems,
      cacheExtent: cacheExtent,
      initialAtEnd: initialAtEnd,
      padding: padding,
      onVisibleRangeChanged: onVisibleRangeChanged,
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
      ..padding = padding
      ..windowVersion = windowVersion
      ..itemCount = itemCount
      ..cacheItems = cacheItems
      ..cacheExtent = cacheExtent
      ..onJumpLanded = onJumpLanded
      ..onJumpPrepared = onJumpPrepared
      ..blockCountOf = itemBlockCountBuilder
      ..blockEstimateOf = itemBlockEstimateBuilder
      ..hasBlockBuilder = itemBlockBuilder != null;
  }
}

/// Inflates and drops the children the render object asks for.
///
/// A render object cannot build widgets, so the element keeps the map from
/// index to element and is driven by [ChatListRenderObject] during its layout:
/// that is the whole trick behind a list that only materialises its band.
class _ChatListViewElement extends RenderObjectElement {
  _ChatListViewElement(_ChatListBody super.widget);

  final Map<({int id, int block}), Element> _children =
      <({int id, int block}), Element>{};
  final Map<int, ValueNotifier<bool>> _visibilityById =
      <int, ValueNotifier<bool>>{};
  int _visibleFirst = -1;
  int _visibleLast = -1;

  @override
  _ChatListBody get widget => super.widget as _ChatListBody;

  @override
  ChatListRenderObject get renderObject =>
      super.renderObject as ChatListRenderObject;

  RenderBox ensureChild(
    int index,
    int block,
    int id,
    int blockCount,
    int version,
  ) {
    if (widget.itemVisibilityBuilder != null) {
      _visibilityById.putIfAbsent(
        id,
        () => ValueNotifier<bool>(
          _visibleFirst >= 0 && index >= _visibleFirst && index <= _visibleLast,
        ),
      );
    }
    final slot = (id: id, block: block);
    final existing = _children[slot];
    if (existing != null) {
      final render = existing.renderObject! as RenderBox;
      final parentData = render.parentData! as ChatListParentData;
      parentData.index = index;
      parentData.blockCount = blockCount;
      if (parentData.version != version) {
        _build(() {
          _children[slot] = updateChild(
            existing,
            _widgetFor(index, block, id, blockCount),
            slot,
          )!;
        });
        final updated = existing.renderObject! as RenderBox;
        (updated.parentData! as ChatListParentData).version = version;
      }
      return render;
    }

    late Element created;
    _build(() {
      created = updateChild(
        null,
        _widgetFor(index, block, id, blockCount),
        slot,
      )!;
    });
    _children[slot] = created;
    final render = created.renderObject! as RenderBox;
    final parentData = render.parentData! as ChatListParentData;
    parentData
      ..index = index
      ..id = id
      ..block = block
      ..blockCount = blockCount
      ..version = version;
    return render;
  }

  void removeChild(Object slot) {
    final key = slot as ({int id, int block});
    final existing = _children.remove(key);
    if (existing == null) return;
    _build(() => updateChild(existing, null, key));
    if (!_children.keys.any((entry) => entry.id == key.id)) {
      _visibilityById.remove(key.id)?.dispose();
    }
  }

  void updateVisibility(int first, int last) {
    _visibleFirst = first;
    _visibleLast = last;
    if (widget.itemVisibilityBuilder == null) return;
    for (final entry in _children.entries) {
      final slot = entry.key;
      final notifier = _visibilityById[slot.id];
      if (notifier == null) continue;
      final render = entry.value.renderObject;
      final index = render == null
          ? slot.id
          : (render.parentData! as ChatListParentData).index;
      final visible = index >= first && index <= last;
      if (notifier.value != visible) notifier.value = visible;
    }
  }

  /// Keeps the built blocks whose item is still in the window and updates
  /// their item index. Blocks removed with their item are dropped here.
  int rekeyChildren(List<int> oldIds, Map<int, int> indexById) {
    if (_children.isEmpty) return 0;
    var kept = 0;
    final slots = _children.keys.toList(growable: false);
    for (final slot in slots) {
      final next = indexById[slot.id];
      if (next == null) {
        removeChild(slot);
        continue;
      }
      final render = _children[slot]!.renderObject;
      if (render != null) {
        (render.parentData! as ChatListParentData).index = next;
      }
      kept++;
    }
    if (widget.itemVisibilityBuilder != null && _visibleFirst >= 0) {
      final first = _visibleFirst;
      final last = _visibleLast;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        updateVisibility(first, last);
      });
    }
    return kept;
  }

  Widget _widgetFor(int index, int block, int id, int blockCount) {
    // Each block is its own layer, so scrolling only moves the layers: a block
    // of text is rasterised once and reused, instead of being repainted with
    // everything else on every frame.
    final Widget child;
    final blockBuilder = widget.itemBlockBuilder;
    if (blockCount > 1 && blockBuilder != null) {
      child = blockBuilder(this, index, block);
    } else {
      child = widget.itemBuilder(this, index);
    }
    final visibilityBuilder = widget.itemVisibilityBuilder;
    final visible = _visibilityById[id];
    return _ChatListItemHost(
      key: ValueKey<Object>(blockCount > 1 ? '$id#$block' : id),
      onHeightChanged: (height) =>
          renderObject._handleBlockHeightChanged(id, block, height),
      child: RepaintBoundary(
        child: visibilityBuilder == null || visible == null
            ? child
            : visibilityBuilder(this, index, visible, child),
      ),
    );
  }

  void _build(VoidCallback callback) {
    final owner = this.owner;
    if (owner == null) {
      callback();
      return;
    }
    owner.buildScope(this, callback);
  }

  @override
  void insertRenderObjectChild(RenderBox child, Object? slot) {
    final key = slot! as ({int id, int block});
    renderObject.insert(child, after: renderObject.lastChild);
    // insert() installs the parent data, so the identity is written after it.
    final parentData = child.parentData! as ChatListParentData;
    parentData
      ..id = key.id
      ..block = key.block;
  }

  @override
  void removeRenderObjectChild(RenderBox child, Object? slot) {
    renderObject.remove(child);
  }

  @override
  void moveRenderObjectChild(
    RenderBox child,
    Object? oldSlot,
    Object? newSlot,
  ) {
    // Children never move: their slot is their item id and block index.
  }

  @override
  void update(_ChatListBody newWidget) {
    final itemsChanged = newWidget.rebuildVersion != widget.rebuildVersion;
    final oldHadBlocks = widget.itemBlockCountBuilder != null;
    final hasBlocks = newWidget.itemBlockCountBuilder != null;
    super.update(newWidget);
    if (const bool.fromEnvironment('chatListTrace')) {
      debugPrint(
        'UPD count=${newWidget.itemCount} '
        'version=${newWidget.windowVersion} '
        'items=${newWidget.rebuildVersion}',
      );
    }
    // This runs inside a build scope, where inflating or dropping children is
    // not allowed. Children outside the new window are dropped by the layout
    // that follows, which already runs inside a layout callback.
    //
    // Only a change of [rebuildVersion] rebuilds what is already built. A
    // rebuild of this widget for its own reasons would otherwise rebuild every
    // item in the band, which stalls a scroll for as long as the band is big.
    if (itemsChanged) {
      if (newWidget.itemVersionOf != null && widget.itemVersionOf != null) {
        renderObject.recheckItemVersions();
      } else {
        renderObject.rebuildChildren();
      }
      if (hasBlocks || oldHadBlocks) {
        renderObject.invalidateBlockStructure();
      }
    }
  }

  @override
  void visitChildren(ElementVisitor visitor) {
    for (final child in _children.values.toList(growable: false)) {
      visitor(child);
    }
  }

  @override
  void unmount() {
    super.unmount();
    for (final notifier in _visibilityById.values) {
      notifier.dispose();
    }
    _visibilityById.clear();
  }
}

/// Lays out the band of a [ChatListView] and nothing else.
/// Gives each item/block its own relayout boundary and reports height changes
/// back to the list so rich-text or meta updates do not dirty the whole list.
class _ChatListItemHost extends SingleChildRenderObjectWidget {
  const _ChatListItemHost({
    super.key,
    required this.onHeightChanged,
    required super.child,
  });

  final ValueChanged<double> onHeightChanged;

  @override
  _RenderChatListItemHost createRenderObject(BuildContext context) {
    return _RenderChatListItemHost(onHeightChanged);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderChatListItemHost renderObject,
  ) {
    renderObject.onHeightChanged = onHeightChanged;
  }
}

class _RenderChatListItemHost extends RenderProxyBox {
  _RenderChatListItemHost(this.onHeightChanged);

  ValueChanged<double> onHeightChanged;

  @override
  void performLayout() {
    final oldHeight = hasSize ? size.height : null;
    super.performLayout();
    if (oldHeight != null && (oldHeight - size.height).abs() > 0.05) {
      onHeightChanged(size.height);
    }
  }
}

class ChatListRenderObject extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, ChatListParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, ChatListParentData> {
  ChatListRenderObject({
    required ChatListEnsureChild ensureChild,
    required void Function(Object slot) removeChild,
    required int itemCount,
    required int cacheItems,
    required double cacheExtent,
    required this.itemIdOf,
    required this.estimateOf,
    this.itemVersionOf,
    required this.initialAtEnd,
    required EdgeInsets padding,
    required this.onVisibleRangeChanged,
    required this.onJumpLanded,
    required this.onJumpPrepared,
    this.rekey,
    this.blockCountOf,
    this.blockEstimateOf,
    this.hasBlockBuilder = false,
  }) : _ensureChild = ensureChild,
       _removeChild = removeChild,
       _itemCount = itemCount,
       _cacheItems = cacheItems,
       _cacheExtent = cacheExtent,
       _padding = padding {
    _blockExtents = ChatListExtents(
      estimateOf: _blockEstimateAtFlat,
      itemCount: 0,
    );
    _rebuildStructure(
      newIds: List<int>.generate(_itemCount, itemIdOf),
      preserve: false,
    );
    _needsExtentReset = false;
  }

  final ChatListEnsureChild _ensureChild;
  final void Function(Object slot) _removeChild;

  /// Moves the elements that survived a window change to their new index, so a
  /// page of history landing in front of the viewport costs nothing to lay out.
  final int Function(List<int> oldIds, Map<int, int> indexById)? rekey;

  int Function(int index) itemIdOf;

  /// Optional per-item content version; when null, [_rebuildVersion] is used
  /// as the version for every item.
  int Function(int index)? itemVersionOf;

  int _versionOf(int index) => itemVersionOf?.call(index) ?? _rebuildVersion;

  double Function(int index) estimateOf;

  ChatListBlockCountBuilder? blockCountOf;
  ChatListBlockEstimateBuilder? blockEstimateOf;
  bool hasBlockBuilder;

  final bool initialAtEnd;
  final void Function(int first, int last) onVisibleRangeChanged;
  void Function(int id) onJumpLanded;
  void Function(int id, double target)? onJumpPrepared;

  EdgeInsets _padding;
  EdgeInsets get padding => _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsLayout();
  }

  late final ChatListExtents _blockExtents;

  double _pixels = 0;
  double get pixels => _pixels;

  // Whether a layout pass is still owed. Set on every markNeedsLayout and
  // cleared at the end of performLayout, so a pure scroll update can tell
  // whether it is safe to move the children without running the band layout.
  bool _layoutRequested = true;
  bool _inLayout = false;

  int _reportedFirst = -1;
  int _reportedLast = -1;

  int? _pendingAlignIndex;
  double _pendingAlignFraction = 0;
  bool _pendingJumpAnimate = false;
  int? _landedId;
  // Set while the newest item should stay glued to the bottom edge: the total
  // extent is partly estimated, so it grows as items near the end are measured.
  bool _pinToEnd = false;
  bool _needsExtentReset = true;
  bool _structureDirty = false;
  int _rebuildVersion = 0;
  bool _didInitialScroll = false;
  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();
  Map<int, int> _idToIndex = const <int, int>{};

  int _itemCount;
  int get itemCount => _itemCount;
  set itemCount(int value) {
    if (value == _itemCount) return;
    _itemCount = value;
    _needsExtentReset = true;
    markNeedsLayout();
  }

  // Ids of the window the extents were built for, so measurements survive an
  // index shift instead of falling back to estimates above the viewport.
  List<int> _windowIds = const <int>[];

  /// Prefix sums of block counts per item. Item [i] owns blocks
  /// [_blockStarts[i], _blockStarts[i + 1]).
  List<int> _blockStarts = const <int>[0];

  /// Measured heights of built blocks, keyed by stable item id and block index.
  final Map<({int id, int block}), double> _blockMeasured =
      <({int id, int block}), double>{};

  /// Cached estimates for blocks, keyed by stable item id and block index.
  final Map<({int id, int block}), double> _blockEstimates =
      <({int id, int block}), double>{};

  int _cacheItems;
  int get cacheItems => _cacheItems;
  set cacheItems(int value) {
    final next = math.max(0, value);
    if (next == _cacheItems) return;
    _cacheItems = next;
    markNeedsLayout();
  }

  double _cacheExtent;
  double get cacheExtent => _cacheExtent;
  set cacheExtent(double value) {
    final next = value.isFinite ? math.max(0.0, value) : 0.0;
    if (next == _cacheExtent) return;
    _cacheExtent = next;
    markNeedsLayout();
  }

  int _windowVersion = 0;
  int get windowVersion => _windowVersion;
  set windowVersion(int value) {
    if (value == _windowVersion) return;
    _windowVersion = value;
    _needsExtentReset = true;
    markNeedsLayout();
  }

  // The padding belongs to the content, not to the viewport around it: it
  // scrolls with the items, so the first and the last message keep their gap
  // instead of being clipped by a frame drawn outside the list.
  /// Cached viewport height, readable from child relayout callbacks where
  /// accessing [RenderBox.size] is not allowed.
  double _viewportHeight = 0;

  double get maxScrollExtent =>
      math.max(0.0, _blockExtents.total + _padding.vertical - _viewportHeight);

  int? get firstVisibleIndex =>
      _reportedFirst < 0 || _itemCount == 0 ? null : _reportedFirst;

  int? get lastVisibleIndex =>
      _reportedLast < 0 || _itemCount == 0 ? null : _reportedLast;

  void rebuildChildren() {
    _rebuildVersion++;
    markNeedsLayout();
  }

  /// Re-evaluates per-item versions on the next layout without invalidating
  /// every already-built child.
  void recheckItemVersions() {
    markNeedsLayout();
  }

  /// Rechecks the block structure on the next layout. Extents are only reset if
  /// an item's block count actually changed, so ordinary item version bumps do
  /// not rebuild the block prefix sums for the whole window.
  void invalidateBlockStructure() {
    _structureDirty = true;
    markNeedsLayout();
  }

  bool _blockCountsChanged() {
    if (!hasBlockBuilder || blockCountOf == null) return false;
    if (_blockStarts.length != _itemCount + 1) return true;
    for (var i = 0; i < _itemCount; i++) {
      if (_countOfItem(i) != _blockStarts[i + 1] - _blockStarts[i]) {
        return true;
      }
    }
    return false;
  }

  int _countOfItem(int index) {
    if (!hasBlockBuilder || blockCountOf == null) return 1;
    final count = blockCountOf!(index);
    return count < 1 ? 1 : count;
  }

  double _blockEstimateAtFlat(int flat) {
    final item = _itemOfBlock(flat);
    final block = flat - _blockStarts[item];
    final key = (id: _windowIds[item], block: block);
    final cached = _blockEstimates[key];
    if (cached != null) return cached;
    final count = _blockStarts[item + 1] - _blockStarts[item];
    double value;
    if (count <= 1) {
      value = estimateOf(item);
    } else if (blockEstimateOf != null) {
      value = blockEstimateOf!(item, block);
    } else {
      value = estimateOf(item) / count;
    }
    if (!value.isFinite || value < 0) value = 0;
    _blockEstimates[key] = value;
    return value;
  }

  int _itemOfBlock(int flat) {
    final count = _blockStarts.length - 1;
    if (count <= 0) return 0;
    final totalBlocks = _blockStarts[count];
    if (flat <= 0) return 0;
    if (flat >= totalBlocks) return count - 1;
    var low = 0;
    var high = count - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_blockStarts[middle] <= flat) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  double _itemOffset(int index) => _blockExtents.offsetOf(_blockStarts[index]);

  double _itemExtent(int index) =>
      _blockExtents.offsetOf(_blockStarts[index + 1]) -
      _blockExtents.offsetOf(_blockStarts[index]);

  int _itemAtOffset(double offset) {
    if (_blockStarts.length <= 1) return 0;
    return _itemOfBlock(_blockExtents.indexAtOffset(offset));
  }

  void _rebuildStructure({required List<int> newIds, required bool preserve}) {
    final counts = List<int>.filled(_itemCount, 1);
    final starts = List<int>.filled(_itemCount + 1, 0);
    for (var i = 0; i < _itemCount; i++) {
      final count = _countOfItem(i);
      counts[i] = count;
      starts[i + 1] = starts[i] + count;
    }
    final newIndexById = <int, int>{
      for (var i = 0; i < newIds.length; i++) newIds[i]: i,
    };
    if (!preserve) {
      _blockMeasured.clear();
      _blockEstimates.clear();
    } else {
      bool keep(({int id, int block}) key) {
        final index = newIndexById[key.id];
        if (index == null) return false;
        return key.block < counts[index];
      }

      _blockMeasured.removeWhere((key, _) => !keep(key));
      _blockEstimates.removeWhere((key, _) => !keep(key));
    }
    _windowIds = newIds;
    _blockStarts = starts;
    _idToIndex = newIndexById;
    final measured = <int, double>{};
    final estimates = <int, double>{};
    for (var i = 0; i < _itemCount; i++) {
      final id = newIds[i];
      final start = starts[i];
      for (var block = 0; block < counts[i]; block++) {
        final key = (id: id, block: block);
        final m = _blockMeasured[key];
        if (m != null) measured[start + block] = m;
        final e = _blockEstimates[key];
        if (e != null) estimates[start + block] = e;
      }
    }
    _blockExtents.restore(
      starts[_itemCount],
      estimates: estimates,
      measured: measured,
    );
  }

  int? indexOfId(int id) {
    if (_idToIndex.length == _itemCount) {
      final index = _idToIndex[id];
      if (index != null || _itemCount == 0) return index;
    }
    for (var index = 0; index < _itemCount; index++) {
      if (itemIdOf(index) == id) return index;
    }
    return null;
  }

  /// Moves the content by [delta] pixels, as a drag or a wheel would.
  void applyUserOffset(double delta) {
    if (delta == 0 || _itemCount == 0) return;
    _pinToEnd = false;
    final next = (_pixels + delta).clamp(0.0, maxScrollExtent);
    if (next == _pixels) return;
    _moveTo(next);
  }

  void jumpTo(double pixels) {
    if (pixels >= maxScrollExtent - 0.5) {
      pinToEnd();
      return;
    }
    final next = pixels.clamp(0.0, maxScrollExtent);
    _pinToEnd = false;
    if (next == _pixels) return;
    _moveTo(next);
  }

  /// Glues the newest item to the bottom edge. The band is taken from the end
  /// and the offset is corrected against the total once it is measured, so
  /// nothing above it has to be.
  void pinToEnd() {
    _pinToEnd = true;
    _pixels = maxScrollExtent;
    markNeedsLayout();
  }

  /// Puts [id] inside the viewport without passing the messages in between.
  ///
  /// Animated, the content lands one screen away from the target first and
  /// slides onto it, so nothing between where the reader was and the target is
  /// ever laid out.
  bool jumpToId(
    int id, {
    double fraction = 0,
    bool highlight = true,
    bool animate = true,
  }) {
    final index = indexOfId(id);
    if (index == null) return false;
    _pendingAlignIndex = index;
    _pendingAlignFraction = fraction.clamp(0.0, 1.0);
    _pendingJumpAnimate = animate;
    _landedId = highlight && !animate ? id : null;
    _pinToEnd = false;
    // Layout measures only the band around the target and the slide start.
    markNeedsLayout();
    return true;
  }

  /// Moves the content to [value] without touching the pin, as the jump slide
  /// does.
  void setPixels(double value) {
    final next = value.clamp(0.0, maxScrollExtent);
    if ((next - _pixels).abs() < 0.01) return;
    _pinToEnd = false;
    _moveTo(next);
  }

  /// Updates the offset and only schedules a layout pass when the new viewport
  /// needs something the current children cannot provide.
  ///
  /// Once every block the viewport will show is already built and measured,
  /// scrolling only moves the paint offsets of the existing children and
  /// repaints the list. That keeps the per-frame work of a scroll down to
  /// shifting layers instead of re-entering the band layout for every pixel.
  void _moveTo(double next) {
    if (next == _pixels) return;
    final previous = _pixels;
    _pixels = next;
    if (_layoutRequested || !_canShiftChildren()) {
      markNeedsLayout();
      return;
    }
    _placeChildren();
    _reportVisibleRange();
    markNeedsSemanticsUpdate();
    markNeedsPaint();
    if (const bool.fromEnvironment('chatListTrace')) {
      debugPrint(
        'SHIFT px=${_pixels.toStringAsFixed(1)} '
        'from=${previous.toStringAsFixed(1)}',
      );
    }
  }

  void _visibleBlocks(
    int itemIndex,
    double bandTop,
    double bandBottom,
    void Function(int flat) visit,
  ) {
    final itemStart = _blockStarts[itemIndex];
    final itemEnd = _blockStarts[itemIndex + 1];
    var cursor = _blockExtents.offsetOf(itemStart);
    for (var flat = itemStart; flat < itemEnd; flat++) {
      final height = _blockExtents.extentOf(flat);
      final bottom = cursor + height;
      if (bottom > bandTop && cursor < bandBottom) {
        visit(flat);
      }
      cursor = bottom;
    }
  }

  /// Whether the viewport at the current offset is fully covered by live,
  /// measured blocks, so moving their offsets is enough to show it.
  bool _canShiftChildren() {
    if (_needsExtentReset ||
        _pendingAlignIndex != null ||
        _pinToEnd ||
        !_didInitialScroll ||
        _itemCount == 0 ||
        _landedId != null) {
      return false;
    }
    final first = _itemAtOffset(_extentTop);
    final last = _itemAtOffset(_extentTop + _viewport - 0.01);
    final bandTop = _extentTop;
    final bandBottom = _extentTop + _viewport;
    final required = <({int id, int block})>{};
    for (var item = first; item <= last; item++) {
      final id = _windowIds[item];
      _visibleBlocks(item, bandTop, bandBottom, (flat) {
        required.add((id: id, block: flat - _blockStarts[item]));
      });
    }
    if (required.isEmpty) return true;
    final found = <({int id, int block})>{};
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final slot = (id: parentData.id, block: parentData.block);
      if (parentData.index >= first &&
          parentData.index <= last &&
          parentData.blockCount ==
              _blockStarts[parentData.index + 1] -
                  _blockStarts[parentData.index] &&
          parentData.version == _versionOf(parentData.index) &&
          required.contains(slot)) {
        found.add(slot);
      }
      child = parentData.nextSibling;
    }
    return found.length == required.length;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! ChatListParentData) {
      child.parentData = ChatListParentData();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  /// Height of the viewport in content coordinates.
  double get _viewport => _viewportHeight;

  /// Top edge of the viewport in extent coordinates.
  ///
  /// Padding above the first item scrolls with the content, so the viewport
  /// starts that many pixels before the scroll offset in the extent model.
  double get _extentTop => _pixels - _padding.top;

  /// Width the items are laid out against, without the padding beside them.
  double get _contentWidth => math.max(0.0, size.width - _padding.horizontal);

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void markNeedsLayout() {
    _layoutRequested = true;
    super.markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    _viewportHeight = size.height;
    _inLayout = true;
    try {
      // Children are inflated and dropped while laying out, which the framework
      // only allows inside a layout callback.
      invokeLayoutCallback<BoxConstraints>((BoxConstraints _) => _layoutBand());
    } finally {
      _inLayout = false;
      _layoutRequested = false;
    }
  }

  /// Handles a single block changing height outside the list's own layout.
  ///
  /// The item boundary absorbed the child's markNeedsLayout, so only extents,
  /// sibling offsets and paint are updated here; other blocks are not laid out
  /// again and the band is not rebuilt.
  void _handleBlockHeightChanged(int id, int block, double height) {
    if (_inLayout || _needsExtentReset || _structureDirty) return;
    final item = _idToIndex[id];
    if (item == null || item < 0 || item >= _itemCount) return;
    if (item + 1 >= _blockStarts.length) return;
    final flat = _blockStarts[item] + block;
    if (block < 0 || flat >= _blockStarts[item + 1]) return;
    final key = (id: id, block: block);
    final previous = _blockExtents.extentOf(flat);
    if ((previous - height).abs() <= 0.05) {
      _blockMeasured[key] = height;
      return;
    }
    final anchor = _wholeIndex(_itemCount, _extentTop);
    final anchorDy = _itemOffset(anchor) - _pixels;
    _blockMeasured[key] = height;
    _blockExtents.apply(<int, double>{flat: height});
    if (_pinToEnd) {
      _pixels = maxScrollExtent;
    } else {
      _pixels = _itemOffset(anchor) - anchorDy;
    }
    _clampPixels();
    _placeChildren();
    final firstBefore = _reportedFirst;
    final lastBefore = _reportedLast;
    _reportVisibleRange();
    markNeedsPaint();
    if (_reportedFirst != firstBefore || _reportedLast != lastBefore) {
      // A height change exposed items that were never built for this band;
      // fall back to a list layout to materialise them.
      markNeedsLayout();
    }
  }

  /// First item that is not cut by the top edge at [pixels].
  ///
  /// The item at the offset is whole when its top sits on the viewport edge, so
  /// a day divider landing exactly there stays the anchor instead of being
  /// skipped in favour of the message below it.
  int _wholeIndex(int count, double pixels) {
    final first = _itemAtOffset(pixels);
    if (first >= count - 1) return math.max(0, count - 1);
    return _itemOffset(first) >= pixels - 0.01 ? first : first + 1;
  }

  ({int id, int index, double dy})? _findAnchor(
    List<int> oldIds,
    Map<int, int> indexById,
  ) {
    if (oldIds.isEmpty) return null;
    // Infer how surviving items moved between the two windows. A page of
    // history shifts every message by the same amount, while a synthetic item
    // whose id was reused at a different place (a day divider moved to the new
    // top of its day) has a different difference and must not be the anchor.
    final shifts = <int, int>{};
    for (var index = 0; index < oldIds.length; index++) {
      final next = indexById[oldIds[index]];
      if (next == null) continue;
      final shift = next - index;
      shifts[shift] = (shifts[shift] ?? 0) + 1;
    }
    if (shifts.isEmpty) return null;
    var shift = shifts.keys.first;
    var best = shifts[shift]!;
    for (final entry in shifts.entries) {
      if (entry.value > best) {
        best = entry.value;
        shift = entry.key;
      }
    }
    final top = _wholeIndex(oldIds.length, _extentTop);
    // The first whole visible item is preferred, then the items below it, so a
    // reused synthetic id on the top edge falls through to the content
    // below it and the reader keeps looking at the same messages.
    for (var index = top; index < oldIds.length; index++) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return (id: id, index: next, dy: _itemOffset(index) - _pixels);
    }
    for (var index = top - 1; index >= 0; index--) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return (id: id, index: next, dy: _itemOffset(index) - _pixels);
    }
    return null;
  }

  void _measureBlock(
    int flat,
    BoxConstraints constraints,
    Map<int, double> measured,
  ) {
    final item = _itemOfBlock(flat);
    final block = flat - _blockStarts[item];
    final id = _windowIds[item];
    final count = _blockStarts[item + 1] - _blockStarts[item];
    final child = _ensureChild(item, block, id, count, _versionOf(item));
    // The wrapper is a relayout boundary. A later relayout of one message
    // reports its new height through _handleBlockHeightChanged instead of
    // marking the whole list dirty and running the band layout again.
    child.layout(constraints, parentUsesSize: false);
    final parentData = child.parentData! as ChatListParentData;
    parentData.index = item;
    parentData.blockCount = count;
    final height = child.size.height;
    measured[flat] = height;
    _blockMeasured[(id: id, block: block)] = height;
  }

  void _measureItemBand(
    int item,
    BoxConstraints constraints,
    Map<int, double> measured,
    double bandTop,
    double bandBottom,
  ) {
    final itemStart = _blockStarts[item];
    final itemEnd = _blockStarts[item + 1];
    var cursor = _blockExtents.offsetOf(itemStart);
    for (var flat = itemStart; flat < itemEnd; flat++) {
      final height = _blockExtents.extentOf(flat);
      final bottom = cursor + height;
      if (bottom > bandTop && cursor < bandBottom) {
        _measureBlock(flat, constraints, measured);
      }
      cursor = bottom;
    }
  }

  void _layoutBand() {
    final trace = const bool.fromEnvironment('chatListTrace');
    final watch = trace ? (Stopwatch()..start()) : null;
    var laidOut = 0;
    var passes = 0;
    if (_structureDirty && !_needsExtentReset) {
      if (_blockCountsChanged()) {
        _needsExtentReset = true;
      } else {
        _structureDirty = false;
      }
    }
    if (_needsExtentReset) {
      final oldIds = _windowIds;
      final newIds = List<int>.generate(_itemCount, itemIdOf);
      final indexById = <int, int>{
        for (var index = 0; index < newIds.length; index++)
          newIds[index]: index,
      };
      // The anchor comes from the offset this frame starts with: a drag or a
      // wheel update can move it after the last layout, and the page that lands
      // has to keep the place the reader scrolled to rather than the one the
      // last layout reported.
      final anchor = _findAnchor(oldIds, indexById);
      if (_structureDirty) _blockEstimates.clear();
      _rebuildStructure(newIds: newIds, preserve: true);
      _structureDirty = false;
      _needsExtentReset = false;
      // A page of history in front of the viewport moves every item, but the
      // items themselves are the same: the blocks follow their id to the new
      // index instead of being dropped and inflated again on the frame the page
      // lands, which is the frame that used to stall while scrolling.
      final moved = rekey?.call(oldIds, indexById) ?? 0;
      if (trace) debugPrint('REKEY count=$_itemCount moved=$moved');
      // A message may have shrunk to fewer blocks (content edit or a wider
      // bubble). Drop blocks that no longer exist before offsets and extents
      // are computed for the new structure.
      var stale = firstChild;
      while (stale != null) {
        final parentData = stale.parentData! as ChatListParentData;
        final next = parentData.nextSibling;
        final index = parentData.index;
        final keep =
            index >= 0 &&
            index < _itemCount &&
            parentData.block < _blockStarts[index + 1] - _blockStarts[index];
        if (!keep) {
          _removeChild((id: parentData.id, block: parentData.block));
        }
        stale = next;
      }
      if (_pinToEnd) {
        // Stuck to the end, so the offset is not kept through the anchor: it is
        // recomputed from the extents once the tail is measured.
      } else if (anchor != null) {
        _pixels = _itemOffset(anchor.index) - anchor.dy;
      }
      if (trace) {
        debugPrint(
          'RESET count=$_itemCount anchor=${anchor?.id} dy=${anchor?.dy} '
          'px=${_pixels.toStringAsFixed(1)}',
        );
      }
      _clampPixels();
    }

    if (_itemCount == 0) {
      _removeAllChildren();
      _reportedFirst = _reportedLast = -1;
      _pendingAlignIndex = null;
      _landedId = null;
      return;
    }

    if (!_didInitialScroll) {
      _didInitialScroll = true;
      if (initialAtEnd) {
        // Pinned rather than aligned: aligning the newest item needs the exact
        // extents of everything above it, which on entry are still estimates
        // and would mean laying out the whole window for the first frame.
        _pinToEnd = true;
        _pixels = maxScrollExtent;
      }
    }

    final childConstraints = BoxConstraints.tightFor(width: _contentWidth);

    if (_pinToEnd && _pendingAlignIndex == null) {
      // Bottom-anchored: walk up from the newest block and stop once the
      // viewport is full. Only the blocks that reach into the viewport are
      // laid out; everything above stays estimated.
      final measured = <int, double>{};
      var extent = 0.0;
      var flat = _blockStarts[_itemCount] - 1;
      while (flat >= 0) {
        _measureBlock(flat, childConstraints, measured);
        extent += measured[flat]!;
        if (extent >= math.max(0.0, _viewport - _padding.bottom)) break;
        flat--;
      }
      laidOut = measured.length;
      passes = 1;
      _blockExtents.apply(measured);
      _pixels = maxScrollExtent;
    } else {
      final jumpAlign = _pendingAlignIndex;
      if (jumpAlign != null) {
        // Measure only the blocks around the target and the slide start. The
        // rest of the message and the messages in between stay estimated.
        final frameAnchor = _wholeIndex(_itemCount, _extentTop);
        final frameAnchorDy = _itemOffset(frameAnchor) - _pixels;
        final jumpMeasured = <int, double>{};
        void measureJump(int index, double low, double high) {
          _measureItemBand(index, childConstraints, jumpMeasured, low, high);
        }

        double jumpEnd() {
          final target =
              _padding.top +
              _itemOffset(jumpAlign) -
              _pendingAlignFraction * (_viewport - _itemExtent(jumpAlign));
          return target.clamp(0.0, maxScrollExtent);
        }

        double jumpStart(double end) {
          if (!_pendingJumpAnimate) return end;
          final page = _viewport > 0 ? _viewport : 1.0;
          if ((end - _pixels).abs() < page) return _pixels;
          final currentPage = (_pixels / page).floor();
          final targetPage = (end / page).floor();
          return (targetPage > currentPage ? end - _viewport : end + _viewport)
              .clamp(0.0, maxScrollExtent);
        }

        void reconcileJump() {
          _pixels = _itemOffset(frameAnchor) - frameAnchorDy;
          _clampPixels();
        }

        var target = jumpEnd();
        measureJump(
          jumpAlign,
          target - _padding.top,
          target - _padding.top + _viewport,
        );
        _blockExtents.apply(jumpMeasured);
        reconcileJump();
        var bandStart = jumpAlign;
        var bandEnd = jumpAlign;
        target = jumpEnd();
        for (var pass = 0; pass < 6; pass++) {
          final startOffset = jumpStart(target);
          final low = math.min(startOffset, target) - _padding.top;
          final high = math.max(startOffset, target) + _viewport - _padding.top;
          final wantStart = _itemAtOffset(low);
          final wantEnd = _itemAtOffset(high - 0.01);
          final nextStart = math.min(bandStart, wantStart);
          final nextEnd = math.max(bandEnd, wantEnd);
          if (nextStart == bandStart && nextEnd == bandEnd) break;
          for (var index = nextStart; index < bandStart; index++) {
            measureJump(index, low, high);
          }
          for (var index = bandEnd + 1; index <= nextEnd; index++) {
            measureJump(index, low, high);
          }
          bandStart = nextStart;
          bandEnd = nextEnd;
          _blockExtents.apply(jumpMeasured);
          reconcileJump();
          target = jumpEnd();
        }
        reconcileJump();
        target = jumpEnd();
        final animate = _pendingJumpAnimate;
        if (animate) {
          _pixels = jumpStart(target);
          _clampPixels();
        } else {
          _pixels = target;
          _clampPixels();
        }
        _pendingAlignIndex = null;
        _pendingJumpAnimate = false;
        if (animate) onJumpPrepared?.call(itemIdOf(jumpAlign), target);
      }

      // The offset is corrected against the first item that was whole on screen
      // when the frame started, at the height the model had for it then. The
      // item the viewport cuts through only shows its lower sliver, and its real
      // height is usually nothing like the guess made for it, so correcting
      // against that one leaves everything below it off by the difference the
      // moment it is measured. The correction is re-derived from the frame's own
      // starting point on every pass, never accumulated, so an estimate that is
      // hundreds of pixels off cannot walk the content away.
      final frameAnchor = _wholeIndex(_itemCount, _extentTop);
      final frameAnchorDy = _itemOffset(frameAnchor) - _pixels;
      void reconcile() {
        _pixels = _itemOffset(frameAnchor) - frameAnchorDy;
        _clampPixels();
      }

      for (var pass = 0; pass < 6; pass++) {
        passes = pass + 1;
        final first = _itemAtOffset(_extentTop);
        final last = _itemAtOffset(_extentTop + _viewport - 0.01);
        final start = first;
        var end = last;

        final measured = <int, double>{};
        final bandTop = _extentTop;
        final bandBottom = _extentTop + _viewport;
        for (var index = start; index <= end; index++) {
          _measureItemBand(
            index,
            childConstraints,
            measured,
            bandTop,
            bandBottom,
          );
        }
        laidOut = math.max(laidOut, measured.length);
        _blockExtents.apply(measured);
        // The estimates map to a guess of how far the band reaches. A message
        // that measures shorter than its estimate leaves a strip of the
        // viewport without any child, so grow the band until the measured
        // heights cover the viewport. Blocks outside the viewport stay
        // estimated and are never built here.
        var bandLast = end;
        var covered = _itemOffset(end + 1) - _extentTop;
        while (covered < _viewport && bandLast < _itemCount - 1) {
          bandLast++;
          _measureItemBand(
            bandLast,
            childConstraints,
            measured,
            _extentTop,
            _extentTop + _viewport,
          );
          _blockExtents.apply(measured);
          covered = _itemOffset(bandLast + 1) - _extentTop;
          laidOut = math.max(laidOut, measured.length);
        }
        end = bandLast;
        _extentsTrace(trace, measured);
        final before = _pixels;
        reconcile();
        if (trace && (_pixels - before).abs() >= 100) {
          debugPrint(
            'CORR pass=$pass first=$first start=$start end=$end '
            'correction=${(_pixels - before).toStringAsFixed(1)} '
            'px=${_pixels.toStringAsFixed(1)}',
          );
        }

        // Measured band still covers the viewport, so the offsets this pass
        // computed are the ones that survive. Otherwise the new offset lands on
        // items that are still estimates and the band has to be laid out again.
        final firstNow = _itemAtOffset(_extentTop);
        final lastNow = _itemAtOffset(_extentTop + _viewport - 0.01);
        if (firstNow >= start && lastNow <= end) break;
      }
    }

    // The loop can run out of passes while the estimates are still far off, and
    // the frame then has to be drawn anyway: place the children against the
    // extents as they are, so nothing is left at a stale offset.
    final visibleFirst = _itemAtOffset(_extentTop);
    final visibleLast = _itemAtOffset(_extentTop + _viewport - 0.01);
    final cache = _cacheRange(visibleFirst, visibleLast);
    _placeChildren();
    _collectGarbage(cache.first, cache.last);

    final landed = _landedId;
    if (landed != null) {
      _landedId = null;
      onJumpLanded(landed);
    }

    _reportVisibleRange();

    if (watch != null) {
      debugPrint(
        'BAND passes=$passes max=$laidOut blocks '
        'total=$_itemCount px=${_pixels.toStringAsFixed(1)} '
        'first=${_itemAtOffset(_extentTop)} '
        'ms=${watch.elapsedMicroseconds / 1000}',
      );
    }
  }

  void _extentsTrace(bool trace, Map<int, double> measured) {
    if (!trace) return;
    for (final entry in measured.entries) {
      final item = _itemOfBlock(entry.key);
      final was =
          _blockMeasured[(
            id: _windowIds[item],
            block: entry.key - _blockStarts[item],
          )];
      if (was != null && (was - entry.value).abs() >= 4) {
        debugPrint(
          'MEAS id=${_windowIds[item]} block=${entry.key - _blockStarts[item]} '
          '${was.toStringAsFixed(1)} -> ${entry.value.toStringAsFixed(1)} '
          'px=${_pixels.toStringAsFixed(1)}',
        );
      }
    }
  }

  /// Indices whose already built blocks stay cached around the viewport.
  ///
  /// Nothing is built for this range: it only lets [_collectGarbage] keep the
  /// blocks that were already built until they fall outside the cache.
  ({int first, int last}) _cacheRange(int visibleFirst, int visibleLast) {
    var first = visibleFirst;
    var above = 0.0;
    for (
      var index = visibleFirst - 1, extra = 0;
      index >= 0 && extra < _cacheItems;
      index--, extra++
    ) {
      final extent = _itemExtent(index);
      if (above + extent > _cacheExtent) break;
      above += extent;
      first = index;
    }
    var last = visibleLast;
    var below = math.max(
      0.0,
      _itemOffset(visibleLast) +
          _itemExtent(visibleLast) -
          (_extentTop + _viewport),
    );
    for (
      var index = visibleLast + 1, extra = 0;
      index < _itemCount && extra < _cacheItems;
      index++, extra++
    ) {
      final extent = _itemExtent(index);
      if (below + extent > _cacheExtent) break;
      below += extent;
      last = index;
    }
    return (first: first, last: last);
  }

  /// Writes the paint offset of every live block from the current extents.
  void _placeChildren() {
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      final flat = _blockStarts[parentData.index] + parentData.block;
      parentData.offset = Offset(
        _padding.left,
        _padding.top + _blockExtents.offsetOf(flat) - _pixels,
      );
      child = next;
    }
  }

  void _reportVisibleRange() {
    final first = _itemAtOffset(_extentTop);
    final last = _itemAtOffset(_extentTop + _viewport - 0.01);
    if (first == _reportedFirst && last == _reportedLast) return;
    _reportedFirst = first;
    _reportedLast = last;
    onVisibleRangeChanged(first, last);
  }

  bool _clampPixels() {
    final clamped = _pixels.clamp(0.0, maxScrollExtent);
    if (clamped == _pixels) return false;
    _pixels = clamped;
    return true;
  }

  void _removeAllChildren() {
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      _removeChild((id: parentData.id, block: parentData.block));
      child = next;
    }
  }

  /// Drops everything outside the band and beyond the block cache, so the
  /// element and render tree stay proportional to the viewport instead of to
  /// the window or to a long message.
  void _collectGarbage(int start, int end) {
    final keepTop = _extentTop - _cacheExtent;
    final keepBottom = _extentTop + _viewport + _cacheExtent;
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      final item = parentData.index;
      var remove = item < start || item > end;
      if (!remove) {
        final flat = _blockStarts[item] + parentData.block;
        final top = _blockExtents.offsetOf(flat);
        final bottom = top + _blockExtents.extentOf(flat);
        remove = bottom <= keepTop || top >= keepBottom;
      }
      if (remove) {
        _removeChild((id: parentData.id, block: parentData.block));
      }
      child = next;
    }
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  void detach() {
    _clipLayer.layer = null;
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (firstChild == null) {
      _clipLayer.layer = null;
      return;
    }
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (PaintingContext context, Offset offset) {
        var child = firstChild;
        while (child != null) {
          final parentData = child.parentData! as ChatListParentData;
          final top = parentData.offset.dy;
          if (top < size.height && top + child.size.height > 0) {
            context.paintChild(child, parentData.offset + offset);
          }
          child = parentData.nextSibling;
        }
      },
      clipBehavior: Clip.hardEdge,
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var child = lastChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final top = parentData.offset.dy;
      if (position.dy >= top && position.dy < top + child.size.height) {
        return result.addWithPaintOffset(
          offset: parentData.offset,
          position: position,
          hitTest: (BoxHitTestResult result, Offset transformed) =>
              child!.hitTest(result, position: transformed),
        );
      }
      child = parentData.previousSibling;
    }
    return false;
  }
}
