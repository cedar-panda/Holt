import 'package:flutter/material.dart';

import '../../services/background_foreground_service.dart';
import '../../theme/app_theme.dart';
import '../page_ink.dart';

/// Sidebar-only contrast and theme-harmony tokens.
///
/// Calibrates both light and dark presets against a theme-tinted frosted panel
/// so every preset keeps its signature hue while maintaining crisp, uniform
/// readability across titles, subtitles, chevrons, and section headers.
abstract final class SidebarVisualTokens {
  static const Color _lightNeutralBase = Color(0xFFF7F6F8);
  static const Color _darkNeutralBase = Color(0xFF121318);

  static Color get _opaquePanelBackdrop {
    final gradient = YanciTheme.backgroundGradient;
    final themeTone = Color.lerp(gradient.first, gradient[1], 0.5)!;
    final base = YanciTheme.isDark ? _darkNeutralBase : _lightNeutralBase;
    return Color.lerp(
      base,
      themeTone.withValues(alpha: 1),
      YanciTheme.isDark ? 0.34 : 0.36,
    )!;
  }

  static Color get panelSurface =>
      _opaquePanelBackdrop.withValues(alpha: YanciTheme.isDark ? 0.84 : 0.86);

  static Color get dockedPanelSurface =>
      _opaquePanelBackdrop.withValues(alpha: 0.97);

  static double _contrast(Color foreground, Color background) {
    final foregroundLuminance = foreground.computeLuminance();
    final backgroundLuminance = background.computeLuminance();
    final lighter = foregroundLuminance > backgroundLuminance
        ? foregroundLuminance
        : backgroundLuminance;
    final darker = foregroundLuminance > backgroundLuminance
        ? backgroundLuminance
        : foregroundLuminance;
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// Preserves the theme's hue via HSL lightness stepping until [minimumContrast]
  /// is met against the sidebar panel in BOTH light and dark presets.
  static Color _readableOnPanel(
    Color color,
    double minimumContrast, {
    double? maxContrast,
    double themeTint = 0.0,
  }) {
    final surface = _opaquePanelBackdrop;
    var source = color.withValues(alpha: 1);
    if (themeTint > 0) {
      source = Color.lerp(
        source,
        YanciTheme.accent.withValues(alpha: 1),
        themeTint,
      )!;
    }

    final initialContrast = _contrast(source, surface);
    if (initialContrast >= minimumContrast &&
        (maxContrast == null || initialContrast <= maxContrast)) {
      return source.withValues(alpha: color.a);
    }

    final hsl = HSLColor.fromColor(source);
    final surfaceIsDark = surface.computeLuminance() < 0.35;
    final targetLightness = initialContrast < minimumContrast
        ? (surfaceIsDark ? 0.96 : 0.12)
        : (surfaceIsDark ? 0.68 : 0.38);

    for (var step = 1; step <= 20; step++) {
      final t = step / 20;
      final nextLightness =
          (hsl.lightness + (targetLightness - hsl.lightness) * t).clamp(
            0.0,
            1.0,
          );
      final candidate = hsl.withLightness(nextLightness).toColor();
      final ratio = _contrast(candidate, surface);
      if (initialContrast < minimumContrast && ratio >= minimumContrast) {
        return candidate.withValues(alpha: color.a);
      }
      if (maxContrast != null &&
          initialContrast > maxContrast &&
          ratio <= maxContrast &&
          ratio >= minimumContrast) {
        return candidate.withValues(alpha: color.a);
      }
    }

    final fallback = surfaceIsDark
        ? const Color(0xFFF3F2F7)
        : const Color(0xFF1F1D24);
    return Color.lerp(
      fallback,
      YanciTheme.accent.withValues(alpha: 1),
      themeTint,
    )!.withValues(alpha: color.a);
  }

  /// 大分組標題與強調色：保留當前主題重點色相，淺色主題不把粉彩色壓暗成灰沉色。
  static Color get sectionTitle => _readableOnPanel(YanciTheme.accent, 4.6);

  /// 子項主標題：高對比且微染當前主題色溫，深淺主題清晰度完全一致。
  static Color get itemTitle =>
      _readableOnPanel(YanciTheme.textPrimary, 7.5, themeTint: 0.08);

  /// 子項副標說明：穩定維持 >= 4.8 對比度，不再因深色主題未校準而發灰看不清。
  static Color get itemSubtitle => _readableOnPanel(
    YanciTheme.textSecondary,
    4.8,
    maxContrast: 6.8,
    themeTint: 0.12,
  );

  static Color get primary => itemTitle;

  static Color get secondary => itemSubtitle;

  static Color get accent => sectionTitle;

  static Color get chevron => itemSubtitle.withValues(alpha: 0.78);

  static Color get cardBorder =>
      accent.withValues(alpha: YanciTheme.isDark ? 0.20 : 0.16);
}

/// 側邊欄那一套字色。設定頁裡照主題；在側邊欄裡直接攤開、底下透出自訂背景時
/// （外面有 [PageInk]）改用背景算出來的字色。
class SidebarInk {
  const SidebarInk(this.palette);

  factory SidebarInk.of(BuildContext context) =>
      SidebarInk(PageInk.of(context).palette);

  final BackgroundForegroundPalette? palette;

  Color get itemTitle => palette?.primary ?? SidebarVisualTokens.itemTitle;
  Color get itemSubtitle =>
      palette?.secondary ?? SidebarVisualTokens.itemSubtitle;
  Color get primary => itemTitle;
  Color get secondary => itemSubtitle;
  Color get accent => palette?.primary ?? SidebarVisualTokens.accent;
  Color get chevron => palette?.secondary ?? SidebarVisualTokens.chevron;
  Color get cardBorder =>
      palette?.primary.withValues(alpha: 0.28) ??
      SidebarVisualTokens.cardBorder;
}
