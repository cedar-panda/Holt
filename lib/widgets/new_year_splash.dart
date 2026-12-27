import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'splash_effects.dart';
import 'splash_glyphs.dart';

bool isNewYearsEve(DateTime date) => date.month == 12 && date.day == 31;
bool isNewYearsDay(DateTime date) => date.month == 1 && date.day == 1;

/// 時間表（秒）。
const double _traceBegin = 0.35;
const double _traceEnd = 1.55;
const double _burstAt = 2.05;
const double _flipEnd = 2.65;

/// 那顆挑中水獺的光：從煙花掉到鼻子上的起訖。
const double _noseFallBegin = _burstAt + 0.4;
const double _noseLandAt = _burstAt + 1;

/// 光落到鼻子上，水獺被點得往下沉一下。
double newYearOtterDip(double seconds) {
  final since = seconds - _noseLandAt;
  return since <= 0 ? 0 : 3 * math.exp(-5 * since) * math.sin(14 * since);
}

/// 兩個年份的字形與筆順，只排一次版，每幀重用。
class NewYearNumerals {
  /// 12 月看的是即將到來的那一年，其他月份看今年。
  factory NewYearNumerals.forDate(DateTime date) {
    final next = date.month == 12 ? date.year + 1 : date.year;
    return NewYearNumerals._('${next - 1}', '$next');
  }

  NewYearNumerals._(this._from, this._to) {
    final widths = <double>[
      for (final digit in _from.split('')) _glyphWidth(digit),
    ];
    var left =
        (splashSceneSize.width -
            widths.fold<double>(0, (sum, width) => sum + width) -
            _gap * (widths.length - 1)) /
        2;
    for (var i = 0; i < widths.length; i++) {
      _slots.add((left: left, width: widths[i]));
      final strokes = _strokePath(
        _from[i],
      ).shift(Offset(left, baseline)).computeMetrics().toList();
      _strokes.add(strokes);
      left += widths[i] + _gap;
    }
  }

  static const double baseline = 182;
  static const double digitHeight = 70;

  /// 字形資料以千分之一字身為單位，字級 100。
  static const double _scale = 0.1;
  static const double _gap = 2;
  static final Map<String, Path> _outlines = <String, Path>{};

  final String _from;
  final String _to;
  final List<({double left, double width})> _slots =
      <({double left, double width})>[];
  final List<List<ui.PathMetric>> _strokes = <List<ui.PathMetric>>[];

  static double _glyphWidth(String glyph) =>
      splashGlyphOutlines[glyph]!.$1 * _scale;

  static Path _outline(String glyph) => _outlines.putIfAbsent(glyph, () {
    final path = Path();
    final tokens = splashGlyphOutlines[glyph]!.$2.split(' ');
    var index = 0;
    double next() => double.parse(tokens[index++]) * _scale;
    while (index < tokens.length) {
      // 指令字母黏在第一個座標前面，例如 `Q186 87 142 50`。
      final command = tokens[index][0];
      if (command == 'Z') {
        path.close();
        index++;
        continue;
      }
      tokens[index] = tokens[index].substring(1);
      switch (command) {
        case 'M':
          path.moveTo(next(), next());
        case 'L':
          path.lineTo(next(), next());
        case 'Q':
          path.quadraticBezierTo(next(), next(), next(), next());
        case 'C':
          path.cubicTo(next(), next(), next(), next(), next(), next());
      }
    }
    return path;
  });

  static Path _strokePath(String digit) {
    final path = Path();
    for (final stroke in splashDigitStrokes[digit]!) {
      final points = <Offset>[
        for (final pair in stroke.split(' '))
          Offset(
            double.parse(pair.split(',').first) * _scale,
            double.parse(pair.split(',').last) * _scale,
          ),
      ];
      path.moveTo(points.first.dx, points.first.dy);
      for (var i = 0; i < points.length - 1; i++) {
        final before = points[math.max(0, i - 1)];
        final after = points[math.min(points.length - 1, i + 2)];
        final from = points[i];
        final to = points[i + 1];
        final leaving = from + (to - before) / 6;
        final arriving = to - (after - from) / 6;
        path.cubicTo(
          leaving.dx,
          leaving.dy,
          arriving.dx,
          arriving.dy,
          to.dx,
          to.dy,
        );
      }
    }
    return path;
  }

