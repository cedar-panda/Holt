import 'stray_html.dart';
import 'thinking_blocks.dart';

/// Splits one assistant reply into visual chat bubbles without letting a
/// leading thinking block become a standalone bubble.
///
/// Blank lines are canonical. A single-line fallback is used only for a small
/// set of short, plain chat lines; prose, lists, quotes, tables, and code stay
/// intact.
List<String> splitReplyParagraphs(
  String rawText, {
  bool allowSingleLineFallback = true,
}) {
  final raw = collapseRepeatedThinking(rawText.trim()).trim();
  if (raw.isEmpty) return const <String>[];

  var thinkingPrefix = '';
  var body = raw;
  final openThinking = RegExp(
    r'^\s*<(?:think|thinking|thought)\b[^>]*>',
    caseSensitive: false,
  ).firstMatch(raw);
  if (openThinking != null) {
    final closedThinking = RegExp(
      r'^\s*<(?:think|thinking|thought)\b[^>]*>[\s\S]*?'
      r'</(?:think|thinking|thought)\s*>',
      caseSensitive: false,
    ).firstMatch(raw);
    if (closedThinking == null) {
      return <String>[raw];
    }
    thinkingPrefix = closedThinking.group(0)!.trim();
    body = raw.substring(closedThinking.end).trim();
  }

  // 先剝掉模型模仿出的 HTML 容器標籤，否則只含 `<div>` 的段落會拆成
  // 一顆空氣泡。
  body = stripStrayHtmlTags(body).trim();

  if (body.isEmpty) {
    return thinkingPrefix.isEmpty ? const <String>[] : <String>[thinkingPrefix];
  }

  var parts = body
      .split(RegExp(r'\n[ \t]*\n+'))
      .map((part) => part.trim())
      .where(_hasVisibleBubbleText)
      .toList(growable: false);

  if (allowSingleLineFallback && parts.length == 1 && body.contains('\n')) {
    final lines = body
        .split(RegExp(r'\n+'))
        .map((line) => line.trim())
        .where(_hasVisibleBubbleText)
        .toList(growable: false);
    final looksLikeShortChat =
        lines.length >= 2 &&
        lines.length <= 6 &&
        lines.every((line) => line.length <= 120) &&
        lines.every(
          (line) => !RegExp(r'^(?:[-*+>]\s|#{1,6}\s|```|\|)').hasMatch(line),
        );
    if (looksLikeShortChat) parts = lines;
  }

  parts = _splitOutStandaloneStickers(parts);
  parts = _splitOutStandaloneVoiceStrips(parts);

  // 思考跟第一顆（串流時也是第一顆，定稿不再跳到最後一顆）；尾巴由呼叫端給最後一顆。
  if (thinkingPrefix.isNotEmpty && parts.isNotEmpty) {
    parts = <String>['$thinkingPrefix\n${parts.first}', ...parts.skip(1)];
  }
  return parts;
}

final RegExp _htmlNonBreakingSpaceOnly = RegExp(
  r'^(?:(?:&nbsp;|&#160;|&#x0*a0;)|\u00a0|\s)+$',
  caseSensitive: false,
);

bool _hasVisibleBubbleText(String text) =>
    text.isNotEmpty && !_htmlNonBreakingSpaceOnly.hasMatch(text);

final RegExp _codeSpanOrFenceRe = RegExp(r'```[\s\S]*?```|`[^`\n]+`');
final RegExp _stickerTokenRe = RegExp(r'\[sticker:(?:ID:)?(\d+)\]');
final RegExp _voiceTagTokenRe = RegExp(
  r'<voice\b[^>]*>([\s\S]*?)</voice\s*>',
  caseSensitive: false,
);

List<String> _splitOutStandaloneVoiceStrips(List<String> parts) {
  final result = <String>[];
  for (final part in parts) {
    if (!part.toLowerCase().contains('<voice')) {
      result.add(part);
      continue;
    }
    final codeRanges = <({int start, int end})>[
      for (final m in _codeSpanOrFenceRe.allMatches(part))
        (start: m.start, end: m.end),
    ];
    bool insideCode(int pos) =>
        codeRanges.any((r) => pos >= r.start && pos < r.end);
    var cursor = 0;
    var splitAny = false;
    for (final m in _voiceTagTokenRe.allMatches(part)) {
      if (insideCode(m.start)) continue;
      splitAny = true;
      final before = part.substring(cursor, m.start).trim();
      if (_hasVisibleBubbleText(before)) result.add(before);
      final spoken = (m.group(1) ?? '').trim();
      if (spoken.isNotEmpty) result.add('<voice>$spoken</voice>');
      cursor = m.end;
    }
    if (!splitAny) {
      result.add(part);
      continue;
    }
    final tail = part.substring(cursor).trim();
    if (_hasVisibleBubbleText(tail)) result.add(tail);
  }
  return result;
}

List<String> _splitOutStandaloneStickers(List<String> parts) {
  final result = <String>[];
  for (final part in parts) {
    if (!part.contains('[sticker:')) {
      result.add(part);
      continue;
    }
    // Collect code-span ranges so `[sticker:1]` inside backticks is never split.
    final codeRanges = <({int start, int end})>[
      for (final m in _codeSpanOrFenceRe.allMatches(part))
        (start: m.start, end: m.end),
    ];
    bool inCode(int start, int end) =>
        codeRanges.any((r) => start >= r.start && end <= r.end);

    var cursor = 0;
    var splitAny = false;
    for (final match in _stickerTokenRe.allMatches(part)) {
      if (inCode(match.start, match.end)) continue;
      if (int.tryParse(match.group(1)!) == null) continue;
      splitAny = true;
      if (match.start > cursor) {
        final before = part.substring(cursor, match.start).trim();
        if (before.isNotEmpty) result.add(before);
      }
      result.add(match.group(0)!);
      cursor = match.end;
    }
    if (!splitAny) {
      result.add(part);
    } else if (cursor < part.length) {
      final tail = part.substring(cursor).trim();
      if (tail.isNotEmpty) result.add(tail);
    }
  }
  return result;
}
