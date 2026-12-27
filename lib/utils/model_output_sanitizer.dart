/// Removes model-output wrappers that carry no user-visible content.
///
/// Keep this boundary provider-neutral: chat persistence, historical display,
/// summaries, and one-time database repair must agree on what is non-content.
library;

import 'thinking_blocks.dart';

final RegExp _emptyMarkdownFence = RegExp(
  r'^[ \t]*```[^\r\n`]*[ \t]*\r?\n(?:[ \t]*\r?\n)*[ \t]*```[ \t]*$',
  multiLine: true,
);
final RegExp _thinkingTag = RegExp(
  r'</?(?:think|thinking|thought)\b[^>]*>|◁\s*/?\s*think\s*▷|'
  r'<\|(?:begin|end)_of_thought\|>',
  caseSensitive: false,
);
final RegExp _thinkingBlock = RegExp(
  r'<(?:think|thinking|thought)\b[^>]*>[\s\S]*?'
  r'</(?:think|thinking|thought)\s*>|'
  r'◁\s*think\s*▷[\s\S]*?◁\s*/\s*think\s*▷|'
  r'<\|begin_of_thought\|>[\s\S]*?<\|end_of_thought\|>',
  caseSensitive: false,
);
final RegExp _unfinishedThinkingBlock = RegExp(
  r'(?:<(?:think|thinking|thought)\b[^>]*>|◁\s*think\s*▷|'
  r'<\|begin_of_thought\|>)[\s\S]*$',
  caseSensitive: false,
);
final RegExp _summarySourceMarker = RegExp(
  r'^[ \t]*(?:[-*]\s*)?\[msg:\d+\s*\|\s*local_time:[^\]\r\n]*'
  r'\|\s*speaker:[^\]\r\n]*\][ \t]*$',
  caseSensitive: false,
  multiLine: true,
);
final RegExp _keywordMeta = RegExp(
  r'final\s+answer|(?:最終|最终)回答|(?:只輸出|只输出).*(?:列表|清單)|'
  r'(?:關鍵詞|关键词)列表|tokens?|每\s*100\s*字|'
  r'(?:用戶|用户)可能|(?:模型|prompt).*(?:要求|輸出|输出)',
  caseSensitive: false,
);

String stripEmptyMarkdownFences(String text) {
  final cleaned = text.replaceAll(_emptyMarkdownFence, '');
  return cleaned == text ? text : cleaned.trim();
}

String stripSummarySourceMarkers(String text) =>
    text.replaceAll(_summarySourceMarker, '').trim();

/// Existing databases may contain a useful summary wrapped in a visible
/// `<think>` shell. Preserve those facts while removing the leaked wrapper;
/// new model responses are handled fail-closed before persistence instead.
String sanitizeLegacySummaryText(String text) => stripSummarySourceMarkers(
  stripEmptyMarkdownFences(
    normalizeThinkingTags(text),
  ).replaceAll(_thinkingTag, ''),
).trim();

/// Keeps short retrieval phrases and drops prose/meta commentary. Keywords are
/// derived labels, so rejecting an ambiguous item is safer than injecting a
/// model's planning text into later conversations.
String sanitizeContextKeywords(String text, {int? maxItems}) {
  final normalized = collapseRepeatedThinking(normalizeThinkingTags(text));
  final cleaned = stripEmptyMarkdownFences(
    normalized
        .replaceAll(_thinkingBlock, '')
        .replaceAll(_unfinishedThinkingBlock, ''),
  );
  final result = <String>[];
  final seen = <String>{};
  for (var candidate in cleaned.split(RegExp(r'[,，、\n]'))) {
    candidate = candidate.replaceFirst(RegExp(r'^[-*•]\s*'), '').trim();
    if (candidate.isEmpty ||
        candidate.contains('```') ||
        _thinkingTag.hasMatch(candidate) ||
        candidate.runes.length > 48 ||
        RegExp(r'[。！？!?；;]').hasMatch(candidate) ||
        _keywordMeta.hasMatch(candidate) ||
        candidate == '具體' ||
        candidate == '具体') {
      continue;
    }
    final key = candidate.toLowerCase().replaceAll(
      RegExp(r'[\s\p{P}\p{S}]+', unicode: true),
      '',
    );
    if (key.isEmpty || !seen.add(key)) continue;
    result.add(candidate);
    if (maxItems != null && result.length >= maxItems) break;
  }
  return result.join(', ');
}
