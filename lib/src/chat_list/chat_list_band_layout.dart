part of 'chat_list_view.dart';

/// Band layout strategies for [ChatListRenderObject].
///
/// Normal scrolling, bottom pinning and jumps are separate strategies. Every
/// strategy walks the two-level extents directly to the intersecting items and
/// blocks; it never scans the whole window or every block of a long message.
extension _ChatListBandLayout on ChatListRenderObject {
  void _syncWindowIfNeeded(bool trace) {
    if (!_windowSyncPending) return;
    final oldIds = _structure.ids;
    final sync = _structure.syncWindow(
      itemCount: _itemCount,
      pixels: _pixels,
      extentTop: _extentTop,
    );
    _windowSyncPending = false;
    if (!sync.changed) return;
    // A page of history in front of the viewport moves every item, but the
    // items themselves are the same: the blocks follow their id to the new
    // index instead of being dropped and inflated again on the frame the page
    // lands, which is the frame that used to stall while scrolling.
    final moved = rekey?.call(sync.oldIds, sync.indexById) ?? 0;
    if (trace) debugPrint('REKEY count=$_itemCount moved=$moved');
    _dropStaleChildren();
    final anchor = sync.anchor;
    if (_pinToEnd) {
      // Stuck to the end, so the offset is not kept through the anchor: it is
      // recomputed from the extents once the tail is measured.
    } else if (anchor != null) {
      _pixels = _itemOffset(anchor.index) - anchor.dy;
    }
    if (trace) {
      debugPrint(
        'RESET count=$_itemCount anchor=${anchor?.id} dy=${anchor?.dy} '
        'px=${_pixels.toStringAsFixed(1)} old=${oldIds.length}',
      );
    }
    _clampPixels();
  }

