part of 'solar_term_splash.dart';

/// 農曆節日的開屏，跟節氣共用同一支筆、同一套座標與水獺的爪子。
extension LunarFestivalScene on LunarFestival {
  /// 從開始到退場演幾秒。
  static const double sceneSeconds = 3.7;

  /// 東西落到懷裡，水獺往下沉一下。
  double otterDip(double t) => switch (this) {
    LunarFestival.eve => 0,
    LunarFestival.newYear => _bob(t, _envelopeLandsAt, 3, 5, 13),
    LunarFestival.lantern => _bob(t, _dumplingLandsAt, 3, 5, 13),
  };
}

/// [front] 的意思同 [SolarTermPainter]。
class LunarFestivalPainter extends CustomPainter {
  const LunarFestivalPainter({
    required this.festival,
    required this.seconds,
    required this.front,
    required this.accent,
    required this.light,
    required this.fontFamily,
  });

  final LunarFestival festival;
  final double seconds;
  final bool front;
  final Color accent;
  final bool light;

  /// 「福」字用的字體。
  final String fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = _Pen(canvas, accent: accent, light: light);
    if (front) canvas.translate(-_logoOrigin.dx, -_logoOrigin.dy);
    switch (festival) {
      case LunarFestival.eve:
        if (!front) _newYearEve(pen, seconds, fontFamily);
      case LunarFestival.newYear:
        front ? _envelopeFalls(pen, seconds) : _firecrackers(pen, seconds);
      case LunarFestival.lantern:
        front ? _dumplingFalls(pen, seconds) : _lanternNight(pen, seconds);
    }
  }

  @override
  bool shouldRepaint(LunarFestivalPainter oldDelegate) =>
      oldDelegate.seconds != seconds ||
      oldDelegate.festival != festival ||
      oldDelegate.accent != accent;
}

const Color _festive = Color(0xFFC8423E);

/// 水獺兩隻爪子中間，抱東西的地方。
const double _hugX = 163;

Path _roundRect(double x, double y, double width, double height, double r) =>
    Path()..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, width, height),
        Radius.circular(r),
      ),
    );

Path _ellipse(double x, double y, double rx, double ry) => Path()
  ..addOval(
    Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
  );

// ═══ 除夕：兩盞燈籠降下來亮起，「福」正正地貼上去 ═══

