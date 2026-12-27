import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/dissolve_out.dart';

void main() {
  testWidgets('dissolving item gives its place to the next one', (
    tester,
  ) async {
    Widget page({required bool dissolving}) => MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            DissolveOut(
              dissolving: dissolving,
              child: const SizedBox(height: 80, child: Text('first')),
            ),
            const Text('second'),
          ],
        ),
      ),
    );

    await tester.pumpWidget(page(dissolving: false));
    final before = tester.getTopLeft(find.text('second')).dy;
    await tester.pumpWidget(page(dissolving: true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('second')).dy, before - 80);
  });
}
