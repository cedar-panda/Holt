import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/adaptive_sheet.dart';

void main() {
  for (final surface in const [null, Color(0xFF16202C), Color(0xFFF3EDE4)]) {
    testWidgets('confirm is readable and returns the choice on $surface', (
      tester,
    ) async {
      final colors = AdaptiveSheetColors(
        surface == null ? null : (surface: surface, text: surface),
      );
      final results = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await showAdaptiveConfirm(
                  context: context,
                  colors: colors,
                  preset: null,
                  title: 'Delete note?',
                  message: 'It cannot be restored.',
                  confirmLabel: 'Delete',
                  destructive: true,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (surface != null) {
        for (final label in ['Delete note?', 'Delete']) {
          final color = tester.widget<Text>(find.text(label)).style!.color!;
          final a = color.computeLuminance() + 0.05;
          final b = surface.computeLuminance() + 0.05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
        }
      }
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(results, [true]);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(results, [true, false]);
    });
  }
}
