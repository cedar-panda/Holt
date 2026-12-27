import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/background_foreground_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';
import 'page_ink.dart';
import 'pressable_scale.dart';
import '../theme/holt_page_transitions.dart';

/// 聊天頁底部面板的字色。有自訂背景時由面板底色算出來，保證讀得清楚；
/// 不直接拿氣泡字色，那個可能是使用者替氣泡手選的，放到這塊底上不一定看得見。
class AdaptiveSheetColors {
  AdaptiveSheetColors(ChatAdaptiveColors? background)
    : surface = background?.surface.withValues(alpha: 1),
      palette = background == null
          ? null
          : BackgroundForegroundService.forColor(
              background.surface.withValues(alpha: 1),
            );

  /// null＝沒有自訂背景，照主題色。
  final Color? surface;
  final BackgroundForegroundPalette? palette;

  Color get primary => palette?.primary ?? YanciTheme.textPrimary;
  Color get secondary => palette?.secondary ?? YanciTheme.textSecondary;
  Color get accent => palette?.primary ?? YanciTheme.accent;

  /// 刪除用的紅。0.19 是這兩種紅對比剛好相等的底色亮度，兩邊各取清楚的那個。
  Color get danger =>
      (surface ?? YanciTheme.surfacePanel).computeLuminance() < 0.19
      ? const Color(0xFFFF9A9A)
      : const Color(0xFF8C1D18);

  /// 主題的字級，字色換成面板算出來的；沒有自訂背景就原樣。
  TextStyle on(TextStyle style) => style.copyWith(color: palette?.primary);

  /// 輸入框自己的底和框線是主題色，會跟面板底撞；自訂背景時改半透明底。
  InputDecoration field({String? labelText, String? hintText}) {
    final base = YanciTheme.themedInputDecoration(
      labelText: labelText,
      hintText: hintText,
    );
    final palette = this.palette;
    if (palette == null) return base;
    OutlineInputBorder border(double alpha) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: palette.primary.withValues(alpha: alpha)),
    );
    return base.copyWith(
      fillColor: palette.primary.withValues(alpha: 0.07),
      labelStyle: TextStyle(color: palette.secondary),
      floatingLabelStyle: TextStyle(color: palette.primary),
      hintStyle: YanciTheme.bodySmall.copyWith(color: palette.secondary),
      border: border(0.22),
      enabledBorder: border(0.22),
      focusedBorder: border(0.5),
    );
  }
}

/// 進退場比預設慢一點，跟聊天頁其他面板同一個節奏。
Future<T?> showAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black.withValues(alpha: 0.32),
  sheetAnimationStyle: const AnimationStyle(
    duration: Duration(milliseconds: 380),
    reverseDuration: Duration(milliseconds: 260),
  ),
  builder: builder,
);

/// 面板的外框與底：自訂背景的重模糊＋一層底色，沒有就是主題面板色。
class AdaptiveSheetFrame extends StatelessWidget {
  const AdaptiveSheetFrame({
    super.key,
    required this.colors,
    required this.preset,
    required this.child,
    this.themed,
  });

  /// 背景要認得出是哪張圖，又不能搶字：糊掉之後再蓋這麼濃的底色。
  static const double _tintAlpha = 0.66;

  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;
  final Widget child;

  /// 沒有自訂背景時沿用這塊面板原本的外框；不給就用通用的主題面板。
  final Widget Function(Widget child)? themed;

