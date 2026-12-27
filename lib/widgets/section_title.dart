import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 設定類頁面的區塊標題，後面接一條主題色細線，與側邊欄大標題同款。行內（放在 Row 裡）用 [SectionTitle.inline]。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key}) : _inline = false;

  /// 只有文字、沒有留白與分隔線，可以放進寬度不定的 Row。
  const SectionTitle.inline(this.title, {super.key}) : _inline = true;

  static const EdgeInsets _blockPadding = EdgeInsets.fromLTRB(4, 24, 4, 8);
  static const double _lineAlpha = 0.32;

  final String title;
  final bool _inline;

  @override
  Widget build(BuildContext context) {
    final accent = YanciTheme.accent;
    final text = Text(
      title,
      style: YanciTheme.bodySmall.copyWith(
        color: accent,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
      ),
    );
    if (_inline) return text;
    return Padding(
      padding: _blockPadding,
      child: Row(
        children: [
          text,
          const SizedBox(width: 10),
          Expanded(
            child: Divider(
              height: 1,
              thickness: 0.8,
              color: accent.withValues(alpha: _lineAlpha),
            ),
          ),
        ],
      ),
    );
  }
}