  double _strokeLength(int slot) =>
      _strokes[slot].fold<double>(0, (sum, stroke) => sum + stroke.length);

  /// 光描完最後一筆停下的地方，煙花從這裡竄上去。
  Offset get _traceEndPoint {
    final last = _strokes.last.last;
    return last.getTangentForOffset(last.length)!.position;
  }

  /// 第 [slot] 格放 [glyph] 時的輪廓；數字照字距放，符號縮到格子裡置中。
  Path _placed(String glyph, int slot) {
    final (:left, :width) = _slots[slot];
    final outline = _outline(glyph);
    if (splashDigitStrokes.containsKey(glyph)) {
      return outline.shift(
        Offset(left + (width - _glyphWidth(glyph)) / 2, baseline),
      );
    }
    final bounds = outline.getBounds();
    final fit = math.min(
      1.0,
      math.min(width * 0.92 / bounds.width, 66 / bounds.height),
    );
    final center = _slotCenter(slot);
    return outline.transform(
      (Matrix4.identity()
            ..translateByDouble(center.dx, center.dy, 0, 1)
            ..scaleByDouble(fit, fit, 1, 1)
            ..translateByDouble(-bounds.center.dx, -bounds.center.dy, 0, 1))
          .storage,
    );
  }

  Offset _slotCenter(int slot) => Offset(
    _slots[slot].left + _slots[slot].width / 2,
    baseline - digitHeight / 2,
  );
}

/// 暗著的年份被一點光沿筆畫描亮，光竄上去炸成煙花，同時換掉的那幾位亂碼
/// 翻成新的一年。[eve] 為 true（12/31）時不炸也不翻，只閃一下又忍回去。
class NewYearPainter extends CustomPainter {
  const NewYearPainter({
    required this.numerals,
    required this.seconds,
    required this.eve,
    required this.accent,
    required this.gold,
  });

  static const Offset _burstCenter = Offset(170, 26);

  /// 水面的高度，光點落到這裡變成漣漪。
  static const double _waterLine = 318;
  static const String _scramble = '#&*%@#%&*\$';
  static const double _scrambleStep = 0.055;
  static const double _tailLength = 34;

  /// 12/31 忍不住閃的兩下（起訖秒數）。
  static const List<(double, double)> _eveGlitches = <(double, double)>[
    (1.85, 2.07),
    (2.45, 2.62),
  ];
  static const Color _coral = Color(0xFFF28C85);
  static const Color _sky = Color(0xFF73BFF2);

  static final List<({double angle, double reach, int tint})> _rays = () {
    final random = math.Random(7);
    return <({double angle, double reach, int tint})>[
      for (final (ring, count, reach) in <(int, int, double)>[
        (0, 20, 82),
        (1, 12, 46),
      ])
        for (var i = 0; i < count; i++)
          (
            angle:
                2 * math.pi * (i + ring / 2) / count +
                (random.nextDouble() - 0.5) * 0.12,
            reach: reach * (0.9 + random.nextDouble() * 0.18),
            tint: (i + ring) % 3,
          ),
    ];
  }();
  static final List<({double x, double delay, double fall})> _sparks = () {
    final random = math.Random(11);
    return <({double x, double delay, double fall})>[
      for (var i = 0; i < 13; i++)
        (
          x: 40 + random.nextDouble() * 260,
          delay: random.nextDouble() * 0.35,
          fall: 0.8 + random.nextDouble() * 0.25,
        ),
    ];
  }();

