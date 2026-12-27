import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';

/// 聊天頁浮在訊息上的小膠囊（群聊接話列、一鍵到底）。
/// 有自訂背景時跟輸入框同一套底：背景圖模糊切片＋底色；沒有就用主題玻璃色。
class ChatFloatingPill extends StatelessWidget {
  const ChatFloatingPill({
    super.key,
    required this.colors,
    required this.preset,
    required this.child,
    this.strong = false,
  });

  final ChatAdaptiveColors? colors;
  final BackgroundPreset? preset;
  final Widget child;

  /// 主要動作：框線明顯一點。
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final colors = this.colors;
    final preset = this.preset;
    final radius = BorderRadius.circular(999);
    final border = Border.all(
      color: colors != null
          ? colors.text.withValues(alpha: strong ? 0.4 : 0.18)
          : strong
          ? YanciTheme.accent.withValues(alpha: 0.35)
          : YanciTheme.glassBorder,
      width: 0.6,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors?.surface ?? YanciTheme.glassInputBg,
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            if (colors != null && preset != null)
              Positioned.fill(
                child: ChatBackdropBlur(preset: preset, tint: colors.surface),
              ),
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(borderRadius: radius, border: border),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

/// 一鍵到底。單聊與群聊共用；視覺 36，熱區 44。
class JumpToLatestButton extends StatelessWidget {
  const JumpToLatestButton({
    super.key,
    required this.colors,
    required this.preset,
    required this.onTap,
  });

  /// 離底超過這麼遠才出現。
  static const double showBeyond = 200;

  final ChatAdaptiveColors? colors;
  final BackgroundPreset? preset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: L.pick(en: 'Jump to latest message', zhTW: '跳到最新消息', zhCN: '跳到最新消息'),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: ChatFloatingPill(
            colors: colors,
            preset: preset,
            child: SizedBox.square(
              dimension: 36,
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 22,
                color: colors?.text ?? YanciTheme.accent,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
