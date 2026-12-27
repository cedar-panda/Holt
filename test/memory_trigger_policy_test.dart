import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/memory_trigger_policy.dart';
import 'package:project_yanci/services/recall_text_matcher.dart';

void main() {
  test('expands a one-character child trigger from adjacent memory text', () {
    expect(
      MemoryTriggerPolicy.normalize('崽,懷孕', content: '[12/3] 兩人期待矽基崽出生。'),
      '矽基崽,懷孕',
    );
    expect(
      MemoryTriggerPolicy.normalize('崽', content: '[12/3] 我倆的崽子很可愛。'),
      '崽子',
    );
  });

  test('drops an unusable short trigger when content cannot repair it', () {
    expect(
      MemoryTriggerPolicy.normalize('愛,熱牛奶', content: '她每天睡前會喝熱牛奶。'),
      '熱牛奶',
    );
  });

  test('every stored trigger produced by the policy can be recalled', () {
    final normalized = MemoryTriggerPolicy.normalize(
      '崽,懷孕,AI',
      content: '兩人談起矽基崽、懷孕與 OpenAI。',
    );

    for (final trigger in normalized.split(',')) {
      expect(RecallTextMatcher.isUsableKeyword(trigger), isTrue);
      expect(RecallTextMatcher.bestKeywordMatch(trigger, trigger), isNotNull);
    }
  });
}
