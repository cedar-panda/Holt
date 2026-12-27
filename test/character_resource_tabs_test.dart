import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/character_resource_tabs.dart';

void main() {
  Widget host({required bool showRhythm}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 320,
          child: CharacterResourceTabs(
            showRhythm: showRhythm,
            onVoice: () {},
            onSticker: () {},
            onMemory: () {},
            onRhythm: () {},
            onSaved: () {},
          ),
        ),
      ),
    ),
  );

  final rhythm = find.byIcon(Icons.schedule_rounded);
  final memory = find.byIcon(Icons.bubble_chart_outlined);
  final saved = find.byIcon(Icons.bookmark_border_rounded);

  testWidgets('rhythm leaves in RP and the other four close the gap', (
    tester,
  ) async {
    await tester.pumpWidget(host(showRhythm: true));
    final before = tester.getCenter(saved).dx - tester.getCenter(memory).dx;

    await tester.pumpWidget(host(showRhythm: false));
    await tester.pumpAndSettle();
    expect(rhythm, findsNothing);
    expect(
      tester.getCenter(saved).dx - tester.getCenter(memory).dx,
      lessThan(before),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('rhythm pops past full size, then settles', (tester) async {
    await tester.pumpWidget(host(showRhythm: true));
    final fullWidth = tester.getRect(rhythm).width;
    final restingX = tester.getCenter(rhythm).dx;

    await tester.pumpWidget(host(showRhythm: false));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host(showRhythm: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 288));
    expect(tester.getRect(rhythm).width, closeTo(fullWidth * 1.1, 0.5));

    await tester.pumpAndSettle();
    expect(tester.getRect(rhythm).width, closeTo(fullWidth, 0.01));
    expect(tester.getCenter(rhythm).dx, closeTo(restingX, 0.01));
  });
}
