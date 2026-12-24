import 'dart:async';

import 'package:chat_anchor/chat_anchor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _Item {
  const _Item(this.id, this.height);

  final int id;
  final double height;
}

List<_Item> _buildItems(int count) {
  return List<_Item>.generate(count, (int index) {
    return _Item(1000 + index, 48 + (index * 37) % 90);
  });
}

Widget _app({
  required ChatAnchorController controller,
  required List<_Item> items,
  ChatJumpTransition transition = ChatJumpTransition.none,
  double alignment = 0.32,
  bool reverse = true,
  ItemExtentBuilder? extentBuilder,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ChatAnchorView(
        controller: controller,
        reverse: reverse,
        transition: transition,
        alignment: alignment,
        itemCount: items.length,
        itemExtentBuilder: extentBuilder,
        itemIdBuilder: (int index) => items[index].id,
        itemBuilder: (BuildContext context, int index) {
          return SizedBox(
            key: ValueKey<String>('item_${items[index].id}'),
            height: items[index].height,
            child: ChatMessageHighlight(
              messageId: items[index].id,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('message ${items[index].id}'),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Pumps frames until [future] completes, because a jump intentionally spans
/// several frames (capture, reposition, transition).
Future<ChatJumpResult> _jump(
  WidgetTester tester,
  Future<ChatJumpResult> future,
) async {
  ChatJumpResult? result;
  Object? failure;
  unawaited(
    future.then(
      (ChatJumpResult value) => result = value,
      onError: (Object error) => failure = error,
    ),
  );
  for (
    var frame = 0;
    frame < 180 && result == null && failure == null;
    frame++
  ) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  final error = failure;
  if (error != null) {
    throw error;
  }
  final value = result;
  if (value == null) {
    fail('jump did not finish after 180 frames');
  }
  return value;
}

void main() {
  testWidgets('lands a far message at the requested alignment (reversed)', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(200);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[150].id));
    await tester.pump();

    expect(result.status, ChatJumpStatus.landed);
    expect(result.index, 150);
    expect(result.exact, isTrue);

    final viewport = tester.getSize(find.byType(ChatAnchorView)).height;
    final rect = tester.getRect(
      find.byKey(ValueKey<String>('item_${items[150].id}')),
    );
    expect(rect.top, moreOrLessEquals(viewport * 0.32, epsilon: 1));
  });

  testWidgets(
    'lands a far message at the requested alignment (reversed false)',
    (WidgetTester tester) async {
      final items = _buildItems(200);
      final controller = ChatAnchorController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          controller: controller,
          items: items,
          reverse: false,
          alignment: 0.5,
        ),
      );
      await tester.pump();

      final result = await _jump(
        tester,
        controller.jumpToMessage(items[160].id),
      );
      await tester.pump();

      expect(result.status, ChatJumpStatus.landed);
      expect(result.exact, isTrue);

      final viewport = tester.getSize(find.byType(ChatAnchorView)).height;
      final rect = tester.getRect(
        find.byKey(ValueKey<String>('item_${items[160].id}')),
      );
      expect(rect.top, moreOrLessEquals(viewport * 0.5, epsilon: 1));
    },
  );

  testWidgets('reaches targets far outside the built range', (
    WidgetTester tester,
  ) async {
    for (final int target in <int>[300, 480, 541]) {
      final items = _buildItems(600);
      final controller = ChatAnchorController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(controller: controller, items: items));
      await tester.pump();

      final result = await _jump(
        tester,
        controller.jumpToMessage(items[target].id),
      );
      await tester.pump();

      expect(result.status, ChatJumpStatus.landed);
      expect(result.index, target);
      expect(result.exact, isTrue, reason: 'target $target should be aligned');

      final viewport = tester.getSize(find.byType(ChatAnchorView)).height;
      final rect = tester.getRect(
        find.byKey(ValueKey<String>('item_${items[target].id}')),
      );
      expect(rect.top, moreOrLessEquals(viewport * 0.32, epsilon: 1));
    }
  });

  testWidgets('keeps the oldest message fully visible at the boundary', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(200);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[0].id));
    await tester.pump();

    expect(result.status, ChatJumpStatus.landed);
    final viewport = tester.getSize(find.byType(ChatAnchorView)).height;
    final rect = tester.getRect(
      find.byKey(ValueKey<String>('item_${items[0].id}')),
    );
    expect(rect.top, greaterThanOrEqualTo(-0.5));
    expect(rect.bottom, lessThanOrEqualTo(viewport + 0.5));
  });

  testWidgets('uses the extents from itemExtentBuilder in a single pass', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(200);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        controller: controller,
        items: items,
        extentBuilder: (int index, SliverLayoutDimensions dimensions) =>
            items[index].height,
      ),
    );
    await tester.pump();

    final result = await _jump(tester, controller.jumpToIndex(180));
    await tester.pump();

    expect(result.landed, isTrue);
    expect(result.exact, isTrue);
  });

  testWidgets('reports a missing message', (WidgetTester tester) async {
    final items = _buildItems(40);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(-1));
    expect(result.status, ChatJumpStatus.notFound);
  });

  testWidgets('highlights the target after landing', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(120);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    await _jump(tester, controller.jumpToMessage(items[90].id));
    await tester.pump();

    final decorated = tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byKey(ValueKey<String>('item_${items[90].id}')),
        matching: find.byType(DecoratedBox),
      ),
    );
    expect(
      decorated.any((DecoratedBox box) {
        final decoration = box.decoration;
        return decoration is BoxDecoration && (decoration.color?.a ?? 0) > 0.01;
      }),
      isTrue,
    );
  });

  testWidgets('a played highlight does not replay when the row rebuilds', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(120);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    final target = items[90];
    final key = ValueKey<String>('item_${target.id}');
    final result = await _jump(tester, controller.jumpToMessage(target.id));
    await tester.pump();
    expect(_highlightAlpha(tester, key), isNotNull);

    await tester.pump(const Duration(seconds: 2));
    expect(_highlightAlpha(tester, key), isNull);

    final position = controller.scrollController.position;
    position.jumpTo(0);
    await tester.pump();
    expect(find.byKey(key), findsNothing);

    position.jumpTo(result.offset!);
    await tester.pump();
    expect(find.byKey(key), findsOneWidget);
    await tester.pump();
    expect(_highlightAlpha(tester, key), isNull);
  });

  testWidgets('a newer jump cancels the one in flight', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(200);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller: controller, items: items));
    await tester.pump();

    ChatJumpResult? first;
    ChatJumpResult? second;
    unawaited(
      controller
          .jumpToMessage(items[60].id)
          .then((ChatJumpResult value) => first = value),
    );
    unawaited(
      controller
          .jumpToMessage(items[180].id)
          .then((ChatJumpResult value) => second = value),
    );
    for (
      var frame = 0;
      frame < 200 && (first == null || second == null);
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(first?.status, ChatJumpStatus.cancelled);
    expect(second?.status, ChatJumpStatus.landed);
  });

  testWidgets('reports interpolated offsets while the slide runs', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(300);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    final reported = <double>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationListener<ScrollUpdateNotification>(
            onNotification: (ScrollUpdateNotification notification) {
              reported.add(notification.metrics.pixels);
              return false;
            },
            child: Scrollbar(
              controller: controller.scrollController,
              child: ChatAnchorView(
                controller: controller,
                transition: ChatJumpTransition.slide,
                duration: const Duration(milliseconds: 200),
                itemCount: items.length,
                itemIdBuilder: (int index) => items[index].id,
                itemBuilder: (BuildContext context, int index) => SizedBox(
                  height: items[index].height,
                  child: Text('message ${items[index].id}'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[260].id));
    expect(result.status, ChatJumpStatus.landed);

    final landed = result.offset!;
    final intermediate = reported
        .where((double pixels) => pixels > 1 && pixels < landed - 1)
        .toSet();
    expect(
      intermediate.length,
      greaterThan(2),
      reason: 'the slide should report positions between the two pages',
    );
    expect(controller.scrollController.position.pixels, closeTo(landed, 1));
  });

  testWidgets('scroll listeners see one movement without flapping', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(300);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    final reported = <double>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationListener<ScrollNotification>(
            onNotification: (ScrollNotification notification) {
              reported.add(notification.metrics.pixels);
              return false;
            },
            child: Scrollbar(
              controller: controller.scrollController,
              child: ChatAnchorView(
                controller: controller,
                transition: ChatJumpTransition.slide,
                duration: const Duration(milliseconds: 200),
                itemCount: items.length,
                itemIdBuilder: (int index) => items[index].id,
                itemBuilder: (BuildContext context, int index) => SizedBox(
                  height: items[index].height,
                  child: Text('message ${items[index].id}'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[260].id));
    expect(result.status, ChatJumpStatus.landed);

    final landed = result.offset!;
    for (var index = 1; index < reported.length; index++) {
      expect(
        reported[index],
        greaterThanOrEqualTo(reported[index - 1] - 0.01),
        reason:
            'a scrollbar receiving these metrics would jump back and forth: '
            '${reported[index - 1]} then ${reported[index]}',
      );
    }
    expect(reported.last, closeTo(landed, 1));
  });

  testWidgets('scroll metrics are corrected once the jump is over', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(300);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    final metrics = <ScrollMetrics>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationListener<ScrollMetricsNotification>(
            onNotification: (ScrollMetricsNotification notification) {
              metrics.add(notification.metrics);
              return false;
            },
            child: ChatAnchorView(
              controller: controller,
              transition: ChatJumpTransition.slide,
              duration: const Duration(milliseconds: 200),
              itemCount: items.length,
              itemIdBuilder: (int index) => items[index].id,
              itemBuilder: (BuildContext context, int index) => SizedBox(
                height: items[index].height,
                child: Text('message ${items[index].id}'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[260].id));
    await tester.pump();

    expect(result.status, ChatJumpStatus.landed);
    expect(
      metrics,
      isNotEmpty,
      reason: 'a scrollbar needs the real extents once the jump has landed',
    );
    final last = metrics.last;
    final position = controller.scrollController.position;
    expect(last.pixels, closeTo(position.pixels, 0.01));
    expect(last.maxScrollExtent, closeTo(position.maxScrollExtent, 0.01));
  });

  testWidgets('reports a steady extent while a lazy list scrolls', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(600);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    final reported = <double>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationListener<ScrollNotification>(
            onNotification: (ScrollNotification notification) {
              if (notification is ScrollUpdateNotification) {
                reported.add(notification.metrics.maxScrollExtent);
              }
              return false;
            },
            child: ChatAnchorView(
              controller: controller,
              itemCount: items.length,
              itemIdBuilder: (int index) => items[index].id,
              itemBuilder: (BuildContext context, int index) => SizedBox(
                height: items[index].height,
                child: Text('message ${items[index].id}'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final position = controller.scrollController.position;
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    // Let the reported extent settle on where the list really is.
    for (var step = 0; step < 40; step++) {
      position.jumpTo(position.pixels + 24);
      await tester.pump();
    }

    final raw = <double>[];
    reported.clear();
    for (var step = 0; step < 40; step++) {
      position.jumpTo(position.pixels + 24);
      await tester.pump();
      raw.add(position.maxScrollExtent);
    }

    double largestStep(List<double> values) {
      var largest = 0.0;
      for (var index = 1; index < values.length; index++) {
        final step = (values[index] - values[index - 1]).abs();
        if (step > largest) {
          largest = step;
        }
      }
      return largest;
    }

    expect(reported, isNotEmpty);
    // A lazily built list revises its extent estimate on almost every frame.
    // Passing those revisions on moves a scrollbar thumb backwards.
    expect(
      largestStep(reported),
      lessThan(largestStep(raw) * 0.35),
      reason:
          'raw step ${largestStep(raw)}, reported step '
          '${largestStep(reported)}',
    );
  });

  testWidgets('a reported offset never moves the position', (
    WidgetTester tester,
  ) async {
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);

    Widget build(int count) {
      return MaterialApp(
        home: ListView.builder(
          controller: controller.scrollController,
          itemCount: count,
          itemBuilder: (BuildContext context, int index) =>
              SizedBox(height: 48, child: Text('message $index')),
        ),
      );
    }

    await tester.pumpWidget(build(100));
    await tester.pump();
    controller.scrollController.jumpTo(1000);
    await tester.pump();

    final position =
        controller.scrollController.position as ChatAnchorScrollPosition;
    position.displayPixels = 0;

    // Growing the list changes the content dimensions, which makes the
    // framework decide whether the offset still fits. The reported offset must
    // stay out of that decision.
    await tester.pumpWidget(build(400));
    await tester.pump();

    expect(position.pixels, closeTo(1000, 0.01));
    position.displayPixels = null;
  });

  testWidgets('slide transition finishes and cleans up', (
    WidgetTester tester,
  ) async {
    final items = _buildItems(160);
    final controller = ChatAnchorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        controller: controller,
        items: items,
        transition: ChatJumpTransition.slide,
      ),
    );
    await tester.pump();

    final result = await _jump(tester, controller.jumpToMessage(items[130].id));
    await tester.pump();

    expect(result.landed, isTrue);
    // The rasterizer must have produced a frame, otherwise the jump silently
    // degrades to an instant reposition.
    expect(result.animated, isTrue);
    expect(find.byType(RawImage), findsNothing);
    expect(controller.isJumping, isFalse);
  }, timeout: const Timeout(Duration(seconds: 30)));
}

/// Alpha of the highlight painted inside the row [key], or null when none is.
double? _highlightAlpha(WidgetTester tester, Key key) {
  if (find.byKey(key).evaluate().isEmpty) {
    return null;
  }
  for (final box in tester.widgetList<DecoratedBox>(
    find.descendant(of: find.byKey(key), matching: find.byType(DecoratedBox)),
  )) {
    final decoration = box.decoration;
    if (decoration is BoxDecoration && (decoration.color?.a ?? 0) > 0.01) {
      return decoration.color!.a;
    }
  }
  return null;
}
