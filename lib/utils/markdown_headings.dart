import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

/// 內文裡的 Markdown 標題最多只比正文大 2，靠粗細分層。
/// 沒指定的層級套件會退回系統的大標題字級，所以六層都要給。
extension CappedMarkdownHeadings on MarkdownStyleSheet {
  static const double _maxStep = 2;

  MarkdownStyleSheet withCappedHeadings(TextStyle body) {
    TextStyle heading(double step) => body.copyWith(
      fontSize: body.fontSize! + step,
      fontWeight: FontWeight.w600,
    );
    return copyWith(
      h1: heading(_maxStep),
      h2: heading(_maxStep / 2),
      h3: heading(0),
      h4: heading(0),
      h5: heading(0),
      h6: heading(0),
    );
  }
}
