import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 蛛網圖示。Material 沒有現成的，用線畫，粗細跟其他線性圖示一致。
class SpiderWebIcon extends StatelessWidget {
  const SpiderWebIcon({super.key, required this.color, this.size = 22});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _SpiderWebPainter(color),
    ),
  );
}

class _SpiderWebPainter extends CustomPainter {
  const _SpiderWebPainter(this.color);

  static const int _spokes = 6;

  /// 各圈的半徑比例；圈線往中心凹，才像網不像靶。
  static const List<double> _rings = [0.5, 0.86];
  static const double _sag = 0.76;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    Offset at(double spoke, double scale) {
      final angle = -math.pi / 2 + spoke * 2 * math.pi / _spokes;
      return center + Offset.fromDirection(angle, radius * scale);
    }

    final path = Path();
    for (var i = 0; i < _spokes; i++) {
      final tip = at(i.toDouble(), 1);
      path
        ..moveTo(center.dx, center.dy)
        ..lineTo(tip.dx, tip.dy);
    }
    for (final ring in _rings) {
      final start = at(0, ring);
      path.moveTo(start.dx, start.dy);
      for (var i = 0; i < _spokes; i++) {
        final sag = at(i + 0.5, ring * _sag * 0.8);
        final end = at(i + 1, ring);
        path.quadraticBezierTo(sag.dx, sag.dy, end.dx, end.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide / 19
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_SpiderWebPainter oldDelegate) =>
      oldDelegate.color != color;
}
