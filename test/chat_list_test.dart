import 'package:chat_anchor/chat_anchor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.controller,
    required this.ids,
    required this.built,
    this.version = 0,
    this.cacheItems = 8,
    this.cacheExtent = 500,
    this.initialAtEnd = false,
    this.preserveAnchorOnWindowChange = false,
    this.rebuildVersion = 0,
    this.estimate = 50,
    this.itemHeight = 50,
    this.onItemBuild,
    this.onMotionActiveChanged,
  });

  final ChatListController controller;
  final List<int> ids;
  final List<int> built;
  final int version;
  final int cacheItems;
  final double cacheExtent;
  final bool initialAtEnd;
  final bool preserveAnchorOnWindowChange;
  final int rebuildVersion;
  final double estimate;
  final double itemHeight;
  final void Function()? onItemBuild;
  final ValueChanged<bool>? onMotionActiveChanged;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  /// Rebuilds the page the way a counter or a scroll button would.
  void touch() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final ids = widget.ids;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 200,
          height: 400,
          child: ChatListView(
            controller: widget.controller,
            itemCount: ids.length,
            windowVersion: widget.version,
            cacheItems: widget.cacheItems,
            cacheExtent: widget.cacheExtent,
            initialAtEnd: widget.initialAtEnd,
            preserveAnchorOnWindowChange: widget.preserveAnchorOnWindowChange,
            itemIdBuilder: (index) => ids[index],
            itemEstimateBuilder: (index) => widget.estimate,
            rebuildVersion: widget.rebuildVersion,
            onMotionActiveChanged: widget.onMotionActiveChanged,
            itemBuilder: (context, index) {
              final id = ids[index];
              widget.built.add(id);
              widget.onItemBuild?.call();
              return SizedBox(
                height: widget.itemHeight,
                child: Text('$id', textDirection: TextDirection.ltr),
              );
            },
          ),
        ),
      ),
    );
  }
}

Widget _app({
  required ChatListController controller,
  required List<int> ids,
  required List<int> built,
  int version = 0,
  bool initialAtEnd = false,
  bool preserveAnchorOnWindowChange = false,
  ValueChanged<bool>? onMotionActiveChanged,
}) {
  return _Host(
    controller: controller,
    ids: ids,
    built: built,
    version: version,
    initialAtEnd: initialAtEnd,
    preserveAnchorOnWindowChange: preserveAnchorOnWindowChange,
    onMotionActiveChanged: onMotionActiveChanged,
  );
}

