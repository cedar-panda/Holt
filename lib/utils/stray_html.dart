/// 模型偶爾會模仿網頁格式吐出 `<div>`、`<span>` 之類的 HTML 容器標籤。
///
/// 聊天氣泡用 Markdown 渲染：獨立成段的 `<div ...>` 會被當成 HTML 區塊、
/// 渲染成一顆空氣泡；黏在句尾的 `</div>` 則被當成普通文字顯示。這裡只剝
/// 「容器／排版」類標籤，保留文字本身；`<br>` 換成換行。
/// 程式碼區塊（``` 或行內 `）裡的內容不動。
final RegExp _strayHtmlTag = RegExp(
  r'</?(?:div|span|p|section|article|center|font|small|big|main|header|footer)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _htmlBreak = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _codeSpan = RegExp(r'```[\s\S]*?```|`[^`\n]*`');

String stripStrayHtmlTags(String text) {
  if (!text.contains('<')) return text;
  final buffer = StringBuffer();
  var cursor = 0;
  for (final code in _codeSpan.allMatches(text)) {
    buffer.write(_clean(text.substring(cursor, code.start)));
    buffer.write(code.group(0));
    cursor = code.end;
  }
  buffer.write(_clean(text.substring(cursor)));
  return buffer.toString();
}

String _clean(String segment) =>
    segment.replaceAll(_htmlBreak, '\n').replaceAll(_strayHtmlTag, '');
