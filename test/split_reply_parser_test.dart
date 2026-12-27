import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/utils/split_reply_parser.dart';
import 'package:project_yanci/widgets/chat_bubble.dart';

void main() {
  group('splitReplyParagraphs', () {
    test('keeps a closed thinking block with the first visible bubble', () {
      final parts = splitReplyParagraphs(
        '<think>internal\n\nreasoning</think>\n\n第一句\n\n第二句',
      );

      expect(parts, hasLength(2));
      expect(parts.first, startsWith('<think>internal'));
      expect(parts.first, endsWith('第一句'));
      expect(parts.last, '第二句');
    });

    test('does not split an unfinished thinking block', () {
      expect(splitReplyParagraphs('<think>still\n\nworking'), [
        '<think>still\n\nworking',
      ]);
    });

    test('uses single newlines only for short plain chat lines', () {
      expect(splitReplyParagraphs('嗯\n我知道了\n等我一下'), ['嗯', '我知道了', '等我一下']);
      expect(splitReplyParagraphs('- 第一項\n- 第二項'), ['- 第一項\n- 第二項']);
    });

    test('partial streams do not guess short-line bubble boundaries', () {
      const partial = '一\n二\n三\n四\n五\n六';
      expect(
        splitReplyParagraphs(partial, allowSingleLineFallback: false),
        <String>[partial],
      );
      expect(
        splitReplyParagraphs('第一顆\n\n第二顆', allowSingleLineFallback: false),
        <String>['第一顆', '第二顆'],
      );
    });
  });

  test('model-emitted HTML wrappers never become empty bubbles', () {
    expect(
      splitReplyParagraphs(
        '第一张更好。\n\n<div class="note">\n\n第二张太规矩了。\n\n袖子盖到指节。</div>',
      ),
      <String>['第一张更好。', '第二张太规矩了。', '袖子盖到指节。'],
    );
  });

  test('HTML non-breaking-space paragraphs never become empty bubbles', () {
    expect(
      splitReplyParagraphs(
        '第一段可見內容\n\n&nbsp;\n\n'
        '第二段可見內容\n\n&#160;\n\n第三段可見內容\n\n&#xA0;',
      ),
      <String>['第一段可見內容', '第二段可見內容', '第三段可見內容'],
    );
  });

  test('HTML inside code spans is kept', () {
    expect(splitReplyParagraphs('用 `<div>` 包起來'), <String>['用 `<div>` 包起來']);
  });

  test('inline stickers are split into standalone bubble items in order', () {
    expect(splitReplyParagraphs('哼，才不理你呢。[sticker:12] 快去睡覺啦！'), <String>[
      '哼，才不理你呢。',
      '[sticker:12]',
      '快去睡覺啦！',
    ]);
    expect(splitReplyParagraphs('[sticker:ID:7][sticker:8]'), <String>[
      '[sticker:ID:7]',
      '[sticker:8]',
    ]);
    expect(splitReplyParagraphs('語法示例：`[sticker:12]` 不會被拆開'), <String>[
      '語法示例：`[sticker:12]` 不會被拆開',
    ]);
  });

  testWidgets('pure sticker bubble removes colored bubble frame decoration', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ChatBubble(
                key: ValueKey('pure-sticker'),
                text: '[sticker:12]',
                isUser: false,
                animateEntry: false,
              ),
              ChatBubble(
                key: ValueKey('normal-text'),
                text: '普通文字氣泡',
                isUser: false,
                animateEntry: false,
              ),
            ],
          ),
        ),
      ),
    );

    final stickerSurface = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('pure-sticker')),
        matching: find.byKey(const ValueKey('chat-bubble-surface')),
      ),
    );
    final textSurface = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('normal-text')),
        matching: find.byKey(const ValueKey('chat-bubble-surface')),
      ),
    );

    expect(stickerSurface.decoration, isNull);
    expect(textSurface.decoration, isNotNull);
  });
}
