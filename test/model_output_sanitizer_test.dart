import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/context_compressor.dart';
import 'package:project_yanci/utils/model_output_sanitizer.dart';

void main() {
  test('empty fenced blocks are removed without touching real code', () {
    expect(stripEmptyMarkdownFences('正文\n\n```json\n\n```'), '正文');
    expect(stripEmptyMarkdownFences('正文\r\n```json\r\n \r\n```'), '正文');
    expect(
      stripEmptyMarkdownFences('正文\n```json\n{"ok":true}\n```'),
      '正文\n```json\n{"ok":true}\n```',
    );
  });

  test('legacy summary cleanup preserves facts but removes wrappers', () {
    const raw =
        '<think>事件事實仍需保留</think>\n'
        '[msg:8272 | local_time:2026-11-16 19:01 | speaker:Kael(char)]';
    expect(sanitizeLegacySummaryText(raw), '事件事實仍需保留');
  });

  test('keyword cleanup discards reasoning and keeps final labels', () {
    const raw =
        '<think>先估算字數。\n'
        'User 可能希望更少。\n'
        '最終回答只輸出列表。</think>新能源技術翻譯，推特，711';
    expect(sanitizeContextKeywords(raw), '新能源技術翻譯, 推特, 711');
  });

  test('keyword cleanup handles thought and special relay wrappers', () {
    expect(sanitizeContextKeywords('<thought>規劃</thought>海邊，晚餐'), '海邊, 晚餐');
    expect(sanitizeContextKeywords('◁think▷規劃◁/think▷海邊，晚餐'), '海邊, 晚餐');
  });

  test('summary decoder ignores thinking and source-envelope markers', () {
    final decoded = ContextCompressor.decodeSummaryEnvelope(
      '<think>private planning</think>'
      '{"summary":"保留的摘要\\n[msg:7 | local_time:2026-11-16 19:01 | '
      'speaker:Kael(char)]","timeline":[]}',
    );
    expect(decoded.summary, '保留的摘要');
  });
}
