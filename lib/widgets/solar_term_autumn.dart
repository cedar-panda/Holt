part of 'solar_term_splash.dart';

// ═══ 立秋：一片銀杏落進他懷裡 ═══

const Color _ginkgoColor = Color(0xFFF5C757);
const List<double> _ginkgoFan = <double>[
  0, 12, -22, 8, -48, -10, -60, -34, -46, -52, -24, -58, -6, -54, //
  -4, -46, -2, -40, 0, -34, 2, -40, 5, -46, 8, -54, 26, -58, 48, -50, 62, -32,
  48, -8, 22, 8, 0, 12,
];
final Path _ginkgoBlade = _cubic(_ginkgoFan, close: true);
final _Line _ginkgoLine = _Line(
  _cubic(<double>[4, 62, 2, 40, 0, 24, ..._ginkgoFan]),
);
final Path _ginkgoVeins = () {
  final path = Path();
  for (var i = -5; i <= 5; i++) {
    if (i == 0) continue;
    path
      ..moveTo(0, 10)
      ..cubicTo(i * 3, -10, i * 8, -26, i * 10.4, -42 + i.abs() * 2.6);
  }
  return path;
}();
final List<_Line> _breezes = <_Line>[
  for (final y in const <double>[30, 120, 190])
    _Line.through(<double>[-30, y, 80, y - 18, 200, y + 14, 370, y - 10]),
];

void _startOfAutumn(_Pen pen, double t, bool front) {
  if (!front) {
    for (var i = 0; i < _breezes.length; i++) {
      final f = splashPhase(t, 1.3 + i * 0.25, 2.6 + i * 0.25);
      if (f <= 0) continue;
      pen.stroke(_breezes[i].between(f - 0.35, f), pen.accent, 1.4, 0.35);
    }
    return;
  }
  final f = splashPhase(t, 1.45, 3);
  final settled = f * f * (3 - 2 * f);
  final swing = (1 - f) * math.min(1, f * 4);
  pen.underPaws(
    () => pen.at(
      170 + 14 * settled + math.sin(f * 9) * 62 * swing,
      84 + 200 * settled - math.sin(f * 9).abs() * 16 * (1 - f),
      angle:
          math.sin(f * 9 + 0.4) * swing -
          0.95 * settled +
          math.sin(t * 1.8) * 0.05 * (1 - settled),
      scale: 1 - 0.6 * settled,
      () {
        final filled = splashPhase(t, 1, 1.4);
        pen.fill(_ginkgoBlade, _ginkgoColor, 0.9 * filled);
        pen.stroke(_ginkgoVeins, const Color(0xFFFFEDAD), 1, 0.6 * filled);
        pen.trace(_ginkgoLine, _smooth(splashPhase(t, 0.1, 1.1)));
      },
    ),
    splashPhase(f, 0.86, 0.95),
  );
}

// ═══ 處暑：彎月，遠遠一艘烏篷船 ═══

final _Line _crescent = _Line(
  Path()
    ..addArc(
      Rect.fromCircle(center: const Offset(196, 72), radius: 40),
      -1.1,
      3.4,
    )
    ..arcTo(
      Rect.fromCircle(center: const Offset(182, 60), radius: 41),
      1.75,
      -2.3,
      false,
    ),
);
final List<_Line> _farWaves = <_Line>[
  for (final y in const <double>[204, 218, 176])
    _Line.through(<double>[-30, y, 80, y - 3, 200, y + 3, 370, y - 2]),
];

void _endOfHeat(_Pen pen, double t, bool front) {
  if (front) return;
  pen.glow(const Offset(200, 80), 110, _moon, 0.25 * splashPhase(t, 0.9, 1.5));
  pen.fill(_crescent.path, _moon, 0.8 * splashPhase(t, 0.8, 1.3));
  pen.trace(_crescent, _smooth(splashPhase(t, 0.1, 0.9)), width: 2.6);
  final random = math.Random(2);
  for (var i = 0; i < 16; i++) {
    final x = random.nextDouble() * 340;
    final y = -50 + random.nextDouble() * 220;
    final phase = random.nextDouble() * 6;
    pen.dot(
      x,
      y,
      1.1,
      _cream,
      (0.3 + 0.5 * math.sin(t * 1.6 + phase).abs()) * splashPhase(t, 0.6, 1.4),
    );
  }
  for (var i = 0; i < _farWaves.length; i++) {
    final f = splashPhase(t, 1 + i * 0.5, 2.8 + i * 0.5);
    if (f <= 0) continue;
    pen.stroke(_farWaves[i].between(f - 0.3, f), pen.accent, 1.3, 0.35);
  }
  final f = splashPhase(t, 0.7, 4.6);
  _coveredBoat(pen, -70 + 300 * f * (1.25 - 0.25 * f), 196, t);
}

