import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'splash_effects.dart';

/// 平安夜與聖誕節當天（裝置日期）。
bool isChristmas(DateTime date) =>
    date.month == 12 && (date.day == 24 || date.day == 25);

/// 星星先亮，一根線從它往下繞成一棵樹，經過一顆燈就點亮一顆。
/// 線走完時整棵一起亮一下，之後輕輕閃、輕輕晃。
class ChristmasTreePainter extends CustomPainter {
  const ChristmasTreePainter({
    required this.progress,
    required this.bloom,
    required this.seconds,
    required this.lineColor,
  });

  static const Offset _otterCenter = Offset(170, 283);
  static const double _axis = 170;

  /// 每一層轉彎處的高度與半寬。
  static const List<(double, double)> _rows = <(double, double)>[
    (58, 24),
    (90, 48),
    (126, 74),
    (166, 100),
    (210, 126),
    (258, 150),
  ];
  static const List<Color> _bulbColors = <Color>[
    Color(0xFFE65C54),
    Color(0xFFF2C266),
    Color(0xFF73AD85),
  ];
  static const Offset _starCenter = Offset(_axis, 24);

  /// 線畫完星星、開始往下的長度。
  static const double _starLength = 87;
  static const double _firstBulbAt = 138;
  static const double _bulbGap = 43;

  /// 線頭經過後，燈在這段長度內漸亮。
  static const double _bulbFadeLength = 60;

  /// 線取樣成密集的點，晃動時逐點位移，不必每幀重算曲線。
  static const double _sampleGap = 3;
  static const Color _glintColor = Color(0xFFF7D58C);
  static const int _glintTail = 26;
  static const double _swayHeight = 5;

  static final ui.PathMetric _line = _buildLine().computeMetrics().first;
  static final List<Offset> _samples = <Offset>[
    for (var at = 0.0; at <= _line.length; at += _sampleGap)
      _line.getTangentForOffset(at)!.position,
  ];

  /// 線畫到哪，0～1。
  final double progress;

  /// 全部點亮後整棵一起亮的那一下，0～1，中間最亮。
  final double bloom;

  /// 從開始算的秒數，給明滅與晃動用。
  final double seconds;
  final Color lineColor;

  static Path _buildLine() {
    Offset starPoint(int i) =>
        _starCenter +
        Offset.fromDirection(
          math.pi / 2 + i * math.pi / 5,
          i.isEven ? 5.6 : 13,
        );
    var at = starPoint(0);
    final path = Path()..moveTo(at.dx, at.dy);
    for (var i = 1; i <= 10; i++) {
      at = starPoint(i);
      path.lineTo(at.dx, at.dy);
    }
    var side = 1.0;
    for (final (y, halfWidth) in _rows) {
      final x = _axis + side * halfWidth;
      final drop = y - at.dy;
      path.cubicTo(at.dx, at.dy + drop * 0.95, x, y - drop * 0.75, x, y);
      at = Offset(x, y);
      side = -side;
    }
    // 收尾從水獺底下穿過去，像水面。
    return path
      ..cubicTo(
        at.dx,
        at.dy + 46,
        _axis - 40,
        at.dy + 60,
        _axis + 30,
        at.dy + 58,
      )
      ..cubicTo(
        _axis + 90,
        at.dy + 56,
        _axis + 120,
        at.dy + 44,
        _axis + 158,
        at.dy + 52,
      );
  }

  /// 星星不動，越往下晃得越開。
  Offset _swayed(Offset point) {
    final reach = ((point.dy - 40) / splashSceneSize.height).clamp(0.0, 1.0);
    return point.translate(
      math.sin(seconds * 2.6 + point.dy * 0.022) * _swayHeight * reach,
      math.sin(seconds * 2 + point.dx * 0.03) * _swayHeight * 0.4 * reach,
    );
  }

  Offset _sampleAt(double distance) =>
      _swayed(_samples[(distance / _sampleGap).round() % _samples.length]);

