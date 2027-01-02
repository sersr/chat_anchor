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
    this.flingVelocityScale = kChatListFlingVelocityScale,
    this.onUserScrollStart,
    this.onUserScrollChanged,
  });

  final ChatListController controller;
  final List<int> ids;
  final int version;
  final bool initialAtEnd;
  final double flingVelocityScale;
  final VoidCallback? onUserScrollStart;
  final VoidCallback? onUserScrollChanged;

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
            initialAtEnd: widget.initialAtEnd,
            flingVelocityScale: widget.flingVelocityScale,
            onUserScrollStart: widget.onUserScrollStart,
            onUserScrollChanged: widget.onUserScrollChanged,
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

ChatListRenderObject _render(WidgetTester tester) =>
    tester.allRenderObjects.whereType<ChatListRenderObject>().first;

/// Screen position of every item currently built in the visible band.
Map<int, double> _positions(WidgetTester tester) {
  final result = <int, double>{};
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final id = int.tryParse(text.data ?? '');
    if (id == null) continue;
    result[id] = tester.getTopLeft(find.byWidget(text)).dy;
  }
  return result;
}

void _expectMoved(
  Map<int, double> before,
  Map<int, double> after,
  double delta, {
  required String reason,
}) {
  final common = before.keys.where(after.containsKey).toList();
  expect(common, isNotEmpty, reason: '$reason: no item stayed on screen');
  for (final id in common) {
    expect(
      after[id]! - before[id]!,
      closeTo(delta, 2.0),
      reason:
          '$reason: item $id moved ${after[id]! - before[id]! - delta} px off',
    );
  }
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

    var previous = _positions(tester);
    for (var step = 1; step <= 20; step++) {
      _render(tester).applyUserOffset(-20);
      await tester.pump();
      final current = _positions(tester);
      _expectMoved(previous, current, 20.0, reason: 'drag step $step');
      previous = current;
    }
  });

  testWidgets(
    'reports user scroll movement even when visible indices do not change',
    (tester) async {
      final controller = ChatListController();
      final ids = [for (var id = 1000; id < 1300; id++) id];
      var calls = 0;
      await tester.pumpWidget(
        _app(
          _VarHost(
            controller: controller,
            ids: ids,
            initialAtEnd: true,
            onUserScrollChanged: () => calls++,
          ),
        ),
      );
      await tester.pump();
      final initialCalls = calls;
      expect(controller.isAtEnd, isTrue);

      _render(tester).applyUserOffset(-20);
      await tester.pump();

      expect(calls, greaterThan(initialCalls));
      expect(controller.isAtEnd, isFalse);

      final afterUserScrollCalls = calls;
      _render(tester).setPixels(100);
      await tester.pump();
      expect(calls, afterUserScrollCalls);
    },
  );

  testWidgets('notifies when a pointer interaction starts', (tester) async {
    final controller = ChatListController();
    final ids = [for (var id = 1000; id < 1300; id++) id];
    var starts = 0;
    await tester.pumpWidget(
      _app(
        _VarHost(
          controller: controller,
          ids: ids,
          initialAtEnd: true,
          onUserScrollStart: () => starts++,
        ),
      ),
    );
    await tester.pump();

    final gesture = await tester.startGesture(const Offset(100, 200));
    await tester.pump();
    expect(starts, 1);
    await gesture.up();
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

    final before = _positions(tester);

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

    final after = _positions(tester);
    _expectMoved(
      before,
      after,
      0.0,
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

    var previous = _positions(tester);
    for (var step = 1; step <= 18; step++) {
      _render(tester).applyUserOffset(-20);
      await tester.pump();
      final current = _positions(tester);
      _expectMoved(previous, current, 20.0, reason: 'drag step $step');
      previous = current;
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
        final landed = _positions(tester);
        _expectMoved(
          previous,
          landed,
          0.0,
          reason: 'page landing at step $step must not shift the content',
        );
        previous = landed;
      }
    }
  });

  testWidgets('fling velocity scale reduces ballistic travel', (tester) async {
    final ids = [for (var id = 1000; id < 1300; id++) id];

    Future<double> travel(double scale) async {
      final controller = ChatListController();
      await tester.pumpWidget(
        _app(
          _VarHost(
            controller: controller,
            ids: ids,
            initialAtEnd: true,
            flingVelocityScale: scale,
          ),
        ),
      );
      await tester.pump();
      await _scrollTo(tester, 600);
      final state = tester.state<ChatListViewState>(find.byType(ChatListView));
      state.goBallistic(2000);
      await tester.pump();
      for (var frame = 0; frame < 240; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final distance = _render(tester).pixels - 600;
      await tester.pumpWidget(const SizedBox());
      return distance;
    }

    final full = await travel(1.0);
    final damped = await travel(0.5);
    expect(full, greaterThan(0));
    expect(damped, greaterThan(0));
    expect(damped, lessThan(full * 0.75));
  });
}
