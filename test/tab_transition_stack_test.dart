import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/tab_transition_stack.dart';

void main() {
  Widget host(int index, {bool reduceMotion = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(
        body: TabTransitionStack(
          index: index,
          children: const [Text('left'), TextField(), Text('right')],
        ),
      ),
    ),
  );

  testWidgets('both pages show while switching, then only the new one', (
    tester,
  ) async {
    await tester.pumpWidget(host(0));
    final restingX = tester.getTopLeft(find.text('left')).dx;

    await tester.pumpWidget(host(2));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('left'), findsOneWidget);
    expect(tester.getTopLeft(find.text('left')).dx, restingX);
    expect(tester.getTopLeft(find.text('right')).dx, restingX);

    await tester.pumpAndSettle();
    expect(find.text('left'), findsNothing);
    expect(tester.getTopLeft(find.text('right')).dx, restingX);
  });

  testWidgets('pages keep their state across switches', (tester) async {
    await tester.pumpWidget(host(1));
    await tester.enterText(find.byType(TextField), 'draft');
    await tester.pumpWidget(host(0));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host(1));
    await tester.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
  });

  testWidgets('reduced motion switches at once', (tester) async {
    await tester.pumpWidget(host(0, reduceMotion: true));
    await tester.pumpWidget(host(2, reduceMotion: true));
    expect(find.text('left'), findsNothing);
    expect(find.text('right'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
