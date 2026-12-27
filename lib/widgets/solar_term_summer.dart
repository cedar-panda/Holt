part of 'solar_term_splash.dart';

// ═══ 立夏：荷苞，蜻蜓停在鼻子上 ═══

final _Line _budStem = _Line.through(const <double>[
  292, 322, 300, 250, 284, 180, 262, 128, //
]);
final _Line _dragonflyRoute = _Line.through(const <double>[
  -40, 30, 60, 10, 200, 40, 240, 120, 120, 150, 60, 200, 100, 236, 150, 256, //
]);
final Path _budPetal = _cubic(const <double>[
  0, 4, 24, -8, 17, -46, 0, -60, -17, -46, -24, -8, 0, 4, //
], close: true);

void _startOfSummer(_Pen pen, double t, bool front) {
  if (front) {
    final f = _smooth(splashPhase(t, 0.9, 2.5));
    if (f <= 0) return;
    final at = _dragonflyRoute.at(f);
    // 牠的頭朝 -x；快停下時轉成停在鼻子上的角度。
    final angle = f < 0.9 ? _dragonflyRoute.angleAt(f) + math.pi : -0.5;
    pen.underPaws(
      () => _dragonfly(pen, at.dx, at.dy - 3, angle, f < 1 ? t : t * 0.3),
      splashPhase(f, 0.94, 1),
    );
    return;
  }
  pen.trace(_budStem, _smooth(splashPhase(t, 0.1, 0.8)), width: 3.2);
  pen.at(
    262,
    130,
    angle: -0.28 + math.sin(t * 1.6) * 0.03,
    scale: _pop(splashPhase(t, 0.75, 1.25)),
    () {
      for (final (angle, color) in const <(double, Color)>[
        (-0.42, Color(0xFFED99B3)),
        (0.42, Color(0xFFED99B3)),
        (0, Color(0xFFFAC2D1)),
      ]) {
        pen.at(
          0,
          0,
          angle: angle,
          () => pen.shape(_budPetal, color, width: 1.8, alpha: 0.92),
        );
      }
    },
  );
  for (final (x, radius, start) in const <(double, double, double)>[
    (52, 38, 0.5),
    (312, 30, 0.7),
    (88, 20, 0.85),
  ]) {
    pen.at(
      x,
      326,
      scale: _pop(splashPhase(t, start, start + 0.5)),
      squash: 0.32,
      () => pen.shape(
        Path()
          ..moveTo(0, 0)
          ..arcTo(
            Rect.fromCircle(center: Offset.zero, radius: radius),
            0.25,
            2 * math.pi - 0.3,
            false,
          )
          ..close(),
        const Color(0xFF6BAD80),
        width: 1.8,
        alpha: 0.75,
      ),
    );
  }
  for (final delay in const <double>[0, 0.25]) {
    pen.ripple(292, splashPhase(t, 0.15 + delay, 1 + delay), pen.accent);
  }
}

void _dragonfly(_Pen pen, double x, double y, double angle, double t) =>
    pen.at(x, y, angle: angle, () {
      for (final side in const <double>[-1, 1]) {
        for (final (lean, length) in const <(double, double)>[
          (0.18, 27),
          (-0.3, 24),
        ]) {
          final wing = _cubic(<double>[
            0, 0, -5, -length * 0.5, -4, -length, 0, -length, //
            5, -length, 4, -length * 0.5, 0, 0,
          ], close: true);
          pen.at(
            0,
            0,
            angle:
                -math.pi / 2 +
                side * (math.pi / 2 + lean) +
                side * math.sin(t * 46) * 0.13,
            () {
              pen.fill(wing, _blue, 0.42);
              pen.stroke(wing, const Color(0xFFDBEDFF), 1, 0.95);
            },
          );
        }
      }
      const body = Color(0xFFEB736B);
      pen.stroke(_segment(-4, 0, 30, 0), body, 3);
      pen.dot(-7, 0, 3.6, body);
    });

// ═══ 小滿：麥粒一顆一顆灌漿 ═══

const List<(double, double, double, double)> _wheat =
    <(double, double, double, double)>[
      (22, 190, 34, 0), (50, 250, 40, 0.1), (4, 150, 26, 0.2), //
      (292, 240, -34, 0.12), (318, 190, -30, 0.05), (336, 265, -46, 0.25),
    ];