  void _dropStaleChildren() {
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as ChatListParentData;
      final next = parentData.nextSibling;
      final record = _structure.recordAt(parentData.index);
      final keep =
          record != null &&
          record.id == parentData.id &&
          (!record.materialized || parentData.block < record.blockCount);
      if (!keep) {
        _removeChild((id: parentData.id, block: parentData.block));
      }
      child = next;
    }
  }

  void _forEachVisibleBlock(
    int item,
    double bandTop,
    double bandBottom,
    void Function(int block) visit,
  ) {
    final record = _structure.recordAt(item);
    if (record == null) return;
    final itemTop = _itemOffset(item);
    final localTop = bandTop - itemTop;
    final localBottom = bandBottom - itemTop;
    if (localBottom <= 0 || localTop >= _itemExtent(item)) return;
    if (!record.materialized || record.blockCount <= 1) {
      visit(0);
      return;
    }
    var block = _structure.blockAtOffset(item, localTop);
    final count = record.blockCount;
    while (block < count) {
      final top = _structure.blockOffset(item, block);
      if (top >= localBottom) break;
      final bottom = top + _structure.blockExtent(item, block);
      if (bottom > localTop) visit(block);
      block++;
    }
  }

  /// Whether the viewport at the current offset is fully covered by live,
  /// measured blocks, so moving their offsets is enough to show it.
  bool _canShiftChildren() {
    if (_windowSyncPending ||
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
      final record = _structure.recordAt(item);
      if (record == null || !record.materialized) return false;
      final id = record.id;
      _forEachVisibleBlock(item, bandTop, bandBottom, (block) {
        required.add((id: id, block: block));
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
          required.contains(slot)) {
        final record = _structure.recordAt(parentData.index);
        if (record != null &&
            record.materialized &&
            parentData.blockCount == record.blockCount &&
            parentData.version ==
                _structure.blockVersionAt(parentData.index, parentData.block)) {
          found.add(slot);
        }
      }
      child = parentData.nextSibling;
    }
    return found.length == required.length;
  }

  void _measureBlock(int item, int block, BoxConstraints constraints) {
    final record = _structure.recordAt(item)!;
    final id = record.id;
    final count = record.blockCount;
    final version = _structure.blockVersionAt(item, block);
    final child = _ensureChild(item, block, id, count, version);
    // The wrapper is a relayout boundary. A later relayout of one message
    // reports its new height through _handleBlockHeightChanged instead of
    // marking the whole list dirty and running the band layout again.
    child.layout(constraints, parentUsesSize: false);
    final parentData = child.parentData! as ChatListParentData;
    parentData
      ..index = item
      ..blockCount = count;
    _structure.setBlockHeight(item, block, child.size.height);
  }

  /// Measures only the blocks of [item] that intersect the given extent band.
  int _measureItemBand(
    int item,
    BoxConstraints constraints,
    double bandTop,
    double bandBottom,
  ) {
    if (item < 0 || item >= _itemCount) return 0;
    _structure.prepareItem(item);
    final record = _structure.recordAt(item)!;
    final count = record.blockCount;
    final itemTop = _itemOffset(item);
    final localTop = bandTop - itemTop;
    final localBottom = bandBottom - itemTop;
    if (localBottom <= 0 || localTop >= _itemExtent(item)) return 0;
    var measured = 0;
    if (count <= 1) {
      _measureBlock(item, 0, constraints);
      return 1;
    }
    final first = _structure.blockAtOffset(item, localTop);
    for (var block = first; block < count; block++) {
      final top = _structure.blockOffset(item, block);
      if (top >= localBottom) break;
      final bottom = top + _structure.blockExtent(item, block);
      if (bottom <= localTop) continue;
      _measureBlock(item, block, constraints);
      measured++;
    }
    return measured;
  }

  void _layoutBand() {
    final trace = const bool.fromEnvironment('chatListTrace');
    final watch = trace ? (Stopwatch()..start()) : null;
    var laidOut = 0;
    var passes = 0;
    _syncWindowIfNeeded(trace);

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
      // Bottom-anchored: walk up from the newest item and stop once the
      // viewport is full. Only the tail blocks that reach into the viewport are
      // materialized and laid out; everything above stays estimated.
      var extent = 0.0;
      final target = math.max(0.0, _viewport - _padding.bottom);
      for (var item = _itemCount - 1; item >= 0 && extent < target; item--) {
        _structure.prepareItem(item);
        final record = _structure.recordAt(item)!;
        for (var block = record.blockCount - 1; block >= 0; block--) {
          _measureBlock(item, block, childConstraints);
          extent += _structure.blockExtent(item, block);
          laidOut++;
          if (extent >= target) break;
        }
      }
      passes = 1;
      _pixels = maxScrollExtent;
    } else {
      final jumpAlign = _pendingAlignIndex;
      if (jumpAlign != null) {
        // Measure only the blocks around the target and the slide start. The
        // rest of the message and the messages in between stay estimated.
        final frameAnchor = _wholeIndex(_itemCount, _extentTop);
        final frameAnchorDy = _itemOffset(frameAnchor) - _pixels;
        int jumpMeasured = 0;
        void measureJump(int index, double low, double high) {
          jumpMeasured += _measureItemBand(index, childConstraints, low, high);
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
          reconcileJump();
          target = jumpEnd();
        }
        reconcileJump();
        target = jumpEnd();
        laidOut = math.max(laidOut, jumpMeasured);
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
        if (animate) {
          onJumpPrepared?.call(_structure.idAt(jumpAlign), target);
        }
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

        var passMeasured = 0;
        final bandTop = _extentTop;
        final bandBottom = _extentTop + _viewport;
        for (var index = start; index <= end; index++) {
          passMeasured += _measureItemBand(
            index,
            childConstraints,
            bandTop,
            bandBottom,
          );
        }
        laidOut = math.max(laidOut, passMeasured);
        // The estimates map to a guess of how far the band reaches. A message
        // that measures shorter than its estimate leaves a strip of the
        // viewport without any child, so grow the band until the measured
        // heights cover the viewport. Blocks outside the viewport stay
        // estimated and are never built here.
        var bandLast = end;
        var covered = _itemOffset(end + 1) - _extentTop;
        while (covered < _viewport && bandLast < _itemCount - 1) {
          bandLast++;
          passMeasured += _measureItemBand(
            bandLast,
            childConstraints,
            _extentTop,
            _extentTop + _viewport,
          );
          covered = _itemOffset(bandLast + 1) - _extentTop;
          laidOut = math.max(laidOut, passMeasured);
        }
        end = bandLast;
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
    onScrollOffsetChanged?.call();

    if (watch != null) {
      debugPrint(
        'BAND passes=$passes max=$laidOut blocks '
        'total=$_itemCount px=${_pixels.toStringAsFixed(1)} '
        'first=${_itemAtOffset(_extentTop)} '
        'ms=${watch.elapsedMicroseconds / 1000}',
      );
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
      final item = parentData.index;
      if (item >= 0 && item < _itemCount) {
        parentData.offset = Offset(
          _padding.left,
          _padding.top +
              _structure.offsetOfBlock(item, parentData.block) -
              _pixels,
        );
      }
      child = next;
    }
  }

  void _reportVisibleRange() {
    if (_itemCount == 0) return;
    final first = _itemAtOffset(_extentTop);
    final last = _itemAtOffset(_extentTop + _viewport - 0.01);
    if (first == _reportedFirst && last == _reportedLast) return;
    _reportedFirst = first;
    _reportedLast = last;
    onVisibleRangeChanged(first, last);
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
      final record = _structure.recordAt(item);
      var remove =
          item < start ||
          item > end ||
          record == null ||
          record.id != parentData.id ||
          (record.materialized && parentData.block >= record.blockCount);
      if (!remove) {
        final top = _structure.offsetOfBlock(item, parentData.block);
        final bottom = top + _structure.blockExtent(item, parentData.block);
        remove = bottom <= keepTop || top >= keepBottom;
      }
      if (remove) {
        _removeChild((id: parentData.id, block: parentData.block));
      }
      child = next;
    }
  }
}
