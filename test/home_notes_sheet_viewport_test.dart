import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/home_screen.dart';

void main() {
  testWidgets('notes sheet stays above the keyboard and scrolls to the end', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: 320),
          ),
          child: Scaffold(
            body: HomeNotesSheetViewport(
              builder: (context, scrollController) => Material(
                key: const ValueKey('notes-sheet-test-surface'),
                child: ListView.builder(
                  controller: scrollController,
                  key: const ValueKey('notes-sheet-test-list'),
                  itemCount: 20,
                  itemExtent: 48,
                  itemBuilder: (_, index) => Text('便箋 $index'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final sheetRect = tester.getRect(
      find.byKey(const ValueKey('notes-sheet-test-surface')),
    );
    expect(sheetRect.bottom, lessThanOrEqualTo(524));

    await tester.drag(
      find.byKey(const ValueKey('notes-sheet-test-list')),
      const Offset(0, -360),
    );
    await tester.pumpAndSettle();
    final expandedRect = tester.getRect(
      find.byKey(const ValueKey('notes-sheet-test-surface')),
    );
    // With a large keyboard inset the sheet may already consume all of the
    // remaining viewport; dragging must never make it smaller or obstructed.
    expect(expandedRect.top, lessThanOrEqualTo(sheetRect.top));
    expect(expandedRect.height, greaterThanOrEqualTo(sheetRect.height));
    expect(expandedRect.bottom, lessThanOrEqualTo(524));

    await tester.scrollUntilVisible(
      find.text('便箋 19'),
      300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('notes-sheet-test-list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('便箋 19'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