void _coveredBoat(_Pen pen, double x, double still, double t) {
  const scale = 0.86;
  const lamp = Color(0xFFFFC770);
  final y = still + math.sin(t * 1.7) * 1.4;
  for (var i = 0; i < 5; i++) {
    final width =
        (26 - i * 4) * scale * (0.75 + 0.25 * math.sin(t * 3 + i * 1.4));
    final line = y + (11 + i * 5) * scale;
    pen.stroke(
      _segment(x + 34 * scale - width, line, x + 34 * scale + width, line),
      lamp,
      1.6,
      0.46 - 0.08 * i,
    );
  }
  pen.at(x, y, angle: math.sin(t * 1.4) * 0.025, scale: scale, () {
    pen.glow(
      const Offset(36, -26),
      44,
      lamp,
      0.55 * (0.88 + 0.12 * math.sin(t * 5)),
    );
    pen.shape(
      _cubic(const <double>[-25, -8, -25, -30, 13, -30, 13, -8], close: true),
      const Color(0xFF666185),
      width: 1.8,
      alpha: 1,
    );
    for (final rib in const <double>[-15, -6, 3]) {
      pen.stroke(
        _cubic(<double>[
          rib, -9, rib, -16, rib + 0.5, -21, //
          rib + 0.5, -24 + (rib + 6).abs() * 0.18,
        ]),
        pen.accent,
        1,
        0.55,
      );
    }
    pen.shape(
      _cubic(const <double>[
        -48, -13, -32, -5, 28, -5, 46, -15, 38, 4, 24, 8, 0, 8, //
        -26, 8, -40, 4, -48, -13,
      ], close: true),
      const Color(0xFF9E7361),
      alpha: 1,
    );
    pen.stroke(
      _cubic(const <double>[30, -9, 31, -28, 33, -38, 38, -40]),
      pen.accent,
      1.6,
    );
    pen.at(38, -40, angle: math.sin(t * 1.9) * 0.12, () {
      pen.stroke(_segment(0, 0, 0, 7), pen.accent, 1.1);
      pen.shape(
        Path()..addOval(
          Rect.fromCenter(center: const Offset(0, 14), width: 12, height: 13.8),
        ),
        const Color(0xFFFFCC75),
        width: 1.2,
        alpha: 1,
      );
    });
  });
}

// ═══ 白露：草葉上的露水滾下來 ═══

final List<_Line> _dewBlades = <_Line>[
  _Line.through(const <double>[-8, 330, 4, 230, 44, 130, 120, 82, 200, 110]),
  _Line.through(const <double>[
    348, 330, 338, 220, 318, 150, 276, 110, 238, 112, //
  ]),
  _Line.through(const <double>[8, 330, 26, 260, 20, 190, -10, 140]),
];
final List<Path> _dewBladeFills = <Path>[
  for (final blade in _dewBlades)
    () {
      final points = <Offset>[for (var i = 0; i <= 30; i++) blade.at(i / 30)];
      return Path()..addPolygon(<Offset>[
        ...points,
        for (var i = 30; i >= 0; i--)
          points[i] + const Offset(7, 9) * math.sin(i / 30 * math.pi),
      ], true);
    }(),
];

