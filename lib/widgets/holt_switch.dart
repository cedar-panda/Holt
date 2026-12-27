import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'page_ink.dart';

/// 統一開關元件，各平台同一顆：點擊與左右拖曳滑塊、按壓微拉長、磁吸回彈。
/// 全用漸層與陰影畫，沒有即時模糊。
class HoltSwitch extends StatefulWidget {
  const HoltSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.activeThumbColor,
    this.activeTrackColor,
    this.inactiveThumbColor,
    this.inactiveTrackColor,
    this.compact = false,
  });

  /// 設定列裡的大小；固定高度的盒子會切掉滑塊，只能整顆縮。
  static const double listScale = 0.85;

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final Color? inactiveThumbColor;
  final Color? inactiveTrackColor;
  final bool compact;

  @override
  State<HoltSwitch> createState() => _HoltSwitchState();
}

class _HoltSwitchState extends State<HoltSwitch>
    with SingleTickerProviderStateMixin {
  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 30.0,
  );

  AnimationController? _position;

  bool _pressed = false;
  bool _dragging = false;

  AnimationController _ensureController() {
    return _position ??= AnimationController.unbounded(
      vsync: this,
      value: widget.value ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant HoltSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_dragging && _position != null) {
      _animateTo(widget.value ? 1.0 : 0.0);
    }
  }

  @override
  void dispose() {
    _position?.dispose();
    super.dispose();
  }

  void _animateTo(double target, {double velocity = 0.0}) {
    final controller = _ensureController();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      controller.value = target;
      return;
    }
    controller.animateWith(
      SpringSimulation(_spring, controller.value, target, velocity),
    );
  }

  void _commitValue(bool next, {double velocity = 0.0}) {
    _animateTo(next ? 1.0 : 0.0, velocity: velocity);
    if (next != widget.value) {
      HapticFeedback.lightImpact();
      widget.onChanged?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _ensureController();
    final enabled = widget.onChanged != null;
    final isDark = YanciTheme.isDark;
    final onImage = PageInk.of(context).palette?.primary;
    final accent =
        widget.activeColor ?? widget.activeThumbColor ?? YanciTheme.accent;
    final trackWidth = widget.compact ? 44.0 : 51.0;
    final trackHeight = widget.compact ? 26.0 : 31.0;
    final inset = 2.5;
    final thumbHeight = trackHeight - inset * 2;
    final baseThumbWidth = thumbHeight;
    final stretchDelta = widget.compact ? 4.5 : 5.5;
    final borderRadius = BorderRadius.circular(trackHeight / 2);

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled
              ? () {
                  setState(() => _pressed = false);
                  _commitValue(!widget.value);
                }
              : null,
          onHorizontalDragStart: enabled
              ? (_) {
                  controller.stop();
                  setState(() {
                    _pressed = true;
                    _dragging = true;
                  });
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (details) {
                  final travel = trackWidth - inset * 2 - baseThumbWidth;
                  if (travel <= 0) return;
                  final next = (controller.value + details.delta.dx / travel)
                      .clamp(0.0, 1.0);
                  controller.value = next;
                }
              : null,
          onHorizontalDragEnd: enabled
              ? (details) {
                  final vx = details.velocity.pixelsPerSecond.dx;
                  final travel = trackWidth - inset * 2 - baseThumbWidth;
                  final normVelocity = travel > 0 ? vx / travel : 0.0;
                  final bool next;
                  if (vx.abs() > 160) {
                    next = vx > 0;
                  } else {
                    next = controller.value >= 0.5;
                  }
                  setState(() {
                    _pressed = false;
                    _dragging = false;
                  });
                  _commitValue(next, velocity: normVelocity);
                }
              : null,
          onHorizontalDragCancel: enabled
              ? () {
                  setState(() {
                    _pressed = false;
                    _dragging = false;
                  });
                  _animateTo(widget.value ? 1.0 : 0.0);
                }
              : null,
          child: SizedBox(
            width: trackWidth,
            height: trackHeight,
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final t = controller.value.clamp(0.0, 1.0);
                final activeFill = accent.withValues(
                  alpha: isDark ? 0.78 : 0.84,
                );
                final inactiveFill =
                    widget.inactiveTrackColor ??
                    onImage?.withValues(alpha: 0.18) ??
                    (isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.08));
                final trackColor = Color.lerp(inactiveFill, activeFill, t)!;
                final rimColor = Color.lerp(
                  Colors.white.withValues(alpha: isDark ? 0.20 : 0.55),
                  Colors.white.withValues(alpha: isDark ? 0.32 : 0.48),
                  t,
                )!;
                final thumbWidth =
                    baseThumbWidth + (_pressed ? stretchDelta : 0.0);
                final maxLeft = trackWidth - inset * 2 - thumbWidth;
                final thumbLeft = inset + maxLeft * t;

                return ClipRRect(
                  borderRadius: borderRadius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: trackColor,
                          borderRadius: borderRadius,
                          border: Border.all(color: rimColor, width: 0.7),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.20 : 0.06,
                              ),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                              blurStyle: BlurStyle.inner,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: thumbLeft,
                        top: inset,
                        child: AnimatedContainer(
                          duration: _dragging
                              ? Duration.zero
                              : const Duration(milliseconds: 110),
                          curve: Curves.easeOutCubic,
                          width: thumbWidth,
                          height: thumbHeight,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(
                              alpha: _pressed ? 0.90 : 0.96,
                            ),
                            borderRadius: BorderRadius.circular(
                              thumbHeight / 2,
                            ),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.72),
                              width: 0.6,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? 0.34 : 0.16,
                                ),
                                blurRadius: _pressed ? 7 : 5,
                                offset: const Offset(0, 1.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 帶 [HoltSwitch] 的設定列，取代 Material 的 SwitchListTile。
class HoltSwitchListTile extends StatelessWidget {
  const HoltSwitchListTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.dense,
    this.visualDensity,
    this.contentPadding,
  });

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool? dense;
  final VisualDensity? visualDensity;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      dense: dense,
      visualDensity: visualDensity,
      contentPadding: contentPadding,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged?.call(!value),
      trailing: Transform.scale(
        scale: HoltSwitch.listScale,
        alignment: Alignment.centerRight,
        child: HoltSwitch(value: value, onChanged: onChanged),
      ),
    ),
  );
}