  final NewYearNumerals numerals;
  final double seconds;
  final bool eve;
  final Color accent;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    _paintNumerals(canvas);
    if (eve) return;
    _paintRocket(canvas);
    _paintBurst(canvas);
    _paintSparks(canvas);
  }

  bool get _glitching =>
      eve &&
      _eveGlitches.any((span) => seconds >= span.$1 && seconds < span.$2);

  void _paintNumerals(Canvas canvas) {
    final appear = splashPhase(seconds, 0, 0.4);
    final lengths = <double>[
      for (var i = 0; i < numerals._slots.length; i++)
        numerals._strokeLength(i),
    ];
    final traced =
        lengths.fold<double>(0, (sum, length) => sum + length) *
        Curves.easeInOutSine.transform(
          splashPhase(seconds, _traceBegin, _traceEnd),
        );
    var before = 0.0;
    for (var slot = 0; slot < lengths.length; slot++) {
      final reached = traced - before;
      before += lengths[slot];
      final flips = numerals._from[slot] != numerals._to[slot];
      if (flips && _glitching) {
        _paintScrambled(canvas, slot, 0.4);
      } else if (flips && !eve && seconds >= _flipEnd) {
        _paintFlipped(canvas, slot);
      } else if (flips && !eve && seconds >= _burstAt) {
        _paintScrambled(
          canvas,
          slot,
          1 - splashPhase(seconds, _burstAt, _flipEnd),
        );
      } else {
        _paintTraced(canvas, slot, reached, lengths[slot], appear);
      }
    }
  }

  void _paintTraced(
    Canvas canvas,
    int slot,
    double reached,
    double length,
    double appear,
  ) {
    final outline = numerals._placed(numerals._from[slot], slot);
    if (reached >= length) {
      canvas.drawPath(outline, Paint()..color = accent);
      return;
    }
    canvas.drawPath(
      outline,
      Paint()..color = accent.withValues(alpha: 0.26 * appear),
    );
    if (reached <= 0) return;

    canvas
      ..save()
      ..clipPath(outline);
    var remaining = reached;
    for (final stroke in numerals._strokes[slot]) {
      if (remaining <= 0) break;
      final until = math.min(remaining, stroke.length);
      canvas
        ..drawPath(stroke.extractPath(0, until), _line(accent, 17))
        ..drawPath(
          stroke.extractPath(math.max(0, until - _tailLength), until),
          _line(gold, 17),
        );
      remaining -= stroke.length;
      if (remaining <= 0) {
        canvas.restore();
        paintSplashGlow(
          canvas,
          stroke.getTangentForOffset(until)!.position,
          15,
          gold,
          0.95,
        );
        return;
      }
    }
    canvas.restore();
  }

  void _paintScrambled(Canvas canvas, int slot, double unrest) {
    final step = seconds ~/ _scrambleStep;
    final glyph = numerals._placed(_scramble[step % _scramble.length], slot);
    final jitter = Offset(
      math.sin(step * 7.1) * 2.2 * unrest,
      math.cos(step * 5.3) * 2.6 * unrest,
    );
    for (final (shift, color, alpha) in <(double, Color, double)>[
      (2.4 * unrest, _coral, 0.35),
      (-2.4 * unrest, _sky, 0.35),
      (0, gold, 0.95),
    ]) {
      canvas.drawPath(
        glyph.shift(jitter + Offset(shift, 0)),
        Paint()..color = color.withValues(alpha: alpha),
      );
    }
  }

  void _paintFlipped(Canvas canvas, int slot) {
    final since = seconds - _flipEnd;
    final flash = math.exp(-3.2 * since);
    final pop = 1 + 0.22 * math.exp(-9 * since) * math.cos(16 * since);
    final center = numerals._slotCenter(slot);
    paintSplashGlow(canvas, center, 52, gold, 0.4 * flash);
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(pop)
      ..translate(-center.dx, -center.dy)
      ..drawPath(
        numerals._placed(numerals._to[slot], slot),
        Paint()..color = Color.lerp(accent, gold, flash)!,
      )
      ..restore();
  }

  void _paintRocket(Canvas canvas) {
    final rise = splashPhase(seconds, _traceEnd, _burstAt);
    final fade = 1 - splashPhase(seconds, _burstAt, _burstAt + 0.15);
    if (rise <= 0 || fade <= 0) return;
    final from = numerals._traceEndPoint;
    final route =
        (Path()
              ..moveTo(from.dx, from.dy)
              ..cubicTo(
                from.dx - 34,
                from.dy - 40,
                _burstCenter.dx + 4,
                _burstCenter.dy + 80,
                _burstCenter.dx,
                _burstCenter.dy,
              ))
            .computeMetrics()
            .first;
    final at = route.length * math.pow(rise, 1.3).toDouble();
    canvas.drawPath(
      route.extractPath(math.max(0, at - 60), at),
      _line(gold.withValues(alpha: 0.55 * fade), 2.4),
    );
    paintSplashGlow(
      canvas,
      route.getTangentForOffset(at)!.position,
      13,
      gold,
      fade,
    );
  }

  void _paintBurst(Canvas canvas) {
    final since = seconds - _burstAt;
    if (since <= 0 || since >= 1.5) return;
    final spread = Curves.easeOutCubic.transform(splashPhase(since, 0, 0.75));
    final chase = Curves.easeOutCubic.transform(splashPhase(since, 0.16, 0.91));
    final fade = 1 - splashPhase(since, 0.45, 1.2);
    paintSplashGlow(
      canvas,
      _burstCenter,
      20 + 80 * spread,
      gold,
      0.35 * (1 - splashPhase(since, 0, 0.5)),
    );
    for (final ray in _rays) {
      final color = <Color>[gold, accent, _coral][ray.tint];
      Offset at(double fraction) =>
          _burstCenter +
          Offset.fromDirection(ray.angle, ray.reach * fraction) +
          Offset(0, 15 * since * since * fraction);
      final tip = at(spread);
      canvas.drawLine(
        at(chase),
        tip,
        _line(color.withValues(alpha: 0.75 * fade), 1.7),
      );
      paintSplashGlow(canvas, tip, 6, color, 0.7 * fade);
      canvas.drawCircle(
        tip,
        1.9,
        Paint()..color = color.withValues(alpha: fade),
      );
    }
  }

  void _paintSparks(Canvas canvas) {
    for (final spark in _sparks) {
      final fallen = (seconds - _burstAt - 0.4 - spark.delay) / spark.fall;
      if (fallen <= 0) continue;
      if (fallen < 1) {
        final startX = _burstCenter.dx + (spark.x - _burstCenter.dx) * 0.45;
        final startY = _burstCenter.dy + 30;
        final at = Offset(
          startX + (spark.x - startX) * fallen,
          startY + (_waterLine - startY) * fallen * fallen,
        );
        final alpha = math.min(1.0, fallen * 5);
        paintSplashGlow(canvas, at, 6, gold, 0.6 * alpha);
        canvas.drawCircle(
          at,
          1.7,
          Paint()..color = gold.withValues(alpha: alpha),
        );
        continue;
      }
      final ripple = splashPhase(fallen, 1, 1.7);
      if (ripple >= 1) continue;
      final radius = 3 + 13 * ripple;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(spark.x, _waterLine),
          width: radius * 2,
          height: radius * 0.6,
        ),
        _line(gold.withValues(alpha: 0.7 * (1 - ripple)), 1.2),
      );
    }
  }

  static Paint _line(Color color, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = color;

  @override
  bool shouldRepaint(NewYearPainter oldDelegate) =>
      oldDelegate.seconds != seconds || oldDelegate.accent != accent;
}

