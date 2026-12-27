import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'heartbeat_line.dart';

/// 下拉刷新，畫的是心跳線：往下拉，線跟著從左畫到右；拉過門檻放手就刷新，
/// 刷新期間線一直跳。用法與 RefreshIndicator 相同（包住頂層可捲動元件）。
class HeartbeatRefresh extends StatefulWidget {
  const HeartbeatRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  static const double triggerDistance = 72;
  static const double _maxPull = 110;
  static const double _dragResistance = 0.5;
  static const double _lineWidth = 72;
  static const double _lineHeight = 22;
  static const double _topGap = 6;
  // HeartbeatLine 的掃描頭在 progress≈0.69 時抵達右端。
  static const double _fullSweep = 0.69;

  @override
  State<HeartbeatRefresh> createState() => _HeartbeatRefreshState();
}

class _HeartbeatRefreshState extends State<HeartbeatRefresh>
    with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );
  double _pull = 0;
  bool _refreshing = false;

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  void _setPull(double value) {
    final next = value.clamp(0.0, HeartbeatRefresh._maxPull);
    if (next != _pull) setState(() => _pull = next);
  }

  Future<void> _release() async {
    if (_pull < HeartbeatRefresh.triggerDistance) {
      _setPull(0);
      return;
    }
    setState(() {
      _refreshing = true;
      _pull = HeartbeatRefresh.triggerDistance;
    });
    if (!MediaQuery.disableAnimationsOf(context)) _beat.repeat();
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) {
        _beat
          ..stop()
          ..value = 0;
        setState(() {
          _refreshing = false;
          _pull = 0;
        });
      }
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (_refreshing || n.depth != 0) return false;
    if (n is OverscrollNotification) {
      // 夾住式捲動（Android）：到頂後繼續往下拖。
      if (n.dragDetails != null && n.overscroll < 0) {
        _setPull(_pull - n.overscroll * HeartbeatRefresh._dragResistance);
      }
    } else if (n is ScrollUpdateNotification) {
      if (n.dragDetails == null) {
        // 手指已離開（回彈或慣性中）：當作放手。
        if (_pull > 0) _release();
      } else if (n.metrics.pixels < 0) {
        // 回彈式捲動（iOS）：內容本身被拉過頂。
        _setPull(-n.metrics.pixels);
      } else if (_pull > 0) {
        // 拉下去又推回來。
        _setPull(_pull - (n.scrollDelta ?? 0));
      }
    } else if (n is ScrollEndNotification) {
      if (_pull > 0) _release();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final fraction = min(1.0, _pull / HeartbeatRefresh.triggerDistance);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          widget.child,
          if (_pull > 0)
            Positioned(
              top: HeartbeatRefresh._topGap,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Opacity(
                  opacity: fraction,
                  child: Center(
                    child: SizedBox(
                      width: HeartbeatRefresh._lineWidth,
                      height: HeartbeatRefresh._lineHeight,
                      child: HeartbeatLine(
                        color: YanciTheme.accent,
                        progress: _refreshing && _beat.isAnimating
                            ? _beat
                            : AlwaysStoppedAnimation<double>(
                                fraction * HeartbeatRefresh._fullSweep,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