void _whiteDew(_Pen pen, double t, bool front) {
  if (!front) {
    const starts = <double>[0.1, 0.3, 0.2];
    for (var i = 0; i < _dewBlades.length; i++) {
      final start = starts[i];
      pen.fill(
        _dewBladeFills[i],
        const Color(0xFF80B394),
        0.55 * splashPhase(t, start + 0.8, start + 1.2),
      );
      pen.trace(
        _dewBlades[i],
        _smooth(splashPhase(t, start, start + 0.9)),
        width: 3.2,
      );
    }
    for (final (blade, along, radius) in const <(int, double, double)>[
      (0, 0.35, 3),
      (0, 0.52, 4),
      (1, 0.45, 3.4),
      (1, 0.7, 4),
      (2, 0.5, 3),
      (1, 0.25, 2.6),
    ]) {
      final at = _dewBlades[blade].at(along);
      final start = 1 + along * 0.5;
      pen.dewdrop(
        at.dx,
        at.dy,
        radius * _pop(splashPhase(t, start, start + 0.4)),
      );
    }
    return;
  }
  // 沿著葉子滾到尖端，再滴到他身上濺開。
  for (var i = 0; i < 3; i++) {
    final start = 1.5 + i * 0.95;
    final roll = splashPhase(t, start, start + 0.7);
    final drop = splashPhase(t, start + 0.7, start + 1.05);
    final burst = splashPhase(t, start + 1.05, start + 1.45);
    if (roll > 0 && roll < 1) {
      final at = _dewBlades[0].at(0.62 + 0.38 * roll * roll);
      pen.dewdrop(at.dx, at.dy + 3, 4.2 * math.min(1, roll * 4));
    } else if (drop > 0 && drop < 1) {
      pen.dewdrop(200, 113 + 149 * drop * drop, 3.8);
    } else if (burst > 0 && burst < 1) {
      for (final side in const <double>[-1, -0.4, 0.4, 1]) {
        pen.dot(
          200 + side * 13 * burst,
          262 - 13 * math.sin(burst * math.pi) * (1.4 - side.abs()) + 4 * burst,
          1.7,
          _blue,
          1 - burst,
        );
      }
    }
  }
}

// ═══ 秋分：滿月、雁、桂花 ═══

const Offset _moonCenter = Offset(176, 92);
final Rect _moonRect = Rect.fromCircle(center: _moonCenter, radius: 64);
final _Line _moonLine = _Line(
  Path()..addArc(_moonRect, 2.6, 2 * math.pi - 0.001),
);
final List<_Drift> _osmanthus = _Drift.scatter(
  6,
  22,
  x: (10, 320),
  y: (-50, 60),
  start: (1.1, 2.8),
);

void _osmanthusFlower(_Pen pen, double alpha) {
  for (final center in const <Offset>[
    Offset(2.6, 0),
    Offset(0, 2.6),
    Offset(-2.6, 0),
    Offset(0, -2.6),
  ]) {
    pen.dot(center.dx, center.dy, 2.2, const Color(0xFFFAC25C), alpha);
  }
  pen.dot(0, 0, 1.2, const Color(0xFFFFEDB3), alpha);
}

void _autumnEquinox(_Pen pen, double t, bool front) {
  if (front) {
    // 落在頭上和肚子上的幾朵。
    const landed = <(double, double)>[
      (136, 234), (146, 231), (128, 239), (158, 233), (186, 268), (196, 276), //
    ];
    for (var i = 0; i < landed.length; i++) {
      final f = splashPhase(t, 1.8 + i * 0.25, 2.5 + i * 0.25);
      if (f <= 0) continue;
      pen.at(
        landed[i].$1 + (1 - f) * 30 * math.sin(f * 6 + i),
        landed[i].$2 - 160 * (1 - f),
        angle: i.toDouble(),
        () => _osmanthusFlower(pen, math.min(1, f * 5)),
      );
    }
    return;
  }
  final shine = splashPhase(t, 0.9, 1.6);
  if (shine > 0) {
    pen.glow(_moonCenter, 130, _moon, 0.3 * shine);
    pen.canvas.drawOval(
      _moonRect,
      Paint()
        ..shader = ui.Gradient.radial(
          _moonCenter,
          66,
          <Color>[
            pen.tone(const Color(0xFFFFF2CC)).withValues(alpha: 0.85 * shine),
            pen.tone(_moon).withValues(alpha: 0.42 * shine),
          ],
          null,
          TileMode.clamp,
          null,
          const Offset(156, 72),
          8,
        ),
    );
  }
  pen.trace(_moonLine, _smooth(splashPhase(t, 0.1, 1.1)));

  final lead = -40 + splashPhase(t, 1.3, 4.6) * 330;
  const flock = <(double, double)>[
    (0, 0), (-15, -9), (-15, 10), (-30, -18), (-30, 20), //
  ];
  for (var i = 0; i < flock.length; i++) {
    final x = lead + flock[i].$1;
    final y = 84 + flock[i].$2 - lead * 0.1;
    final flap = math.sin(t * 9 + i) * 3;
    // 飛過月亮前面時是剪影。
    final silhouette = x > 112 && x < 240 && shine > 0.5;
    pen.stroke(
      _cubic(<double>[
        x - 6, y - 3 - flap, x - 3, y - 4 - flap * 0.3, x - 1, y - 1, x, y, //
        x + 1, y - 1, x + 3, y - 4 - flap * 0.3, x + 6, y - 3 - flap,
      ]),
      silhouette ? const Color(0xFF332B4D) : pen.accent,
      1.7,
      0.92,
    );
  }
  pen.fall(t, _osmanthus, (alpha) => _osmanthusFlower(pen, alpha));
}