/// 停在水獺鼻尖上的那顆光。座標以 180×180 的 logo 圖為準。
class NewYearNosePainter extends CustomPainter {
  const NewYearNosePainter({required this.seconds, required this.gold});

  static const Offset _nose = Offset(70, 65);

  /// 煙花在 logo 座標裡的位置。
  static const Offset _origin = Offset(90, -134);

  final double seconds;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    final fallen = splashPhase(seconds, _noseFallBegin, _noseLandAt);
    if (fallen <= 0) return;
    final at = Offset(
      _origin.dx + (_nose.dx - _origin.dx) * fallen,
      _origin.dy + (_nose.dy - _origin.dy) * fallen * fallen,
    );
    final landed = seconds - _noseLandAt;
    final radius = landed <= 0 ? 9.0 : 16 + 16 * math.exp(-4 * landed);
    paintSplashGlow(
      canvas,
      at,
      radius * (0.8 + 0.2 * math.sin(seconds * 5)),
      gold,
      0.75,
    );
    canvas.drawCircle(
      at,
      2.6,
      Paint()..color = Color.lerp(gold, Colors.white, 0.5)!,
    );
  }

  @override
  bool shouldRepaint(NewYearNosePainter oldDelegate) =>
      oldDelegate.seconds != seconds || oldDelegate.gold != gold;
}