final List<_Line> _wheatStalks = <_Line>[
  for (final (x, height, bend, _) in _wheat)
    _Line.through(<double>[
      x, 324, x + bend * 0.15, 324 - height * 0.4, //
      x + bend * 0.5, 324 - height * 0.8, x + bend, 324 - height,
    ]),
];
final Path _wheatGrain = _cubic(const <double>[
  0, -2, 4.2, -6, 3.6, -13, 0, -17, -3.6, -13, -4.2, -6, 0, -2, //
], close: true);

void _grainBuds(_Pen pen, double t, bool front) {
  if (front) {
    for (final (x, delay) in const <(double, double)>[
      (112, 0.2),
      (212, 0.6),
      (240, 1),
    ]) {
      final f = splashPhase(t, 2 + delay, 3.2 + delay);
      final at = Offset(x + math.sin(f * 6) * 8, 250 - 120 * f);
      final alpha = math.sin(f * math.pi);
      pen.glow(at, 6, _gold, 0.8 * alpha);
      pen.dot(at.dx, at.dy, 1.7, _gold, alpha);
    }
    return;
  }
  pen.glow(const Offset(170, 120), 170, _gold, 0.1 * splashPhase(t, 1, 2));
  for (var i = 0; i < _wheat.length; i++) {
    final (x, _, _, delay) = _wheat[i];
    final stalk = _wheatStalks[i];
    pen.at(x, 324, angle: math.sin(t * 1.3 + i * 0.5) * 0.025, () {
      pen.canvas.translate(-x, -324);
      pen.trace(
        stalk,
        _smooth(splashPhase(t, 0.1 + delay, 0.9 + delay)),
        width: 1.5,
      );
      for (var j = 0; j < 8; j++) {
        final along = 1 - j * 0.058;
        final at = stalk.at(along);
        final up = stalk.angleAt(along) + math.pi / 2;
        for (final side in const <double>[-1, 1]) {
          final start = 1 + delay + (7 - j) * 0.09 + (side > 0 ? 0.04 : 0);
          pen.at(
            at.dx,
            at.dy,
            angle: up + side * (0.62 + 0.03 * j),
            scale: 0.86 * _pop(splashPhase(t, start, start + 0.35)),
            () {
              pen.fill(_wheatGrain, const Color(0xFFF2C76B), 0.95);
              pen.stroke(
                _segment(0, -16, side * 2.5, -33),
                const Color(0xFFF2D18C),
                0.8,
                0.7,
              );
            },
          );
        }
      }
    });
  }
}

// ═══ 芒種：插秧，青梅掉下來壓彎一叢 ═══

const List<double> _seedlings = <double>[14, 40, 66, 92, 246, 276, 304, 330];
const double _plumX = 276;
const double _plumDrop = 2.2;
const double _plumLand = 2.62;
final _Line _plumBranch = _Line.through(const <double>[
  -26, 46, 50, 60, 130, 44, 210, 56, 292, 30, //
]);
final List<_Line> _plumTwigs = <_Line>[
  _Line.through(const <double>[90, 53, 110, 80, 116, 100]),
  _Line.through(const <double>[186, 52, 210, 82, 222, 96]),
  _Line.through(const <double>[240, 48, 262, 64, 290, 74]),
];

double _plantedAt(int i) => 1.05 + i * 0.13 + (i > 3 ? 0.08 : 0);

/// 青梅砸下去之後 0→1，帶一點回彈。
double _plumWeight(double t) {
  final since = t - _plumLand;
  return since <= 0 ? 0 : 1 - math.exp(-7 * since) * math.cos(13 * since);
}

