import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'chat_anchor_controller.dart';
import 'chat_anchor_scroll_position.dart';
import 'chat_anchor_scope.dart';
import 'chat_jump_options.dart';

/// A chat message list that can jump to any message in a fixed amount of time.
///
/// A normal `ScrollController.animateTo` has to travel every pixel between the
/// current position and the target, so jumping to a message from a week ago
/// takes seconds. This widget decouples the two concerns:
///
/// 1. the list is repositioned in a single step, however far away the target
///    is, and
/// 2. the change is shown with a transition between exactly two views: the one
///    the user was looking at and the one the target lives in.
///
/// The cost of a jump is therefore bounded by [duration], independent of the
/// distance.
///
/// ```dart
/// final controller = ChatAnchorController();
///
/// ChatAnchorView(
///   controller: controller,
///   reverse: true,
///   itemCount: messages.length,
///   itemIdBuilder: (index) => messages[index].id,
///   itemBuilder: (context, index) => MessageRow(
///     message: messages[index],
///     onTapQuote: (quotedId) =>
///         controller.jumpToMessage(quotedId),
///   ),
/// )
/// ```
class ChatAnchorView extends StatefulWidget {
  const ChatAnchorView({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    this.itemIdBuilder,
    this.itemExtentBuilder,
    this.reverse = true,
    this.padding = EdgeInsets.zero,
    this.physics,
    this.cacheExtent,
    this.transition = ChatJumpTransition.slide,
    this.duration = const Duration(milliseconds: 300),
    this.curve = Curves.easeOutCubic,
    this.alignment = 0.32,
    this.highlight = true,
    this.highlightDuration = const Duration(milliseconds: 1500),
    this.animateWhenVisible = false,
    this.estimatedItemExtent = 72,
    this.maxLocatePasses = 4,
    this.autoScrollbar = false,
    this.onJump,
  }) : assert(itemCount >= 0),
       assert(estimatedItemExtent > 0),
       assert(maxLocatePasses > 0),
       assert(alignment >= 0 && alignment <= 1);

  /// Drives jumps. The controller also owns the scroll controller attached to
  /// this list.
  final ChatAnchorController controller;

  final int itemCount;

  final Widget Function(BuildContext context, int index) itemBuilder;

  /// Maps an index to the stable id used by
  /// [ChatAnchorController.jumpToMessage] and by [ChatMessageHighlight].
  ///
  /// Called once per index when a jump resolves its target, so keep it cheap.
  final Object Function(int index)? itemIdBuilder;

  /// Optional exact main axis extent of every message.
  ///
  /// When provided the list is built with `SliverVariedExtentList`, which makes
  /// long jumps land in a single pass and keeps the scrollbar stable. When it
  /// is `null` the view estimates the extent from [estimatedItemExtent] and
  /// corrects the estimate against the laid out target.
  final ItemExtentBuilder? itemExtentBuilder;

  /// Whether index `0` is at the bottom of the viewport, as in a chat.
  final bool reverse;

  final EdgeInsets padding;

  final ScrollPhysics? physics;

  /// How much content is built beyond the viewport on both sides.
  ///
  /// A bigger value keeps the extent of a lazily built list steadier while it
  /// scrolls, which keeps a scrollbar thumb from wobbling in long lists.
  final double? cacheExtent;

  /// How the two views are blended during a jump.
  final ChatJumpTransition transition;

  /// Length of the whole jump, including the transition.
  final Duration duration;

  final Curve curve;

  /// Where the target ends up vertically: `0` is the top edge of the viewport,
  /// `1` is the bottom edge.
  final double alignment;

  /// Whether the target flashes after the jump.
  final bool highlight;

  final Duration highlightDuration;

  /// Whether the scrollbar Flutter adds on desktop platforms is kept.
  ///
  /// It defaults to `false` because that scrollbar is built inside the scroll
  /// view: a captured frame would contain it, so it would slide away with the
  /// old page. Wrap this widget in your own [Scrollbar] to get one that stays
  /// put; such a scrollbar lives outside the captured region.
  final bool autoScrollbar;

