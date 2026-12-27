import 'dart:math';

import 'package:flutter/material.dart';

import '../services/background_foreground_service.dart';
import '../theme/app_theme.dart';

/// 一整頁直接壓在自訂背景上時，底下所有元件共用的字色。
/// 沒有這一層、或 [palette] 是 null 時照主題。
class PageInk extends InheritedWidget {
  const PageInk({super.key, required this.palette, required super.child});

  /// 整頁壓在圖上時，鋪在圖與字之間那張透明卡片的濃度。
  static const double imageCardAlpha = 0.3;

  final BackgroundForegroundPalette? palette;

  static PageInkColors of(BuildContext context) => PageInkColors(
    context.dependOnInheritedWidgetOfExactType<PageInk>()?.palette,
  );

  @override
  bool updateShouldNotify(PageInk oldWidget) => palette != oldWidget.palette;
}

class PageInkColors {
  const PageInkColors(this.palette);

  /// 壓在圖上時，主題裡再淡的字也不低於這個濃度。
  static const double _minTextAlpha = 0.8;

  final BackgroundForegroundPalette? palette;

  bool get onImage => palette != null;
  Color get primary => palette?.primary ?? YanciTheme.textPrimary;
  Color get secondary => palette?.secondary ?? YanciTheme.textSecondary;
  Color get accent => palette?.primary ?? YanciTheme.accent;
  Color get label => palette?.secondary ?? YanciTheme.characterResourceLabel;
  Color get cardBorder =>
      palette?.primary.withValues(alpha: 0.16) ?? YanciTheme.themedCardBorder();

  /// 主題裡刻意調淡的字：[alpha] 是主題底上的濃度。
  Color faint(Color color, double alpha) =>
      color.withValues(alpha: onImage ? max(alpha, _minTextAlpha) : alpha);

  /// 主題字級換上這頁的字色；照主題時原樣。
  TextStyle on(TextStyle style) => style.copyWith(color: palette?.primary);
}
