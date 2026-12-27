import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/pressable_scale.dart';

void main() {
  testWidgets('shrinks on press, springs back once the finger scrolls', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: PressableScale(
            child: GestureDetector(
              onTap: () => taps++,
              child: const SizedBox(width: 120, height: 60, child: Text('card')),
            ),
          ),
        ),
      ),
    );
    double scale() => tester
        .widget<AnimatedScale>(find.byType(AnimatedScale))
        .scale;

    await tester.tap(find.text('card'));
    await tester.pumpAndSettle();
    expect(taps, 1);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('card')),
    );
    await tester.pump();
    expect(scale(), PressableScale.pressedScale);
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(scale(), 1);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
