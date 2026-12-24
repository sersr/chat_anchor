import 'package:chat_anchor_example/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var frame = 0; frame < 200 && !condition(); frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('jumps to the oldest message from the app bar', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ChatAnchorExampleApp());
    await tester.pump();

    await tester.tap(find.byIcon(Icons.north));
    await _pumpUntil(
      tester,
      () => find.textContaining('落到').evaluate().isNotEmpty,
    );

    expect(find.textContaining('落到'), findsOneWidget);
  });

  testWidgets('random jump lands somewhere reachable', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ChatAnchorExampleApp());
    await tester.pump();

    await tester.tap(find.text('远端跳转'));
    await _pumpUntil(
      tester,
      () => find.textContaining('落到').evaluate().isNotEmpty,
    );

    expect(find.textContaining('落到'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
