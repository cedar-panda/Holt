import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/bio_clock_routine_evidence.dart';

void main() {
  bool own(String reply, {String activity = '喝咖啡'}) =>
      BioClockRoutineEvidence.isOwnRoutine(
        visibleReply: reply,
        content: activity,
        userName: '小禾',
      );

  test('accepts the character\'s own routines without a formal statement', () {
    for (final reply in [
      '',
      '早安，杯子還是燙的。',
      '我每天早上八點喝咖啡。',
      '你知道的，我八點要喝咖啡。',
      '我八點都會陪你喝咖啡。',
      '我們八點一起喝咖啡。',
      '你喝咖啡了嗎？我也在喝咖啡。',
    ]) {
      expect(own(reply), isTrue, reason: reply);
    }
    expect(own('我睡前會跟你說晚安。', activity: '跟你說晚安'), isTrue);
    expect(
      own('I drink coffee with you at 8.', activity: 'drink coffee'),
      isTrue,
    );
    expect(own('나는 매일 커피를 마셔.', activity: '커피를 마셔'), isTrue);
  });

  test('rejects routines that belong to someone else', () {
    for (final reply in [
      '你每天早上八點喝咖啡。',
      '小禾每天早上八點喝咖啡。',
      '我媽媽每天早上八點喝咖啡。',
      '我每天早上八點看小禾喝咖啡。',
      '我記得你八點喝咖啡。',
    ]) {
      expect(own(reply), isFalse, reason: reply);
    }
    for (final activity in ['你吃早餐', '小禾吃早餐', 'user的睡眠時間', '她上班']) {
      expect(own('早安。', activity: activity), isFalse, reason: activity);
    }
    expect(
      own('You drink coffee every day.', activity: 'drink coffee'),
      isFalse,
    );
  });

  test('rejects one-off events', () {
    for (final activity in ['今晚看電影', '明天開會', 'see a doctor tomorrow', '']) {
      expect(own('我知道了。', activity: activity), isFalse, reason: activity);
    }
  });
}