  void _paintGlint(Canvas canvas, double distance, double strength) {
    final last = math.min(distance ~/ _sampleGap, _samples.length - 1);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (var i = math.max(1, last - _glintTail); i <= last; i++) {
      final nearness = 1 - (last - i) / _glintTail;
      canvas.drawLine(
        _swayed(_samples[i - 1]),
        _swayed(_samples[i]),
        paint..color = _glintColor.withValues(alpha: nearness * strength),
      );
    }
    paintSplashGlow(canvas, _swayed(_samples[last]), 13, _glintColor, strength);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    // 多走一段漸亮的長度，畫完時最後一顆燈也剛好全亮。
    final head = (_line.length + _bulbFadeLength) * progress;
    final drawn = math.min(head, _line.length);
    final swell = math.sin(bloom * math.pi);

    // 星星的光暈比畫布高一點，照畫布大小裁會切出一條平邊。
    canvas.saveLayer((Offset.zero & size).inflate(20), Paint());
    canvas.drawPath(
      Path()..addPolygon(<Offset>[
        for (final point in _samples.take(drawn ~/ _sampleGap + 1))
          _swayed(point),
      ], false),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = lineColor.withValues(alpha: 0.62),
    );
    if (progress < 1) {
      _paintGlint(canvas, drawn, ((1 - progress) / 0.1).clamp(0.0, 1.0));
    }
    paintSplashGlow(
      canvas,
      _starCenter,
      24 + 8 * swell,
      _glintColor,
      0.55 * (drawn / _starLength).clamp(0.0, 1.0),
    );

    var index = 0;
    for (var at = _firstBulbAt; at < drawn; at += _bulbGap, index++) {
      final color = _bulbColors[index % _bulbColors.length];
      final lit = ((head - at) / _bulbFadeLength).clamp(0.0, 1.0);
      // 每顆的節拍錯開，不會整棵一起閃。
      final twinkle = 0.65 + 0.2 * math.sin(seconds * 4.4 + index * 2.4);
      // 剛點亮的那一瞬間特別亮，再落回平常的亮度。
      final shine = math.max(
        twinkle,
        math.max(swell, math.sin(lit * math.pi)) * 1.5,
      );
      final center = _sampleAt(at);
      paintSplashGlow(
        canvas,
        center,
        8 + 6 * shine,
        color,
        math.min(0.25 + 0.45 * shine, 1.0) * lit,
      );
      canvas.drawCircle(
        center,
        2.5 + 0.8 * shine,
        Paint()..color = color.withValues(alpha: lit),
      );
    }
    // 水獺是鏤空線稿，線從身體裡穿過去會花掉，靠近時淡出。
    canvas
      ..translate(_otterCenter.dx, _otterCenter.dy)
      ..scale(1, 0.72)
      ..drawCircle(
        Offset.zero,
        122,
        Paint()
          ..blendMode = BlendMode.dstOut
          ..shader = ui.Gradient.radial(
            Offset.zero,
            122,
            const <Color>[Colors.black, Colors.black, Colors.transparent],
            const <double>[0, 0.68, 1],
          ),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(ChristmasTreePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.seconds != seconds ||
      oldDelegate.lineColor != lineColor;
}

/// 小水獺的聖誕帽，彈到頭上。外框跟 logo 同色同粗。
class SantaHatPainter extends CustomPainter {
  const SantaHatPainter({required this.progress, required this.outline});

  /// 以下數字都以 logo 圖放大到 900×900 時的位置為準。
  static const double _logoUnits = 900;
  static const Offset _headTop = Offset(262, 238);
  static const double _headTilt = -25 * math.pi / 180;
  static const double _strokeWidth = 17;
  static const double _dropHeight = 170;
  static const Color _red = Color(0xFFD44542);
  static const Color _cream = Color(0xFFFFF6EB);

  static final Path _body = Path()
    ..moveTo(-92, -20)
    ..cubicTo(-78, -120, -20, -190, 60, -186)
    ..cubicTo(120, -182, 150, -140, 158, -92)
    ..cubicTo(128, -118, 104, -122, 82, -112)
    ..cubicTo(94, -80, 96, -50, 94, -20)
    ..close();
  static final Path _pompom = Path()
    ..addOval(Rect.fromCircle(center: const Offset(160, -76), radius: 27));
  static final Path _brim = Path()
    ..addRRect(RRect.fromLTRBR(-121, -35, 121, 19, const Radius.circular(27)));

  final double progress;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final fall = Curves.easeIn.transform((progress / 0.35).clamp(0.0, 1.0));
    // 落到頭上之後壓扁再彈回來。
    final settle = ((progress - 0.35) / 0.65).clamp(0.0, 1.0);
    final squash =
        math.sin(settle * math.pi * 4) * 0.26 * math.pow(1 - settle, 2);
    final fill = Paint();
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = outline;
    canvas
      ..save()
      ..scale(size.width / _logoUnits)
      ..translate(_headTop.dx, _headTop.dy)
      ..rotate(_headTilt)
      ..translate(0, -_dropHeight * (1 - fall))
      ..scale(
        (0.4 + 0.6 * fall) * (1 + squash * 0.6),
        (0.4 + 0.6 * fall) * (1 - squash),
      );
    for (final (path, color) in <(Path, Color)>[
      (_body, _red),
      (_pompom, _cream),
      (_brim, _cream),
    ]) {
      canvas
        ..drawPath(path, fill..color = color)
        ..drawPath(path, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SantaHatPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.outline != outline;
}
