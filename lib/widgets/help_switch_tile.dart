import 'package:flutter/material.dart';
import '../services/background_foreground_service.dart';
import '../theme/app_theme.dart';
import 'holt_switch.dart';
import 'page_ink.dart';

/// 小圓圈問號：開關說明與段落說明共用同一顆。
class HelpQuestionButton extends StatelessWidget {
  const HelpQuestionButton({
    super.key,
    required this.tooltip,
    required this.highlighted,
    required this.onPressed,
    this.palette,
  });

  final String tooltip;
  final bool highlighted;
  final VoidCallback onPressed;
  final BackgroundForegroundPalette? palette;

  @override
  Widget build(BuildContext context) {
    final palette = this.palette ?? PageInk.of(context).palette;
    final color = highlighted
        ? palette?.primary ?? YanciTheme.accent
        : (palette?.secondary ?? YanciTheme.textSecondary).withValues(
            alpha: palette == null ? 0.5 : 0.8,
          );
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      icon: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 1.2),
        ),
        child: Icon(Icons.question_mark_rounded, size: 10, color: color),
      ),
    );
  }
}

class HelpSwitchTile extends StatefulWidget {
  /// 設定頁所有開關共用：大小一樣、都對中縮放，右緣才會在同一條線上。
  /// iOS 的 HoltSwitch 固定 31 高，用較矮的盒子壓會切掉滑塊，只能整顆縮。
  static const double switchScale = HoltSwitch.listScale;

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  /// 放在自訂背景的面板上時的字色；null＝主題字色。
  final BackgroundForegroundPalette? palette;

  const HelpSwitchTile({
    super.key,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.palette,
  });

  @override
  State<HelpSwitchTile> createState() => _HelpSwitchTileState();
}

class _HelpSwitchTileState extends State<HelpSwitchTile> {
  bool _isExpanded = false;

  void _toggleExpand() {
    setState(() {
      _isExpanded = !_isExpanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette ?? PageInk.of(context).palette;
    return TapRegion(
      onTapOutside: (event) {
        if (_isExpanded) {
          setState(() => _isExpanded = false);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_isExpanded) {
            setState(() => _isExpanded = false);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // 側邊欄裡比較窄，標題太長要換行，不能把開關擠出去。
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            style: YanciTheme.bodyText.copyWith(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: widget.enabled
                                  ? palette?.primary ?? YanciTheme.textPrimary
                                  : (palette?.secondary ??
                                            YanciTheme.textSecondary)
                                        .withValues(
                                      alpha: 0.5,
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        HelpQuestionButton(
                          tooltip: widget.description,
                          highlighted: _isExpanded,
                          onPressed: _toggleExpand,
                          palette: palette,
                        ),
                      ],
                    ),
                  ),
                  Transform.scale(
                    scale: HelpSwitchTile.switchScale,
                    child: HoltSwitch(
                      value: widget.value,
                      activeThumbColor: YanciTheme.accent,
                      activeTrackColor: YanciTheme.accent.withValues(
                        alpha: 0.3,
                      ),
                      inactiveTrackColor: palette?.primary.withValues(
                        alpha: 0.18,
                      ),
                      onChanged: widget.enabled ? widget.onChanged : null,
                    ),
                  ),
                ],
              ),
              AnimatedCrossFade(
                firstChild: const SizedBox(width: double.infinity, height: 0),
                secondChild: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 10, right: 40),
                  child: Text(
                    widget.description,
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 11,
                      color:
                          palette?.secondary ??
                          YanciTheme.textSecondary.withValues(alpha: 0.7),
                      height: 1.45,
                    ),
                  ),
                ),
                crossFadeState: _isExpanded
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                alignment: Alignment.topLeft,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
