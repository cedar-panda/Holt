import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/window_memory_digest.dart';

void main() {
  test('label prefers triggers and falls back to clipped content', () {
    expect(
      WindowMemoryDigest.labelFor(triggers: '搬家, 新公寓，第三個', content: '不重要'),
      '搬家／新公寓',
    );
    expect(WindowMemoryDigest.labelFor(triggers: '', content: '短句'), '短句');
    final clipped = WindowMemoryDigest.labelFor(
      triggers: ' , ',
      content: '這是一段超過十二個字的記憶正文內容',
    );
    expect(clipped.endsWith('…'), isTrue);
    expect(clipped.runes.length, 13);
  });

  test('compose is empty when nothing was recorded', () {
    expect(WindowMemoryDigest.compose(saved: const [], pending: const []), '');
    expect(
      WindowMemoryDigest.compose(saved: const [' '], pending: const []),
      '',
    );
  });

  test('compose dedupes across saved and pending and respects the cap', () {
    final text = WindowMemoryDigest.compose(
      saved: const ['搬家', '搬家', '生日'],
      pending: const ['生日', '面試'],
    );
    expect('搬家'.allMatches(text).length, 1);
    expect('生日'.allMatches(text).length, 1);
    expect(text, contains('面試'));

    final long = List<String>.generate(200, (i) => '關鍵詞$i');
    final capped = WindowMemoryDigest.compose(saved: long, pending: const []);
    expect(capped, contains('關鍵詞0'));
    expect(capped, isNot(contains('關鍵詞199')));
  });
}
