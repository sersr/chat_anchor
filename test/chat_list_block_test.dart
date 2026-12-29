import 'package:chat_anchor/chat_anchor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _BlockHost extends StatefulWidget {
  const _BlockHost({
    required this.controller,
    required this.ids,
    required this.blockCounts,
    required this.builtBlocks,
    required this.builtItems,
    this.estimate = 50,
    this.blockEstimate = 50,
    this.blockHeight = 50,
    this.version = 0,
    this.rebuildVersion = 0,
    this.initialAtEnd = false,
  });

  final ChatListController controller;
  final List<int> ids;
  final Map<int, int> blockCounts;
  final List<String> builtBlocks;
  final List<int> builtItems;
  final double estimate;
  final double blockEstimate;
  final double blockHeight;
  final int version;
  final int rebuildVersion;
  final bool initialAtEnd;

  @override
  State<_BlockHost> createState() => _BlockHostState();
}

class _BlockHostState extends State<_BlockHost> {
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
            cacheItems: 2,
            cacheExtent: 0,
            initialAtEnd: widget.initialAtEnd,
            itemIdBuilder: (index) => ids[index],
            itemEstimateBuilder: (index) => widget.estimate,
            rebuildVersion: widget.rebuildVersion,
            itemBlockCountBuilder: (index) {
              final id = ids[index];
              return widget.blockCounts[id] ?? 1;
            },
            itemBlockEstimateBuilder: (index, block) =>
                widget.blockCounts[ids[index]] != null
                    ? widget.blockEstimate
                    : widget.estimate,
            itemBuilder: (context, index) {
              final id = ids[index];
              widget.builtItems.add(id);
              return SizedBox(
                height: widget.estimate,
                child: Text('$id', textDirection: TextDirection.ltr),
              );
            },
            itemBlockBuilder: (context, index, block) {
              final id = ids[index];
              widget.builtBlocks.add('$id#$block');
              return SizedBox(
                height: widget.blockHeight,
                child: Text('$id#$block', textDirection: TextDirection.ltr),
              );
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('multi-block item only materializes blocks in the viewport', (
    tester,
  ) async {
    final controller = ChatListController();
    final builtBlocks = <String>[];
    final builtItems = <int>[];
    final ids = List<int>.generate(20, (i) => i);
    final counts = <int, int>{0: 10, 5: 8};

    await tester.pumpWidget(
      _BlockHost(
        controller: controller,
        ids: ids,
        blockCounts: counts,
        builtBlocks: builtBlocks,
        builtItems: builtItems,
      ),
    );

    // Item 0 is ten 50px blocks: the viewport shows blocks 0..7 and only those
    // are built. Blocks 8 and 9 never enter layout.
    expect(builtBlocks.toSet(), {
      for (var b = 0; b < 8; b++) '0#$b',
    });
    expect(builtItems, isEmpty);
    expect(controller.maxScrollExtent, greaterThan(0));

    // Scrolling inside the same long item keeps only the blocks needed for the
    // viewport and drops blocks that left the cache.
    builtBlocks.clear();
    controller.jumpTo(350);
    await tester.pump();
    // Blocks already live (0#7) are reused, not rebuilt; the new blocks that
    // scroll into view are built, and the far end leaves the tree.
    expect(builtBlocks.toSet(), {'0#8', '0#9', '5#0'});
    expect(builtBlocks, isNot(contains('0#7')));
    expect(find.text('0#0'), findsNothing);

    // Moving on to a later multi-block item only builds its visible blocks.
    builtBlocks.clear();
    controller.jumpTo(1000);
    await tester.pump();
    expect(builtBlocks.any((slot) => slot.startsWith('5#')), isTrue);
    expect(builtBlocks.where((slot) => slot.startsWith('5#')).length, lessThan(8));
  });

  testWidgets('block heights feed the scroll extent and stay stable', (
    tester,
  ) async {
    final controller = ChatListController();
    final builtBlocks = <String>[];
    final builtItems = <int>[];
    final ids = [1, 2, 3];
    final counts = <int, int>{2: 4};
    await tester.pumpWidget(
      _BlockHost(
        controller: controller,
        ids: ids,
        blockCounts: counts,
        builtBlocks: builtBlocks,
        builtItems: builtItems,
        estimate: 50,
        blockEstimate: 50,
        blockHeight: 50,
        version: 1,
        rebuildVersion: 1,
        initialAtEnd: true,
      ),
    );
    // Single-block items use itemBuilder; only the multi-block item contributes
    // block children. Everything fits in the viewport, so it is pinned at 0.
    expect(controller.maxScrollExtent, 0);
    expect(builtBlocks.toSet(), {'2#0', '2#1', '2#2', '2#3'});
    expect(builtItems.toSet(), {1, 3});

  });

  testWidgets('block estimates seed the extent before measurement', (
    tester,
  ) async {
    final controller = ChatListController();
    final builtBlocks = <String>[];
    final ids = [1, 2, 3];
    final counts = <int, int>{2: 4};
    await tester.pumpWidget(
      _BlockHost(
        controller: controller,
        ids: ids,
        blockCounts: counts,
        builtBlocks: builtBlocks,
        builtItems: <int>[],
        estimate: 50,
        blockEstimate: 80,
        blockHeight: 80,
      ),
    );
    expect(controller.maxScrollExtent, 50 + 50 + 4 * 80 - 400);
    expect(builtBlocks.toSet(), {'2#0', '2#1', '2#2', '2#3'});
  });
}
