import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/utils/text_safety.dart';

void main() {
  test('home-note truncation never splits an emoji grapheme', () {
    const family = '👨‍👩‍👧‍👦';
    final text = '12345678901${family}tail';

    expect(truncateGraphemes(text, 12), '12345678901$family');
  });

  test('stage tags are removed, including a truncated one', () {
    expect(stripStageTags('[softly] 慢慢說，[exhales] 我在聽'), '慢慢說，我在聽');
    expect(stripStageTags('早點睡 [exha'), '早點睡');
    expect(stripStageTags('沒有標籤'), '沒有標籤');
  });
}
