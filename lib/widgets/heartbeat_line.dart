import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 心電波形：一個週期內位置 [t]（0–1）對應的垂直偏移（向下為正，主峰 −50）。
/// 首頁大心跳線與各處小心跳線共用這一份，形狀才會是同一筆。
double ecgWaveOffset(double t) {
  if (t < 0.30) return 0; // 平線
  if (t < 0.38) {
    // P波（小圓弧）
    final p = (t - 0.30) / 0.08;
    return -12 * sin(p * 3.14159);
  }
  if (t < 0.42) return 0; // 短平線
  if (t < 0.46) {
    // Q 下降
    final p = (t - 0.42) / 0.04;
    return 10 * p;
  }
  if (t < 0.52) {
    // R 主峰（上衝）
    final p = (t - 0.46) / 0.06;
    return 10 - 60 * sin(p * 3.14159);
  }
  if (t < 0.56) {
    // S 下谷
    final p = (t - 0.52) / 0.04;
    return 15 * (1 - p);
  }
  if (t < 0.62) return 0; // 短平線
  if (t < 0.75) {
    // T波
    final p = (t - 0.62) / 0.13;
    return -18 * sin(p * 3.14159);
  }
  return 0; // 平線
}

/// 小尺寸心跳線：一拍，亮點從左掃到右。[progress] 由呼叫者的 controller 驅動；
/// 傳 null 時畫靜止的整條線（減少動態效果時用）。
class HeartbeatLine extends StatelessWidget {
  const HeartbeatLine({super.key, required this.color, this.progress});

  final Color color;
  final Animation<double>? progress;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _HeartbeatLinePainter(color: color, progress: progress),
      size: Size.infinite,
    );
  }
}

class _HeartbeatLinePainter extends CustomPainter {
  _HeartbeatLinePainter({required this.color, required this.progress})
    : super(repaint: progress);

  final Color color;
  final Animation<double>? progress;

  static const double _peak = 50; // ecgWaveOffset 的主峰高度
  static const double _peakHeightRatio = 0.42;
  static const double _restAlpha = 0.22;
  static const double _step = 0.5;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    if (w <= 0 || size.height <= 0) return;
    final midY = size.height * 0.58; // 主峰向上，基線略低於中線才置中
    final scale = size.height * _peakHeightRatio / _peak;
    // 只取週期中段，讓波群落在畫面中央。
    Offset point(double x) =>
        Offset(x, midY + ecgWaveOffset(0.15 + 0.8 * x / w) * scale);

    final path = Path()..moveTo(0, point(0).dy);
    for (double x = _step; x < w; x += _step) {
      final p = point(x);
      path.lineTo(p.dx, p.dy);
    }
    final endP = point(w);
    path.lineTo(endP.dx, endP.dy);

    final value = progress?.value;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (value == null) {
      paint.color = color.withValues(alpha: 0.8);
      canvas.drawPath(path, paint);
      return;
    }

    final headX = value * w * 1.6 - w * 0.1;
    final trail = w * 0.9;
    final tailX = headX - trail;

    Color colorAt(double x) {
      final dist = headX - x;
      final b = dist < 0 || dist > trail ? 0.0 : 1 - dist / trail;
      final alpha = _restAlpha + (1 - _restAlpha) * b * b;
      return color.withValues(alpha: alpha);
    }

    const int trailStops = 16;
    final stopPositions = <double>[0.0];
    final stopColors = <Color>[colorAt(0)];

    void addStop(double x, [double? sampleX]) {
      if (x <= 0 || x >= w) return;
      final pos = (x / w).clamp(0.0, 1.0);
      if (pos <= stopPositions.last + 1e-5 || pos >= 1.0 - 1e-5) return;
      stopPositions.add(pos);
      stopColors.add(colorAt(sampleX ?? x));
    }

    addStop(tailX);
    for (int i = 1; i <= trailStops; i++) {
      final x = tailX + trail * (i / trailStops);
      // headX 本身取亮端峰值，緊接在後的點落回底色，保持掃描頭清晰前緣
      addStop(x, i == trailStops ? headX - 1e-4 : x);
    }
    addStop(headX + 0.6, headX + 1.0);

    stopPositions.add(1.0);
    stopColors.add(colorAt(w));

    paint.shader = ui.Gradient.linear(
      Offset.zero,
      Offset(w, 0),
      stopColors,
      stopPositions,
    );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _HeartbeatLinePainter old) =>
      old.color != color || old.progress != progress;
}
