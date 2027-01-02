part of 'chat_list_view.dart';

/// Lays out the band of a [ChatListView] and nothing else.
///
/// Structure, extents, layout strategies and child elements live in their own
/// parts; this render object owns the viewport state, scroll offset, gestures
/// and paint tree.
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
    required int Function(int index) itemIdOf,
    required double Function(int index) estimateOf,
    int Function(int index)? itemVersionOf,
    ChatListItemBlockVersionBuilder? itemBlockVersionOf,
    ChatListItemStructureVersionBuilder? itemBlockStructureVersionOf,
    required this.initialAtEnd,
    required EdgeInsets padding,
    required this.onVisibleRangeChanged,
    this.onUserScrollChanged,
    required this.onJumpLanded,
    required this.onJumpPrepared,
    this.rekey,
    ChatListBlockCountBuilder? blockCountOf,
    ChatListBlockEstimateBuilder? blockEstimateOf,
    bool hasBlockBuilder = false,
  }) : _ensureChild = ensureChild,
       _removeChild = removeChild,
       _itemCount = itemCount,
       _cacheItems = cacheItems,
       _cacheExtent = cacheExtent,
       _padding = padding,
       _itemIdOf = itemIdOf,
       _estimateOf = estimateOf,
       _itemVersionOf = itemVersionOf,
       _itemBlockVersionOf = itemBlockVersionOf,
       _itemBlockStructureVersionOf = itemBlockStructureVersionOf,
       _blockCountOf = blockCountOf,
       _blockEstimateOf = blockEstimateOf,
       _hasBlockBuilder = hasBlockBuilder {
    _structure = ChatListStructure(
      itemIdOf: _callItemIdOf,
      estimateOf: _callEstimateOf,
      versionOf: _versionOf,
      blockVersionOf: blockVersionOf,
      structureVersionOf: structureVersionOf,
      blockCountOf: blockCountOf,
      blockEstimateOf: blockEstimateOf,
      hasBlockBuilder: hasBlockBuilder,
    );
    _structure.syncWindow(
      itemCount: _itemCount,
      pixels: _pixels,
      extentTop: _extentTop,
    );
  }

  final ChatListEnsureChild _ensureChild;
  final void Function(Object slot) _removeChild;

  /// Moves the elements that survived a window change to their new index, so a
  /// page of history landing in front of the viewport costs nothing to lay out.
  final int Function(List<int> oldIds, Map<int, int> indexById)? rekey;

  int Function(int index) _itemIdOf;
  double Function(int index) _estimateOf;
  int Function(int index)? _itemVersionOf;
  ChatListItemBlockVersionBuilder? _itemBlockVersionOf;
  ChatListItemStructureVersionBuilder? _itemBlockStructureVersionOf;

  int Function(int index) get itemIdOf => _itemIdOf;
  set itemIdOf(int Function(int index) value) {
    _itemIdOf = value;
    _syncStructureCallbacks();
  }

  double Function(int index) get estimateOf => _estimateOf;
  set estimateOf(double Function(int index) value) {
    _estimateOf = value;
    _syncStructureCallbacks();
  }

  int Function(int index)? get itemVersionOf => _itemVersionOf;
  set itemVersionOf(int Function(int index)? value) {
    _itemVersionOf = value;
    _syncStructureCallbacks();
  }

  int _versionOf(int index) => _itemVersionOf?.call(index) ?? _rebuildVersion;

  ChatListItemBlockVersionBuilder? get blockVersionOf => _itemBlockVersionOf;
  set blockVersionOf(ChatListItemBlockVersionBuilder? value) {
    _itemBlockVersionOf = value;
    _syncStructureCallbacks();
  }

  ChatListItemStructureVersionBuilder? get structureVersionOf =>
      _itemBlockStructureVersionOf;
  set structureVersionOf(ChatListItemStructureVersionBuilder? value) {
    _itemBlockStructureVersionOf = value;
    _syncStructureCallbacks();
  }

  ChatListBlockCountBuilder? get blockCountOf => _blockCountOf;
  set blockCountOf(ChatListBlockCountBuilder? value) {
    _blockCountOf = value;
    _syncStructureCallbacks();
  }

  ChatListBlockEstimateBuilder? get blockEstimateOf => _blockEstimateOf;
  set blockEstimateOf(ChatListBlockEstimateBuilder? value) {
    _blockEstimateOf = value;
    _syncStructureCallbacks();
  }

  bool get hasBlockBuilder => _hasBlockBuilder;
  set hasBlockBuilder(bool value) {
    _hasBlockBuilder = value;
    _syncStructureCallbacks();
  }

  ChatListBlockCountBuilder? _blockCountOf;
  ChatListBlockEstimateBuilder? _blockEstimateOf;
  bool _hasBlockBuilder = false;

  int _callItemIdOf(int index) => _itemIdOf(index);
  double _callEstimateOf(int index) => _estimateOf(index);

  late final ChatListStructure _structure;

  void _syncStructureCallbacks() {
    _structure
      ..itemIdOf = _callItemIdOf
      ..estimateOf = _callEstimateOf
      ..versionOf = _versionOf
      ..blockVersionOf = _itemBlockVersionOf
      ..structureVersionOf = _itemBlockStructureVersionOf
      ..blockCountOf = _blockCountOf
      ..blockEstimateOf = _blockEstimateOf
      ..hasBlockBuilder = _hasBlockBuilder;
  }

  final bool initialAtEnd;
  final void Function(int first, int last) onVisibleRangeChanged;
  VoidCallback? onUserScrollChanged;
  void Function(int id) onJumpLanded;
  void Function(int id, double target)? onJumpPrepared;

  EdgeInsets _padding;
  EdgeInsets get padding => _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsLayout();
  }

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
  bool _windowSyncPending = false;
  int _rebuildVersion = 0;
  bool _didInitialScroll = false;
  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();

  int _itemCount;
  int get itemCount => _itemCount;
  set itemCount(int value) {
    if (value == _itemCount) return;
    _itemCount = value;
    _windowSyncPending = true;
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
    _windowSyncPending = true;
    markNeedsLayout();
  }

  // The padding belongs to the content, not to the viewport around it: it
  // scrolls with the items, so the first and the last message keep their gap
  // instead of being clipped by a frame drawn outside the list.
  /// Cached viewport height, readable from child relayout callbacks where
  /// accessing [RenderBox.size] is not allowed.
  double _viewportHeight = 0;

  double get maxScrollExtent => math.max(
    0.0,
    _structure.totalExtent + _padding.vertical - _viewportHeight,
  );

  int? get firstVisibleIndex =>
      _reportedFirst < 0 || _itemCount == 0 ? null : _reportedFirst;

  int? get lastVisibleIndex =>
      _reportedLast < 0 || _itemCount == 0 ? null : _reportedLast;

  void rebuildChildren() {
    _rebuildVersion++;
    _structure.invalidateVersions();
    markNeedsLayout();
  }

  /// Re-evaluates per-item and per-block versions on the next layout without
  /// invalidating every already-built child.
  void recheckItemVersions() {
    if (_itemVersionOf == null) _rebuildVersion++;
    _structure.invalidateVersions();
    markNeedsLayout();
  }

  /// Kept for callers of the previous API: structural changes are now detected
  /// lazily for the visible band during layout.
  void invalidateBlockStructure() {
    _structure.invalidateVersions();
    markNeedsLayout();
  }

  double _itemOffset(int index) => _structure.offsetOfItem(index);

  double _itemExtent(int index) => _structure.itemExtent(index);

  int _itemAtOffset(double offset) => _structure.itemAtOffset(offset);

  int? indexOfId(int id) {
    if (_structure.itemCount == _itemCount) {
      final index = _structure.indexOfId(id);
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
    onUserScrollChanged?.call();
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

  /// Prepares an upcoming window membership change. When [preserveAnchor] is
  /// true the end pin is released first, so a page appended at an idle cache
  /// edge stays below the viewport instead of pulling it to the new end.
  void prepareForWindowChange({required bool preserveAnchor}) {
    if (preserveAnchor) _pinToEnd = false;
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
    if (_inLayout || _windowSyncPending) return;
    final item = _structure.indexOfId(id);
    if (item == null || item < 0 || item >= _itemCount) return;
    final record = _structure.recordAt(item);
    if (record == null) return;
    if (!record.materialized && block != 0) return;
    if (record.materialized && (block < 0 || block >= record.blockCount)) {
      return;
    }
    final previous = record.materialized
        ? _structure.blockExtent(item, block)
        : _structure.itemExtent(item);
    if ((previous - height).abs() <= 0.05) {
      _structure.setBlockHeight(item, block, height);
      return;
    }
    final anchor = _wholeIndex(_itemCount, _extentTop);
    final anchorDy = _itemOffset(anchor) - _pixels;
    _structure.setBlockHeight(item, block, height);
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

  /// First item that is not cut by the top edge at [extentTop].
  ///
  /// The item at the offset is whole when its top sits on the viewport edge, so
  /// a day divider landing exactly there stays the anchor instead of being
  /// skipped in favour of the message below it.
  int _wholeIndex(int count, double extentTop) {
    final first = _itemAtOffset(extentTop);
    if (first >= count - 1) return math.max(0, count - 1);
    return _itemOffset(first) >= extentTop - 0.01 ? first : first + 1;
  }

  bool _clampPixels() {
    final clamped = _pixels.clamp(0.0, maxScrollExtent);
    if (clamped == _pixels) return false;
    _pixels = clamped;
    return true;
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