// ═══ 寒露：一筆勾出菊花 ═══

const Offset _mumCenter = Offset(176, 90);

/// 一圈細長的花瓣，頭尾相連，可以一筆描完。
Path _mumRing(int count, double radius, double phase, double width) {
  final path = Path()..moveTo(0, 0);
  for (var i = 0; i < count; i++) {
    final angle = phase + i * 2 * math.pi / count;
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    void curve(double side) {
      Offset at(double x, double y) =>
          Offset(x * cos - y * sin, x * sin + y * cos);
      final near = at(side * width, -radius * 0.4);
      final far = at(side * width * 1.1, -radius * 0.95);
      final tip = at(0, -radius);
      if (side > 0) {
        path.cubicTo(near.dx, near.dy, far.dx, far.dy, tip.dx, tip.dy);
      } else {
        path.cubicTo(far.dx, far.dy, near.dx, near.dy, 0, 0);
      }
    }

    curve(1);
    curve(-1);
  }
  return path;
}

final List<(Path, Color)> _mumRings = <(Path, Color)>[
  (_mumRing(14, 62, 0, 8), const Color(0xFFE6854D)),
  (_mumRing(14, 51, 0.22, 7.5), const Color(0xFFF2A157)),
  (_mumRing(12, 38, 0.1, 6.5), const Color(0xFFFABD6B)),
  (_mumRing(9, 24, 0.3, 5.5), const Color(0xFFFFD68F)),
];
final _Line _mumLine = _Line(_mumRings.first.$1.shift(_mumCenter));
final _Line _mumStem = _Line.through(const <double>[
  370, 186, 260, 196, 186, 160, 176, 96, //
]);
final Path _mumPetal = _cubic(const <double>[
  0, 8, 5, 2, 4, -7, 0, -9, -4, -7, -5, 2, 0, 8, //
], close: true);
final List<_Drift> _mumPetals = _Drift.scatter(
  5,
  7,
  x: (120, 240),
  y: (120, 150),
  start: (2, 3.2),
);

void _coldDew(_Pen pen, double t, bool front) {
  if (front) return;
  pen.trace(_mumStem, _smooth(splashPhase(t, 0.1, 0.6)), width: 3.2);
  for (final (x, y, angle, size, start)
      in const <(double, double, double, double, double)>[
        (250, 192, 1, 30, 0.6),
        (290, 196, 2.4, 26, 0.7),
      ]) {
    pen.at(
      x,
      y,
      angle: angle,
      scale: _pop(splashPhase(t, start, start + 0.4)),
      () => pen.leaf(size, const Color(0xFF73A880)),
    );
  }
  pen.glow(
    _mumCenter,
    120,
    const Color(0xFFFAB866),
    0.16 * splashPhase(t, 1, 1.6),
  );
  for (var i = 0; i < _mumRings.length; i++) {
    final (ring, color) = _mumRings[i];
    final open = _pop(splashPhase(t, 1.25 + i * 0.16, 1.85 + i * 0.16));
    pen.at(
      _mumCenter.dx,
      _mumCenter.dy,
      angle: math.sin(t * 1.2) * 0.03 + (1 - open) * 0.4,
      scale: open,
      () {
        pen.fill(ring, color, 0.95);
        pen.stroke(ring, const Color(0xFFFFEBC2), 0.8, 0.5);
      },
    );
  }
  final drawn = _smooth(splashPhase(t, 0.5, 1.35));
  if (drawn > 0 && t < 1.9) {
    pen.stroke(
      _mumLine.between(0, drawn),
      pen.accent,
      2,
      1 - splashPhase(t, 1.4, 1.9),
    );
    if (drawn < 1) pen.glow(_mumLine.at(drawn), 12, _gold, 0.9);
  }
  pen.fall(
    t,
    _mumPetals,
    (alpha) => pen.fill(_mumPetal, const Color(0xFFF2A157), alpha),
  );
}

// ═══ 霜降：楓枝，一片葉子落在頭上 ═══