void main() {
  group('ChatListWindow', () {
    ChatListWindow<int> window({int maxItems = 100, int trimBatch = 40}) {
      return ChatListWindow<int>(
        idOf: (id) => id,
        compareOf: (a, b) => a.compareTo(b),
        extentOf: (id) => 10,
        maxItems: maxItems,
        trimBatch: trimBatch,
        keepItems: 5,
      );
    }

    test('merges without duplicates and keeps the order', () {
      final w = window()..merge([5, 6, 7]);
      expect(w.merge([4, 6, 8]), isTrue);
      expect(w.items, [4, 5, 6, 7, 8]);
      expect(w.merge([5, 6]), isFalse);
      expect(w.olderBoundaryId, 4);
      expect(w.newerBoundaryId, 8);
    });

    test('trims the end far from the viewport and keeps both boundaries', () {
      final w = window(maxItems: 60)..merge(List<int>.generate(100, (i) => i));
      // Looking at the newest end: the older end is the far one.
      expect(w.trim(firstVisible: 90, lastVisible: 99), isTrue);
      expect(w.length, 60);
      expect(w.items.first, 40);
      expect(w.items.last, 99);
      expect(w.hasOlder, isTrue);
      expect(w.hasNewer, isFalse);
    });

    test('never trims inside the visible band', () {
      final w = window(maxItems: 60)..merge(List<int>.generate(100, (i) => i));
      // The older end is 35 items away from what is shown, so it may go, but
      // nothing the viewport displays is touched.
      expect(w.trim(firstVisible: 40, lastVisible: 60), isTrue);
      expect(w.items.first, 35);
      expect(w.items.contains(40), isTrue);
      expect(w.items.contains(60), isTrue);
    });
  });

  group('ChatListView', () {
    testWidgets('lays out only the band around the viewport', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );

      expect(built.toSet(), {for (var id = 0; id < 8; id++) id});
      expect(built, isNot(contains(500)));
      // No preload pass is scheduled after the frame either.
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('lays out only the visible item when messages are tall', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(40, (i) => i);

      await tester.pumpWidget(
        _Host(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
          estimate: 900,
          itemHeight: 900,
        ),
      );
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump();
      }

      expect(built.toSet(), {39});
    });

    testWidgets('keeps built items cached and recycles them beyond the cache', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _Host(
          controller: controller,
          ids: ids,
          built: built,
          cacheItems: 4,
          cacheExtent: 200,
        ),
      );
      expect(built.toSet(), {for (var id = 0; id < 8; id++) id});

      built.clear();
      // Scrolling a little keeps the items that just left the viewport built.
      controller.jumpTo(100);
      await tester.pump();
      expect(built.toSet(), {8, 9});
      expect(find.text('0'), findsOneWidget);

      // Scrolling back reuses the cached items without building them again.
      built.clear();
      controller.jumpTo(0);
      await tester.pump();
      expect(built, isEmpty);
      expect(find.text('0'), findsOneWidget);

      // A far scroll recycles everything beyond the cache, and still does
      // not build items that were never visible.
      built.clear();
      controller.jumpTo(600);
      await tester.pump();
      expect(built.toSet(), {for (var id = 12; id < 20; id++) id});
      expect(find.text('0'), findsNothing);
      expect(find.text('10'), findsNothing);
      expect(find.text('20'), findsNothing);
    });

    testWidgets(
      'shifts a tall visible item without laying the list out',
      (tester) async {
        final controller = ChatListController();
        final built = <int>[];
        final ids = List<int>.generate(40, (i) => i);

        await tester.pumpWidget(
          _Host(
            controller: controller,
            ids: ids,
            built: built,
            estimate: 900,
            itemHeight: 900,
          ),
        );
        final render = tester.allRenderObjects
            .whereType<ChatListRenderObject>()
            .single;
        expect(render.debugNeedsLayout, isFalse);
        built.clear();

        controller.jumpTo(100);

        // The viewport still shows item 0, so the list only moves the existing
        // child and paints it again instead of scheduling another band layout.
        expect(render.debugNeedsLayout, isFalse);
        expect(controller.pixels, 100);
        await tester.pump();
        expect(built, isEmpty);
        expect(tester.getTopLeft(find.text('0')).dy, -100);
      },
    );

    testWidgets('shifts between cached items without laying the list out', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _Host(
          controller: controller,
          ids: ids,
          built: built,
          cacheItems: 4,
          cacheExtent: 200,
        ),
      );
      controller.jumpTo(100);
      await tester.pump();
      // Visible 2..9, cached 0..9.
      expect(controller.firstVisibleIndex, 2);
      expect(controller.lastVisibleIndex, 9);
      final render = tester.allRenderObjects
          .whereType<ChatListRenderObject>()
          .single;
      expect(render.debugNeedsLayout, isFalse);
      built.clear();

      controller.jumpTo(50);

      // Visible 1..8, all of them already built, so the offset moves straight
      // away without another layout pass or a rebuild.
      expect(render.debugNeedsLayout, isFalse);
      expect(controller.firstVisibleIndex, 1);
      expect(controller.lastVisibleIndex, 8);
      await tester.pump();
      expect(built, isEmpty);
      expect(tester.getTopLeft(find.text('1')).dy, 0);

      controller.jumpTo(150);

      // Visible 3..10: item 10 is not built, so the list has to lay out.
      expect(render.debugNeedsLayout, isTrue);
      await tester.pump();
      expect(built, contains(10));
      expect(find.text('10'), findsOneWidget);
    });

    testWidgets('rebuilds cached items only when they become visible', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);
      final key = GlobalKey<_HostState>();

      Widget host({required int rebuildVersion}) => _Host(
        key: key,
        controller: controller,
        ids: ids,
        built: built,
        cacheItems: 4,
        cacheExtent: 200,
        rebuildVersion: rebuildVersion,
      );

      await tester.pumpWidget(host(rebuildVersion: 0));
      controller.jumpTo(100);
      await tester.pump();
      // Items 0 and 1 are cached; items 2..9 are visible.
      built.clear();

      await tester.pumpWidget(host(rebuildVersion: 1));
      await tester.pump();
      // The visible items rebuild, the cached ones wait until scrolled back.
      expect(built.toSet(), {for (var id = 2; id < 10; id++) id});
      expect(find.text('1'), findsOneWidget);

      built.clear();
      controller.jumpTo(0);
      await tester.pump();
      // Only the two stale cached items had to be rebuilt.
      expect(built.toSet(), {0, 1});
    });

    testWidgets('jumpToId reaches a far message exactly', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );

      built.clear();
      expect(controller.jumpToId(400, animate: false), isTrue);
      await tester.pump();

      expect(controller.pixels, 400 * 50.0);
      expect(find.text('400'), findsOneWidget);
      // The messages between the two positions are not laid out or kept.
      expect(find.text('0'), findsNothing);
      expect(find.text('200'), findsNothing);
      expect(built, contains(400));
      expect(built.length, lessThan(30));
    });

    testWidgets('a near animated jump lays out only the local band', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(250, animate: false);
      await tester.pump();
      built.clear();

      // Item 260 centered is 325px away, under one viewport, so it slides
      // straight from the current offset.
      expect(controller.jumpToId(260, fraction: 0.5), isTrue);
      await tester.pump();
      expect(controller.pixels, 250 * 50.0);
      expect(find.text('200'), findsNothing);
      expect(find.text('400'), findsNothing);
      expect(built, contains(260));
      expect(built.length, lessThan(30));

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 260 * 50.0 - 0.5 * (400 - 50));
      expect(controller.highlight!.messageId, 260);
    });

    testWidgets('an animated jump slides in from one screen away', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      expect(controller.jumpToId(400), isTrue);
      await tester.pump();
      // The slide starts a page short of the target, so the messages in
      // between the two positions are never laid out.
      expect(controller.pixels, 400 * 50.0 - 400);
      // The target sits exactly on the bottom edge, one slide away.
      expect(tester.getTopLeft(find.text('400')).dy, 400);

      await tester.pump(const Duration(milliseconds: 50));
      final early = controller.pixels;
      final start = 400 * 50.0 - 400;
      // The first frames move gradually instead of flashing most of the page.
      expect(early - start, greaterThan(0));
      expect(early - start, lessThan(400 * 0.4));

      await tester.pump(const Duration(milliseconds: 80));
      final middle = controller.pixels;
      expect(middle, greaterThan(early));
      expect(middle, lessThan(400 * 50.0));

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 400 * 50.0);
      expect(find.text('400'), findsOneWidget);
      expect(controller.highlight!.messageId, 400);
    });

    testWidgets('a window change cancels the running jump slide', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      expect(controller.jumpToId(400), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built, version: 1),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('an animated jump on the current page slides straight to it', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      // The centered offset of item 5 lies below the viewport top; it is less
      // than a viewport away, so it slides from the current position.
      expect(controller.jumpToId(5, fraction: 0.5), isTrue);
      await tester.pump();
      expect(controller.pixels, 0);

      await tester.pump(const Duration(milliseconds: 130));
      final middle = controller.pixels;
      expect(middle, greaterThan(0));
      expect(middle, lessThan(5 * 50.0 - 0.5 * (400 - 50)));

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 5 * 50.0 - 0.5 * (400 - 50));
      expect(controller.highlight!.messageId, 5);
    });

    testWidgets('an animated jump under one viewport does not snap pages', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpTo(250);
      await tester.pump();

      // Item 12 at the top edge lands at 600: across a page boundary, but only
      // 350px (under one 400px viewport) away.
      expect(controller.jumpToId(12, fraction: 0), isTrue);
      await tester.pump();
      expect(controller.pixels, 250);

      await tester.pump(const Duration(milliseconds: 130));
      final middle = controller.pixels;
      expect(middle, greaterThan(250));
      expect(middle, lessThan(600));

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 600);
      expect(controller.highlight!.messageId, 12);
    });

    testWidgets('an animated upward jump under one viewport does not snap', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpTo(600);
      await tester.pump();

      // Item 8 centered lands at 225: 375px upward, across the page boundary.
      expect(controller.jumpToId(8, fraction: 0.5), isTrue);
      await tester.pump();
      expect(controller.pixels, 600);

      await tester.pump(const Duration(milliseconds: 130));
      final middle = controller.pixels;
      expect(middle, lessThan(600));
      expect(middle, greaterThan(8 * 50.0 - 0.5 * (400 - 50)));

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 8 * 50.0 - 0.5 * (400 - 50));
      expect(controller.highlight!.messageId, 8);
    });

    testWidgets('an animated jump upward slides in from the page after', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(400, animate: false);
      await tester.pump();

      expect(controller.jumpToId(100, fraction: 0.5), isTrue);
      await tester.pump();
      final target = 100 * 50.0 - 0.5 * (400 - 50);
      expect(controller.pixels, target + 400);

      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, target);
      expect(controller.highlight!.messageId, 100);
    });

    testWidgets('an animated jump to the first item slides a whole page', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(400, animate: false);
      await tester.pump();

      expect(controller.jumpToId(0, fraction: 0.5), isTrue);
      await tester.pump();
      // The centered landing of item 0 is above the list start; the slide
      // still has to start a full page away instead of rushing from a clamped
      // half page.
      expect(controller.pixels, 400);
      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.pixels, 0);
      expect(controller.highlight!.messageId, 0);
    });

    testWidgets('keeps the anchor when newer items append and oldest trim', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(70, animate: false);
      await tester.pump();
      final beforePixels = controller.pixels;
      final beforeTop = tester.getTopLeft(find.text('70')).dy;

      final nextWindow = [for (var i = 20; i < 130; i++) i];
      await tester.pumpWidget(
        _app(controller: controller, ids: nextWindow, built: built, version: 1),
      );
      await tester.pump();

      expect(controller.pixels - beforePixels, -20 * 50.0);
      expect(tester.getTopLeft(find.text('70')).dy, beforeTop);
    });

    testWidgets('keeps the anchor when older messages are prepended', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(50, animate: false);
      await tester.pump();
      final before = controller.pixels;

      final prepended = [...List<int>.generate(20, (i) => i - 20), ...ids];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );

      // Twenty messages of 50 pixels appeared above: the content must not move.
      expect(controller.pixels - before, 20 * 50.0);
      expect(find.text('50'), findsOneWidget);
    });

    testWidgets('keeps the messages when the first day gains older ones', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = [-100, for (var i = 1; i <= 100; i++) i];

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpTo(0);
      await tester.pump();

      // Older messages of the same day land after the day divider. The divider
      // id stays at the top, but its content moved to the new top of the day,
      // so anchoring on it would leave the offset at zero and replace the whole
      // screen with the new page. The message below it is the stable anchor:
      // the messages the reader was looking at stay where they were.
      final prepended = [
        -100,
        for (var i = 900; i < 940; i++) i,
        for (var i = 1; i <= 100; i++) i,
      ];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );

      expect(controller.pixels, 2000);
      expect(find.text('939'), findsOneWidget);
      expect(tester.getTopLeft(find.text('939')).dy, 0);
      expect(find.text('1'), findsOneWidget);
      expect(tester.getTopLeft(find.text('1')).dy, 50);
    });

    testWidgets('keeps a visible message when its day divider moves', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = [-100, for (var i = 1; i <= 100; i++) i];

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpTo(60);
      await tester.pump();
      final before = tester.getTopLeft(find.text('2')).dy;

      final prepended = [
        -100,
        for (var i = 900; i < 940; i++) i,
        for (var i = 1; i <= 100; i++) i,
      ];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );

      expect(controller.pixels, 60 + 40 * 50.0);
      expect(find.text('2'), findsOneWidget);
      expect(tester.getTopLeft(find.text('2')).dy, before);
    });

    testWidgets('keeps a day divider when an earlier day is prepended', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = [-100, for (var i = 1; i <= 100; i++) i];

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpTo(0);
      await tester.pump();

      final prepended = [-200, for (var i = 800; i < 820; i++) i, ...ids];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );

      expect(find.text('-100'), findsOneWidget);
      expect(tester.getTopLeft(find.text('-100')).dy, 0);
      expect(tester.getTopLeft(find.text('1')).dy, 50);
    });

    testWidgets('keeps the scroll of the landing frame when a page lands', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );
      controller.jumpToId(50, animate: false);
      await tester.pump();
      final before = controller.pixels;

      // A drag update arrives before the frame that lands the page, so the
      // displacement it made has no layout behind it yet.
      final render = tester.allRenderObjects
          .whereType<ChatListRenderObject>()
          .single;
      render.applyUserOffset(-70);
      expect(controller.pixels, before - 70);

      final prepended = [...List<int>.generate(20, (i) => i - 20), ...ids];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );

      expect(controller.pixels - before, 20 * 50.0 - 70);
    });

    testWidgets('initialAtEnd opens on the newest message', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );

      expect(controller.pixels, controller.maxScrollExtent);
      expect(controller.lastVisibleIndex, 59);
    });

    testWidgets('padding belongs to the content, not the viewport', (
      tester,
    ) async {
      final controller = ChatListController();
      final ids = List<int>.generate(40, (i) => i);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              height: 400,
              child: ChatListView(
                controller: controller,
                itemCount: ids.length,
                initialAtEnd: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                itemIdBuilder: (index) => index,
                itemEstimateBuilder: (index) => 50,
                itemBuilder: (context, index) =>
                    SizedBox(height: 50, child: Text('$index')),
              ),
            ),
          ),
        ),
      );

      // 40 items of 50, a 20 pixel gap and a 400 pixel viewport.
      expect(controller.maxScrollExtent, 40 * 50.0 + 20 - 400);
      expect(controller.pixels, controller.maxScrollExtent);
      // The gap below the newest message is part of the content, so the message
      // stops 10 pixels above the edge instead of being clipped by it.
      expect(tester.getBottomLeft(find.text('39')).dy, 400 - 10);

      controller.jumpTo(0);
      await tester.pump();
      expect(tester.getTopLeft(find.text('0')).dy, 10);
      expect(tester.getTopLeft(find.text('0')).dx, 10);
    });

    testWidgets('initialAtEnd builds the tail band only', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(1000, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );

      // Opening on the end must not lay out the messages above the viewport,
      // their extents stay estimates and the bottom is pinned by the newest.
      expect(built.toSet().length, lessThan(30));
      expect(built, contains(999));
      expect(built, isNot(contains(0)));
      expect(controller.pixels, controller.maxScrollExtent);
    });

    testWidgets('survives repeated loads and trims at both ends', (
      tester,
    ) async {
      final controller = ChatListController();
      final window =
          ChatListWindow<int>(
            idOf: (int id) => id,
            compareOf: (int a, int b) => a.compareTo(b),
            extentOf: (int id) => 50,
            maxItems: 120,
            trimBatch: 60,
            keepItems: 20,
          )..replaceAll(
            List<int>.generate(60, (int i) => i),
            hasOlder: true,
            hasNewer: false,
          );

      await tester.pumpWidget(
        _StressHost(controller: controller, window: window),
      );
      final state = tester.state<_StressHostState>(find.byType(_StressHost));

      var older = 0;
      var newer = 60;

      for (var step = 0; step < 200; step++) {
        controller.jumpTo(step.isEven ? 0 : controller.maxScrollExtent);
        await tester.pump();

        if (step.isEven) {
          window.merge(<int>[for (var i = 0; i < 40; i++) --older]);
        } else {
          window.merge(<int>[for (var i = 0; i < 40; i++) ++newer]);
        }
        state.bump();
        await tester.pump();

        if (window.trim(firstVisible: state.first, lastVisible: state.last)) {
          state.bump();
          await tester.pump();
        }

        expect(tester.takeException(), isNull);
        expect(window.length, lessThanOrEqualTo(120));
      }

      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('shrinking the window drops the children it no longer needs', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: built),
      );

      final shorter = List<int>.generate(10, (i) => i);
      await tester.pumpWidget(
        _app(controller: controller, ids: shorter, built: built, version: 1),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('20'), findsNothing);
    });

    testWidgets('a fling ends and stops ticking', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );

      await tester.fling(find.byType(ChatListView), const Offset(0, 300), 1200);
      for (var frame = 0; frame < 200; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      // A finished fling must release the ticker, otherwise its trajectory
      // keeps writing the position it started from.
      expect(tester.binding.transientCallbackCount, 0);
      expect(controller.pixels, lessThan(controller.maxScrollExtent));
    });

    testWidgets('holding a finger stops a running fling', (tester) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );

      await tester.fling(find.byType(ChatListView), const Offset(0, 300), 1200);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      final held = controller.pixels;

      // Touching the list without dragging must stop the coasting right away.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ChatListView)),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.pixels, held);
      expect(tester.binding.transientCallbackCount, 0);

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.pixels, held);
    });

    testWidgets('a fling stops at the top and stays put when history lands', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );
      controller.jumpTo(600);
      await tester.pump();
      await tester.fling(find.byType(ChatListView), const Offset(0, 400), 2000);
      for (var frame = 0; frame < 200; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.pixels, 0);
      expect(tester.binding.transientCallbackCount, 0);

      final prepended = [...List<int>.generate(20, (i) => i - 20), ...ids];
      await tester.pumpWidget(
        _app(controller: controller, ids: prepended, built: built, version: 1),
      );
      await tester.pump();
      expect(controller.pixels, greaterThan(0));
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(milliseconds: 32));
      expect(controller.pixels, greaterThan(0));
    });

    testWidgets('a window change stops the running fling at its old edge', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );

      await tester.fling(find.byType(ChatListView), const Offset(0, 300), 1200);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      final before = controller.pixels;
      expect(before, greaterThan(0));

      final prepended = [...List<int>.generate(20, (i) => i - 20), ...ids];
      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: prepended,
          built: built,
          version: 1,
          preserveAnchorOnWindowChange: true,
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      final anchored = controller.pixels;
      await tester.pump(const Duration(milliseconds: 32));
      expect(controller.pixels, anchored);
    });

    testWidgets('reports motion while a fling runs and idle when it settles', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final phases = <bool>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
          onMotionActiveChanged: phases.add,
        ),
      );

      await tester.fling(find.byType(ChatListView), const Offset(0, 300), 1200);
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.isMotionActive, isTrue);
      expect(phases, contains(true));

      await tester.pumpAndSettle();
      expect(controller.isMotionActive, isFalse);
      expect(phases.last, isFalse);
    });

    testWidgets('attaching a page at the old end keeps the viewport anchored', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(60, (i) => i);

      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: ids,
          built: built,
          initialAtEnd: true,
        ),
      );
      await tester.pump();
      expect(controller.isAtEnd, isTrue);

      final appended = [...ids, ...List<int>.generate(20, (i) => 60 + i)];
      await tester.pumpWidget(
        _app(
          controller: controller,
          ids: appended,
          built: built,
          version: 1,
          preserveAnchorOnWindowChange: true,
        ),
      );
      await tester.pump();

      expect(controller.isAtEnd, isFalse);
      expect(controller.lastVisibleIndex, 59);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('a rebuild of the page leaves the built items alone', (
      tester,
    ) async {
      final controller = ChatListController();
      final built = <int>[];
      final ids = List<int>.generate(200, (i) => i);
      final key = GlobalKey<_HostState>();
      var itemBuilds = 0;

      Widget host({int rebuildVersion = 0}) => _Host(
        key: key,
        controller: controller,
        ids: ids,
        built: built,
        rebuildVersion: rebuildVersion,
        onItemBuild: () => itemBuilds++,
      );

      await tester.pumpWidget(host());
      // The preload around the first screen fills a few items per frame after it.
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      final afterFirstFrame = itemBuilds;
      expect(afterFirstFrame, greaterThan(0));

      // Showing a scroll button, a counter or anything else the page owns
      // rebuilds it; the items in the band must not be rebuilt for that.
      key.currentState!.touch();
      await tester.pump();
      expect(itemBuilds, afterFirstFrame);

      // A change of the items themselves does rebuild them.
      await tester.pumpWidget(host(rebuildVersion: 1));
      expect(itemBuilds, greaterThan(afterFirstFrame));
    });

    testWidgets('reports the visible range after the frame', (tester) async {
      final controller = ChatListController();
      final ids = List<int>.generate(60, (i) => i);
      int? first;
      int? last;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              height: 400,
              child: ChatListView(
                controller: controller,
                itemCount: ids.length,
                itemIdBuilder: (index) => ids[index],
                itemEstimateBuilder: (index) => 50,
                itemBuilder: (context, index) => SizedBox(height: 50),
                onVisibleRangeChanged: (a, b) {
                  first = a;
                  last = b;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(first, 0);
      expect(last, 7);
    });

    testWidgets(
      'keeps the newest item at the bottom while estimates run short',
      (tester) async {
        // Items are four times taller than the estimate, so the total extent is
        // still growing when the list first lands on the end.
        Widget app(int count, ChatListController controller) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                height: 400,
                child: ChatListView(
                  controller: controller,
                  itemCount: count,
                  initialAtEnd: true,
                  itemIdBuilder: (index) => index,
                  itemEstimateBuilder: (index) => 50,
                  itemBuilder: (context, index) => const SizedBox(height: 200),
                ),
              ),
            ),
          );
        }

        final controller = ChatListController();
        await tester.pumpWidget(app(60, controller));
        await tester.pump();
        await tester.pump();

        expect(controller.isAtEnd, isTrue);
        expect(controller.lastVisibleIndex, 59);

        // New messages keep arriving: the end stays pinned.
        await tester.pumpWidget(app(64, controller));
        await tester.pump();
        await tester.pump();
        expect(controller.isAtEnd, isTrue);
        expect(controller.lastVisibleIndex, 63);
      },
    );

    testWidgets(
      'covers the viewport in the first frame when estimates run long',
      (tester) async {
        // The estimate is six times taller than the item, so mapping the
        // viewport through it reaches a single item while the screen needs
        // seven: the band has to grow until the measured heights fill it,
        // instead of leaving a strip that fills in over the next frames.
        final ids = List<int>.generate(40, (int index) => 1000 + index);
        final built = <int>[];
        final controller = ChatListController();
        await tester.pumpWidget(
          _Host(
            controller: controller,
            ids: ids,
            built: built,
            estimate: 400,
            itemHeight: 60,
          ),
        );
        await tester.pump();

        expect(built.toSet().length * 60, greaterThanOrEqualTo(400));

        // A page of history landing in front of the viewport shifts every
        // index; the band has to keep covering the screen on that same frame
        // instead of leaving the bottom of it empty until the next frames.
        final older = List<int>.generate(40, (int index) => 500 + index);
        await tester.pumpWidget(
          _Host(
            controller: controller,
            ids: [...older, ...ids],
            built: built,
            version: 1,
            estimate: 400,
            itemHeight: 60,
          ),
        );
        await tester.pump();

        var lowest = 0.0;
        for (final element in find.byType(SizedBox).evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          if (rect.bottom > lowest) lowest = rect.bottom;
        }
        expect(lowest, greaterThanOrEqualTo(400));
      },
    );

    testWidgets('keeps the built items when a page lands in front of them', (
      tester,
    ) async {
      // The whole window is renumbered, but the items are the same: their
      // elements follow the id instead of being inflated again, which is what
      // used to cost the frame the page landed on.
      final ids = List<int>.generate(60, (int index) => 1000 + index);
      final built = <int>[];
      final controller = ChatListController();
      await tester.pumpWidget(
        _Host(controller: controller, ids: ids, built: built),
      );
      await tester.pump();
      await tester.pump();
      final before = built.toSet();
      built.clear();

      final older = List<int>.generate(20, (int index) => 100 + index);
      await tester.pumpWidget(
        _Host(
          controller: controller,
          ids: [...older, ...ids],
          built: built,
          version: 1,
        ),
      );
      await tester.pump();

      expect(before, isNotEmpty);
      expect(built.where(before.contains), isEmpty);
      // The visible items stay on screen without being rebuilt.
      expect(find.text('1000'), findsOneWidget);
    });

    testWidgets('releases the end once the reader scrolls away', (
      tester,
    ) async {
      Widget app(int count, ChatListController controller) {
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              height: 400,
              child: ChatListView(
                controller: controller,
                itemCount: count,
                initialAtEnd: true,
                itemIdBuilder: (index) => index,
                itemEstimateBuilder: (index) => 50,
                itemBuilder: (context, index) => const SizedBox(height: 50),
              ),
            ),
          ),
        );
      }

      final controller = ChatListController();
      await tester.pumpWidget(app(60, controller));
      await tester.pump();
      await tester.pump();
      final end = controller.pixels;

      // A drag downwards moves the view towards the older messages.
      await tester.drag(find.byType(ChatListView), const Offset(0, 500));
      await tester.pump();
      expect(controller.pixels, lessThan(end - 400));

      // Older messages arriving must not pull the viewport back to the end.
      final before = controller.pixels;
      await tester.pumpWidget(app(70, controller));
      await tester.pump();
      expect(controller.pixels, before);
      expect(controller.isAtEnd, isFalse);
    });

    testWidgets('highlights the item it jumped to, once', (tester) async {
      final controller = ChatListController();
      final ids = List<int>.generate(100, (i) => i);

      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: []),
      );
      await tester.pump();
      expect(controller.highlight, isNotNull);
      expect(controller.highlight!.messageId, isNull);

      expect(controller.jumpToId(80, fraction: 0.5, animate: false), isTrue);
      await tester.pump();
      await tester.pump();

      final highlight = controller.highlight!;
      expect(highlight.messageId, 80);
      expect(highlight.token, 1);
      expect(highlight.played, isFalse);
      // The message claims the request when it plays it.
      expect(highlight.claim(), isTrue);

      // Leaving the viewport and coming back rebuilds the message, which must
      // not replay a highlight it already showed.
      await tester.pumpWidget(
        _app(controller: controller, ids: ids, built: []),
      );
      await tester.pump();
      expect(highlight.token, 1);
      expect(highlight.claim(), isFalse);

      // A new jump to the same message requests it again.
      expect(controller.jumpToId(80, fraction: 0.5, animate: false), isTrue);
      await tester.pump();
      await tester.pump();
      expect(highlight.token, 2);
      expect(highlight.claim(), isTrue);
    });
  });
}

/// Drives a list through the load/trim cycle a chat page performs, many times,
/// so layout, child churn and window changes all happen in one run.
class _StressHost extends StatefulWidget {
  const _StressHost({required this.controller, required this.window});

  final ChatListController controller;
  final ChatListWindow<int> window;

  @override
  State<_StressHost> createState() => _StressHostState();
}

class _StressHostState extends State<_StressHost> {
  int _version = 0;
  int _first = 0;
  int _last = 0;

  void bump() => setState(() => _version++);

  @override
  Widget build(BuildContext context) {
    final items = widget.window.items;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 200,
          height: 400,
          child: ChatListView(
            controller: widget.controller,
            itemCount: items.length,
            windowVersion: _version,
            initialAtEnd: true,
            itemIdBuilder: (index) => items[index],
            itemEstimateBuilder: (index) => 50,
            itemBuilder: (context, index) => SizedBox(height: 50),
            onVisibleRangeChanged: (first, last) {
              _first = first;
              _last = last;
            },
          ),
        ),
      ),
    );
  }

  int get first => _first;
  int get last => _last;
}
