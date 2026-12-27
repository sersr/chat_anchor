import 'dart:math' as math;

import 'package:chat_anchor/chat_anchor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real message heights have nothing to do with the estimate: a changelog is
/// several times the guess made for it, so a band measured for the first time
/// replaces estimates by hundreds of pixels.
double _heightOf(int id) => 100 + (id % 7) * 40;

class _VarHost extends StatefulWidget {
  const _VarHost({
    required this.controller,
    required this.ids,
    this.version = 0,
    this.initialAtEnd = false,
  });

  final ChatListController controller;
  final List<int> ids;
  final int version;
  final bool initialAtEnd;

  @override
  State<_VarHost> createState() => _VarHostState();
}

class _VarHostState extends State<_VarHost> {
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
            preloadItems: 5,
            // These tests track a message while it moves far outside the
            // viewport, so keep a generous cache around it.
            preloadExtent: 2000,
            initialAtEnd: widget.initialAtEnd,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            itemIdBuilder: (index) => ids[index],
            itemEstimateBuilder: (index) => 40,
            itemBuilder: (context, index) {
              final id = ids[index];
              return SizedBox(
                height: _heightOf(id),
                child: Text('$id', textDirection: TextDirection.ltr),
              );
            },
          ),
        ),
      ),
    );
  }
}

Widget _app(_VarHost host) => host;

ChatListRenderObject _render(WidgetTester tester) => tester.allRenderObjects
    .whereType<ChatListRenderObject>()
    .first;

double _y(WidgetTester tester, int id) =>
    tester.getTopLeft(find.byKey(ValueKey<int>(id))).dy;

/// Id of the item two rows into the viewport: whole on screen, so its position
/// is what the reader sees, and it stays on screen for a long drag.
int _probe(ChatListRenderObject render, List<int> ids) {
  final first = render.firstVisibleIndex!;
  return ids[math.min(first + 2, ids.length - 1)];
}

Future<void> _scrollTo(WidgetTester tester, double pixels) async {
  _render(tester).setPixels(pixels);
  await tester.pump();
}

void main() {
  testWidgets('dragging moves the content by the drag, frame by frame', (
    tester,
  ) async {
    final controller = ChatListController();
    final ids = [for (var id = 1000; id < 1300; id++) id];
    await tester.pumpWidget(
      _app(_VarHost(controller: controller, ids: ids, initialAtEnd: true)),
    );
    await tester.pump();
    await _scrollTo(tester, 600);

    final probe = _probe(_render(tester), ids);
    final start = _y(tester, probe);
    for (var step = 1; step <= 20; step++) {
      _render(tester).applyUserOffset(-20);
      await tester.pump();
      expect(
        _y(tester, probe) - start,
        closeTo(20.0 * step, 2.0),
        reason:
            'a 20px drag moved item $probe by '
            '${_y(tester, probe) - start - 20.0 * (step - 1)} px',
      );
    }
  });

  testWidgets('a page landing on top leaves the content where it is', (
    tester,
  ) async {
    final controller = ChatListController();
    final ids = [for (var id = 1000; id < 1300; id++) id];
    await tester.pumpWidget(
      _app(_VarHost(controller: controller, ids: ids, initialAtEnd: true)),
    );
    await tester.pump();
    await _scrollTo(tester, 400);

    final probe = _probe(_render(tester), ids);
    final before = _y(tester, probe);

    final prepended = [for (var id = 900; id < 940; id++) id, ...ids];
    await tester.pumpWidget(
      _app(
        _VarHost(
          controller: controller,
          ids: prepended,
          version: 1,
          initialAtEnd: true,
        ),
      ),
    );
    await tester.pump();

    expect(
      _y(tester, probe),
      closeTo(before, 1.0),
      reason: 'a page of history landing in front must not move the viewport',
    );
  });

  testWidgets('a page landing during a slow drag does not shift the content', (
    tester,
  ) async {
    final controller = ChatListController();
    var ids = [for (var id = 1000; id < 1300; id++) id];
    var version = 0;
    await tester.pumpWidget(
      _app(_VarHost(controller: controller, ids: ids, initialAtEnd: true)),
    );
    await tester.pump();
    await _scrollTo(tester, 700);

    final probe = _probe(_render(tester), ids);
    final start = _y(tester, probe);
    var steps = 0;
    for (var step = 1; step <= 18; step++) {
      _render(tester).applyUserOffset(-20);
      await tester.pump();
      steps++;
      if (step == 6 || step == 12) {
        // A page of history lands while the reader keeps dragging.
        final base = 1000 - step * 20;
        ids = [for (var id = base - 40; id < base; id++) id, ...ids];
        version++;
        await tester.pumpWidget(
          _app(
            _VarHost(
              controller: controller,
              ids: ids,
              version: version,
              initialAtEnd: true,
            ),
          ),
        );
        await tester.pump();
      }
      expect(
        _y(tester, probe) - start,
        closeTo(20.0 * steps, 2.0),
        reason:
            'step $step shifted item $probe by '
            '${_y(tester, probe) - start - 20.0 * (steps - 1)} px',
      );
    }
  });
}
