import 'dart:math';

import 'package:flutter/material.dart';

/// 很慢的一呼一吸：微微放大、微微變亮。給「現在在這裡」的那個東西用，
/// 一個畫面最多一兩處，多了就吵。[active] 為 false 或系統要求減少動態時靜止。
class Breathing extends StatefulWidget {
  const Breathing({super.key, required this.child, this.active = true});

  final Widget child;
  final bool active;

  static const Duration period = Duration(milliseconds: 4200);
  static const double _scaleRange = 0.04;
  static const double _minOpacity = 0.82;

  @override
  State<Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<Breathing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Breathing.period,
  );

  bool get _shouldRun =>
      widget.active && !MediaQuery.disableAnimationsOf(context);

  void _sync() {
    if (_shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant Breathing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        // 0 → 1 → 0 的平滑起伏；靜止時停在 0（原尺寸、全亮）。
        final breath = _controller.isAnimating
            ? 0.5 - 0.5 * cos(_controller.value * 2 * pi)
            : 0.0;
        final rest = _controller.isAnimating ? Breathing._minOpacity : 1.0;
        return Opacity(
          opacity: rest + (1 - rest) * breath,
          child: Transform.scale(
            scale: 1 + Breathing._scaleRange * breath,
            child: child,
          ),
        );
      },
    );
  }
}
