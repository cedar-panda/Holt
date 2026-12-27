import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'splash_effects.dart';

/// 第一次打開、選語言那頁：水獺吹捲捲笛，一吹就伸直，周圍冒出彩色的
/// 玻璃小泡泡；他躺在水上，每吹一下就被自己震得往後漂。
/// 這時候還沒選語言，所以畫面上不放任何招呼的字。
///
/// [clock] 走 0→1 是吹兩下；null＝減少動態，停在伸直、泡泡浮著的樣子。
class WelcomeOtter extends StatelessWidget {
  const WelcomeOtter({
    super.key,
    required this.clock,
    required this.accent,
    required this.light,
    required this.logo,
  });

  static const double _blowSeconds = 5;

  /// 兩下的泡泡顏色不同，不會一眼看出在重播。
  static const int _blows = 2;
  static const Duration loop = Duration(seconds: 10);

  /// 從開始吹到喇叭伸直、到捲回去。旁邊的字和選項照它排時間。
  static const Duration untilStraight = Duration(milliseconds: 270);
  static const Duration untilCurled = Duration(milliseconds: 1700);

  final Animation<double>? clock;
  final Color accent;
  final bool light;

  /// 正方形的 logo 圖。
  final Widget logo;

  /// 吹的那一下往後震到 1，之後在水上晃幾下回到 0。
  @visibleForTesting
  static double recoilAt(double t) {
    if (t < _kickPeak) {
      return Curves.easeOut.transform(splashPhase(t, 0.27, _kickPeak));
    }
    final after = t - _kickPeak;
    return math.exp(-2.2 * after) * math.cos(after * _sway);
  }

  static const double _kickPeak = 0.42;
  static const double _sway = 2 * math.pi * 0.9;

  /// 水面比水獺慢一拍，晃得也小。
  static double _waterAt(double t) {
    final after = math.max(0.0, t - _kickPeak);
    return math.exp(-1.6 * after) * math.sin(after * _sway);
  }

