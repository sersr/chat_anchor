import 'package:chat_anchor/chat_anchor.dart';
import 'package:chat_anchor/src/chat_list/chat_list_structure.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _VersionedBlockHost extends StatefulWidget {
  const _VersionedBlockHost({
    super.key,
    required this.controller,
    required this.ids,
    required this.blockCounts,
    required this.blockVersions,
    required this.structureVersions,
    required this.builtBlocks,
    required this.countedItems,
    this.rebuildVersion = 0,
  });

  final ChatListController controller;
  final List<int> ids;
  final Map<int, int> blockCounts;
  final Map<String, int> blockVersions;
  final Map<int, int> structureVersions;
  final List<String> builtBlocks;
  final List<int> countedItems;
  final int rebuildVersion;

  @override
  State<_VersionedBlockHost> createState() => _VersionedBlockHostState();
}

class _VersionedBlockHostState extends State<_VersionedBlockHost> {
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
            cacheItems: 0,
            cacheExtent: 0,
            itemIdBuilder: (index) => ids[index],
            itemEstimateBuilder: (index) => 100,
            rebuildVersion: widget.rebuildVersion,
            itemVersionOf: (index) => ids[index],
            itemBlockStructureVersionOf: (index) =>
                widget.structureVersions[ids[index]] ?? 0,
            itemBlockVersionOf: (index, block) =>
                widget.blockVersions['${ids[index]}#$block'] ?? 0,
            itemBlockCountBuilder: (index) {
              final id = ids[index];
              widget.countedItems.add(id);
              return widget.blockCounts[id] ?? 1;
            },
            itemBlockEstimateBuilder: (index, block) => 100,
            itemBuilder: (context, index) {
              final id = ids[index];
              return SizedBox(
                height: 100,
                child: Text('$id', textDirection: TextDirection.ltr),
              );
            },
            itemBlockBuilder: (context, index, block) {
              final slot = '${ids[index]}#$block';
              widget.builtBlocks.add(slot);
              return SizedBox(
                height: 100,
                child: Text(slot, textDirection: TextDirection.ltr),
              );
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  group('ChatListStructure', () {
    test('materializes block counts and estimates only for prepared items', () {
      final counts = <int>[];
      final blockEstimates = <String>[];
      final estimates = <int>[];
      final versions = <int>[];
      final structures = <int>[];
      final total = 50;
      final structure = ChatListStructure(
        itemIdOf: (index) => index,
        estimateOf: (index) {
          estimates.add(index);
          return 100;
        },
        versionOf: (index) {
          versions.add(index);
          return index;
        },
        structureVersionOf: (index) {
          structures.add(index);
          return index;
        },
        blockCountOf: (index) {
          counts.add(index);
          return index.isEven ? 4 : 1;
        },
        blockEstimateOf: (index, block) {
          blockEstimates.add('$index#$block');
          return 25;
        },
        hasBlockBuilder: true,
      );

      structure.syncWindow(itemCount: total, pixels: 0, extentTop: 0);
      expect(estimates, List<int>.generate(total, (i) => i));
      expect(counts, isEmpty);
      expect(blockEstimates, isEmpty);
      expect(versions, isEmpty);

      expect(structure.prepareItem(2), isTrue);
      expect(counts, [2]);
      expect(blockEstimates, ['2#0', '2#1', '2#2', '2#3']);
      expect(structure.blockCountAt(2), 4);
      expect(structure.blockExtent(2, 0), 25);
      // Unprepared items keep their single estimated extent.
      expect(structure.blockCountAt(3), 1);
      expect(structure.itemExtent(3), 100);
      expect(counts, [2]);

      // An unchanged structure version does not rematerialize.
      expect(structure.prepareItem(2), isFalse);
      expect(counts, [2]);

      // A new structure version rematerializes and keeps measurements.
      expect(structure.setBlockHeight(2, 1, 80), isTrue);
      structure.invalidateVersions();
      structure.structureVersionOf = (index) {
        structures.add(index);
        return index + 1000;
      };
      expect(structure.prepareItem(2), isTrue);
      expect(structure.blockExtent(2, 1), 80);
      expect(structure.itemExtent(2), 25 + 80 + 25 + 25);
    });

    test('keeps records and measurements when the window shifts by id', () {
      var ids = List<int>.generate(10, (i) => i);
      final estimates = <int>[];
      final counts = <int>[];
      final structure = ChatListStructure(
        itemIdOf: (index) => ids[index],
        estimateOf: (index) {
          estimates.add(ids[index]);
          return 100;
        },
        versionOf: (index) => ids[index],
        blockCountOf: (index) {
          counts.add(ids[index]);
          return 2;
        },
        blockEstimateOf: (index, block) => 50,
        hasBlockBuilder: true,
      );
      structure.syncWindow(itemCount: ids.length, pixels: 0, extentTop: 0);
      structure.prepareItem(0);
      structure.setBlockHeight(0, 1, 70);
      expect(counts, [0]);

      // Same ids: syncWindow is a no-op and does not ask for estimates again.
      final same = structure.syncWindow(
        itemCount: ids.length,
        pixels: 0,
        extentTop: 0,
      );
      expect(same.changed, isFalse);
      expect(estimates, ids);

      // Prepend older items: existing records move by id, only new ids are
      // estimated, and the measured block height survives.
      final oldEstimateCalls = estimates.length;
      ids = [10, 11, ...ids];
      final sync = structure.syncWindow(
        itemCount: ids.length,
        pixels: 0,
        extentTop: 0,
      );
      expect(sync.changed, isTrue);
      expect(sync.indexById[0], 2);
      expect(estimates.sublist(oldEstimateCalls), [10, 11]);
      expect(structure.idAt(2), 0);
      expect(structure.prepareItem(2), isFalse);
      expect(structure.blockExtent(2, 1), 70);
      expect(structure.itemExtent(2), 120);
      expect(counts, [0]);
    });
  });

  testWidgets('only rebuilds the block whose version changed', (tester) async {
    final controller = ChatListController();
    final builtBlocks = <String>[];
    final countedItems = <int>[];
    final blockVersions = <String, int>{'0#0': 0, '0#1': 0, '0#2': 0, '1#0': 0};
    final structureVersions = <int, int>{0: 0, 1: 0};
    var rebuildVersion = 0;

    final key = GlobalKey<_VersionedBlockHostState>();
    Widget host() => _VersionedBlockHost(
      key: key,
      controller: controller,
      ids: [0, 1],
      blockCounts: {0: 3, 1: 2},
      blockVersions: blockVersions,
      structureVersions: structureVersions,
      builtBlocks: builtBlocks,
      countedItems: countedItems,
      rebuildVersion: rebuildVersion,
    );

    await tester.pumpWidget(host());
    expect(builtBlocks.toSet(), {'0#0', '0#1', '0#2', '1#0'});
    expect(countedItems.toSet(), {0, 1});

    // Change the last block version only: earlier blocks stay in the tree.
    builtBlocks.clear();
    blockVersions['0#2'] = 1;
    rebuildVersion++;
    await tester.pumpWidget(host());
    expect(builtBlocks, ['0#2']);
    expect(countedItems.where((id) => id == 0).length, 1);

    // A structure change rebuilds all blocks of that item, but not other items.
    builtBlocks.clear();
    structureVersions[0] = 1;
    rebuildVersion++;
    await tester.pumpWidget(host());
    expect(builtBlocks.toSet(), {'0#0', '0#1', '0#2'});
    expect(countedItems.where((id) => id == 0).length, 2);
  });

  testWidgets('offscreen items do not ask for block structures', (
    tester,
  ) async {
    final controller = ChatListController();
    final builtBlocks = <String>[];
    final countedItems = <int>[];
    final ids = List<int>.generate(40, (i) => i);

    await tester.pumpWidget(
      _VersionedBlockHost(
        controller: controller,
        ids: ids,
        blockCounts: {for (final id in ids) id: 2},
        blockVersions: const {},
        structureVersions: const {},
        builtBlocks: builtBlocks,
        countedItems: countedItems,
      ),
    );

    // Only the viewport band (a handful of items) was materialized; far
    // offscreen items never report a block count or build blocks.
    expect(countedItems.isNotEmpty, isTrue);
    expect(countedItems.length, lessThan(6));
    expect(builtBlocks.toSet().length, lessThan(12));
    expect(countedItems.every((id) => id < 4), isTrue);
    expect(
      builtBlocks.every((slot) => int.parse(slot.split('#').first) < 4),
      isTrue,
    );
  });
}