void _grainInEar(_Pen pen, double t, bool front) {
  if (front) return;
  pen.trace(_plumBranch, _smooth(splashPhase(t, 0.1, 0.8)));
  for (var i = 0; i < _plumTwigs.length; i++) {
    pen.trace(
      _plumTwigs[i],
      splashPhase(t, 0.4 + i * 0.1, 0.75 + i * 0.1),
      width: 1.9,
    );
  }
  const leaves = <(double, double, double)>[
    (40, 58, 0.5), (74, 56, -2.4), (112, 98, 2.7), (150, 46, 0.4), //
    (170, 48, 2.2), (222, 94, 1.9), (250, 46, 0.2), (292, 74, 2),
    (290, 30, 1.2), (20, 52, 2.5), (206, 56, -0.3),
  ];
  for (var i = 0; i < leaves.length; i++) {
    final (x, y, angle) = leaves[i];
    pen.at(
      x,
      y,
      angle: angle + math.sin(t * 1.7 + i) * 0.05,
      scale: _pop(splashPhase(t, 0.55 + i * 0.04, 0.9 + i * 0.04)),
      () => pen.leaf(20, _green),
    );
  }

  for (var i = 0; i < _seedlings.length; i++) {
    final planted = _plantedAt(i);
    // 一點光跳到下一格，落地就是一叢；中間隔著水獺，那次不跳。
    if (i > 0 && i != 4) {
      final hop = splashPhase(t, planted - 0.13, planted);
      if (hop > 0 && hop < 1) {
        final from = _seedlings[i - 1];
        final at = Offset(
          from + (_seedlings[i] - from) * hop,
          322 - 30 * math.sin(hop * math.pi),
        );
        pen.glow(at, 10, _gold, 0.9);
        pen.dot(at.dx, at.dy, 2, _gold);
      }
    }
    _seedling(pen, _seedlings[i], t, planted, i);
  }

  const plums = <(double, double, double)>[
    (58, 74, 8), (124, 114, 8.5), (178, 72, 7.5), (230, 110, 8.5), //
    (_plumX, 86, 9),
  ];
  for (var i = 0; i < plums.length; i++) {
    final (x, y, radius) = plums[i];
    final falls = i == plums.length - 1;
    final f = falls ? splashPhase(t, _plumDrop, _plumLand) : 0.0;
    var sway = f > 0 ? 0.0 : math.sin(t * 1.8 + i) * 1.2;
    // 掉之前先抖兩下。
    if (falls && t > 1.9 && t < _plumDrop) sway += math.sin(t * 45) * 1.1;
    pen.at(
      x + sway,
      y + (298 - y) * f * f + (falls ? 11 * _plumWeight(t) : 0),
      scale: _pop(splashPhase(t, 0.8 + i * 0.07, 1.2 + i * 0.07)),
      () {
        if (f <= 0) {
          pen.stroke(
            _segment(0, -radius, 0.5 - sway * 0.6, -radius - 8),
            pen.accent,
            1.4,
          );
        }
        final circle = Rect.fromCircle(center: Offset.zero, radius: radius);
        pen.shape(
          Path()..addOval(circle),
          const Color(0xFFA8D170),
          width: 1.5,
          alpha: 1,
        );
        pen.stroke(
          Path()..addArc(circle.deflate(radius * 0.4), 2.7, 1.4),
          const Color(0xFFF2FFD1),
          1.2,
          0.75,
        );
      },
    );
  }

  final splash = splashPhase(t, 2.66, 3.21);
  if (splash > 0 && splash < 1) {
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi * (0.18 + 0.64 * i / 5);
      pen.dot(
        _plumX + math.cos(angle) * 24 * splash,
        324 + math.sin(angle) * 30 * splash + 40 * splash * splash,
        1.7 * (1 - splash * 0.6),
        _blue,
        1 - splash,
      );
    }
  }
  for (var i = 0; i < 3; i++) {
    pen.ripple(
      _plumX,
      splashPhase(t, 2.66 + i * 0.2, 3.4 + i * 0.2),
      _blue,
      328,
    );
  }
}

void _seedling(_Pen pen, double x, double t, double planted, int index) {
  final sink = splashPhase(t, planted, planted + 0.22);
  if (sink <= 0) return;
  pen.ripple(
    x,
    splashPhase(t, planted + 0.12, planted + 0.75),
    pen.accent,
    326,
  );
  final bent = x == _plumX ? _plumWeight(t) * 0.92 : 0.0;
  final root = 326 - 18 * (1 - _easeOut(sink));
  for (var j = 0; j < 6; j++) {
    final spread = (j - 2.5) / 2.5;
    final height =
        (33 - 7 * spread.abs()) * (0.9 + 0.1 * math.sin(index * 3.0 + j));
    final lean =
        spread * 0.34 + math.sin(t * 1.6 + index * 0.7 + j * 0.3) * 0.05;
    final side = spread > 0 ? 1 : -1;
    final tipLean = lean + bent * side * (1.02 + 0.26 * math.sin(j * 2.3 + 1));
    final midLean = lean * 0.5 + bent * side * 0.35;
    final base = x + spread * 3;
    final midX = base + math.sin(midLean) * height * 0.55;
    final midY = root - math.cos(midLean) * height * 0.55;
    pen.stroke(
      _cubic(<double>[
        base, root, midX, midY, midX, midY, //
        base + math.sin(tipLean) * height, root - math.cos(tipLean) * height,
      ]),
      const Color(0xFF80C780),
      1.6,
      math.min(1, sink * 2),
    );
  }
}

// ═══ 夏至：大太陽，墨鏡從天上掉下來 ═══

