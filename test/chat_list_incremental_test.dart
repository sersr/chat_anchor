import 'package:chat_anchor/chat_anchor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('child relayout updates extents without laying out the list', (
    tester,
  ) async {
    final controller = ChatListController();
    final heights = <int, ValueNotifier<double>>{
      for (var i = 0; i < 30; i++) i: ValueNotifier<double>(100),
    };
    final built = <int>[];
    addTearDown(() {
      for (final notifier in heights.values) {
        notifier.dispose();
      }
    });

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
              itemCount: 30,
              itemIdBuilder: (index) => index,
              itemEstimateBuilder: (_) => 100,
              itemBuilder: (context, index) {
                built.add(index);
                return ValueListenableBuilder<double>(
                  valueListenable: heights[index]!,
                  builder: (context, height, _) =>
                      SizedBox(key: ValueKey('item-$index'), height: height),
                );
              },
            ),
          ),
        ),
      ),
    );
    final render = tester.allRenderObjects
        .whereType<ChatListRenderObject>()
        .single;
    expect(render.debugNeedsLayout, isFalse);
    final extentBefore = controller.maxScrollExtent;
    built.clear();

    controller.jumpTo(100);
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(const ValueKey('item-1'))).dy, 0);
    built.clear();

    // Grow the item above the viewport. Its subtree relayouts, reports the new
    // height to the list, and the list shifts offsets without a band layout.
    heights[0]!.value = 150;
    expect(render.debugNeedsLayout, isFalse);
    await tester.pump();
    expect(render.debugNeedsLayout, isFalse);
    expect(built, isEmpty);
    expect(controller.pixels, 150);
    expect(tester.getTopLeft(find.byKey(const ValueKey('item-1'))).dy, 0);
    expect(controller.maxScrollExtent, extentBefore + 50);
  });

  testWidgets('unchanged child size keeps list layout fully untouched', (
    tester,
  ) async {
    final controller = ChatListController();
    final label = ValueNotifier<String>('a');
    addTearDown(label.dispose);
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
              itemCount: 20,
              itemIdBuilder: (index) => index,
              itemEstimateBuilder: (_) => 100,
              itemBuilder: (context, index) {
                if (index != 1) return const SizedBox(height: 100);
                return ValueListenableBuilder<String>(
                  valueListenable: label,
                  builder: (context, value, _) =>
                      SizedBox(height: 100, child: Text(value)),
                );
              },
            ),
          ),
        ),
      ),
    );
    final render = tester.allRenderObjects
        .whereType<ChatListRenderObject>()
        .single;
    expect(render.debugNeedsLayout, isFalse);

    label.value = 'b';
    await tester.pump();
    expect(render.debugNeedsLayout, isFalse);
    expect(controller.pixels, 0);
    expect(find.text('b'), findsOneWidget);
  });
}
