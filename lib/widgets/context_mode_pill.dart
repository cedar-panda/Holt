import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../models/context_mode.dart';
import '../services/background_foreground_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'page_ink.dart';
import 'themed_notice.dart';
import '../theme/holt_page_transitions.dart';

export 'themed_notice.dart'
    show
        ThemedNoticeAction,
        ThemedNoticeAnchorScope,
        ThemedNoticeTone,
        showThemedPillNotice;

const Color contextDailyColor = Color(0xFF4E8FD8);
const Color contextRpColor = Color(0xFFE0525F);

void showContextModeNotice(BuildContext context, String message) {
  showThemedPillNotice(context, message);
}

Future<bool> confirmDisableGlobalRp(BuildContext context) async {
  final confirmed = await showHoltDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: YanciTheme.surfacePanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
      ),
      title: Text(
        L.pick(
          en: 'Turn off Global RP mode?',
          zhTW: '關閉全域 RP 模式？',
          zhCN: '关闭全局 RP 模式？',
        ),
      ),
      content: Text(
        L.pick(
          en: 'Global RP mode is on. Turn it off and use Daily mode for this companion’s future windows? Existing RP windows will remain RP.',
          zhTW: '目前開啟了全域 RP 模式。是否關閉全域 RP，並讓該夥伴之後的新窗口使用日常模式？現有 RP 窗口仍會保留為 RP。',
          zhCN: '目前开启了全局 RP 模式。是否关闭全局 RP，并让该伙伴之后的新窗口使用日常模式？现有 RP 窗口仍会保留为 RP。',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(L.pick(en: 'Confirm', zhTW: '確定', zhCN: '确定')),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

class ContextModeLabel extends StatelessWidget {
  const ContextModeLabel({
    super.key,
    required this.mode,
    this.compact = false,
    this.color,
  });

  final ContextMode mode;
  final bool compact;

  /// 壓在自訂背景上時用背景算出來的字色；null＝日常藍、RP 紅。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final rp = mode == ContextMode.rp;
    return Semantics(
      label: rp ? 'RP' : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
      child: Text(
        rp ? 'RP' : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
        style: TextStyle(
          fontFamily: YanciTheme.fontFamily,
          fontSize: compact ? 10 : 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: color ?? (rp ? contextRpColor : contextDailyColor),
        ),
      ),
    );
  }
}

class ContextModePill extends StatelessWidget {
  const ContextModePill({
    super.key,
    required this.mode,
    required this.onChanged,
    this.enabled = true,
    this.compact = false,
  });

  final ContextMode mode;
  final ValueChanged<ContextMode> onChanged;
  final bool enabled;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = PageInk.of(context).palette;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final selectedIndex = mode == ContextMode.rp ? 1 : 0;
    final surface = Color.lerp(
      YanciTheme.surfacePanel,
      YanciTheme.accentLight,
      YanciTheme.isDark ? .14 : .10,
    )!;
    final width = compact ? 108.0 : 132.0;
    final height = compact ? 36.0 : 44.0;
    final padding = compact ? 4.0 : 5.0;
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;
    final pillRadius = BorderRadius.circular(height / 2);
    final thumbRadius = BorderRadius.circular((height - padding * 2) / 2);

    return Semantics(
      label: L.pick(en: 'New window mode', zhTW: '新窗口模式', zhCN: '新窗口模式'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragEnd: enabled
            ? (details) {
                final vx = details.velocity.pixelsPerSecond.dx;
                if (vx.abs() < 80) return;
                final next = vx > 0 ? ContextMode.rp : ContextMode.daily;
                if (next == mode) return;
                HapticFeedback.selectionClick();
                onChanged(next);
              }
            : null,
        child: Container(
          width: width,
          height: height,
          padding: EdgeInsets.all(padding),
          decoration: palette != null
              ? BoxDecoration(
                  color: palette.primary.withValues(alpha: 0.08),
                  borderRadius: pillRadius,
                )
              : _pillTrackDecoration(
                  isIos: isIos,
                  surface: surface,
                  radius: pillRadius,
                ),
          child: Stack(
            children: [
              AnimatedAlign(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                curve: reduced
                    ? Curves.linear
                    : Curves.easeOutCubic, // easeOutBack 會在頭尾兩格衝出膠囊邊界
                alignment: selectedIndex == 0
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: Container(
                  width: (width - padding * 2) / 2,
                  decoration: palette != null
                      ? BoxDecoration(
                          color: palette.primary.withValues(alpha: 0.18),
                          borderRadius: thumbRadius,
                        )
                      : _pillThumbDecoration(
                          isIos: isIos,
                          surface: surface,
                          radius: thumbRadius,
                          tint: mode == ContextMode.rp
                              ? contextRpColor
                              : contextDailyColor,
                        ),
                ),
              ),
              Row(
                children: [
                  _item(context, ContextMode.daily),
                  _item(context, ContextMode.rp),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, ContextMode value) {
    final selected = mode == value;
    final palette = PageInk.of(context).palette;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: enabled
            ? () {
                if (value == mode) return;
                HapticFeedback.selectionClick();
                onChanged(value);
              }
            : null,
        child: Center(
          child: Text(
            value == ContextMode.rp
                ? 'RP'
                : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
            style: TextStyle(
              fontFamily: YanciTheme.fontFamily,
              fontSize: compact ? 10 : 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: palette != null
                  ? (selected ? palette.primary : palette.secondary)
                  : selected
                  ? (value == ContextMode.rp
                        ? contextRpColor
                        : contextDailyColor)
                  : YanciTheme.textSecondary.withValues(
                      alpha: enabled ? .55 : .32,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class HistoryModePill extends StatefulWidget {
  const HistoryModePill({
    super.key,
    required this.value,
    required this.onChanged,
    this.backgroundColor,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final Color? backgroundColor;

  @override
  State<HistoryModePill> createState() => _HistoryModePillState();
}

class _HistoryModePillState extends State<HistoryModePill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleX;
  late final Animation<double> _scaleY;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1,
    );
    _scaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: .86,
          end: .96,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: .96,
          end: 1.035,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.035,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 10,
      ),
    ]).animate(_controller);
    _scaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: .80,
          end: 1.075,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.075,
          end: .97,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 15,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: .97,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 10,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(covariant HistoryModePill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = <(String, String)>[
      ('all', L.pick(en: 'All', zhTW: '全部', zhCN: '全部')),
      ('daily', L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常')),
      ('rp', 'RP'),
    ];
    final background = widget.backgroundColor ?? YanciTheme.surfacePanel;
    final base = Color.lerp(background, Colors.black, .10)!;
    final trough = Color.lerp(base, YanciTheme.accentLight, .06)!;
    final selectedSurface = Color.lerp(
      background,
      YanciTheme.accentLight,
      YanciTheme.isDark ? .20 : .13,
    )!;
    final selectedIndex = items.indexWhere((item) => item.$1 == widget.value);
    final alignment = switch (selectedIndex) {
      1 => Alignment.center,
      2 => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    final isIos = Theme.of(context).platform == TargetPlatform.iOS;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (details) {
        final vx = details.velocity.pixelsPerSecond.dx;
        if (vx.abs() < 80) return;
        final cur = selectedIndex < 0 ? 0 : selectedIndex;
        final next = (cur + (vx > 0 ? 1 : -1)).clamp(0, items.length - 1);
        if (next == cur) return;
        HapticFeedback.selectionClick();
        widget.onChanged(items[next].$1);
      },
      child: Container(
        width: 150,
        height: 34,
        padding: const EdgeInsets.all(2),
        decoration: isIos
            ? BoxDecoration(
                color: YanciTheme.isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: YanciTheme.isDark ? 0.20 : 0.65,
                  ),
                  width: 0.7,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: YanciTheme.isDark ? 0.20 : 0.06,
                    ),
                    blurRadius: 8,
                    offset: const Offset(0, 1.5),
                  ),
                ],
              )
            : BoxDecoration(
                color: trough,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: YanciTheme.accent.withValues(alpha: .08),
                ),
              ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedAlign(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: alignment,
              child: FractionallySizedBox(
                widthFactor: 1 / 3,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) => Transform.scale(
                    scaleX: _scaleX.value,
                    scaleY: _scaleY.value,
                    child: child,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: isIos
                          ? (YanciTheme.isDark
                                ? Colors.white.withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.78))
                          : selectedSurface,
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: isIos
                            ? Colors.white.withValues(
                                alpha: YanciTheme.isDark ? 0.26 : 0.72,
                              )
                            : YanciTheme.accent.withValues(alpha: .12),
                        width: isIos ? 0.65 : 1.0,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: items.map((item) {
                final selected = item.$1 == widget.value;
                final color = item.$1 == 'rp'
                    ? contextRpColor
                    : item.$1 == 'daily'
                    ? contextDailyColor
                    : YanciTheme.textPrimary;
                return Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: () {
                      if (selected) return;
                      HapticFeedback.selectionClick();
                      widget.onChanged(item.$1);
                    },
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        curve: Curves.easeOut,
                        style: TextStyle(
                          fontFamily: YanciTheme.fontFamily,
                          fontSize: 11.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? color
                              : YanciTheme.textSecondary.withValues(alpha: .50),
                        ),
                        child: Text(item.$2),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

/// 膠囊底座：iOS 玻璃、Android 內凹的 Holt 標準樣式。ContextModePill 與 [SegmentedPill] 共用。
BoxDecoration _pillTrackDecoration({
  required bool isIos,
  required Color surface,
  required BorderRadius radius,
}) {
  if (isIos) {
    return BoxDecoration(
      color: YanciTheme.isDark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.white.withValues(alpha: 0.42),
      borderRadius: radius,
      border: Border.all(
        color: Colors.white.withValues(alpha: YanciTheme.isDark ? 0.20 : 0.65),
        width: 0.7,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(
            alpha: YanciTheme.isDark ? 0.22 : 0.07,
          ),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }
  return BoxDecoration(
    color: surface,
    borderRadius: radius,
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: YanciTheme.isDark ? .30 : .12),
        blurRadius: 5,
        offset: const Offset(-1.5, -1.5),
        blurStyle: BlurStyle.inner,
      ),
      BoxShadow(
        color: Colors.white.withValues(alpha: YanciTheme.isDark ? .10 : .76),
        blurRadius: 4,
        offset: const Offset(1.5, 1.5),
        blurStyle: BlurStyle.inner,
      ),
    ],
  );
}

/// 膠囊裡滑動的那顆；[tint] 只在 iOS 玻璃上染一點色。
BoxDecoration _pillThumbDecoration({
  required bool isIos,
  required Color surface,
  required BorderRadius radius,
  required Color tint,
}) {
  return BoxDecoration(
    color: isIos
        ? Color.lerp(
            YanciTheme.isDark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.72),
            tint.withValues(alpha: YanciTheme.isDark ? 0.22 : 0.16),
            0.35,
          )
        : Color.lerp(
            surface,
            YanciTheme.accentLight,
            YanciTheme.isDark ? .18 : .13,
          ),
    borderRadius: radius,
    border: Border.all(
      color: isIos
          ? Colors.white.withValues(alpha: YanciTheme.isDark ? 0.26 : 0.72)
          : YanciTheme.accent.withValues(alpha: .11),
      width: isIos ? 0.65 : 1.0,
    ),
    boxShadow: isIos
        ? [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: YanciTheme.isDark ? 0.20 : 0.08,
              ),
              blurRadius: 6,
              offset: const Offset(0, 1.5),
            ),
          ]
        : null,
  );
}

/// 撐滿寬度的多選一長膠囊（記憶模式、思考鏈、群設定），樣式同 [ContextModePill]。
/// 點或按住左右拖都行，放手吸到最近的一格，手感跟底部導航欄一致。
class SegmentedPill<T> extends StatefulWidget {
  const SegmentedPill({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.height = 40,
    this.palette,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;

  /// null＝鎖住，只顯示目前選的。
  final ValueChanged<T>? onChanged;
  final double height;

  /// 放在自訂背景的面板上時用半透明底和這組字色；null＝主題膠囊。
  final BackgroundForegroundPalette? palette;

  @override
  State<SegmentedPill<T>> createState() => _SegmentedPillState<T>();
}

class _SegmentedPillState<T> extends State<SegmentedPill<T>>
    with SingleTickerProviderStateMixin {
  static const double _padding = 4;
  static const double _flingVelocity = 260;
  static const SpringDescription _spring = SpringDescription(
    mass: 1,
    stiffness: 360,
    damping: 27.5,
  );

  late int _target = _selectedIndex;
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: _target.toDouble(),
  );
  bool _dragging = false;

  int get _lastIndex => widget.values.length - 1;

  int get _selectedIndex =>
      widget.values.indexOf(widget.selected).clamp(0, _lastIndex);

  /// 彈簧會衝過頭，畫的時候夾住，膠囊不會跑出邊界。
  double get _drawnPosition => _position.value.clamp(0, _lastIndex).toDouble();

  @override
  void didUpdateWidget(covariant SegmentedPill<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && _target != _selectedIndex) _settle(_selectedIndex);
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  void _settle(int index, {double velocity = 0}) {
    _target = index;
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = index.toDouble();
      return;
    }
    _position.animateWith(
      SpringSimulation(_spring, _drawnPosition, index.toDouble(), velocity),
    );
  }

  void _choose(int index, {double velocity = 0}) {
    _settle(index, velocity: velocity);
    if (index == _selectedIndex) return;
    HapticFeedback.selectionClick();
    widget.onChanged!(widget.values[index]);
  }

  double get _slotWidth =>
      (context.size!.width - _padding * 2) / widget.values.length;

  void _onDragStart(DragStartDetails details) {
    _position.stop();
    setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _position.value = (_position.value + details.delta.dx / _slotWidth)
        .clamp(0, _lastIndex)
        .toDouble();
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond.dx;
    final nudge = velocity.abs() > _flingVelocity ? velocity.sign * 0.36 : 0;
    setState(() => _dragging = false);
    _choose(
      (_position.value + nudge).round().clamp(0, _lastIndex),
      velocity: (velocity / _slotWidth).clamp(-6.0, 6.0),
    );
  }

  void _onDragCancel() {
    setState(() => _dragging = false);
    _settle(_selectedIndex);
  }

  @override
  Widget build(BuildContext context) {
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;
    final surface = Color.lerp(
      YanciTheme.surfacePanel,
      YanciTheme.accentLight,
      YanciTheme.isDark ? .14 : .10,
    )!;
    final enabled = widget.onChanged != null;
    final palette = widget.palette;
    final thumbRadius = BorderRadius.circular(
      (widget.height - _padding * 2) / 2,
    );
    final trackRadius = BorderRadius.circular(widget.height / 2);
    final thumb = AnimatedScale(
      scale: _dragging ? 1.03 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 140),
      child: DecoratedBox(
        decoration: palette == null
            ? _pillThumbDecoration(
                isIos: isIos,
                surface: surface,
                radius: thumbRadius,
                tint: YanciTheme.accent,
              )
            : BoxDecoration(
                color: palette.primary.withValues(alpha: 0.18),
                borderRadius: thumbRadius,
                border: Border.all(
                  color: palette.primary.withValues(alpha: 0.4),
                  width: 0.8,
                ),
              ),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: enabled ? _onDragStart : null,
      onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
      onHorizontalDragEnd: enabled ? _onDragEnd : null,
      onHorizontalDragCancel: enabled ? _onDragCancel : null,
      child: Container(
        height: widget.height,
        padding: const EdgeInsets.all(_padding),
        decoration: palette == null
            ? _pillTrackDecoration(
                isIos: isIos,
                surface: surface,
                radius: trackRadius,
              )
            : BoxDecoration(
                color: palette.primary.withValues(alpha: 0.07),
                borderRadius: trackRadius,
                border: Border.all(
                  color: palette.primary.withValues(alpha: 0.22),
                  width: 0.8,
                ),
              ),
        child: AnimatedBuilder(
          animation: _position,
          child: thumb,
          builder: (context, thumb) => Stack(
            children: [
              Align(
                alignment: Alignment(
                  _lastIndex == 0 ? 0 : -1 + 2 * _drawnPosition / _lastIndex,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / widget.values.length,
                  heightFactor: 1,
                  child: thumb,
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i <= _lastIndex; i++)
                    Expanded(child: _buildLabel(i, enabled: enabled)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLabel(int index, {required bool enabled}) {
    // 膠囊滑到哪，字就跟著亮到哪。
    final proximity = (1 - (_drawnPosition - index).abs()).clamp(0.0, 1.0);
    return Semantics(
      button: true,
      enabled: enabled,
      selected: index == _selectedIndex,
      child: InkWell(
        borderRadius: BorderRadius.circular(widget.height / 2),
        onTap: enabled ? () => _choose(index) : null,
        child: Center(
          child: Text(
            widget.labelOf(widget.values[index]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: YanciTheme.fontFamily,
              fontSize: widget.height >= 48 ? 14 : 12,
              fontWeight: proximity > 0.5 ? FontWeight.w700 : FontWeight.w500,
              color: Color.lerp(
                widget.palette?.secondary ??
                    YanciTheme.textSecondary.withValues(
                      alpha: enabled ? .62 : .32,
                    ),
                widget.palette?.primary ?? YanciTheme.accent,
                proximity,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
