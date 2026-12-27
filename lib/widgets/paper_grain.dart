import 'dart:math';

import 'package:flutter/material.dart';

/// 紙感：在面板底色上撒一層固定位置的細顆粒。純繪製、不用圖片，
/// 位置由固定種子決定，所以每次打開都是同一張「紙」。
class PaperGrain extends StatelessWidget {
  const PaperGrain({super.key, required this.isDark, required this.child});

  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _PaperGrainPainter(isDark: isDark),
        child: child,
      ),
    );
  }
}

class _PaperGrainPainter extends CustomPainter {
  const _PaperGrainPainter({required this.isDark});

  final bool isDark;

  static const int _seed = 7;
  static const double _areaPerSpeck = 260; // 每多少平方像素一顆
  static const int _maxSpecks = 2400;
  static const double _topInset = 24; // 避開面板上方圓角

  @override
  void paint(Canvas canvas, Size size) {
    final random = Random(_seed);
    final count = min(
      _maxSpecks,
      (size.width * size.height / _areaPerSpeck).round(),
    );
    final base = isDark ? Colors.white : const Color(0xFF6B5335);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final x = random.nextDouble() * size.width;
      final y = _topInset + random.nextDouble() * (size.height - _topInset);
      paint.color = base.withValues(
        alpha: (isDark ? 0.018 : 0.028) + random.nextDouble() * 0.03,
      );
      canvas.drawCircle(Offset(x, y), 0.4 + random.nextDouble() * 0.5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PaperGrainPainter old) => old.isDark != isDark;
}
