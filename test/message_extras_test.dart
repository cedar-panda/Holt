import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/models/message_extras.dart';
import 'package:project_yanci/widgets/message_gestures.dart';
import 'package:project_yanci/widgets/message_quote_line.dart';
import 'package:project_yanci/widgets/message_stamps.dart';

void main() {
  group('stamp markup', () {
    test('reads faces, including ones that contain a bracket', () {
      expect(MessageStamp.facesIn('過來。\n[stamp:(^o^)]'), <String>['(^o^)']);
      expect(MessageStamp.facesIn('[stamp:[o_o]]'), <String>['[o_o]']);
      expect(MessageStamp.facesIn('沒有貼'), isEmpty);
      expect(MessageStamp.strip('[stamp:(^o^)]過來'), '過來');
    });

    test('hides finished and half-streamed markup', () {
      expect(MessageStamp.strip('過來。\n[stamp:(^o^)]'), '過來。');
      expect(MessageStamp.strip('過來。\n[stamp:(^o'), '過來。');
      expect(MessageStamp.strip('[sticker:3]'), '[sticker:3]');
    });
  });

  test('quote and stamps survive a database round trip', () {
    final message = Message(
      id: 7,
      conversationId: 'conv-a',
      text: '好啊',
      isUser: true,
      quote: const MessageQuote(fromUser: false, text: '去海邊嗎'),
      stamps: <MessageStamp>[
        MessageStamp.place(face: '(^o^)', fromUser: true, x: 0.9, y: 0.1),
      ],
    );
    final restored = Message.fromMap(message.toMap());
    expect(restored.quote!.text, '去海邊嗎');
    expect(restored.stamps.single.face, '(^o^)');
    expect(restored.stamps.single.x, 0.9);
    expect(restored.promptVisibleText, '（回覆你說的「去海邊嗎」）\n好啊');
    expect(restored.text, '好啊');
  });

  test('a stamp event is recognised as hidden', () {
    Message user(String text) =>
        Message(conversationId: 'conv-a', text: text, isUser: true);
    expect(user(MessageStamp.userEvent('(^o^)', '去海邊嗎')).isStampEvent, isTrue);
    expect(user('去海邊嗎').isStampEvent, isFalse);
  });

  test('an untold stamp stays marked until it is told', () {
    final stamp = MessageStamp.place(
      face: '(^o^)',
      fromUser: true,
      x: 0.9,
      y: 0.1,
      untold: true,
    );
    final stored = MessageStamp.encodeAll(<MessageStamp>[stamp]);
    expect(stored, contains(MessageStamp.untoldMarker));
    expect(MessageStamp.decodeAll(stored).single.untold, isTrue);

    final told = MessageStamp.encodeAll(<MessageStamp>[stamp.told]);
    expect(told, isNot(contains(MessageStamp.untoldMarker)));
    expect(MessageStamp.decodeAll(told).single.id, stamp.id);
  });

  group('MessageGestures', () {
    Future<({List<String> log})> pump(WidgetTester tester) async {
      final log = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MessageGestures(
                  onReply: () => log.add('reply'),
                  onDoubleTap: () => log.add('time'),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => log.add('tap'),
                      child: const Text('去海邊嗎'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return (log: log);
    }

    testWidgets('a long enough swipe quotes, a short one does not', (
      tester,
    ) async {
      final result = await pump(tester);
      await tester.drag(find.text('去海邊嗎'), const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(result.log, isEmpty);
      await tester.drag(find.text('去海邊嗎'), const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(result.log, <String>['reply']);
      expect(find.byType(ReplyArrow), findsNothing);
    });

    testWidgets('double tap reports without delaying the button inside', (
      tester,
    ) async {
      final result = await pump(tester);
      await tester.tap(find.text('去海邊嗎'));
      await tester.pump();
      expect(result.log, <String>['tap']);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.text('去海邊嗎'));
      await tester.pump();
      expect(result.log.where((entry) => entry == 'time'), hasLength(1));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('stamps do not change the bubble size and peel off', (
    tester,
  ) async {
    MessageStamp? removed;
    const stamp = MessageStamp(
      id: 1,
      face: '(^o^)',
      fromUser: true,
      x: 0.5,
      y: 0.5,
      angle: 0.2,
    );
    Widget app(List<MessageStamp> stamps) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: IntrinsicWidth(
            child: StampLayer(
              key: const ValueKey('layer'),
              stamps: stamps,
              onRemove: (value) => removed = value,
              child: const SizedBox(width: 180, height: 60),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(const <MessageStamp>[]));
    final bare = tester.getSize(find.byKey(const ValueKey('layer')));
    await tester.pumpWidget(app(const <MessageStamp>[stamp]));
    expect(tester.getSize(find.byKey(const ValueKey('layer'))), bare);

    await tester.longPress(find.text('(^o^)'));
    await tester.pumpAndSettle();
    expect(removed, stamp);
  });
}
