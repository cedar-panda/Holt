import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/bubble_action_panel.dart';
import 'package:project_yanci/widgets/even_selection_highlight.dart';
import 'package:project_yanci/widgets/message_gestures.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> pump(
    WidgetTester tester, {
    ValueChanged<String>? onStamp,
    VoidCallback? onReply,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: MessageGestures(
            onReply: onReply ?? () {},
            onDoubleTap: () {},
            child: BubbleSelectionArea(
              onStamp: onStamp,
              child: const Text('hello there friend'),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('long press on text offers stamps next to the text actions', (
    tester,
  ) async {
    String? picked;
    await pump(tester, onStamp: (face) => picked = face);
    await tester.longPress(find.text('hello there friend'));
    await tester.pumpAndSettle();
    expect(find.byType(BubbleActionPanel), findsOneWidget);

    await tester.tap(find.text('👍'));
    await tester.pumpAndSettle();
    expect(picked, '👍');
    expect(find.byType(BubbleActionPanel), findsNothing);
  });

  testWidgets('without a stamp callback only the text actions show', (
    tester,
  ) async {
    await pump(tester);
    await tester.longPress(find.text('hello there friend'));
    await tester.pumpAndSettle();
    expect(find.byType(BubbleActionPanel), findsOneWidget);
    expect(find.text('👍'), findsNothing);
  });

  testWidgets(
    'dragging beside a handle moves the selection, not the bubble',
    (tester) async {
      var replies = 0;
      await pump(tester, onReply: () => replies++);
      final text = tester.getRect(find.text('hello there friend'));
      await tester.longPressAt(text.centerLeft + const Offset(4, 0));
      await tester.pumpAndSettle();
      final region = tester.state<SelectableRegionState>(
        find.byType(SelectableRegion),
      );
      final before = region.selectionEndpoints.last.point;
      final handle =
          tester.getTopLeft(find.byType(SelectableRegion)) +
          before +
          const Offset(14, 4);
      await tester.dragFrom(handle, const Offset(90, 0));
      await tester.pumpAndSettle();
      expect(replies, 0);
      expect(
        region.selectionEndpoints.last.point.dx,
        greaterThan(before.dx + 40),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  test('boxes on one line join into a single highlight, lines stay apart', () {
    const ltr = TextDirection.ltr;
    final rects = evenSelectionRects(const <ui.TextBox>[
      ui.TextBox.fromLTRBD(0, 0, 40, 24, ltr),
      ui.TextBox.fromLTRBD(40, 0, 48, 24, ltr),
      ui.TextBox.fromLTRBD(48, 0, 90, 24, ltr),
      ui.TextBox.fromLTRBD(0, 24, 30, 48, ltr),
    ]);
    expect(rects, const <Rect>[
      Rect.fromLTRB(0, 0, 90, 24),
      Rect.fromLTRB(0, 24, 30, 48),
    ]);
  });
}