  @override
  Widget build(BuildContext context) {
    final water = ExcludeSemantics(
      child: ClipPath(clipper: const _WaterlineClipper(water: true), child: logo),
    );
    final otter = ClipPath(
      clipper: const _WaterlineClipper(water: false),
      child: logo,
    );
    return AnimatedBuilder(
      animation: clock ?? kAlwaysDismissedAnimation,
      builder: (context, _) {
        final clock = this.clock;
        final total = clock == null
            ? 0.0
            : clock.value * _blowSeconds * _blows;
        final t = total % _blowSeconds;
        final kick = clock == null ? 0.0 : recoilAt(t);
        Widget recoiled(Widget child) => Transform.translate(
          offset: Offset(-9.2 * kick, -2.4 * kick),
          child: Transform.rotate(
            angle: -0.055 * kick,
            // 繞著肚子底下轉，像被推了一把。
            alignment: const Alignment(0, 0.42),
            child: child,
          ),
        );
        return CustomPaint(
          // 泡泡在水獺後面，飄過去不會擋到臉。
          painter: _BubblesPainter(
            seconds: clock == null ? 1.9 : t,
            colorShift: (total ~/ _blowSeconds) % _blows * 2,
            light: light,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ColorFiltered(
                colorFilter: ColorFilter.mode(accent, BlendMode.srcIn),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Transform.translate(
                      offset: Offset(clock == null ? 0 : 3.6 * _waterAt(t), 0),
                      child: water,
                    ),
                    recoiled(otter),
                  ],
                ),
              ),
              Positioned.fill(
                child: recoiled(
                  CustomPaint(
                    painter: WelcomeBlowerPainter(
                      seconds: clock == null ? null : t,
                      accent: accent,
                      light: light,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 把 logo 沿著水面上緣切成「水獺」和「水」兩半，才能各晃各的。
class _WaterlineClipper extends CustomClipper<Path> {
  const _WaterlineClipper({required this.water});

  /// 原圖 1254×1254 的座標，貼著波浪線上緣、在水獺身體線條的下面。
  static const double _source = 1254;
  static const List<Offset> _line = <Offset>[
    Offset(0, 838), Offset(200, 838), Offset(280, 840), Offset(390, 868), //
    Offset(470, 845), Offset(535, 826), Offset(600, 845), Offset(700, 885),
    Offset(760, 875), Offset(850, 843), Offset(940, 865), Offset(1000, 885),
    Offset(_source, 885),
  ];

  final bool water;

  @override
  Path getClip(Size size) {
    final scale = size.width / _source;
    final edge = water ? size.height : 0.0;
    return Path()
      ..addPolygon(<Offset>[
        Offset(0, edge),
        for (final point in _line) point * scale,
        Offset(size.width, edge),
      ], true);
  }

  @override
  bool shouldReclip(_WaterlineClipper oldClipper) => oldClipper.water != water;
}

/// logo 圖放大到 900×900 時的單位；喇叭和泡泡的數字都照它量，換 logo 要重量。
const double _logoUnits = 900;
const Offset _mouth = Offset(386, 368);

/// 順著水獺歪頭的角度往右上，剛好從耳朵和尾巴中間的空位出去。
const double _tilt = -27 * math.pi / 180;
const double _mouthpiece = 34;
const double _length = 400;

Paint _linePaint(Color color, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..color = color;

class WelcomeBlowerPainter extends CustomPainter {
  const WelcomeBlowerPainter({
    required this.seconds,
    required this.accent,
    required this.light,
  });

  static const double _width = 42;
  static const double _stripe = 34;
  static const double _outline = 13;
  static const double _paperThickness = 13;

  /// 這一下吹到第幾秒；null＝減少動態，停在伸直。
  final double? seconds;
  final Color accent;
  final bool light;

  /// 吹到第 [t] 秒時伸出多少：一下子彈直，停一會，慢慢捲回來。
  @visibleForTesting
  static double reachAt(double t) {
    if (t < 1.25) {
      return Curves.easeOutCubic.transform(splashPhase(t, 0.25, 0.47));
    }
    return 1 - Curves.easeInOut.transform(splashPhase(t, 1.25, 1.7));
  }

  Color get _paper => light ? const Color(0xFFFFF6EB) : const Color(0xFF33313A);
  Color get _stripeColor => Color.lerp(accent, Colors.white, light ? 0.4 : 0.3)!;

  Paint _line(double width) => _linePaint(accent, width);

  @override
  void paint(Canvas canvas, Size size) {
    final seconds = this.seconds;
    final reach = seconds == null ? 1.0 : reachAt(seconds);
    // 吹直的那段時間紙管會抖。
    final flutter = seconds != null && reach == 1
        ? math.sin(seconds * 46) * 0.012
        : 0.0;
    canvas
      ..save()
      ..scale(size.width / _logoUnits)
      ..translate(_mouth.dx, _mouth.dy)
      ..rotate(_tilt + flutter);

    final out = _length * reach;
    if (out > 4) {
      final tube = RRect.fromLTRBR(
        _mouthpiece - 8,
        -_width / 2,
        _mouthpiece + out,
        _width / 2,
        Radius.circular(math.min(_width, out) * 0.27),
      );
      canvas
        ..save()
        ..clipRRect(tube)
        ..drawRRect(tube, Paint()..color = _paper);
      final stripe = Paint()..color = _stripeColor;
      for (var at = _mouthpiece; at < _mouthpiece + out; at += _stripe * 2) {
        canvas.drawPath(
          Path()
            ..moveTo(at, -_width)
            ..lineTo(at + _stripe, -_width)
            ..lineTo(at + _stripe - 20, _width)
            ..lineTo(at - 20, _width)
            ..close(),
          stripe,
        );
      }
      canvas
        ..restore()
        ..drawRRect(tube, _line(_outline));
    }

    // 還沒伸出去的紙捲在前端，越吹越小。
    final rolled = _length - out;
    final coil = math.sqrt(100 + rolled * _paperThickness / math.pi);
    if (coil > 12) {
      final center = Offset(
        _mouthpiece + out + (out < 4 ? coil * 0.35 : 0),
        _width / 2 - coil,
      );
      canvas
        ..drawCircle(center, coil, Paint()..color = _paper)
        ..drawCircle(center, coil, _line(_outline));
      final turns = (coil - 8) / 15 * 0.62;
      final spiral = Path();
      const steps = 60;
      for (var i = 0; i <= steps; i++) {
        final inward = i / steps;
        final point =
            center +
            Offset.fromDirection(
              math.pi / 2 - inward * turns * 2 * math.pi,
              coil * (1 - inward * 0.92),
            );
        i == 0
            ? spiral.moveTo(point.dx, point.dy)
            : spiral.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(spiral, _line(9)..color = _stripeColor);
    }

    final mouthpiece = RRect.fromLTRBR(
      -14,
      -15,
      _mouthpiece - 2,
      15,
      const Radius.circular(11),
    );
    canvas
      ..drawRRect(mouthpiece, Paint()..color = _paper)
      ..drawRRect(mouthpiece, _line(12))
      ..restore();
  }

  @override
  bool shouldRepaint(WelcomeBlowerPainter oldDelegate) =>
      oldDelegate.seconds != seconds ||
      oldDelegate.accent != accent ||
      oldDelegate.light != light;
}

/// 從 [from] 冒出來，往旁邊飄 [drift]、往上升 [rise]，[delay] 秒後才開始。
typedef _Bubble = ({
  Offset from,
  double drift,
  double rise,
  double radius,
  double delay,
  int color,
});

/// 不跟著水獺往後震，離開了就自己飄。
class _BubblesPainter extends CustomPainter {
  const _BubblesPainter({
    required this.seconds,
    required this.colorShift,
    required this.light,
  });

  static const List<Color> _colors = <Color>[
    Color(0xFFFF96B2),
    Color(0xFF78C4FF),
    Color(0xFF86E2BE),
    Color(0xFFFFCE78),
    Color(0xFFBEA0FF),
  ];

  /// 視覺定案：線要細，粗的會太重。
  static const double _hairline = 2.6;

  static const List<_Bubble> _bubbles = <_Bubble>[
    // 喇叭頭噴出來的。
    (from: Offset(770, 170), drift: -190, rise: 300, radius: 40, delay: 0, color: 0),
    (from: Offset(790, 180), drift: 60, rise: 430, radius: 22, delay: 0.06, color: 2),
    (from: Offset(780, 160), drift: -60, rise: 520, radius: 58, delay: 0.16, color: 1),
    (from: Offset(800, 190), drift: 240, rise: 210, radius: 30, delay: 0.22, color: 3),
    (from: Offset(770, 170), drift: -330, rise: 200, radius: 20, delay: 0.34, color: 4),
    (from: Offset(800, 185), drift: 330, rise: 390, radius: 46, delay: 0.46, color: 0),
    (from: Offset(785, 170), drift: 150, rise: 600, radius: 16, delay: 0.62, color: 3),
    (from: Offset(775, 170), drift: -120, rise: 640, radius: 28, delay: 0.86, color: 2),
    // 左邊水面。
    (from: Offset(-40, 470), drift: -190, rise: 240, radius: 50, delay: 0.2, color: 1),
    (from: Offset(110, 250), drift: -90, rise: 330, radius: 18, delay: 0.42, color: 4),
    (from: Offset(-170, 600), drift: -40, rise: 520, radius: 30, delay: 0.62, color: 2),
    (from: Offset(20, 560), drift: -250, rise: 430, radius: 66, delay: 0.95, color: 3),
    (from: Offset(-230, 430), drift: 30, rise: 300, radius: 14, delay: 1.2, color: 0),
    (from: Offset(60, 300), drift: -20, rise: 420, radius: 34, delay: 1.45, color: 4),
    // 右邊水面。
    (from: Offset(960, 470), drift: 150, rise: 220, radius: 24, delay: 0.34, color: 4),
    (from: Offset(1040, 600), drift: 40, rise: 470, radius: 60, delay: 0.72, color: 2),
    (from: Offset(930, 560), drift: 230, rise: 360, radius: 18, delay: 0.98, color: 0),
    (from: Offset(1110, 520), drift: -30, rise: 330, radius: 36, delay: 1.3, color: 1),
  ];

  final double seconds;
  final int colorShift;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / _logoUnits);
    for (final (index, bubble) in _bubbles.indexed) {
      final start = 0.4 + bubble.delay;
      // 大的飄得久一點。
      final life = splashPhase(
        seconds,
        start,
        start + 2.4 + bubble.radius * 0.012,
      );
      if (life > 0 && life < 1) _paintBubble(canvas, bubble, index, life);
    }
    canvas.restore();
  }

  void _paintBubble(Canvas canvas, _Bubble bubble, int index, double life) {
    final grow = Curves.easeOutCubic.transform(splashPhase(life, 0, 0.16));
    final burst = splashPhase(life, 0.9, 1);
    final radius = bubble.radius * grow * (1 + burst * 0.18);
    if (radius < 1) return;
    final shown = 1 - burst;
    final center =
        bubble.from +
        Offset(
          bubble.drift * Curves.easeOutCubic.transform(life * 0.9) +
              math.sin(life * 8 + index) * 12,
          -bubble.rise * life,
        );
    final color = _colors[(bubble.color + colorShift) % _colors.length];
    Color tint(double alpha) => color.withValues(alpha: alpha * shown);
    Color shine(double alpha) => Colors.white.withValues(alpha: alpha * shown);

    // 淺色底上的邊要深一點才看得到。
    final rim = light ? Color.lerp(color, Colors.black, 0.18)! : color;

    // 玻璃：中間透、邊緣濃，左上一塊亮、右下一點反光。
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas
      ..drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            focal: const Alignment(-0.3, -0.35),
            colors: <Color>[
              shine(light ? 0.55 : 0.3),
              tint(0.16),
              tint(0.34),
              tint(0.72),
            ],
            stops: const <double>[0, 0.45, 0.82, 1],
          ).createShader(bounds),
      )
      ..drawCircle(
        center,
        radius,
        _linePaint(rim.withValues(alpha: 0.8 * shown), _hairline),
      )
      ..save()
      ..translate(center.dx - radius * 0.36, center.dy - radius * 0.42)
      ..rotate(-0.7)
      ..drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: radius * 0.52,
          height: radius * 0.26,
        ),
        Paint()..color = shine(0.92),
      )
      ..restore()
      ..drawCircle(
        center + Offset(radius * 0.38, radius * 0.42),
        radius * 0.07,
        Paint()..color = shine(0.6),
      );
  }

  @override
  bool shouldRepaint(_BubblesPainter oldDelegate) =>
      oldDelegate.seconds != seconds ||
      oldDelegate.colorShift != colorShift ||
      oldDelegate.light != light;
}
