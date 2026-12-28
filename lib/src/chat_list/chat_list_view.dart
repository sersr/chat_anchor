import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'chat_list_activity.dart';
import 'chat_list_extents.dart';
import '../chat_anchor_scope.dart';

/// Creates the child at [index] and returns its render object.
typedef ChatListEnsureChild =
    RenderBox Function(int index, int id, int version);

/// Builds the widget of the item at [index].
typedef ChatListItemBuilder = Widget Function(BuildContext context, int index);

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

/// Parent data of a message: its position in the window and its paint offset.
class ChatListParentData extends ContainerBoxParentData<RenderBox> {
  int index = -1;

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
    this.padding = EdgeInsets.zero,
    this.highlightDuration = const Duration(milliseconds: 1500),
    this.rebuildVersion = 0,
    this.itemVersionOf,
    this.onVisibleRangeChanged,
    this.itemVisibilityBuilder,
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
    if (render == null || velocity.abs() < 30) {
      goIdle();
      return;
    }
    beginActivity(
      BallisticChatListActivity(
        this,
        ClampingScrollSimulation(position: render.pixels, velocity: velocity),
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

  @override
  RenderObjectElement createElement() => _ChatListViewElement(this);

  @override
  ChatListRenderObject createRenderObject(BuildContext context) {
    final element = context as _ChatListViewElement;
    return ChatListRenderObject(
      ensureChild: element.ensureChild,
      removeChild: element.removeChildAt,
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
      ..onJumpPrepared = onJumpPrepared;
  }
}

/// Inflates and drops the children the render object asks for.
///
/// A render object cannot build widgets, so the element keeps the map from
/// index to element and is driven by [ChatListRenderObject] during its layout:
/// that is the whole trick behind a list that only materialises its band.
class _ChatListViewElement extends RenderObjectElement {
  _ChatListViewElement(_ChatListBody super.widget);

  final Map<int, Element> _children = <int, Element>{};
  final Map<int, int> _childIds = <int, int>{};
  final Map<int, ValueNotifier<bool>> _visibilityById =
      <int, ValueNotifier<bool>>{};
  int _visibleFirst = -1;
  int _visibleLast = -1;

  @override
  _ChatListBody get widget => super.widget as _ChatListBody;

  @override
  ChatListRenderObject get renderObject =>
      super.renderObject as ChatListRenderObject;

  RenderBox ensureChild(int index, int id, int version) {
    if (widget.itemVisibilityBuilder != null) {
      _visibilityById.putIfAbsent(
        id,
        () => ValueNotifier<bool>(
          _visibleFirst >= 0 && index >= _visibleFirst && index <= _visibleLast,
        ),
      );
    }
    final existing = _children[index];
    if (existing != null && _childIds[index] == id) {
      final render = existing.renderObject! as RenderBox;
      final parentData = render.parentData! as ChatListParentData;
      if (parentData.version != version) {
        _build(() {
          _children[index] = updateChild(
            existing,
            _widgetFor(index, id),
            index,
          )!;
        });
        (render.parentData! as ChatListParentData).version = version;
      }
      return render;
    }

    if (existing != null) {
      removeChildAt(index);
    }

    late Element created;
    _build(() {
      created = updateChild(null, _widgetFor(index, id), index)!;
    });
    _children[index] = created;
    _childIds[index] = id;
    final render = created.renderObject! as RenderBox;
    (render.parentData! as ChatListParentData).version = version;
    return render;
  }

  void removeChildAt(int index) {
    final existing = _children.remove(index);
    final id = _childIds.remove(index);
    if (existing == null) return;
    _build(() => updateChild(existing, null, index));
    if (id != null && !_childIds.containsValue(id)) {
      _visibilityById.remove(id)?.dispose();
    }
  }

  void updateVisibility(int first, int last) {
    _visibleFirst = first;
    _visibleLast = last;
    if (widget.itemVisibilityBuilder == null) return;
    for (final entry in _children.entries) {
      final id = _childIds[entry.key];
      if (id == null) continue;
      final notifier = _visibilityById[id];
      if (notifier == null) continue;
      final visible = entry.key >= first && entry.key <= last;
      if (notifier.value != visible) notifier.value = visible;
    }
  }

  /// Carries the elements over to the index their id has in the new window.
  ///
  /// A page of history landing in front of the viewport renumbers everything,
  /// so matching by index would drop and inflate the whole band. The widgets
  /// are built for the item they came from, which is the same item at its new
  /// index, so the elements only have to be re-keyed; the ones whose item left
  /// the window go away here, where a rebuild is still allowed.
  int rekeyChildren(List<int> oldIds, Map<int, int> indexById) {
    if (oldIds.isEmpty) return 0;
    final kept = <int, Element>{};
    final keptIds = <int, int>{};
    for (final index in _children.keys.toList(growable: false)) {
      final id = _childIds[index];
      final next = id == null ? null : indexById[id];
      if (id == null || next == null) {
        removeChildAt(index);
        continue;
      }
      kept[next] = _children[index]!;
      keptIds[next] = id;
    }
    _children
      ..clear()
      ..addAll(kept);
    _childIds
      ..clear()
      ..addAll(keptIds);
    for (final entry in _children.entries) {
      final render = entry.value.renderObject;
      if (render != null) {
        (render.parentData! as ChatListParentData).index = entry.key;
      }
    }
    if (widget.itemVisibilityBuilder != null && _visibleFirst >= 0) {
      final first = _visibleFirst;
      final last = _visibleLast;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        updateVisibility(first, last);
      });
    }
    return kept.length;
  }

  Widget _widgetFor(int index, int id) {
    // Each item is its own layer, so scrolling only moves the layers: a bubble
    // of text is rasterised once and reused, instead of being repainted with
    // everything else on every frame.
    final child = widget.itemBuilder(this, index);
    final visibilityBuilder = widget.itemVisibilityBuilder;
    final visible = _visibilityById[id];
    return RepaintBoundary(
      key: ValueKey<int>(id),
      child: visibilityBuilder == null || visible == null
          ? child
          : visibilityBuilder(this, index, visible, child),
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

  RenderBox? _siblingBefore(int index) {
    var child = renderObject.firstChild;
    RenderBox? after;
    var best = -1;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      if (parentData.index < index && parentData.index > best) {
        best = parentData.index;
        after = child;
      }
      child = parentData.nextSibling;
    }
    return after;
  }

  @override
  void insertRenderObjectChild(RenderBox child, Object? slot) {
    final index = slot! as int;
    renderObject.insert(child, after: _siblingBefore(index));
    // insert() installs the parent data, so the index is written after it.
    (child.parentData! as ChatListParentData).index = index;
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
    // Children never move: their slot is their index in the window.
  }

  @override
  void update(_ChatListBody newWidget) {
    final itemsChanged = newWidget.rebuildVersion != widget.rebuildVersion;
    super.update(newWidget);
    if (const bool.fromEnvironment('chatListTrace')) {
      debugPrint(
        'UPD count=${newWidget.itemCount} '
        'version=${newWidget.windowVersion} '
        'items=${newWidget.rebuildVersion}',
      );
    }
    // This runs inside a build scope, where inflating or dropping children is
    // not allowed. Children outside the new count are dropped by the layout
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
class ChatListRenderObject extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, ChatListParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, ChatListParentData> {
  ChatListRenderObject({
    required ChatListEnsureChild ensureChild,
    required void Function(int index) removeChild,
    required int itemCount,
    required int cacheItems,
    required double cacheExtent,
    required this.itemIdOf,
    required double Function(int index) estimateOf,
    this.itemVersionOf,
    required this.initialAtEnd,
    required EdgeInsets padding,
    required this.onVisibleRangeChanged,
    required this.onJumpLanded,
    required this.onJumpPrepared,
    this.rekey,
  }) : _ensureChild = ensureChild,
       _removeChild = removeChild,
       _itemCount = itemCount,
       _cacheItems = cacheItems,
       _cacheExtent = cacheExtent,
       _padding = padding,
       _estimateOf = estimateOf,
       _extents = ChatListExtents(estimateOf: estimateOf, itemCount: itemCount);

  final ChatListEnsureChild _ensureChild;
  final void Function(int index) _removeChild;

  /// Moves the elements that survived a window change to their new index, so a
  /// page of history landing in front of the viewport costs nothing to lay out.
  final int Function(List<int> oldIds, Map<int, int> indexById)? rekey;

  int Function(int index) itemIdOf;

  /// Optional per-item content version; when null, [_rebuildVersion] is used
  /// as the version for every item.
  int Function(int index)? itemVersionOf;

  int _versionOf(int index) => itemVersionOf?.call(index) ?? _rebuildVersion;

  double Function(int index) _estimateOf;
  double Function(int index) get estimateOf => _estimateOf;
  set estimateOf(double Function(int index) value) {
    _estimateOf = value;
    _extents.estimateOf = value;
  }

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

  final ChatListExtents _extents;

  double _pixels = 0;
  double get pixels => _pixels;

  // Whether a layout pass is still owed. Set on every markNeedsLayout and
  // cleared at the end of performLayout, so a pure scroll update can tell
  // whether it is safe to move the children without running the band layout.
  bool _layoutRequested = true;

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
  int _rebuildVersion = 0;
  bool _didInitialScroll = false;
  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();
  Map<int, int> _idToIndex = const <int, int>{};

  int _itemCount;
  int get itemCount => _itemCount;

  // Ids of the window the extents were built for, so measurements survive an
  // index shift instead of falling back to estimates above the viewport.
  List<int> _windowIds = const <int>[];
  set itemCount(int value) {
    if (value == _itemCount) return;
    _itemCount = value;
    _needsExtentReset = true;
    markNeedsLayout();
  }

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
  double get maxScrollExtent => math.max(
    0.0,
    _extents.total + _padding.vertical - (hasSize ? size.height : 0.0),
  );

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
  /// Once every item the viewport will show is already built and measured,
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

  /// Whether the viewport at the current offset is fully covered by live,
  /// measured children, so moving their offsets is enough to show it.
  bool _canShiftChildren() {
    if (_needsExtentReset ||
        _pendingAlignIndex != null ||
        _pinToEnd ||
        !_didInitialScroll ||
        _itemCount == 0 ||
        _landedId != null) {
      return false;
    }
    final first = _extents.indexAtOffset(_extentTop);
    final last = _extents.indexAtOffset(_extentTop + _viewport - 0.01);
    final expected = last - first + 1;
    var live = 0;
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      if (parentData.index >= first &&
          parentData.index <= last &&
          parentData.version == _versionOf(parentData.index)) {
        live++;
      }
      child = parentData.nextSibling;
    }
    return live == expected;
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
  double get _viewport => size.height;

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
    // Children are inflated and dropped while laying out, which the framework
    // only allows inside a layout callback.
    invokeLayoutCallback<BoxConstraints>((BoxConstraints _) => _layoutBand());
    _layoutRequested = false;
  }

  /// Rebuilds the extent model for [count] items, carrying the measurements of
  /// the items that are still in the window.
  void _remapExtents(int count) {
    final heights = <int, double>{};
    final estimates = <int, double>{};
    final oldCount = math.min(_extents.itemCount, _windowIds.length);
    for (var index = 0; index < oldCount; index++) {
      final id = _windowIds[index];
      final height = _extents.measuredOf(index);
      if (height != null) heights[id] = height;
      final estimate = _extents.cachedEstimateOf(index);
      if (estimate != null) estimates[id] = estimate;
    }
    final restoredHeights = <int, double>{};
    final restoredEstimates = <int, double>{};
    for (var index = 0; index < count; index++) {
      final id = itemIdOf(index);
      final height = heights[id];
      if (height != null) restoredHeights[index] = height;
      final estimate = estimates[id];
      if (estimate != null) restoredEstimates[index] = estimate;
    }
    _extents.restore(
      count,
      estimates: restoredEstimates,
      measured: restoredHeights,
    );
  }

  /// Index of every item of the window, for the elements that have to follow
  /// their id to a new position.
  Map<int, int> _indexById() {
    return <int, int>{
      for (var index = 0; index < _itemCount; index++) itemIdOf(index): index,
    };
  }

  /// First item that is not cut by the top edge at [pixels].
  ///
  /// The item at the offset is whole when its top sits on the viewport edge, so
  /// a day divider landing exactly there stays the anchor instead of being
  /// skipped in favour of the message below it.
  int _wholeIndex(int count, double pixels) {
    final first = _extents.indexAtOffset(pixels);
    if (first >= count - 1) return math.max(0, count - 1);
    return _extents.offsetOf(first) >= pixels - 0.01 ? first : first + 1;
  }

  ({int id, int index, double dy})? _findAnchor(
    int oldCount,
    List<int> oldIds,
    Map<int, int> indexById,
  ) {
    if (oldCount == 0) return null;
    // Infer how surviving items moved between the two windows. A page of
    // history shifts every message by the same amount, while a synthetic item
    // whose id was reused at a different place (a day divider moved to the new
    // top of its day) has a different difference and must not be the anchor.
    final shifts = <int, int>{};
    for (var index = 0; index < oldCount; index++) {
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
    final top = _wholeIndex(oldCount, _extentTop);
    // The first whole visible item is preferred, then the items below it, so
    // a reused synthetic id on the top edge falls through to the content
    // below it and the reader keeps looking at the same messages.
    for (var index = top; index < oldCount; index++) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return (id: id, index: next, dy: _extents.offsetOf(index) - _pixels);
    }
    for (var index = top - 1; index >= 0; index--) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return (id: id, index: next, dy: _extents.offsetOf(index) - _pixels);
    }
    return null;
  }

  void _layoutBand() {
    final trace = const bool.fromEnvironment('chatListTrace');
    final watch = trace ? (Stopwatch()..start()) : null;
    var laidOut = 0;
    var passes = 0;
    if (_needsExtentReset) {
      final oldIds = _windowIds;
      final oldCount = math.min(_extents.itemCount, oldIds.length);
      final indexById = _indexById();
      // The anchor comes from the offset this frame starts with: a drag or a
      // wheel update can move it after the last layout, and the page that lands
      // has to keep the place the reader scrolled to rather than the one the
      // last layout reported.
      final anchor = _findAnchor(oldCount, oldIds, indexById);
      _remapExtents(_itemCount);
      _windowIds = List<int>.generate(_itemCount, itemIdOf);
      _idToIndex = <int, int>{
        for (var index = 0; index < _itemCount; index++)
          _windowIds[index]: index,
      };
      _needsExtentReset = false;
      // A page of history in front of the viewport moves every item, but the
      // items themselves are the same: the elements follow their id to the new
      // index instead of being dropped and inflated again on the frame the page
      // lands, which is the frame that used to stall while scrolling.
      final moved = rekey?.call(oldIds, indexById) ?? 0;
      if (trace) debugPrint('REKEY count=$_itemCount moved=$moved');
      if (_pinToEnd) {
        // Stuck to the end, so the offset is not kept through the anchor: it is
        // recomputed from the extents once the tail is measured.
      } else if (anchor != null) {
        _pixels = _extents.offsetOf(anchor.index) - anchor.dy;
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

    var start = 0;
    var end = 0;
    if (_pinToEnd && _pendingAlignIndex == null) {
      // Bottom-anchored: walk up from the newest item and stop once the viewport
      // is full. Starting from the pixels instead would start from a total made
      // of estimates and crawl towards the end one item per pass, which is both
      // slow and never quite lands on the bottom edge.
      final measured = <int, double>{};
      var extent = 0.0;
      var index = _itemCount - 1;
      while (index >= 0) {
        final child = _ensureChild(index, itemIdOf(index), _versionOf(index));
        child.layout(childConstraints, parentUsesSize: true);
        (child.parentData! as ChatListParentData).index = index;
        final height = child.size.height;
        measured[index] = height;
        extent += height;
        start = index;
        if (extent >= math.max(0.0, _viewport - _padding.bottom)) break;
        index--;
      }
      end = _itemCount - 1;
      laidOut = measured.length;
      passes = 1;
      _extents.apply(measured);
      _pixels = maxScrollExtent;
    } else {
      final jumpAlign = _pendingAlignIndex;
      if (jumpAlign != null) {
        // Measure only the band around the target that the landing viewport
        // and the one-screen slide can show. Measuring the whole prefix here
        // lays out every message in the window and freezes the frame before
        // the slide even starts.
        final frameAnchor = _wholeIndex(_itemCount, _extentTop);
        final frameAnchorDy = _extents.offsetOf(frameAnchor) - _pixels;
        final jumpMeasured = <int, double>{};
        void measureJump(int index) {
          final child = _ensureChild(index, itemIdOf(index), _versionOf(index));
          child.layout(childConstraints, parentUsesSize: true);
          (child.parentData! as ChatListParentData).index = index;
          jumpMeasured[index] = child.size.height;
        }

        double jumpEnd() {
          final target =
              _padding.top +
              _extents.offsetOf(jumpAlign) -
              _pendingAlignFraction *
                  (_viewport - _extents.extentOf(jumpAlign));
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
          _pixels = _extents.offsetOf(frameAnchor) - frameAnchorDy;
          _clampPixels();
        }

        measureJump(jumpAlign);
        _extents.apply(jumpMeasured);
        reconcileJump();
        var bandStart = jumpAlign;
        var bandEnd = jumpAlign;
        var target = jumpEnd();
        for (var pass = 0; pass < 6; pass++) {
          final startOffset = jumpStart(target);
          final low = math.min(startOffset, target) - _padding.top;
          final high = math.max(startOffset, target) + _viewport - _padding.top;
          final wantStart = _extents.indexAtOffset(low);
          final wantEnd = _extents.indexAtOffset(high - 0.01);
          final nextStart = math.min(bandStart, wantStart);
          final nextEnd = math.max(bandEnd, wantEnd);
          if (nextStart == bandStart && nextEnd == bandEnd) break;
          for (var index = nextStart; index < bandStart; index++) {
            measureJump(index);
          }
          for (var index = bandEnd + 1; index <= nextEnd; index++) {
            measureJump(index);
          }
          bandStart = nextStart;
          bandEnd = nextEnd;
          _extents.apply(jumpMeasured);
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
      final frameAnchorDy = _extents.offsetOf(frameAnchor) - _pixels;
      void reconcile() {
        _pixels = _extents.offsetOf(frameAnchor) - frameAnchorDy;
        _clampPixels();
      }

      for (var pass = 0; pass < 6; pass++) {
        passes = pass + 1;
        final first = _extents.indexAtOffset(_extentTop);
        final last = _extents.indexAtOffset(_extentTop + _viewport - 0.01);

        start = first;
        end = last;

        final measured = <int, double>{};
        void measure(int index) {
          final child = _ensureChild(index, itemIdOf(index), _versionOf(index));
          child.layout(childConstraints, parentUsesSize: true);
          (child.parentData! as ChatListParentData).index = index;
          measured[index] = child.size.height;
        }

        for (var index = start; index <= end; index++) {
          measure(index);
        }
        // The index the estimates map to only guesses how far the band reaches.
        // A message that measures shorter than its estimate leaves a strip of
        // the viewport without any child, and that strip blinking out and
        // filling in over the following frames is what reads as a flash while
        // scrolling, so the band is grown until the measured heights cover the
        // viewport. The reach is counted from [first], whose top is where the
        // viewport starts, because the offsets of the items above it are still
        // estimates.
        var heights = 0.0;
        for (var index = first; index <= end; index++) {
          heights += measured[index]!;
        }
        var covered = _extents.offsetOf(first) - _extentTop + heights;
        while (covered < _viewport && end < _itemCount - 1) {
          end++;
          measure(end);
          covered += measured[end]!;
        }
        laidOut = math.max(laidOut, measured.length);
        if (trace) {
          for (final entry in measured.entries) {
            final was = _extents.measuredOf(entry.key);
            if (was != null && (was - entry.value).abs() >= 4) {
              debugPrint(
                "MEAS id=${itemIdOf(entry.key)} ${was.toStringAsFixed(1)} -> "
                "${entry.value.toStringAsFixed(1)} px=${_pixels.toStringAsFixed(1)}",
              );
            }
          }
        }
        _extents.apply(measured);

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
        final firstNow = _extents.indexAtOffset(_extentTop);
        final lastNow = _extents.indexAtOffset(_extentTop + _viewport - 0.01);
        if (firstNow >= start && lastNow <= end) break;
      }
    }

    // The loop can run out of passes while the estimates are still far off, and
    // the frame then has to be drawn anyway: place the children against the
    // extents as they are, so nothing is left at a stale offset.
    final visibleFirst = _extents.indexAtOffset(_extentTop);
    final visibleLast = _extents.indexAtOffset(_extentTop + _viewport - 0.01);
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
        'BAND passes=$passes max=$laidOut items '
        'total=$_itemCount px=${_pixels.toStringAsFixed(1)} '
        'first=${_extents.indexAtOffset(_extentTop)} '
        'ms=${watch.elapsedMicroseconds / 1000}',
      );
    }
  }

  /// Indices whose already built children stay cached around the viewport.
  ///
  /// Nothing is built for this range: it only lets [_collectGarbage] keep the
  /// children that were already built until they fall outside the cache.
  ({int first, int last}) _cacheRange(int visibleFirst, int visibleLast) {
    var first = visibleFirst;
    var above = 0.0;
    for (
      var index = visibleFirst - 1, extra = 0;
      index >= 0 && extra < _cacheItems;
      index--, extra++
    ) {
      final extent = _extents.extentOf(index);
      if (above + extent > _cacheExtent) break;
      above += extent;
      first = index;
    }
    var last = visibleLast;
    var below = math.max(
      0.0,
      _extents.offsetOf(visibleLast) +
          _extents.extentOf(visibleLast) -
          (_extentTop + _viewport),
    );
    for (
      var index = visibleLast + 1, extra = 0;
      index < _itemCount && extra < _cacheItems;
      index++, extra++
    ) {
      final extent = _extents.extentOf(index);
      if (below + extent > _cacheExtent) break;
      below += extent;
      last = index;
    }
    return (first: first, last: last);
  }

  /// Writes the paint offset of every live child from the current extents.
  void _placeChildren() {
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      parentData.offset = Offset(
        _padding.left,
        _padding.top + _extents.offsetOf(parentData.index) - _pixels,
      );
      child = next;
    }
  }

  void _reportVisibleRange() {
    final first = _extents.indexAtOffset(_extentTop);
    final last = _extents.indexAtOffset(_extentTop + _viewport - 0.01);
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
      final next = (child.parentData! as ChatListParentData).nextSibling;
      _removeChild((child.parentData! as ChatListParentData).index);
      child = next;
    }
  }

  /// Drops everything outside the band, so the element and render tree stay
  /// proportional to the viewport instead of to the window.
  void _collectGarbage(int start, int end) {
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      if (parentData.index < start || parentData.index > end) {
        _removeChild(parentData.index);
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