void _newYearEve(_Pen pen, double t, String fontFamily) {
  for (final (x, drop, light, phase) in const <(double, double, double, double)>[
    (58, 0.05, 1, 0),
    (282, 0.2, 1.25, 1.7),
  ]) {
    final f = _smooth(splashPhase(t, drop, drop + 0.8));
    final lit =
        splashPhase(t, light, light + 0.35) * (1 + 0.06 * math.sin(t * 7 + phase));
    pen.at(
      x,
      -130 + 175 * f + _bob(t, drop + 0.8, 5, 4, 9),
      angle: 0.05 * math.sin(t * 1.8 + phase) * f,
      () {
        pen.stroke(_segment(0, -260, 0, 6), pen.accent, 1.6, 0.7);
        _redLantern(pen, lit);
      },
    );
  }

  final stuck = splashPhase(t, 1.35, 1.75);
  if (stuck <= 0) return;
  pen.at(
    170,
    112,
    angle: _bob(t, 1.75, 0.1, 5, 14),
    scale: 1 + 0.9 * (1 - _smooth(stuck)),
    () {
      pen.at(0, 0, angle: math.pi / 4, () {
        pen.shape(_roundRect(-37, -37, 74, 74, 4), _festive, alpha: 0.95);
        pen.stroke(_roundRect(-31, -31, 62, 62, 2), _gold, 1.2, 0.75);
      });
      final text = TextPainter(
        text: TextSpan(
          text: '福',
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 46,
            height: 1,
            color: _gold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(pen.canvas, Offset(-text.width / 2, -text.height / 2));
      text.dispose();
    },
  );
  pen.glow(
    const Offset(170, 112),
    92,
    _gold,
    0.2 * math.sin(math.pi * splashPhase(t, 1.75, 2.7)),
  );
}

void _redLantern(_Pen pen, double lit) {
  const center = Offset(0, 30);
  pen.glow(center, 70, const Color(0xFFFF965A), 0.42 * lit);
  pen.shape(
    _ellipse(0, 30, 27, 22),
    _festive,
    alpha: (0.55 + 0.4 * lit).clamp(0.0, 1.0),
  );
  for (final ratio in const <double>[0.36, 0.74]) {
    pen.stroke(_ellipse(0, 30, 27 * ratio, 22), _gold, 1.1, 0.35 + 0.35 * lit);
  }
  for (final y in const <double>[6, 50]) {
    pen.shape(_roundRect(-11, y, 22, 6, 2), _gold, width: 1.4);
  }
  pen.glow(center, 24, _gold, 0.55 * lit);
  for (final x in const <double>[-5, 0, 5]) {
    pen.stroke(_segment(x, 57, x, 72), _red, 1.6, 0.9);
  }
}

// ═══ 春節：兩串鞭炮從底下往上炸，紅包飄進懷裡 ═══

const int _crackers = 9;
const double _crackerTop = 10;
const double _crackerGap = 23;
const double _crackersEndAt = 2.5;
const double _envelopeLandsAt = 2.2;

void _firecrackers(_Pen pen, double t) {
  for (final (x, lag, seed) in const <(double, double, int)>[
    (44, 0, 0),
    (296, 0.12, 100),
  ]) {
    final lit = 0.75 + lag;
    final burnt = splashPhase(t, lit, _crackersEndAt) * _crackers;
    // 燒完了，空線往上收走。
    final gone = _smooth(splashPhase(t, _crackersEndAt, _crackersEndAt + 0.9));
    pen.stroke(
      _segment(
        x,
        -400,
        x,
        _crackerTop + _crackerGap * (_crackers - burnt) - 8 - 200 * gone,
      ),
      pen.accent,
      1.5,
      0.7,
    );
    for (var i = 0; i < _crackers; i++) {
      final y = _crackerTop + _crackerGap * i;
      // 由下往上炸。年齡照真的秒數走：跟著 [burnt] 算的話，燒完那一刻
      // 還在飄的碎紙會全部定在半空。
      final order = _crackers - 1 - i;
      final age = t - lit - (_crackersEndAt - lit) * order / _crackers;
      if (age <= 0) {
        final sway = 1.2 * math.sin(t * 3 + i) * (burnt > 0 ? 1 : 0.3);
        for (final side in const <double>[-1, 1]) {
          pen.at(x + sway, y, angle: side * 0.42, () {
            pen.shape(
              _roundRect(-4, 0, 8, 19, 2.5),
              _festive,
              width: 1.2,
              alpha: 0.95,
            );
            pen.stroke(_segment(-4, 4, 4, 4), _gold, 1.6, 0.9);
          });
        }
      } else {
        _crackle(pen, Offset(x, y + 8), age, i, seed);
      }
    }
  }
}

/// 炸開之後 [age] 秒：一閃，碎紙飄下來。
void _crackle(_Pen pen, Offset at, double age, int index, int seed) {
  final flash = 1 - splashPhase(age, 0, 0.28);
  if (flash > 0) {
    pen.glow(at, 34, _gold, 0.85 * flash);
    final reach = 8 + 26 * (1 - flash);
    for (var i = 0; i < 8; i++) {
      final ray = Offset.fromDirection(i * math.pi / 4 + index, reach);
      final from = at + ray * 0.6;
      final to = at + ray;
      pen.stroke(_segment(from.dx, from.dy, to.dx, to.dy), _gold, 1.6, flash);
    }
  }
  final alpha = 0.95 * (1 - splashPhase(age, 1.2, 1.9));
  for (var i = 0; i < 3; i++) {
    final random = math.Random(index * 7 + i + seed);
    final drift = (random.nextDouble() - 0.5) * 74;
    final lift = 6 + 44 * random.nextDouble();
    final pull = 62 + 46 * random.nextDouble();
    final y = at.dy - lift * age + pull * age * age;
    if (y >= _water) continue;
    pen.at(
      at.dx + drift * age,
      y,
      angle: age * 7 + i,
      () => pen.fill(
        Path()..addRect(const Rect.fromLTWH(-2.4, -1.5, 4.8, 3)),
        _red,
        alpha,
      ),
    );
  }
}

void _envelopeFalls(_Pen pen, double t) {
  final f = splashPhase(t, 0.45, _envelopeLandsAt);
  if (f <= 0) return;
  final down = f * f * (3 - 2 * f) * 0.55 + f * 0.45;
  final rock = f * 3 * math.pi;
  pen.underPaws(
    () => pen.at(
      170 + (_hugX - 170) * _smooth(f) + 30 * math.sin(rock) * (1 - f),
      -60 + 347 * down + LunarFestival.newYear.otterDip(t),
      angle: 0.45 * math.sin(rock + 0.6) * (1 - f) - 0.1 * f,
      () {
        pen.shape(_roundRect(-15, -20, 30, 40, 3.5), _festive, alpha: 0.97);
        pen.stroke(
          _cubic(const <double>[-14, -13, -7, -3, 7, -3, 14, -13]),
          _gold,
          1.5,
          0.9,
        );
        pen.dot(0, -3, 4.6, _gold);
      },
    ),
    splashPhase(f, 0.93, 1),
  );
}

// ═══ 元宵：月亮升起，天燈往上飄，湯圓撲通撲通掉下來 ═══

const double _dumplingLandsAt = 2.25;

void _lanternNight(_Pen pen, double t) {
  final rise = _smooth(splashPhase(t, 0.05, 1.1));
  final moonY = 175 - 85 * rise;
  pen.glow(Offset(170, moonY), 135, _moon, 0.3 * rise);
  pen.dot(170, moonY, 60, _moon, 0.95 * rise);
  for (final (x, y, radius, alpha) in const <(double, double, double, double)>[
    (150, -16, 11, 0.35),
    (188, 12, 16, 0.28),
    (158, 26, 7, 0.3),
  ]) {
    pen.dot(x, moonY + y, radius, const Color(0xFFE2BE7D), alpha * rise);
  }

  for (final (x, start, scale, top) in const <(double, double, double, double)>[
    (46, 0.7, 1, 30),
    (300, 1, 0.85, 62),
    (92, 1.35, 0.62, -20),
    (258, 1.6, 0.55, -30),
  ]) {
    final f = splashPhase(t, start, start + 3.2);
    if (f <= 0) continue;
    pen.at(
      x + 7 * math.sin(t * 1.3 + x),
      300 + (top - 360) * (1 - math.pow(1 - f, 1.7)),
      angle: 0.06 * math.sin(t * 2 + x),
      scale: scale,
      () => _skyLantern(pen, math.min(1, f * 7)),
    );
  }

  for (final (x, radius, start) in const <(double, double, double)>[
    (40, 13, 1.2),
    (306, 14, 1.45),
    (276, 10, 1.65),
  ]) {
    final f = splashPhase(t, start, start + 0.5);
    if (f <= 0) continue;
    final afloat = _water - radius * 0.45;
    pen.at(
      x,
      f < 1
          ? -50 + (afloat + 50) * f * f
          : afloat + 2 * math.sin(t * 2.4 + x) + _bob(t, start + 0.5, 6, 4, 11),
      angle: 0.12 * math.sin(t * 2 + x),
      () => _dumpling(pen, radius),
    );
    for (final delay in const <double>[0, 0.2]) {
      pen.ripple(
        x,
        splashPhase(t, start + 0.5 + delay, start + 1.3 + delay),
        pen.accent,
      );
    }
  }
}

final Path _skyLanternBody = _cubic(const <double>[
  -11, 14, -15, 2, -15, -12, -8, -17, -4, -20, 4, -20, 8, -17, //
  15, -12, 15, 2, 11, 14,
], close: true);

void _skyLantern(_Pen pen, double alpha) {
  pen.glow(const Offset(0, 4), 40, const Color(0xFFFFAA5F), 0.5 * alpha);
  pen.canvas.drawPath(
    _skyLanternBody,
    Paint()..color = const Color(0xFFF0A05F).withValues(alpha: 0.9 * alpha),
  );
  pen.stroke(_skyLanternBody, pen.accent, 1.6, alpha);
  pen.glow(const Offset(0, 9), 13, _gold, 0.95 * alpha);
}

void _dumplingFalls(_Pen pen, double t) {
  final f = splashPhase(t, 1.75, _dumplingLandsAt);
  if (f <= 0) return;
  final since = t - _dumplingLandsAt;
  pen.underPaws(
    () => pen.at(
      _hugX,
      f < 1 ? -40 + 325 * f * f : 285 + LunarFestival.lantern.otterDip(t),
      squash: f < 1
          ? 1.08
          : 1 - 0.22 * math.exp(-7 * since) * math.cos(20 * since),
      () => _dumpling(pen, 14),
    ),
    splashPhase(f, 0.95, 1),
  );
}

/// 一顆笑著的湯圓。
void _dumpling(_Pen pen, double r) {
  const ink = Color(0xFF5A545C);
  pen.shape(
    _ellipse(0, 0, r, r),
    const Color(0xFFFFF8EE),
    width: 1.8,
    alpha: 0.97,
  );
  for (final side in const <double>[-1, 1]) {
    pen.dot(side * r * 0.36, -r * 0.08, r * 0.1, ink);
    pen.dot(side * r * 0.6, r * 0.24, r * 0.15, const Color(0xFFF7AAAA), 0.8);
  }
  pen.stroke(
    Path()..addArc(
      Rect.fromCircle(center: Offset(0, r * 0.1), radius: r * 0.2),
      0.3,
      math.pi - 0.6,
    ),
    ink,
    1.1,
  );
}
