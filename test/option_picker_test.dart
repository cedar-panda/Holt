import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:project_yanci/utils/markdown_headings.dart';
import 'package:project_yanci/widgets/option_picker.dart';
import 'package:project_yanci/widgets/reveal_when_grown.dart';

void main() {
  testWidgets('search stays put while the model list scrolls', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OptionPickerField<String>(
            title: 'Model',
            searchable: true,
            selected: 'model-39',
            options: [
              for (var i = 0; i < 40; i++)
                PickerOption(
                  'model-$i',
                  'model-$i',
                  caption: 'source-${i % 2}',
                ),
            ],
            onChanged: (value) => picked = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(OptionPickerField<String>));
    await tester.pumpAndSettle();

    final card = tester.getSize(find.byType(ListView));
    expect(card.height, lessThan(800 * 0.62));
    // 目前用的排最前面。
    expect(find.text('model-39').hitTestable(), findsOneWidget);

    final search = find.byKey(const ValueKey('option-picker-search'));
    final before = tester.getTopLeft(search);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(search), before);

    await tester.enterText(search, 'source-1 27');
    await tester.pumpAndSettle();
    expect(find.text('model-26'), findsNothing);
    await tester.tap(find.text('model-27'));
    await tester.pumpAndSettle();
    expect(picked, 'model-27');
  });

  testWidgets('a section opened near the bottom scrolls fully into view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var open = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            const SizedBox(height: 560),
            StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return RevealWhenGrown(
                  trigger: open ? 'a' : null,
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    child: SizedBox(
                      key: const ValueKey('body'),
                      height: open ? 200 : 0,
                      width: 390,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 300),
          ],
        ),
      ),
    );
    update(() => open = true);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('body'))).dy,
      lessThanOrEqualTo(600),
    );
  });

  test('markdown headings stay within two points of the body', () {
    final sheet = MarkdownStyleSheet().withCappedHeadings(
      const TextStyle(fontSize: 15),
    );
    expect(
      [
        sheet.h1,
        sheet.h2,
        sheet.h3,
        sheet.h4,
        sheet.h5,
        sheet.h6,
      ].map((style) => style!.fontSize),
      <double>[17, 16, 15, 15, 15, 15],
    );
  });
}
