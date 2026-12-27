import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/mood_calendar_service.dart';

/// 一枚心情印章：自訂白色 PNG 圖案用 [color] 上色；內建預設則以純向量路徑繪製手作印泥質感。
class MoodStamp extends StatelessWidget {
  const MoodStamp({
    super.key,
    required this.color,
    required this.stampId,
    required this.size,
  });

  final Color color;
  final String stampId;
  final double size;

  ImageProvider? get _image {
    if (stampId.startsWith(MoodCalendarService.customStampPrefix)) {
      final file = File(
        stampId.substring(MoodCalendarService.customStampPrefix.length),
      );
      return file.existsSync() ? FileImage(file) : null;
    }
    for (final preset in MoodCalendarService.presets) {
      if (preset.id == stampId && preset.asset != null) {
        return AssetImage(preset.asset!);
      }
    }
    return null;
  }

  CustomPainter _vectorPainterFor(String id) {
    return switch (id) {
      'paw' => _PawStampPainter(color),
      'heart' => _HeartStampPainter(color),
      'flower' => _FlowerStampPainter(color),
      'leaf' => _LeafStampPainter(color),
      'moon' => _MoonStampPainter(color),
      _ => _SealPainter(color),
    };
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final vectorStamp = CustomPaint(painter: _vectorPainterFor(stampId));
    return SizedBox.square(
      dimension: size,
      child: image == null
          ? vectorStamp
          : Image(
              image: image,
              // srcIn：只留圖案的形狀，顏色整個換成心情色。
              color: color,
              colorBlendMode: BlendMode.srcIn,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => vectorStamp,
            ),
    );
  }
}

/// 內建圓章：實心圓＋一圈留白＋左上一點反光，像蓋上去的火漆／印泥。
class _SealPainter extends CustomPainter {
  const _SealPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    canvas.drawCircle(
      center,
      radius * 0.90,
      Paint()..color = color.withValues(alpha: 0.86),
    );
    canvas.drawCircle(
      center,
      radius * 0.68,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.075
        ..color = Colors.white.withValues(alpha: 0.52),
    );
    canvas.drawCircle(
      center.translate(-radius * 0.29, -radius * 0.31),
      radius * 0.12,
      Paint()..color = Colors.white.withValues(alpha: 0.42),
    );
  }

  @override
  bool shouldRepaint(covariant _SealPainter old) => old.color != color;
}

/// 內建貓掌章：飽滿掌墊＋四顆微傾肉球＋柔光點。
class _PawStampPainter extends CustomPainter {
  const _PawStampPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final ink = Paint()..color = color.withValues(alpha: 0.88);
    final sheen = Paint()..color = Colors.white.withValues(alpha: 0.38);

    // 底部愛心感掌墊
    final pad = Path()
      ..moveTo(cx, cy - s * 0.03)
      ..cubicTo(
        cx + s * 0.20,
        cy - s * 0.03,
        cx + s * 0.32,
        cy + s * 0.13,
        cx + s * 0.28,
        cy + s * 0.29,
      )
      ..cubicTo(
        cx + s * 0.25,
        cy + s * 0.40,
        cx + s * 0.11,
        cy + s * 0.39,
        cx,
        cy + s * 0.35,
      )
      ..cubicTo(
        cx - s * 0.11,
        cy + s * 0.39,
        cx - s * 0.25,
        cy + s * 0.40,
        cx - s * 0.28,
        cy + s * 0.29,
      )
      ..cubicTo(
        cx - s * 0.32,
        cy + s * 0.13,
        cx - s * 0.20,
        cy - s * 0.03,
        cx,
        cy - s * 0.03,
      )
      ..close();
    canvas.drawPath(pad, ink);

    // 四顆小肉球（扇形排列）
    const toes = <(double dx, double dy, double angle, double rx, double ry)>[
      (-0.27, -0.07, -0.46, 0.085, 0.118),
      (-0.10, -0.22, -0.16, 0.088, 0.126),
      (0.10, -0.22, 0.16, 0.088, 0.126),
      (0.27, -0.07, 0.46, 0.085, 0.118),
    ];
    for (final (dx, dy, angle, rx, ry) in toes) {
      canvas.save();
      canvas.translate(cx + s * dx, cy + s * dy);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: s * rx * 2,
          height: s * ry * 2,
        ),
        ink,
      );
      canvas.restore();
    }

    // 掌墊微反光
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx - s * 0.09, cy + s * 0.13),
        width: s * 0.11,
        height: s * 0.07,
      ),
      sheen,
    );
  }

  @override
  bool shouldRepaint(covariant _PawStampPainter old) => old.color != color;
}

/// 內建心印：圓潤手作愛心＋內圈細白線與左上印泥高光。
class _HeartStampPainter extends CustomPainter {
  const _HeartStampPainter(this.color);

  final Color color;