const Offset _sunCenter = Offset(180, 86);
final _Line _sunLine = _Line(
  Path()..addArc(
    Rect.fromCircle(center: _sunCenter, radius: 44),
    2.2,
    2 * math.pi - 0.001,
  ),
);

void _summerSolstice(_Pen pen, double t, bool front) {
  if (!front) {
    final warm = splashPhase(t, 0.8, 1.4);
    const sun = Color(0xFFFFCC70);
    pen.glow(_sunCenter, 190, sun, 0.42 * warm);
    pen.dot(_sunCenter.dx, _sunCenter.dy, 43, sun, 0.88 * warm);
    pen.trace(_sunLine, _smooth(splashPhase(t, 0.1, 0.8)));
    for (var i = 0; i < 14; i++) {
      final grown = _pop(splashPhase(t, 0.75 + i * 0.03, 1.15 + i * 0.03));
      if (grown <= 0) continue;
      final angle = i * math.pi / 7 + t * 0.18;
      final length =
          (i.isOdd ? 20 : 12) * grown * (1 + 0.12 * math.sin(t * 4 + i));
      final from = _sunCenter + Offset.fromDirection(angle, 56);
      final to = _sunCenter + Offset.fromDirection(angle, 56 + length);
      pen.stroke(_segment(from.dx, from.dy, to.dx, to.dy), _gold, 3);
    }
    return;
  }
  final f = splashPhase(t, 1.4, 1.85);
  if (f <= 0) return;
  final since = t - 1.85;
  final bounce = since <= 0
      ? 0.0
      : (4 * math.exp(-7 * since) * math.cos(20 * since)).abs();
  pen.at(148.5, 254.5 - 150 * (1 - f * f) - bounce, angle: -0.415, () {
    final shine = splashPhase(t, 2.1, 2.7);
    for (final x in const <double>[-15.2, 13.6]) {
      pen.at(x, 0, () {
        pen.shape(
          _cubic(const <double>[
            -12, -6.5, -4, -6.5, 4, -6.5, 12, -6.5, 13, 5, 7, 9.5, 0, 9.5, //
            -7, 9.5, -13, 5, -12, -6.5,
          ], close: true),
          const Color(0xFF4D4575),
          alpha: 1,
        );
        if (shine > 0 && shine < 1) {
          pen.canvas.drawLine(
            Offset(-7 + 14 * shine, -4),
            Offset(-11 + 14 * shine, 6),
            Paint()
              ..color = Colors.white.withValues(
                alpha: 0.85 * math.sin(shine * math.pi),
              )
              ..strokeWidth = 2.4,
          );
        }
      });
    }
    pen.stroke(_segment(-4, -4, 3, -4), pen.accent, 2.6);
  });
}

// ═══ 小暑：荷葉替他擋雨 ═══

final _Line _umbrellaStem = _Line(
  _cubic(const <double>[
    296, 322, 300, 270, 286, 210, 250, 176, 226, 154, 196, 150, 172, 146, //
  ]),
);
final _Line _umbrellaLeaf = _Line(
  _cubic(const <double>[
    172, 146, 150, 146, 130, 168, 112, 166, 94, 164, 88, 148, 70, 152, //
    56, 156, 48, 166, 34, 160, 48, 100, 104, 66, 172, 64,
    240, 66, 294, 100, 312, 160, 296, 166, 288, 154, 272, 152,
    254, 150, 248, 166, 230, 166, 212, 166, 196, 146, 172, 146,
  ]),
);
final List<_Line> _umbrellaVeins = <_Line>[
  for (final (x, y, bend) in const <(double, double, double)>[
    (62, 128, -60),
    (112, 140, -32),
    (230, 140, 32),
    (286, 128, 60),
  ])
    _Line(
      _cubic(<double>[
        172, 66, 172 + bend * 0.6, 70, 172 + bend * 1.2, 92, x, y, //
      ]),
    ),
  _Line(_segment(172, 66, 172, 130)),
];

double? _umbrellaRoof(double x) {
  if (x < 34 || x > 312) return null;
  final u = (x - 172) / 140;
  return 64 + 96 * (1 - math.sqrt(math.max(0, 1 - u * u)));
}

