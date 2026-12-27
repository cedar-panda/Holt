import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../services/background_foreground_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../theme/theme_presets.dart';
import 'breathing.dart';
import 'glass_surface.dart';

/// Shared bottom navigation presentation used by the home screen and the
/// onboarding theme preview. Supports tap spring transitions as well as
/// press-and-drag finger tracking with magnetic snap to the nearest tab.
class YanciBottomNavBar extends StatefulWidget {
  const YanciBottomNavBar({
    super.key,
    required this.activeIndex,
    this.onTap,
    this.reduceMotion = false,
    this.compact = false,
    this.themePreset,
    this.backgroundPalette,
  });

  static const double standardHeight = 56.0;
  static const double compactHeight = 50.0;

  final int activeIndex;
  final ValueChanged<int>? onTap;
  final bool reduceMotion;
  final bool compact;
  final ThemePreset? themePreset;
  final BackgroundForegroundPalette? backgroundPalette;

  static const _icons = [
    Icons.people_outline_rounded,
    Icons.auto_awesome,
    Icons.account_circle_outlined,
  ];

  @override
  State<YanciBottomNavBar> createState() => _YanciBottomNavBarState();
}

class _YanciBottomNavBarState extends State<YanciBottomNavBar>
    with SingleTickerProviderStateMixin {
  static const SpringDescription _snapSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 27.5,
  );

  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: _clampIndex(widget.activeIndex).toDouble(),
  );

  bool _isDragging = false;
  int _lastHapticIndex = 0;

  int get _tabCount => YanciBottomNavBar._icons.length;

  List<String> get _labels => [
    L.get('nav_character'),
    L.get('nav_chat'),
    L.get('nav_me'),
  ];

  int _clampIndex(int index) => index.clamp(0, _tabCount - 1);

  bool get _effectiveReduceMotion =>
      widget.reduceMotion ||
      (mounted && MediaQuery.maybeDisableAnimationsOf(context) == true);

  @override
  void initState() {
    super.initState();
    _lastHapticIndex = _clampIndex(widget.activeIndex);
  }

  @override
  void didUpdateWidget(covariant YanciBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = _clampIndex(widget.activeIndex);
    if (oldWidget.activeIndex != widget.activeIndex && !_isDragging) {
      _lastHapticIndex = nextIndex;
      _animateTo(nextIndex.toDouble());
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  void _animateTo(double target, {double velocity = 0.0}) {
    if (_effectiveReduceMotion) {
      _position.value = target;
      return;
    }
    _position.animateWith(
      SpringSimulation(_snapSpring, _position.value, target, velocity),
    );
  }

  double _rubberBand(double raw) {
    final maxIndex = (_tabCount - 1).toDouble();
    if (raw < 0.0) {
      return (raw * 0.24).clamp(-0.18, 0.0);
    }
    if (raw > maxIndex) {
      return maxIndex + ((raw - maxIndex) * 0.24).clamp(0.0, 0.18);
    }
    return raw;
  }

  double _positionFromDx(double localDx, double innerWidth, double sidePad) {
    final slotWidth = innerWidth / _tabCount;
    if (slotWidth <= 0) return _position.value;
    final raw = (localDx - sidePad) / slotWidth - 0.5;
    return _rubberBand(raw);
  }

  void _onDragStart(
    DragStartDetails details,
    double innerWidth,
    double sidePad,
  ) {
    if (widget.onTap == null) return;
    _position.stop();
    final nextPos = _positionFromDx(
      details.localPosition.dx,
      innerWidth,
      sidePad,
    );
    _position.value = nextPos;
    final nearest = nextPos.round().clamp(0, _tabCount - 1);
    if (nearest != _lastHapticIndex) {
      _lastHapticIndex = nearest;
      HapticFeedback.selectionClick();
    }
    setState(() => _isDragging = true);
  }

  void _onDragUpdate(
    DragUpdateDetails details,
    double innerWidth,
    double sidePad,
  ) {
    if (!_isDragging || widget.onTap == null) return;
    final nextPos = _positionFromDx(
      details.localPosition.dx,
      innerWidth,
      sidePad,
    );
    _position.value = nextPos;
    final nearest = nextPos.round().clamp(0, _tabCount - 1);
    if (nearest != _lastHapticIndex) {
      _lastHapticIndex = nearest;
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails details, double innerWidth) {
    if (!_isDragging) return;
    final slotWidth = innerWidth / _tabCount;
    final vx = details.velocity.pixelsPerSecond.dx;
    final normVelocity = slotWidth > 0
        ? (vx / slotWidth).clamp(-6.0, 6.0)
        : 0.0;

    var projected = _position.value;
    if (vx.abs() > 260) {
      projected += vx > 0 ? 0.36 : -0.36;
    }
    final target = projected.round().clamp(0, _tabCount - 1);
    setState(() => _isDragging = false);
    _lastHapticIndex = target;
    _animateTo(target.toDouble(), velocity: normVelocity);

    if (target != widget.activeIndex) {
      HapticFeedback.selectionClick();
      widget.onTap?.call(target);
    }
  }

  void _onDragCancel() {
    if (!_isDragging) return;
    setState(() => _isDragging = false);
    final fallback = _clampIndex(widget.activeIndex);
    _lastHapticIndex = fallback;
    _animateTo(fallback.toDouble());
  }

  void _handleTabTap(int index) {
    final onTap = widget.onTap;
    if (onTap == null) return;
    _lastHapticIndex = index;
    _animateTo(index.toDouble());
    if (index != widget.activeIndex) {
      HapticFeedback.selectionClick();
    }
    onTap(index);
  }

  @override
  Widget build(BuildContext context) {
    final navHeight = widget.compact
        ? YanciBottomNavBar.compactHeight
        : YanciBottomNavBar.standardHeight;
    final radius = navHeight / 2;
    final theme = widget.themePreset ?? YanciTheme.preset;
    final imageColor = widget.backgroundPalette?.dominant;
    final imageIsDark =
        imageColor != null && imageColor.computeLuminance() < 0.4;
    final imageSurface = imageColor == null
        ? null
        : Color.lerp(
            imageIsDark ? const Color(0xFF171719) : const Color(0xFFFAFAF8),
            imageColor,
            0.14,
          )!;
    final imageForeground = imageSurface == null
        ? null
        : BackgroundForegroundService.forColor(imageSurface);
    final horizontalPadding = widget.compact ? 0.0 : 38.0;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    final bottomPadding = widget.compact
        ? 0.0
        : safeBottom > 20
        ? safeBottom - 8.0
        : safeBottom > 0
        ? safeBottom
        : 14.0;
    final effectiveDark = imageSurface != null ? imageIsDark : theme.isDark;
    final shadowColor = theme.isDark
        ? Colors.black.withValues(alpha: 0.38)
        : Colors.black.withValues(alpha: 0.13);
    final accent = imageForeground?.primary ?? theme.accent;
    final inactiveColor = imageForeground?.secondary ?? theme.navInactive;
    final sidePad = widget.compact ? 4.0 : 5.0;
    final pillVerticalInset = widget.compact ? 4.0 : 5.0;

    return Padding(
      padding: EdgeInsets.only(
        left: horizontalPadding,
        right: horizontalPadding,
        bottom: bottomPadding,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipPath(
              clipper: _YanciNavHoleClipper(borderRadius: radius),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: shadowColor.withValues(
                        alpha: theme.isDark ? 0.3 : 0.1,
                      ),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                    BoxShadow(
                      color: shadowColor.withValues(
                        alpha: theme.isDark ? 0.15 : 0.05,
                      ),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: GlassSurface(
              borderRadius: BorderRadius.circular(radius),
              useNativeIosGlass: true,
              isDark: effectiveDark,
              color:
                  imageSurface ??
                  (theme.isDark
                      ? Colors.white.withValues(alpha: 0.04)
                      : Colors.white.withValues(alpha: 0.35)),
              borderColor:
                  imageForeground?.secondary.withValues(alpha: 0.18) ??
                  Colors.white.withValues(alpha: theme.isDark ? 0.08 : 0.5),
              highlightColor: Colors.transparent,
            ),
          ),
          SizedBox(
            height: navHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final totalWidth = constraints.maxWidth;
                final innerWidth = math.max(0.0, totalWidth - sidePad * 2);
                final slotWidth = innerWidth / _tabCount;
                final pillWidth = math.max(0.0, slotWidth - 4.0);
                final pillHeight = navHeight - pillVerticalInset * 2;

                return GestureDetector(
                  key: const ValueKey('yanci-nav-drag-surface'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: widget.onTap == null
                      ? null
                      : (details) => _onDragStart(details, innerWidth, sidePad),
                  onHorizontalDragUpdate: widget.onTap == null
                      ? null
                      : (details) =>
                            _onDragUpdate(details, innerWidth, sidePad),
                  onHorizontalDragEnd: widget.onTap == null
                      ? null
                      : (details) => _onDragEnd(details, innerWidth),
                  onHorizontalDragCancel: widget.onTap == null
                      ? null
                      : _onDragCancel,
                  child: AnimatedBuilder(
                    animation: _position,
                    builder: (context, _) {
                      final pos = _position.value;
                      final rawLeft = sidePad + pos * slotWidth + 2.0;
                      final pillLeft = rawLeft
                          .clamp(
                            sidePad,
                            math.max(sidePad, totalWidth - sidePad - pillWidth),
                          )
                          .toDouble();
                      final lensFill = Color.lerp(
                        effectiveDark
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.white.withValues(alpha: 0.62),
                        accent.withValues(alpha: effectiveDark ? 0.20 : 0.14),
                        0.45,
                      )!;
                      final lensBorder = Colors.white.withValues(
                        alpha: effectiveDark
                            ? (_isDragging ? 0.30 : 0.16)
                            : (_isDragging ? 0.85 : 0.65),
                      );

                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: pillLeft,
                            top: pillVerticalInset,
                            width: pillWidth,
                            height: pillHeight,
                            child: IgnorePointer(
                              child: AnimatedScale(
                                scale: _isDragging ? 1.055 : 1.0,
                                duration: _effectiveReduceMotion
                                    ? Duration.zero
                                    : const Duration(milliseconds: 140),
                                curve: Curves.easeOutCubic,
                                child: DecoratedBox(
                                  key: const ValueKey('yanci-nav-active-lens'),
                                  decoration: BoxDecoration(
                                    color: lensFill,
                                    borderRadius: BorderRadius.circular(
                                      pillHeight / 2,
                                    ),
                                    border: Border.all(
                                      color: lensBorder,
                                      width: _isDragging ? 0.9 : 0.65,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            (effectiveDark
                                                    ? Colors.black
                                                    : accent)
                                                .withValues(
                                                  alpha: _isDragging
                                                      ? (effectiveDark
                                                            ? 0.28
                                                            : 0.16)
                                                      : (effectiveDark
                                                            ? 0.16
                                                            : 0.08),
                                                ),
                                        blurRadius: _isDragging ? 14 : 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: sidePad),
                            child: Row(
                              children: [
                                for (var index = 0; index < _tabCount; index++)
                                  Expanded(
                                    child: _YanciNavItem(
                                      icon: YanciBottomNavBar._icons[index],
                                      label: _labels[index],
                                      selected: index == widget.activeIndex,
                                      proximity: (1.0 - (pos - index).abs())
                                          .clamp(0.0, 1.0),
                                      reduceMotion: _effectiveReduceMotion,
                                      compact: widget.compact,
                                      accent: accent,
                                      inactiveColor: inactiveColor,
                                      onTap: widget.onTap == null
                                          ? null
                                          : () => _handleTabTap(index),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _YanciNavItem extends StatelessWidget {
  const _YanciNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.proximity,
    required this.reduceMotion,
    required this.compact,
    required this.accent,
    required this.inactiveColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final double proximity;
  final bool reduceMotion;
  final bool compact;
  final Color accent;
  final Color inactiveColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(inactiveColor, accent, proximity)!;
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: compact ? 38 : 48,
              minHeight: compact ? 40 : 44,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // 目前所在的那一格慢慢呼吸。
                Breathing(
                  active: selected && !reduceMotion,
                  child: Icon(
                    icon,
                    size: (compact ? 17 : 20) + proximity * 1.4,
                    color: color,
                  ),
                ),
                SizedBox(height: compact ? 1 : 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 8 : 10,
                    fontWeight:
                        FontWeight.lerp(
                          FontWeight.w400,
                          FontWeight.w600,
                          proximity,
                        ) ??
                        FontWeight.w400,
                    color: color,
                    fontFamily: YanciTheme.fontFamily,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _YanciNavHoleClipper extends CustomClipper<Path> {
  const _YanciNavHoleClipper({required this.borderRadius});

  final double borderRadius;

  @override
  Path getClip(Size size) {
    final inner = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final innerPath = Path()..addRRect(inner);
    final outerPath = Path()..addRect((Offset.zero & size).inflate(50));
    return Path.combine(PathOperation.difference, outerPath, innerPath);
  }

  @override
  bool shouldReclip(_YanciNavHoleClipper oldClipper) =>
      oldClipper.borderRadius != borderRadius;
}
