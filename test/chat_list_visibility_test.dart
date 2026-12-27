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
}