  @override
  Widget build(BuildContext context) {
    final preset = this.preset;
    final surface = colors.surface;
    final themed = this.themed;
    if (surface == null && themed != null) return themed(child);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: Material(
        // 模糊圖還沒烘好的那一下先墊實色，不會透出後面的聊天。
        color: surface ?? YanciTheme.surfacePanel,
        child: Stack(
          children: [
            if (preset != null && surface != null)
              Positioned.fill(
                child: ChatBackdropBlur(
                  preset: preset,
                  tint: surface,
                  tintAlpha: _tintAlpha,
                  pinnedToBottom: true,
                ),
              ),
            // 裡面的開關、問號這類共用元件自己會問這一層要字色。
            PageInk(
              palette: colors.palette,
              child: SafeArea(top: false, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// 面板裡的藥丸按鈕。
class SheetPill extends StatelessWidget {
  const SheetPill({
    super.key,
    required this.color,
    required this.onTap,
    required this.child,
    this.strong = false,
  });

  final Color color;
  final VoidCallback? onTap;
  final Widget child;

  /// 主要動作或目前選中的那一顆，顏色濃一點。
  final bool strong;

  @override
  Widget build(BuildContext context) => PressableScale(
    child: Material(
      color: color.withValues(alpha: strong ? 0.18 : 0.07),
      shape: StadiumBorder(
        side: BorderSide(
          color: color.withValues(alpha: strong ? 0.5 : 0.22),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: child),
    ),
  );
}

/// 置中的小框，底跟面板同一套。背景模糊依它在螢幕上的位置取樣。
class AdaptiveDialog extends StatelessWidget {
  const AdaptiveDialog({
    super.key,
    required this.colors,
    required this.preset,
    this.title,
    this.content,
    this.actions = const <Widget>[],
    this.body,
  });

  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;
  final String? title;
  final Widget? content;
  final List<Widget> actions;

  /// 整塊自己排版（要自己捲動的清單）；給了就不用標題、內容、按鈕那一套。
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final preset = this.preset;
    final surface = colors.surface;
    final title = this.title;
    final content = this.content;
    return Dialog(
      backgroundColor: surface ?? YanciTheme.overlaySurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (preset != null && surface != null)
            Positioned.fill(
              child: ChatBackdropBlur(
                preset: preset,
                tint: surface,
                tintAlpha: AdaptiveSheetFrame._tintAlpha,
              ),
            ),
          PageInk(
            palette: colors.palette,
            child:
                body ??
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (title != null)
                        Text(title, style: colors.on(YanciTheme.headingMedium)),
                      if (title != null && content != null)
                        const SizedBox(height: 12),
                      ?content,
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          for (final (i, action) in actions.indexed) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(child: action),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
          ),
        ],
      ),
    );
  }
}

/// [AdaptiveDialog] 裡的一顆藥丸。
class AdaptiveDialogAction extends StatelessWidget {
  const AdaptiveDialogAction({
    super.key,
    required this.color,
    required this.label,
    required this.onTap,
    this.strong = false,
  });

  final Color color;
  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) => SheetPill(
    color: color,
    strong: strong,
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Center(
        child: Text(
          label,
          style: YanciTheme.bodyText.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ),
    ),
  );
}

/// 確認框：右邊那顆是要做的事。[destructive] 用紅色標出刪除。
Future<bool> showAdaptiveConfirm({
  required BuildContext context,
  required AdaptiveSheetColors colors,
  required BackgroundPreset? preset,
  String? title,
  String? message,
  String? cancelLabel,
  required String confirmLabel,
  Key? cancelKey,
  Key? confirmKey,
  bool destructive = false,
}) async =>
    await showAdaptiveChoice(
      context: context,
      colors: colors,
      preset: preset,
      title: title,
      message: message,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      cancelKey: cancelKey,
      confirmKey: confirmKey,
      destructive: destructive,
    ) ==
    true;

/// 同一個框，但分得出「按了左邊」（false）和「點旁邊關掉」（null）。
Future<bool?> showAdaptiveChoice({
  required BuildContext context,
  required AdaptiveSheetColors colors,
  required BackgroundPreset? preset,
  String? title,
  String? message,
  String? cancelLabel,
  required String confirmLabel,
  Key? cancelKey,
  Key? confirmKey,
  bool destructive = false,
}) {
  return showHoltDialog<bool>(
    context: context,
    builder: (dialogContext) => AdaptiveDialog(
      colors: colors,
      preset: preset,
      title: title,
      content: message == null
          ? null
          : Text(message, style: colors.on(YanciTheme.bodyText)),
      actions: [
        AdaptiveDialogAction(
          key: cancelKey,
          color: colors.primary,
          label: cancelLabel ?? L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消'),
          onTap: () => Navigator.pop(dialogContext, false),
        ),
        AdaptiveDialogAction(
          key: confirmKey,
          color: destructive ? colors.danger : colors.primary,
          label: confirmLabel,
          strong: destructive,
          onTap: () => Navigator.pop(dialogContext, true),
        ),
      ],
    ),
  );
}

/// 首頁那張背景給抽屜與彈窗用：浮層只認 preset 的 chat 欄位，這裡換過去。
/// 沒有首頁背景、圖讀不到就回 null，照主題。
Future<({AdaptiveSheetColors colors, BackgroundPreset preset})?>
homeSheetBackdrop(BackgroundPreset? home) async {
  if (home == null || !home.hasHomeImage) return null;
  final palette = await BackgroundForegroundService.resolveChatBubblePalette(
    home.homePath,
  );
  if (palette == null) return null;
  return (
    colors: AdaptiveSheetColors((
      surface: palette.inputBarBg,
      text: palette.inputBarText,
    )),
    preset: BackgroundPreset(
      slot: home.slot,
      chatPath: home.homePath,
      chatScale: home.homeScale,
      chatOffsetX: home.homeOffsetX,
      chatOffsetY: home.homeOffsetY,
    ),
  );
}
