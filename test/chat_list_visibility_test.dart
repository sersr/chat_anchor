import 'package:chat_anchor/chat_anchor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('item visibility follows the viewport and pauses cached items', (
    tester,
  ) async {
    final controller = ChatListController();
    final ids = List<int>.generate(100, (i) => i);
    final visibleById = <int, ValueListenable<bool>>{};

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 300,
            child: ChatListView(
              controller: controller,
              itemCount: ids.length,
              initialAtEnd: false,
              cacheItems: 50,
              cacheExtent: 5000,
              itemIdBuilder: (index) => ids[index],
              itemEstimateBuilder: (index) => 50,
              itemVisibilityBuilder: (context, index, visible, child) {
                visibleById[ids[index]] = visible;
                return child;
              },
              itemBuilder: (context, index) {
                return SizedBox(height: 50, child: Text('${ids[index]}'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final first = controller.firstVisibleIndex!;
    final last = controller.lastVisibleIndex!;
    for (final entry in visibleById.entries) {
      expect(
        entry.value.value,
        entry.key >= first && entry.key <= last,
        reason: 'id ${entry.key}',
      );
    }
    expect(visibleById.values.any((v) => v.value), isTrue);

    controller.jumpTo(1000);
    await tester.pump();
    await tester.pump();
    final nextFirst = controller.firstVisibleIndex!;
    final nextLast = controller.lastVisibleIndex!;
    expect(nextFirst, greaterThan(first));
    expect(visibleById.values.any((v) => v.value), isTrue);
    expect(visibleById.values.any((v) => !v.value), isTrue);
    for (final entry in visibleById.entries) {
      expect(
        entry.value.value,
        entry.key >= nextFirst && entry.key <= nextLast,
        reason: 'after jump id ${entry.key}',
      );
    }
  });

  testWidgets('top padding does not hide the item partially above the edge', (
    tester,
  ) async {
    final controller = ChatListController();
    final ids = List<int>.generate(40, (i) => i);
    final visibleById = <int, ValueListenable<bool>>{};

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
              initialAtEnd: false,
              cacheItems: 2,
              cacheExtent: 0,
              padding: const EdgeInsets.fromLTRB(10, 100, 10, 20),
              itemIdBuilder: (index) => ids[index],
              itemEstimateBuilder: (index) => 50,
              itemVisibilityBuilder: (context, index, visible, child) {
                visibleById[ids[index]] = visible;
                return child;
              },
              itemBuilder: (context, index) {
                return SizedBox(height: 50, child: Text('${ids[index]}'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The viewport starts at extent -100, so item 0 is fully visible below the
    // top gap even before the list scrolls.
    expect(controller.firstVisibleIndex, 0);
    expect(visibleById[0]!.value, isTrue);

    // Scrolling by 120 leaves the bottom 30 pixels of item 0 on screen. That
    // sliver is inside the top padding area and must still report visible.
    controller.jumpTo(120);
    await tester.pump();
    expect(controller.firstVisibleIndex, 0);
    expect(visibleById[0]!.value, isTrue);
    expect(tester.getTopLeft(find.text('0')).dy, lessThan(0));
    expect(tester.getBottomLeft(find.text('0')).dy, greaterThan(0));

    // 95 is below the top padding: item 0 starts 5 pixels down.
    controller.jumpTo(95);
    await tester.pump();
    expect(controller.firstVisibleIndex, 0);
    expect(visibleById[0]!.value, isTrue);
    expect(tester.getTopLeft(find.text('0')).dy, 5);
  });
}
