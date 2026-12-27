import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/call_audio_pipeline.dart';

void main() {
  test('uses progressive call TTS sentence thresholds', () {
    expect(SentenceTtsPipeline.sentenceThresholdForIndex(0), 4);
    expect(SentenceTtsPipeline.sentenceThresholdForIndex(1), 12);
    expect(SentenceTtsPipeline.sentenceThresholdForIndex(2), 26);
    expect(SentenceTtsPipeline.sentenceThresholdForIndex(20), 26);
    expect(SentenceTtsPipeline.firstClauseMinLength, 6);
    expect(
      SentenceTtsPipeline.captionAudioLeadIn,
      const Duration(milliseconds: 100),
    );
  });

  test('never cuts inside an audio tag', () {
    expect(
      SentenceTtsPipeline.nextCut('[softly, almost whispering] 你', 0),
      -1,
    );
    const text = '[softly, almost whispering] 你終於回來了，我等你好久了';
    expect(SentenceTtsPipeline.nextCut(text, 0), text.indexOf('，'));
  });

  test('a tag alone on its line waits for the words after it', () {
    expect(SentenceTtsPipeline.nextCut('[sighs]\n', 0), -1);
    const text = '[sighs]\n今天好累啊。';
    expect(SentenceTtsPipeline.nextCut(text, 0), text.length - 1);
  });

  test('an unclosed bracket does not hold back the rest of the turn', () {
    final text = '[${'字' * 70}。';
    expect(SentenceTtsPipeline.nextCut(text, 0), text.length - 1);
  });
}