  Path _heartPath(Offset center, double scale) {
    final x = center.dx;
    final y = center.dy;
    return Path()
      ..moveTo(x, y + scale * 0.38)
      ..cubicTo(
        x - scale * 0.46,
        y + scale * 0.12,
        x - scale * 0.48,
        y - scale * 0.28,
        x - scale * 0.23,
        y - scale * 0.36,
      )
      ..cubicTo(
        x - scale * 0.08,
        y - scale * 0.41,
        x - scale * 0.01,
        y - scale * 0.30,
        x,
        y - scale * 0.21,
      )
      ..cubicTo(
        x + scale * 0.01,
        y - scale * 0.30,
        x + scale * 0.08,
        y - scale * 0.41,
        x + scale * 0.23,
        y - scale * 0.36,
      )
      ..cubicTo(
        x + scale * 0.48,
        y - scale * 0.28,
        x + scale * 0.46,
        y + scale * 0.12,
        x,
        y + scale * 0.38,
      )
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height * 0.52);
    canvas.drawPath(
      _heartPath(center, s * 0.96),
      Paint()..color = color.withValues(alpha: 0.87),
    );
    canvas.drawPath(
      _heartPath(center, s * 0.72),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.036
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.46),
    );
    canvas.drawCircle(
      center.translate(-s * 0.18, -s * 0.17),
      s * 0.048,
      Paint()..color = Colors.white.withValues(alpha: 0.42),
    );
  }

  @override
  bool shouldRepaint(covariant _HeartStampPainter old) => old.color != color;
}

/// 內建小花章：五瓣梅／櫻花印＋留白花蕊。
class _FlowerStampPainter extends CustomPainter {
  const _FlowerStampPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = size.center(Offset.zero);
    final petalPaint = Paint()..color = color.withValues(alpha: 0.84);

    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * (2 * math.pi / 5);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      final petal = Path()
        ..moveTo(0, -s * 0.07)
        ..cubicTo(
          -s * 0.19,
          -s * 0.14,
          -s * 0.22,
          -s * 0.39,
          -s * 0.05,
          -s * 0.44,
        )
        ..quadraticBezierTo(0, -s * 0.40, s * 0.05, -s * 0.44)
        ..cubicTo(s * 0.22, -s * 0.39, s * 0.19, -s * 0.14, 0, -s * 0.07)
        ..close();
      canvas.drawPath(petal, petalPaint);
      canvas.restore();
    }

    // 中央花蕊留白與蕊點
    final stamenClear = Paint()..color = Colors.white.withValues(alpha: 0.72);
    canvas.drawCircle(center, s * 0.105, stamenClear);
    canvas.drawCircle(
      center,
      s * 0.052,
      Paint()..color = color.withValues(alpha: 0.90),
    );
  }

  @override
  bool shouldRepaint(covariant _FlowerStampPainter old) => old.color != color;
}

/// 內建木葉章：微傾葉片＋留白葉脈版畫感。
class _LeafStampPainter extends CustomPainter {
  const _LeafStampPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = size.center(Offset.zero);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(0.52); // 約 30° 自然斜放

    final body = Path()
      ..moveTo(0, -s * 0.43)
      ..cubicTo(s * 0.31, -s * 0.23, s * 0.30, s * 0.17, 0, s * 0.35)
      ..cubicTo(-s * 0.30, s * 0.17, -s * 0.31, -s * 0.23, 0, -s * 0.43)
      ..close();
    canvas.drawPath(body, Paint()..color = color.withValues(alpha: 0.87));

    // 葉柄
    canvas.drawLine(
      Offset(0, s * 0.33),
      Offset(0, s * 0.44),
      Paint()
        ..color = color.withValues(alpha: 0.88)
        ..strokeWidth = s * 0.055
        ..strokeCap = StrokeCap.round,
    );

    // 版畫負空間葉脈
    final veinPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.56)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.036
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(Offset(0, -s * 0.27), Offset(0, s * 0.28), veinPaint);
    canvas.drawLine(
      Offset(0, -s * 0.08),
      Offset(s * 0.13, -s * 0.19),
      veinPaint,
    );
    canvas.drawLine(
      Offset(0, s * 0.04),
      Offset(-s * 0.14, -s * 0.08),
      veinPaint,
    );
    canvas.drawLine(Offset(0, s * 0.15), Offset(s * 0.12, s * 0.04), veinPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LeafStampPainter old) => old.color != color;
}

/// 內建星月章：布林差集雕出的彎月＋四角星芒。
class _MoonStampPainter extends CustomPainter {
  const _MoonStampPainter(this.color);

  final Color color;

  Path _fourPointStar(Offset c, double r) {
    final inner = r * 0.30;
    return Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + inner, c.dy - inner, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx + inner, c.dy + inner, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - inner, c.dy + inner, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx - inner, c.dy - inner, c.dx, c.dy - r)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = size.center(Offset.zero);
    final ink = Paint()..color = color.withValues(alpha: 0.88);

    final outer = Path()
      ..addOval(
        Rect.fromCircle(
          center: center.translate(-s * 0.03, s * 0.02),
          radius: s * 0.40,
        ),
      );
    final cutout = Path()
      ..addOval(
        Rect.fromCircle(
          center: center.translate(s * 0.14, -s * 0.10),
          radius: s * 0.33,
        ),
      );
    final crescent = Path.combine(PathOperation.difference, outer, cutout);
    canvas.drawPath(crescent, ink);

    // 懷中星芒與微星點
    canvas.drawPath(
      _fourPointStar(center.translate(s * 0.17, -s * 0.11), s * 0.13),
      ink,
    );
    canvas.drawCircle(center.translate(s * 0.03, -s * 0.25), s * 0.032, ink);
    canvas.drawCircle(
      center.translate(-s * 0.24, s * 0.04),
      s * 0.036,
      Paint()..color = Colors.white.withValues(alpha: 0.40),
    );
  }

  @override
  bool shouldRepaint(covariant _MoonStampPainter old) => old.color != color;
}
