part of 'chat_list_view.dart';

/// Inflates and drops the children the render object asks for.
///
/// A render object cannot build widgets, so the element keeps the map from
/// slot to element and is driven by [ChatListRenderObject] during its layout:
/// that is the whole trick behind a list that only materialises its band.
class _ChatListViewElement extends RenderObjectElement {
  _ChatListViewElement(_ChatListBody super.widget);

  final Map<({int id, int block}), Element> _children =
      <({int id, int block}), Element>{};
  final Map<int, int> _blockRefsById = <int, int>{};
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
      if (parentData.version != version ||
          parentData.blockCount != blockCount) {
        _build(() {
          _children[slot] = updateChild(
            existing,
            _widgetFor(index, block, id, blockCount),
            slot,
          )!;
        });
        final updated = _children[slot]!.renderObject! as RenderBox;
        final updatedParentData = updated.parentData! as ChatListParentData;
        updatedParentData
          ..index = index
          ..blockCount = blockCount
          ..version = version;
        return updated;
      }
      parentData.blockCount = blockCount;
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
    _blockRefsById[id] = (_blockRefsById[id] ?? 0) + 1;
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
    final refs = (_blockRefsById[key.id] ?? 1) - 1;
    if (refs <= 0) {
      _blockRefsById.remove(key.id);
      _visibilityById.remove(key.id)?.dispose();
    } else {
      _blockRefsById[key.id] = refs;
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
      final granularVersions =
          newWidget.itemVersionOf != null ||
          newWidget.itemBlockVersionOf != null;
      if (granularVersions) {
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
    _blockRefsById.clear();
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
