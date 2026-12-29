import 'package:chat_anchor/chat_anchor.dart';
import 'package:chat_anchor/src/chat_list/chat_list_extents.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _VersionHost extends StatefulWidget {
  const _VersionHost({
    super.key,
    required this.controller,
    required this.ids,
    required this.versions,
    required this.built,
    this.estimateCalls,
  });

  final ChatListController controller;
  final List<int> ids;
  final Map<int, int> versions;
  final List<int> built;
  final List<int>? estimateCalls;

  @override
  State<_VersionHost> createState() => _VersionHostState();
}

class _VersionHostState extends State<_VersionHost> {
  int _windowVersion = 0;
  int _rebuildVersion = 0;

  void replaceWindow(List<int> ids) {
    setState(() {
      widget.ids
        ..clear()
        ..addAll(ids);
      _windowVersion++;
      _rebuildVersion++;
    });
  }

  void touch() {
    setState(() {
      _rebuildVersion++;
    });
  }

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
            windowVersion: _windowVersion,
            cacheItems: 4,
            cacheExtent: 200,
            itemIdBuilder: (index) => ids[index],
            itemEstimateBuilder: (index) {
              final id = ids[index];
              widget.estimateCalls?.add(id);
              return 50;
            },
            rebuildVersion: _rebuildVersion,
            itemVersionOf: (index) {
              final id = ids[index];
              return widget.versions[id] ?? 0;
            },
            itemBuilder: (context, index) {
              final id = ids[index];
              widget.built.add(id);
              return SizedBox(
                height: 50,
                child: Text(
                  '$id:${widget.versions[id] ?? 0}',
                  textDirection: TextDirection.ltr,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('render object owns a repaint boundary and clip layer', (
    tester,
  ) async {
    final controller = ChatListController();
    final hostKey = GlobalKey<_VersionHostState>();
    final ids = List<int>.generate(40, (i) => i);
    await tester.pumpWidget(
      _VersionHost(
        key: hostKey,
        controller: controller,
        ids: ids,
        versions: <int, int>{},
        built: <int>[],
      ),
    );

    final render = tester.allRenderObjects
        .whereType<ChatListRenderObject>()
        .single;
    expect(render.isRepaintBoundary, isTrue);
    expect(render.needsCompositing, isTrue);
    // ignore: invalid_use_of_protected_member
    expect(render.alwaysNeedsCompositing, isFalse);

    final layers = tester.layers.whereType<ClipRectLayer>().toList();
    expect(layers, isNotEmpty);
    final before = layers.first;
    controller.jumpTo(50);
    await tester.pump();
    expect(
      tester.layers.whereType<ClipRectLayer>().any((l) => identical(l, before)),
      isTrue,
    );
  });

  testWidgets('only items whose version changed rebuild', (tester) async {
    final controller = ChatListController();
    final hostKey = GlobalKey<_VersionHostState>();
    final ids = List<int>.generate(60, (i) => i);
    final versions = <int, int>{};
    final built = <int>[];
    await tester.pumpWidget(
      _VersionHost(
        key: hostKey,
        controller: controller,
        ids: ids,
        versions: versions,
        built: built,
      ),
    );
    expect(built.toSet(), {for (var i = 0; i < 8; i++) i});

    built.clear();
    versions[3] = 1;
    hostKey.currentState!.touch();
    await tester.pump();
    expect(built, [3]);
    expect(find.text('3:1'), findsOneWidget);
    expect(find.text('2:0'), findsOneWidget);

    built.clear();
    hostKey.currentState!.touch();
    await tester.pump();
    expect(built, isEmpty);
  });

  testWidgets('cached item rebuilds with its new version when it returns', (
    tester,
  ) async {
    final controller = ChatListController();
    final hostKey = GlobalKey<_VersionHostState>();
    final ids = List<int>.generate(60, (i) => i);
    final versions = <int, int>{};
    final built = <int>[];
    await tester.pumpWidget(
      _VersionHost(
        key: hostKey,
        controller: controller,
        ids: ids,
        versions: versions,
        built: built,
      ),
    );

    controller.jumpTo(100);
    await tester.pump();
    expect(controller.firstVisibleIndex, 2);
    built.clear();
    versions[0] = 7;
    hostKey.currentState!.touch();
    await tester.pump();
    // Item 0 is cached offscreen, not part of the visible band.
    expect(built, isEmpty);

    controller.jumpTo(0);
    await tester.pump();
    expect(built, [0]);
    expect(find.text('0:7'), findsOneWidget);
  });

  testWidgets('window remap preserves cached estimates by item id', (
    tester,
  ) async {
    final controller = ChatListController();
    final hostKey = GlobalKey<_VersionHostState>();
    final ids = List<int>.generate(50, (i) => i + 50);
    final estimates = <int>[];
    await tester.pumpWidget(
      _VersionHost(
        key: hostKey,
        controller: controller,
        ids: ids,
        versions: <int, int>{},
        built: <int>[],
        estimateCalls: estimates,
      ),
    );
    expect(estimates.toSet(), ids.toSet());

    estimates.clear();
    hostKey.currentState!.replaceWindow([
      for (var i = 0; i < 50; i++) i,
      ...ids,
    ]);
    await tester.pump();
    expect(estimates.toSet(), {for (var i = 0; i < 50; i++) i});
    expect(estimates.length, 50);
  });

  test('extents tree updates items and materialized blocks in place', () {
    final extents = ChatListExtents(itemCount: 100);
    for (var i = 0; i < 100; i++) {
      extents.setItemExtent(i, 10);
    }
    expect(extents.total, 1000);
    expect(extents.offsetOfItem(90), 900);

    extents.setItemExtent(90, 30);
    expect(extents.total, 1020);
    expect(extents.offsetOfItem(90), 900);
    expect(extents.offsetOfItem(91), 930);
    expect(extents.offsetOfItem(100), 1020);

    extents.setBlocks(0, <double>[5, 7]);
    expect(extents.hasBlocks(0), isTrue);
    expect(extents.blockCount(0), 2);
    expect(extents.blockExtent(0, 0), 5);
    expect(extents.blockOffset(0, 1), 5);
    expect(extents.offsetOfBlock(0, 1), 5);
    expect(extents.blockAtOffset(0, 4), 0);
    expect(extents.blockAtOffset(0, 5), 1);
    expect(extents.total, 1022);

    extents.setBlockExtent(0, 1, 20);
    expect(extents.total, 1035);
    expect(extents.offsetOfItem(1), 25);
  });
}