void _minorHeat(_Pen pen, double t, bool front) {
  if (front) return;
  pen.rain(
    t,
    from: 1.25,
    count: 34,
    seed: 8,
    span: (-20, 360),
    alpha: 0.55,
    roof: _umbrellaRoof,
    splash: true,
  );
  pen.trace(_umbrellaStem, _smooth(splashPhase(t, 0.1, 0.6)), width: 3.4);
  final filled = splashPhase(t, 1.1, 1.6);
  if (filled > 0) {
    pen.canvas.drawPath(
      _umbrellaLeaf.path,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 60),
          const Offset(0, 170),
          <Color>[
            const Color(0xFF8CCC9E).withValues(alpha: 0.62 * filled),
            const Color(0xFF4D8573).withValues(alpha: 0.62 * filled),
          ],
        ),
    );
    for (final vein in _umbrellaVeins) {
      pen.trace(vein, filled, width: 1.3, alpha: 0.55, tip: false);
    }
  }
  pen.trace(_umbrellaLeaf, _smooth(splashPhase(t, 0.55, 1.35)));

  // 葉緣積水，兩端的會滴下去。
  const drips = <(double, double, bool)>[
    (34, 160, true), (312, 160, true), (112, 166, false), (230, 166, false), //
  ];
  for (var i = 0; i < drips.length; i++) {
    final (x, y, drops) = drips[i];
    final cycle = (t - 1.9 - i * 0.37) / 0.75;
    if (cycle <= 0) continue;
    final f = cycle % 1.8;
    if (f < 0.35) {
      pen.dewdrop(x, y + 3, 1 + 4 * f);
    } else if (drops && f < 1) {
      final g = (f - 0.35) / 0.65;
      pen.dot(x, y + 3 + (_water - y - 3) * g * g, 2.2, _blue);
    } else if (drops) {
      pen.ripple(x, (f - 1) / 0.7, _blue);
    }
  }
}

// ═══ 大暑：螢火蟲，一隻停在鼻子上 ═══

const Color _fireflyGlow = Color(0xFFDBF27A);
const Color _fireflyCore = Color(0xFFF7FFB8);
final List<_Line> _reeds = <_Line>[
  for (final (x, height, bend) in const <(double, double, double)>[
    (12, 150, 22),
    (30, 210, -14),
    (48, 120, 30),
    (300, 190, 26),
    (318, 130, -26),
    (334, 235, -20),
    (282, 100, -20),
  ])
    _Line.through(<double>[
      x, 326, x + bend * 0.2, 326 - height * 0.5, x + bend, 326 - height, //
    ]),
];

void _majorHeat(_Pen pen, double t, bool front) {
  if (!front) {
    for (var i = 0; i < _reeds.length; i++) {
      final reed = _reeds[i];
      final delay = i * 0.07;
      final root = reed.at(0);
      pen.at(root.dx, root.dy, angle: math.sin(t * 1.2 + i) * 0.03, () {
        pen.canvas.translate(-root.dx, -root.dy);
        pen.trace(
          reed,
          _smooth(splashPhase(t, 0.1 + delay, 0.8 + delay)),
          width: 2.4,
          alpha: 0.8,
        );
        if (i != 1 && i != 3 && i != 5) return;
        final tip = reed.at(1);
        pen.at(
          tip.dx,
          tip.dy,
          angle: i == 3 ? 0.25 : -0.1,
          scale: _pop(splashPhase(t, 0.75 + delay, 1.1 + delay)),
          () => pen.stroke(_segment(0, -22, 0, 6), const Color(0xFFB8856B), 8),
        );
      });
    }
  }
  final random = math.Random(21);
  for (var i = 0; i < 24; i++) {
    final x = 10 + random.nextDouble() * 320;
    final y = -20 + random.nextDouble() * 320;
    final phase = random.nextDouble() * 6;
    final pace = 0.7 + random.nextDouble() * 0.7;
    final start = 0.5 + random.nextDouble() * 1.1;
    // 三分之一飛在水獺前面。
    if ((i % 3 == 0) != front) continue;
    final at = Offset(
      x + math.sin(t * pace + phase) * 22,
      y + math.cos(t * pace * 1.3 + phase) * 14,
    );
    final alpha =
        splashPhase(t, start, start + 0.5) *
        (0.25 + 0.75 * math.max(0, math.sin(t * 2.6 + phase * 3)));
    pen.glow(at, 13, _fireflyGlow, 0.75 * alpha);
    pen.dot(at.dx, at.dy, 1.9, _fireflyCore, alpha);
  }
  if (!front) return;
  final f = _smooth(splashPhase(t, 1.3, 2.5));
  if (f <= 0) return;
  final at = Offset(
    250 + (_nose.dx - 250) * f + math.sin(f * 9) * 24 * (1 - f),
    60 + (_nose.dy - 63) * f,
  );
  pen.glow(at, 30 * (0.75 + 0.25 * math.sin(t * 4)), _fireflyGlow, 0.8);
  pen.dot(at.dx, at.dy, 2.6, _fireflyCore);
}