  /// Whether a transition is played when the target is already on screen.
  final bool animateWhenVisible;

  /// Fallback extent used when [itemExtentBuilder] is `null`.
  final double estimatedItemExtent;

  /// How many layout passes the view may spend locating the target when
  /// [itemExtentBuilder] is `null`.
  final int maxLocatePasses;

  /// Called with the outcome of every jump.
  final ValueChanged<ChatJumpResult>? onJump;

  @override
  State<ChatAnchorView> createState() => ChatAnchorViewState();
}

/// State of [ChatAnchorView], also the [ChatAnchorHandle] the controller talks
/// to.
class ChatAnchorViewState extends State<ChatAnchorView>
    with SingleTickerProviderStateMixin
    implements ChatAnchorHandle {
  final GlobalKey _viewportKey = GlobalKey();
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};
  final ChatHighlightNotifier _highlight = ChatHighlightNotifier();
  final ValueNotifier<bool> _jumping = ValueNotifier<bool>(false);

  late final AnimationController _transition = AnimationController(vsync: this);

  Completer<void>? _transitionCompleter;
  ui.Image? _outgoingFrame;
  ui.Image? _incomingFrame;
  bool _overlayVisible = false;
  bool _overlaySlides = false;
  bool _listHidden = false;
  double _exitDirection = -1;
  double _reportedFrom = 0;
  double _reportedTo = 0;
  double _reportedOffset = 0;
  bool _replayingScroll = false;
  Curve _activeCurve = Curves.easeOutCubic;
  Duration _activeDuration = const Duration(milliseconds: 300);
  int _generation = 0;

  @override
  bool get isAttached => mounted;

  @override
  bool get isJumping => _jumping.value;

  @override
  void initState() {
    super.initState();
    widget.controller.attachHandle(this);
    _transition.addListener(_reportScrollProgress);
  }

  @override
  void didUpdateWidget(ChatAnchorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.detachHandle(this);
      widget.controller.attachHandle(this);
    }
  }

  @override
  void dispose() {
    _generation++;
    widget.controller.detachHandle(this);
    _transition.removeListener(_reportScrollProgress);
    _transition.dispose();
    _transitionCompleter = null;
    _disposeFrames();
    _highlight.dispose();
    _jumping.dispose();
    _itemKeys.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChatHighlightScope(
      notifier: _highlight,
      child: ChatAnchorScope(
        handle: this,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // While a transition runs the list itself is not painted: the two
            // captured frames stand in for it. Leaving it visible would show the
            // live list through the gaps between messages, doubling the content.
            Opacity(
              opacity: _listHidden ? 0 : 1,
              child: RepaintBoundary(
                key: _viewportKey,
                // The scrollbar Flutter inserts for desktop platforms lives
                // inside the scroll view, which means it would end up in the
                // captured frame and slide away with it. Wrap the list in your own
                // Scrollbar instead; that one sits outside the capture.
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: widget.autoScrollbar),
                  // While the movement is being replayed, the real notifications
                  // describe the target: the whole list moves there before the
                  // transition starts. Passing them on makes a scrollbar jump to
                  // the target and back on every locate pass, and its repeated
                  // start/end pairs make the thumb flicker.
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (ScrollNotification notification) {
                      return _reportingScroll;
                    },
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (ScrollMetricsNotification notification) {
                        return _reportingScroll;
                      },
                      child: CustomScrollView(
                        controller: widget.controller.scrollController,
                        reverse: widget.reverse,
                        physics: widget.physics,
                        slivers: <Widget>[
                          SliverPadding(
                            padding: widget.padding,
                            sliver: _buildSliver(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_overlayVisible)
              Positioned.fill(child: _buildTransitionOverlay()),
          ],
        ),
      ),
    );
  }

  Widget _buildSliver() {
    final extentBuilder = widget.itemExtentBuilder;
    Widget buildItem(BuildContext context, int index) {
      return KeyedSubtree(
        key: _keyFor(index),
        child: widget.itemBuilder(context, index),
      );
    }

    if (extentBuilder != null) {
      return SliverVariedExtentList.builder(
        itemCount: widget.itemCount,
        itemBuilder: buildItem,
        itemExtentBuilder: extentBuilder,
      );
    }
    return SliverList.builder(
      itemCount: widget.itemCount,
      itemBuilder: buildItem,
    );
  }

  Widget _buildTransitionOverlay() {
    final outgoing = _outgoingFrame;
    if (outgoing == null) {
      return const SizedBox.shrink();
    }
    final incoming = _overlaySlides ? _incomingFrame : null;
    final exitDirection = _exitDirection;
    final height = _viewportHeight;

    return IgnorePointer(
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _transition,
          builder: (BuildContext context, Widget? child) {
            final progress = _activeCurve.transform(_transition.value);
            final layers = <Widget>[];
            if (incoming != null) {
              // Two pages in a strip: the new view comes in from the side the
              // target lies on while the old one leaves on the other, both
              // travelling together. Only these two surfaces take part, so the
              // animation reads as a page change and never as a scroll.
              final shift = exitDirection * height;
              layers.add(
                Transform.translate(
                  offset: Offset(0, shift * (progress - 1)),
                  child: _frameImage(incoming),
                ),
              );
              layers.add(
                Transform.translate(
                  offset: Offset(0, shift * progress),
                  child: _frameImage(outgoing),
                ),
              );
            } else {
              layers.add(
                Opacity(opacity: 1 - progress, child: _frameImage(outgoing)),
              );
            }
            return Stack(fit: StackFit.expand, children: layers);
          },
        ),
      ),
    );
  }

  Widget _frameImage(ui.Image image) {
    return RawImage(
      image: image,
      fit: BoxFit.fill,
      width: double.infinity,
      height: double.infinity,
      filterQuality: FilterQuality.medium,
    );
  }

  @override
  Future<ChatJumpResult> jumpToMessage(
    Object messageId, {
    ChatJumpOptions? options,
  }) async {
    final idBuilder = widget.itemIdBuilder;
    if (idBuilder == null) {
      throw StateError(
        'ChatAnchorView.itemIdBuilder is required to jump to a message id. '
        'Use ChatAnchorController.jumpToIndex to jump by position instead.',
      );
    }
    for (var index = 0; index < widget.itemCount; index++) {
      if (idBuilder(index) == messageId) {
        return jumpToIndex(index, options: options);
      }
    }
    final result = const ChatJumpResult.notFound();
    widget.onJump?.call(result);
    return result;
  }

  @override
  Future<ChatJumpResult> jumpToIndex(
    int index, {
    ChatJumpOptions? options,
  }) async {
    final result = await _jump(index, options ?? const ChatJumpOptions());
    widget.onJump?.call(result);
    return result;
  }

  Future<ChatJumpResult> _jump(int index, ChatJumpOptions options) async {
    if (!mounted) {
      return const ChatJumpResult.cancelled();
    }
    if (index < 0 || index >= widget.itemCount) {
      return const ChatJumpResult.notFound();
    }

    final scrollController = widget.controller.scrollController;
    if (!scrollController.hasClients) {
      await _waitFrame();
      if (!mounted || !scrollController.hasClients) {
        return const ChatJumpResult.cancelled();
      }
    }

    final transition = options.transition ?? widget.transition;
    final duration = options.duration ?? widget.duration;
    final curve = options.curve ?? widget.curve;
    final alignment = (options.alignment ?? widget.alignment)
        .clamp(0.0, 1.0)
        .toDouble();
    final wantsHighlight = options.highlight ?? widget.highlight;
    final animateVisible =
        options.animateWhenVisible ?? widget.animateWhenVisible;

    final generation = ++_generation;
    _resetTransition();

    final position = _position;
    // Cancel any ballistic scroll so the captured frame matches the offset we
    // start from.
    position.jumpTo(position.pixels);

    final startOffset = position.pixels;
    final viewport = _viewportHeight;
    final currentRect = _rectOf(index);
    final alreadyVisible =
        currentRect != null &&
        currentRect.top >= -0.5 &&
        currentRect.bottom <= viewport + 0.5;

    if (alreadyVisible && !animateVisible) {
      _playHighlight(index, wantsHighlight);
      return ChatJumpResult(
        status: ChatJumpStatus.landed,
        index: index,
        offset: startOffset,
        exact: true,
      );
    }

    _jumping.value = true;
    try {
      final animate = transition != ChatJumpTransition.none;
      if (animate) {
        final frame = await _captureFrame();
        if (!mounted || generation != _generation) {
          frame?.dispose();
          return const ChatJumpResult.cancelled();
        }
        if (frame != null) {
          _outgoingFrame = frame;
          _overlaySlides = transition == ChatJumpTransition.slide;
          _activeCurve = curve;
          _activeDuration = duration;
          _overlayVisible = true;
          _listHidden = true;
          // The locate passes below move the list; reporting the start offset
          // keeps scrollbar thumbs where the user last saw them until the
          // transition itself starts moving.
          _displayPosition?.displayPixels = startOffset;
          setState(() {});
        }
      }

      final located = await _locate(index, alignment, generation);
      if (located.cancelled || !mounted || generation != _generation) {
        return const ChatJumpResult.cancelled();
      }

      final forward = _position.pixels > startOffset;
      _exitDirection = widget.reverse
          ? (forward ? 1.0 : -1.0)
          : (forward ? -1.0 : 1.0);

      if (_overlayVisible && _overlaySlides) {
        // The list has to be painted for its pixels to be captured, so it is
        // shown again for the length of one frame.
        _listHidden = false;
        if (mounted) {
          setState(() {});
        }
        // Wait for a frame that actually paints the list at the target offset:
        // the boundary kept its previous picture while it was hidden, so
        // capturing without this frame would hand back the old page.
        await _waitFrame();
        final frame = await _captureFrame();
        if (!mounted || generation != _generation) {
          frame?.dispose();
          return const ChatJumpResult.cancelled();
        }
        _incomingFrame = frame;
        _listHidden = true;
        if (mounted) {
          setState(() {});
        }
      }

      final animated = _overlayVisible;
      if (animated) {
        _reportedFrom = startOffset;
        _reportedTo = _position.pixels;
        _reportedOffset = startOffset;
        _replayingScroll = true;
        await _playTransition();
        if (!mounted || generation != _generation) {
          return const ChatJumpResult.cancelled();
        }
        _reportScrollEnd();
        _resetTransition();
      }

      _playHighlight(index, wantsHighlight);
      return ChatJumpResult(
        status: ChatJumpStatus.landed,
        index: index,
        offset: _position.pixels,
        exact: located.exact,
        animated: animated,
      );
    } finally {
      if (generation == _generation) {
        _jumping.value = false;
      }
    }
  }

  /// Moves the list to [index] and, when the message is laid out, nudges the
  /// offset so its leading edge sits exactly at [alignment].
  Future<_Located> _locate(int index, double alignment, int generation) async {
    final position = _position;
    final viewport = _viewportHeight;
    var scale = widget.estimatedItemExtent;

    for (var pass = 0; pass < widget.maxLocatePasses; pass++) {
      if (!mounted || generation != _generation) {
        return const _Located.cancelled();
      }
      final span = _builtSpan();
      final before = position.pixels;
      _jumpTo(_estimateOffset(index, alignment, scale, viewport, span));
      await _waitFrame();
      if (!mounted || generation != _generation) {
        return const _Located.cancelled();
      }

      final rect = _rectOf(index);
      if (rect != null) {
        return _settle(index, rect, alignment, viewport, generation);
      }

      // The estimate landed outside the target. The average height of the whole
      // list is a poor guess; the messages around the target are what matters.
      final slope = span?.slope;
      if (slope != null && slope > 1) {
        scale = slope;
      }
      if ((position.pixels - before).abs() >= 0.01 || span == null) {
        continue;
      }
      // Every estimate clamps to the same offset while the target is still far
      // outside the built range, so walk towards it a screen at a time.
      final walked = index > span.lastIndex
          ? position.pixels + viewport * 0.8
          : index < span.firstIndex
          ? position.pixels - viewport * 0.8
          : null;
      if (walked == null) {
        break;
      }
      _jumpTo(walked);
      await _waitFrame();
      if (!mounted || generation != _generation) {
        return const _Located.cancelled();
      }
      final walkedRect = _rectOf(index);
      if (walkedRect != null) {
        return _settle(index, walkedRect, alignment, viewport, generation);
      }
    }

    return _Located.landed(offset: position.pixels, exact: false);
  }

  /// Nudges a laid out target until its top edge sits at [alignment].
  Future<_Located> _settle(
    int index,
    Rect rect,
    double alignment,
    double viewport,
    int generation,
  ) async {
    final position = _position;
    final want = viewport * alignment;
    final direction = widget.reverse ? -1.0 : 1.0;
    var current = rect;
    for (var fix = 0; fix < 3; fix++) {
      final delta = current.top - want;
      if (delta.abs() <= 0.5) {
        break;
      }
      final was = position.pixels;
      _jumpTo(was + direction * delta);
      await _waitFrame();
      if (!mounted || generation != _generation) {
        return const _Located.cancelled();
      }
      if (position.pixels == was) {
        break;
      }
      final again = _rectOf(index);
      if (again == null) {
        break;
      }
      current = again;
    }
    final exact = (current.top - want).abs() <= 1.0;
    return _Located.landed(offset: position.pixels, exact: exact);
  }

  /// Offset that puts [index] at [alignment] if [scale] is the average message
  /// extent and [span] describes the messages that are currently laid out.
  double _estimateOffset(
    int index,
    double alignment,
    double scale,
    double viewport,
    _Span? span,
  ) {
    final extentBuilder = widget.itemExtentBuilder;
    if (extentBuilder != null) {
      final dimensions = SliverLayoutDimensions(
        scrollOffset: _position.pixels,
        precedingScrollExtent: 0,
        viewportMainAxisExtent: viewport,
        crossAxisExtent: _listBox?.size.width ?? 0,
      );
      final startPadding = widget.reverse
          ? widget.padding.bottom
          : widget.padding.top;
      var start = startPadding;
      for (var i = 0; i < index; i++) {
        start += extentBuilder(i, dimensions) ?? widget.estimatedItemExtent;
      }
      final extent =
          extentBuilder(index, dimensions) ?? widget.estimatedItemExtent;
      return _offsetFor(start, extent, alignment, viewport);
    }

    final slope = span?.slope;
    if (span != null && slope != null && slope > 1) {
      final start = span.firstOffset + (index - span.firstIndex) * slope;
      return _offsetFor(start, slope, alignment, viewport);
    }

    final startPadding = widget.reverse
        ? widget.padding.bottom
        : widget.padding.top;
    return _offsetFor(startPadding + index * scale, scale, alignment, viewport);
  }

  /// Offset that shows a message starting at [start] and [extent] tall with its
  /// top edge at [alignment].
  double _offsetFor(
    double start,
    double extent,
    double alignment,
    double viewport,
  ) {
    final want = viewport * alignment;
    // A reversed list counts the offset from the content start, which is the
    // leading edge of the message, so its top edge sits one extent further.
    final offset = widget.reverse
        ? start + extent - viewport + want
        : start - want;
    return offset < 0 ? 0 : offset;
  }

  void _jumpTo(double offset) {
    final position = _position;
    final clamped = offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (!clamped.isFinite || (position.pixels - clamped).abs() < 0.01) {
      return;
    }
    position.jumpTo(clamped);
  }

  /// Position that can report a different offset while sliding, when the
  /// controller owns a [ChatAnchorScrollPosition].
  ChatAnchorScrollPosition? get _displayPosition {
    final position = widget.controller.scrollController.hasClients
        ? widget.controller.scrollController.position
        : null;
    return position is ChatAnchorScrollPosition ? position : null;
  }

  /// Reports the offset the transition is showing to scroll listeners.
  ///
  /// The scroll position itself is already at the target, because that is where
  /// the incoming frame was captured. Scrollbars and other listeners would
  /// otherwise jump to the target before the slide reaches it, so the movement
  /// is replayed as scroll notifications with interpolated metrics.
  void _reportScrollProgress() {
    if (!mounted || !_replayingScroll) {
      return;
    }
    final progress = _activeCurve.transform(_transition.value);
    final pixels = _reportedFrom + (_reportedTo - _reportedFrom) * progress;
    final delta = pixels - _reportedOffset;
    if (delta.abs() < 0.01) {
      return;
    }
    _reportedOffset = pixels;
    _displayPosition?.displayPixels = pixels;
    final position = _position;
    ScrollUpdateNotification(
      metrics: position.copyWith(
        pixels: pixels,
        maxScrollExtent: _smoothedMaxExtent(position),
      ),
      context: context,
      scrollDelta: delta,
    ).dispatch(context);
  }

  /// Closes the reported scroll session so scrollbars fade like after a real
  /// scroll, and so listeners end up with the exact landed offset.
  void _reportScrollEnd() {
    if (!mounted) {
      return;
    }
    _replayingScroll = false;
    _displayPosition?.displayPixels = null;
    // The swallowed metrics of the locate passes are stale by now; hand the
    // real ones over so extents a scrollbar kept are corrected.
    _displayPosition?.resetReportedMaxScrollExtent();
    final position = _position;
    ScrollEndNotification(
      metrics: position.copyWith(),
      context: context,
    ).dispatch(context);
    _dispatchMetrics();
    _reportedOffset = position.pixels;
  }

  /// Extent to report to scroll listeners, smoothed against the revisions a
  /// lazily built list makes to its own estimate.
  double _smoothedMaxExtent(ScrollPosition position) {
    final display = _displayPosition;
    if (display == null) {
      return position.maxScrollExtent;
    }
    return display.reportMaxScrollExtent(
      position.maxScrollExtent,
      position.viewportDimension,
    );
  }

  /// Hands scroll listeners metrics that agree with the reported offset.
  void _dispatchMetrics() {
    if (!mounted) {
      return;
    }
    final position = _position;
    ScrollMetricsNotification(
      metrics: position.copyWith(maxScrollExtent: _smoothedMaxExtent(position)),
      context: context,
    ).dispatch(context);
  }

  /// Whether scroll listeners are being fed a replayed offset.
  bool get _reportingScroll => _displayPosition?.displayPixels != null;

  Future<void> _playTransition() async {
    final completer = Completer<void>();
    _transitionCompleter = completer;
    _transition.duration = _activeDuration;
    unawaited(
      _transition.forward(from: 0).whenComplete(() {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }),
    );
    await completer.future;
  }

  void _resetTransition() {
    _displayPosition?.displayPixels = null;
    final completer = _transitionCompleter;
    _transitionCompleter = null;
    _transition.stop();
    _transition.value = 0;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _disposeFrames();
    if (_overlayVisible) {
      _overlayVisible = false;
      _overlaySlides = false;
      _listHidden = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<ui.Image?> _captureFrame() async {
    final boundary = _viewportKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      return null;
    }
    if (boundary.debugNeedsPaint) {
      await _waitFrame();
      if (!mounted || boundary.debugNeedsPaint) {
        return null;
      }
    }
    try {
      final ratio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1;
      return await boundary.toImage(pixelRatio: ratio);
    } catch (_) {
      // A failing rasterizer must not break the jump: fall back to no
      // transition.
      return null;
    }
  }

  void _disposeFrames() {
    final outgoing = _outgoingFrame;
    final incoming = _incomingFrame;
    _outgoingFrame = null;
    _incomingFrame = null;
    if (outgoing == null && incoming == null) {
      return;
    }
    // The images may still be painted in the frame that is being built right
    // now; release them once the frame is done.
    scheduleMicrotask(() {
      outgoing?.dispose();
      incoming?.dispose();
    });
  }

  void _playHighlight(int index, bool enabled) {
    if (!enabled) {
      return;
    }
    final idBuilder = widget.itemIdBuilder;
    if (idBuilder == null) {
      return;
    }
    _highlight.show(idBuilder(index), widget.highlightDuration);
  }

  GlobalKey _keyFor(int index) {
    final existing = _itemKeys[index];
    if (existing != null) {
      return existing;
    }
    if (_itemKeys.length >= 4096) {
      _itemKeys.removeWhere(
        (int _, GlobalKey key) => key.currentContext == null,
      );
    }
    final key = GlobalKey(debugLabel: 'chat_anchor_item_$index');
    _itemKeys[index] = key;
    return key;
  }

  Rect? _rectOf(int index) {
    final box = _listBox;
    if (box == null) {
      return null;
    }
    final context = _itemKeys[index]?.currentContext;
    if (context == null) {
      return null;
    }
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return null;
    }
    final top = renderObject.localToGlobal(Offset.zero, ancestor: box);
    return top & renderObject.size;
  }

  /// First and last messages that are currently laid out, expressed in the
  /// content coordinate system of the list.
  _Span? _builtSpan() {
    final box = _listBox;
    if (box == null) {
      return null;
    }
    final viewport = box.size.height;
    final pixels = _position.pixels;
    int? firstIndex;
    int? lastIndex;
    var firstOffset = 0.0;
    var lastOffset = 0.0;

    for (final entry in _itemKeys.entries) {
      final itemIndex = entry.key;
      if (itemIndex < 0 || itemIndex >= widget.itemCount) {
        continue;
      }
      final context = entry.value.currentContext;
      if (context == null) {
        continue;
      }
      final renderObject = context.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) {
        continue;
      }
      final top = renderObject.localToGlobal(Offset.zero, ancestor: box).dy;
      final bottom = top + renderObject.size.height;
      final contentOffset = pixels + (widget.reverse ? viewport - bottom : top);
      if (firstIndex == null || itemIndex < firstIndex) {
        firstIndex = itemIndex;
        firstOffset = contentOffset;
      }
      if (lastIndex == null || itemIndex > lastIndex) {
        lastIndex = itemIndex;
        lastOffset = contentOffset;
      }
    }

    if (firstIndex == null || lastIndex == null) {
      return null;
    }
    return _Span(
      firstIndex: firstIndex,
      firstOffset: firstOffset,
      lastIndex: lastIndex,
      lastOffset: lastOffset,
    );
  }

  RenderBox? get _listBox {
    final renderObject = _viewportKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject;
    }
    return null;
  }

  double get _viewportHeight => _listBox?.size.height ?? 0;

  ScrollPosition get _position {
    final controller = widget.controller.scrollController;
    if (!controller.hasClients) {
      throw StateError('ChatAnchorView has no scroll position yet.');
    }
    return controller.position;
  }

  /// Waits until a frame that was scheduled after this call has been laid out.
  ///
  /// `endOfFrame` can return before the frame that applies a jump, which makes
  /// the next measurement describe the previous layout.
  Future<void> _waitFrame() {
    final completer = Completer<void>();
    WidgetsBinding.instance.scheduleFrameCallback((Duration _) {
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });
    });
    return completer.future;
  }
}

class _Located {
  const _Located.landed({required this.offset, required this.exact})
    : cancelled = false;

  const _Located.cancelled() : offset = 0, exact = false, cancelled = true;

  final double offset;
  final bool exact;
  final bool cancelled;
}

/// Range of messages that are laid out, so the average extent can be measured
/// where the jump is aimed instead of across the whole list.
class _Span {
  const _Span({
    required this.firstIndex,
    required this.firstOffset,
    required this.lastIndex,
    required this.lastOffset,
  });

  final int firstIndex;
  final double firstOffset;
  final int lastIndex;
  final double lastOffset;

  /// Average extent between the two ends, or `null` when they are one message.
  double? get slope {
    if (lastIndex <= firstIndex) {
      return null;
    }
    return (lastOffset - firstOffset) / (lastIndex - firstIndex);
  }
}