final _Line _mapleBranch = _Line.through(const <double>[
  366, 20, 300, 44, 230, 40, 170, 64, 104, 60, //
]);
final List<_Line> _mapleTwigs = <_Line>[
  _Line.through(const <double>[262, 42, 240, 70, 236, 96]),
  _Line.through(const <double>[190, 56, 170, 88, 150, 100]),
  _Line.through(const <double>[300, 44, 292, 16, 270, -8]),
];

/// 半徑 1 的楓葉，右半邊抄到左半邊。
final Path _mapleBlade = () {
  const half = <Offset>[
    Offset(0, -1),
    Offset(0.16, -0.62),
    Offset(0.42, -0.72),
    Offset(0.36, -0.36),
    Offset(0.92, -0.42),
    Offset(0.76, -0.18),
    Offset(0.98, 0.02),
    Offset(0.5, 0.22),
    Offset(0.56, 0.44),
    Offset(0.1, 0.36),
    Offset(0, 0.42),
  ];
  return Path()..addPolygon(<Offset>[
    ...half,
    for (final point in half.reversed) Offset(-point.dx, point.dy),
  ], true);
}();
final Path _mapleVeins = Path()
  ..moveTo(0, 0.35)
  ..lineTo(0, -0.7)
  ..moveTo(0.55, -0.22)
  ..lineTo(0, 0.2)
  ..lineTo(-0.55, -0.22);

void _mapleLeaf(_Pen pen, double radius, Color color, [double alpha = 1]) {
  if (radius <= 0) return;
  pen.at(0, 0, scale: radius, () {
    pen.fill(_mapleBlade, color, alpha);
    pen.stroke(_mapleBlade, color, 1.6 / radius, alpha);
    pen.stroke(_segment(0, 0.3, 0.06, 0.95), color, 1.5 / radius, alpha);
    pen.stroke(
      _mapleVeins,
      const Color(0xFFFFEDCC),
      0.8 / radius,
      0.45 * alpha,
    );
  });
}

void _frostDescent(_Pen pen, double t, bool front) {
  if (front) {
    final f = splashPhase(t, 1.5, 2.7);
    if (f <= 0) return;
    final left = 1 - f;
    pen.at(
      130 + left * 70 * math.cos(f * 6),
      228 - 210 * left,
      angle: -0.42 + left * math.sin(f * 8) * 2,
      () => _mapleLeaf(pen, 14, _maple),
    );
    return;
  }
  pen.trace(_mapleBranch, _smooth(splashPhase(t, 0.1, 1)), width: 3.4);
  for (var i = 0; i < _mapleTwigs.length; i++) {
    pen.trace(
      _mapleTwigs[i],
      splashPhase(t, 0.5 + i * 0.15, 0.9 + i * 0.15),
      width: 2.2,
    );
  }
  const leaves = <(double, double, double, double)>[
    (104, 62, 19, 2.2), (150, 104, 20, 2.8), (236, 102, 22, 3), //
    (268, -10, 18, -0.3), (200, 44, 14, 0.4), (292, 64, 17, 2.4),
    (328, 32, 15, -0.6), (168, 68, 13, 3.4), (232, 36, 13, -0.4),
    (334, 54, 14, 2.2),
  ];
  for (var i = 0; i < leaves.length; i++) {
    final (x, y, radius, angle) = leaves[i];
    pen.at(
      x,
      y,
      angle: angle + math.sin(t * 1.7 + i) * 0.08,
      scale: _pop(splashPhase(t, 0.7 + i * 0.07, 1.15 + i * 0.07)),
      () => _mapleLeaf(pen, radius, _mapleColors[i % 3]),
    );
  }
  final random = math.Random(5);
  for (var i = 0; i < 12; i++) {
    final x = 10 + random.nextDouble() * 310;
    final start = 1.3 + random.nextDouble() * 1.6;
    final span = 1.7 + random.nextDouble() * 0.6;
    final phase = random.nextDouble() * 6;
    final radius = 8 + random.nextDouble() * 5;
    final color = _mapleColors[i % 3];
    final f = (t - start) / span;
    if (f <= 0) continue;
    if (f >= 1) {
      pen.ripple(
        x + math.sin(6 + phase) * 24 + 14,
        (f - 1) * span / 0.6,
        color,
      );
      continue;
    }
    pen.at(
      x + math.sin(f * 6 + phase) * 24 + f * 14,
      60 + (_water - 60) * f,
      angle: math.sin(f * 7 + phase) * 1.6,
      squash: 0.45 + 0.55 * math.cos(f * 6 + phase).abs(),
      () => _mapleLeaf(pen, radius, color, math.min(1, f * 8)),
    );
  }
}
