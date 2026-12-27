import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/widgets/continuation_sheet.dart';
import 'package:project_yanci/widgets/gradient_background.dart';

void main() {
  RpChapterContinuationSource source(String id) => RpChapterContinuationSource(
    conversation: Conversation(id: id, title: 'window $id'),
    lastMessageAt: DateTime(2026, 8, 1, 9, 30),
    messages: [
      Message(conversationId: id, text: 'last line of $id', isUser: false),
    ],
    summaries: const [],
  );

  Future<void> openSheet(
    WidgetTester tester, {
    ChatAdaptiveColors? colors,
    ValueChanged<ContinuationChoice?>? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final choice = await showContinuationSheet(
                  context: context,
                  isRp: false,
                  sources: [source('a'), source('b')],
                  messageBuilder: (message) => Text(message.text),
                  adaptiveColors: colors,
                );
                onResult?.call(choice);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('picks another window, then lets the character start', (
    tester,
  ) async {
    ContinuationChoice? choice;
    await openSheet(tester, onResult: (value) => choice = value);
    expect(find.textContaining('last line of a'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('continuation-window-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('window b'));
    await tester.pumpAndSettle();
    expect(find.textContaining('last line of b'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('continuation-character-first-action')),
    );
    await tester.pumpAndSettle();
    expect(choice?.source.conversation.id, 'b');
    expect(choice?.characterFirst, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (name, surface) in [
    ('dark', const Color(0xFF201C1C)),
    ('light', const Color(0xFFF6F4F2)),
  ]) {
    testWidgets('text contrasts with a $name background', (tester) async {
      await openSheet(
        tester,
        // 使用者手選的氣泡字色跟底色一樣，面板不能照抄。
        colors: (surface: surface, text: surface),
      );

      final title = tester.widget<Text>(find.text('window a'));
      final a = title.style!.color!.computeLuminance();
      final b = surface.computeLuminance();
      final ratio = a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
      expect(ratio, greaterThan(4.5));
    });
  }
}
