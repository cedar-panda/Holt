part of 'solar_term_splash.dart';

// ═══ 立春：線落到頭頂，剩下的一小截冒出芽 ═══

final _Line _sproutLine = _Line.through(const <double>[
  -26, 150, 40, 90, 120, 60, 200, 90, 190, 150, 140, 150, 128, 190, 137, 236, //
]);

void _startOfSpring(_Pen pen, double t, bool front) {
  if (!front) {
    pen.glow(const Offset(262, 70), 95, _gold, 0.16 * splashPhase(t, 0.6, 1.6));
    return;
  }
  final head = _smooth(splashPhase(t, 0.1, 1.1));
  final tail = _smooth(splashPhase(t, 1, 1.6)) * 0.93;
  if (head > tail) pen.stroke(_sproutLine.between(tail, head), pen.accent, 3);
  if (head > 0 && head < 1) pen.glow(_sproutLine.at(head), 13, _gold, 0.9);
  final tip = _sproutLine.at(0.93);
  final open = _pop(splashPhase(t, 1.5, 2));
  final sway = math.sin(t * 2.4) * 0.08;
  for (final (side, size) in const <(double, double)>[(-1, 1), (1, 1.15)]) {
    pen.at(
      tip.dx,
      tip.dy,
      angle: side * (0.95 - 0.15 * open) + sway,
      scale: open * size,
      () => pen.leaf(18, const Color(0xFFA8DB99)),
    );
  }
  const motes = <(double, double)>[
    (-60, 0), (70, 0.4), (120, 0.9), (-90, 1.2), (30, 1.6), //
  ];
  for (var i = 0; i < motes.length; i++) {
    final f = splashPhase(t, 1.7 + motes[i].$2 * 0.6, 3.5 + motes[i].$2 * 0.6);
    final alpha = math.sin(f * math.pi);
    final at = Offset(
      170 + motes[i].$1 + math.sin(f * 6 + i) * 8,
      300 - 90 * f,
    );
    pen.glow(at, 5, _green, 0.8 * alpha);
    pen.dot(at.dx, at.dy, 1.6, _green, alpha);
  }
}

// ═══ 雨水：一朵小雲，只在他頭上下雨 ═══

final _Line _cloudLine = _Line(
  _cubic(const <double>[
    80, 118, 52, 118, 50, 84, 80, 82, 82, 48, 130, 40, 146, 66, 164, 34, //
    222, 40, 222, 76, 254, 72, 268, 118, 232, 118, 180, 118, 130, 118, 80, 118,
  ]),
);

void _rainWater(_Pen pen, double t, bool front) {
  if (front) {
    for (var i = 0; i < 4; i++) {
      final f = splashPhase(t, 1.75 + i * 0.6, 2.2 + i * 0.6);
      if (f <= 0 || f >= 1) continue;
      for (final side in const <double>[-1, 1]) {
        pen.dot(
          144 + side * 12 * f,
          238 - 14 * math.sin(f * math.pi) + 6 * f,
          1.7,
          _blue,
          1 - f * 0.6,
        );
      }
    }
    return;
  }
  pen.rain(
    t,
    from: 1.1,
    count: 26,
    seed: 3,
    span: (72, 246),
    top: 118,
    roof: (x) => x > 118 && x < 164
        ? 236
        : x >= 164 && x < 215
        ? 262
        : null,
  );
  pen.fill(
    _cloudLine.path,
    const Color(0xFF9EB3DB),
    0.38 * splashPhase(t, 0.9, 1.4),
  );
  pen.trace(_cloudLine, _smooth(splashPhase(t, 0.1, 1.1)));
}

// ═══ 驚蟄：犯睏到睡著，桃花轉一圈綻開，他嚇醒 ═══

const List<(double, double)> _sleepyLids = <(double, double)>[
  (0.15, 1), (0.55, 0.45), (0.8, 0.72), (1.15, 0.22), (1.35, 0.42), //
  (1.7, 0), (2.3, 0), (2.42, 1.3), (3, 1.25), (3.15, 1), (3.3, 1),
  (3.37, 0.05), (3.46, 1),
];
const List<(double, double)> _shockPop = <(double, double)>[
  (2.34, 0), (2.46, 1.42), (2.58, 0.82), (2.7, 1.14), (2.82, 0.95), //
  (2.92, 1), (3.05, 1), (3.2, 0),
];
const Offset _peachCenter = Offset(176, 86);
final _Line _peachBranch = _Line.through(const <double>[
  -26, 176, 40, 170, 100, 140, 150, 118, 176, 82, //
]);
final List<_Drift> _peachPetals = _Drift.scatter(
  3,
  6,
  x: (100, 250),
  y: (110, 150),
  start: (2.6, 3.2),
);
final Path _peachPetal = _cubic(const <double>[
  0, 0, -28.5, -13.8, -28.5, -42.3, -7.4, -46.9, -2.8, -48.3, 0, -45.1, //
  0, -42.8, 0, -45.1, 2.8, -48.3, 7.4, -46.9, 28.5, -42.3, 28.5, -13.8, 0, 0,
], close: true);

void _awakening(_Pen pen, double t, bool front) {
  if (front) {
    // Σ 開口對著臉，尖角朝外。
    pen.at(204, 220, angle: -0.42, scale: _keyframes(t, _shockPop), () {
      pen.stroke(
        _polygon(const <double>[
          -9, -15, 11, -15, -3, 0, 11, 15, -9, 15, //
        ], close: false),
        _gold,
        4.2,
      );
    });
    for (final (i, x, y, color) in const <(int, double, double, Color)>[
      (0, 70, 60, _gold),
      (1, 276, 150, Color(0xFFB3B8F7)),
    ]) {
      final f = _easeOut(splashPhase(t, 2.5 + i * 0.15, 3.8 + i * 0.15));
      if (f <= 0) continue;
      _butterfly(
        pen,
        _peachCenter.dx + (x - _peachCenter.dx) * f + math.sin(t * 3 + i) * 5,
        _peachCenter.dy +
            (y - _peachCenter.dy) * f +
            math.sin(t * 4 + i * 2) * 6,
        t + i * 0.3,
        0.75 * math.min(1, f * 3),
        color,
      );
    }
    return;
  }
  pen.glow(const Offset(176, 84), 150, _pink, 0.2 * splashPhase(t, 1.9, 2.6));
  pen.trace(_peachBranch, _smooth(splashPhase(t, 0.1, 1)), width: 3.2);
  for (final (x, y, angle, start) in const <(double, double, double, double)>[
    (58, 166, 0.6, 0.6),
    (104, 139, -0.7, 0.75),
    (136, 125, 2.2, 0.85),
  ]) {
    pen.at(
      x,
      y,
      angle: angle,
      scale: _pop(splashPhase(t, start, start + 0.4)),
      () => pen.leaf(17, _green),
    );
  }

  final open = _smooth(splashPhase(t, 1.75, 2.5));
  final stamens = splashPhase(t, 2.2, 2.6);
  final petalEdge = pen.light
      ? const Color(0xFFD66B8A)
      : const Color(0xFFFCE0EB);
  pen.at(
    _peachCenter.dx,
    _peachCenter.dy,
    angle: open * 2 * math.pi + math.sin(t * 1.3) * 0.03,
    scale:
        _pop(splashPhase(t, 0.85, 1.3)) *
        (0.42 + 0.58 * open) *
        (1 + 0.08 * math.sin(splashPhase(t, 2.35, 2.75) * math.pi)),
    () {
      // 花苞時五片並攏朝上，綻放時才攤成一圈；中間那片最後畫，疊在最上面。
      for (final slot in const <int>[-2, 2, -1, 1, 0]) {
        final angle = slot * (0.2 + (2 * math.pi / 5 - 0.2) * open);
        pen.at(0, 0, angle: angle, () {
          pen.canvas.scale(0.62 + 0.38 * open, 1);
          pen.shape(
            _peachPetal,
            const Color(0xFFF5A8BF),
            width: 1.6,
            alpha: 0.93,
            outline: petalEdge,
          );
          pen.stroke(
            _segment(0, -6, 0, -24),
            const Color(0xFFE06B8F),
            1.6,
            0.55 * open,
          );
        });
      }
      for (var i = 0; i < 10; i++) {
        final tip = Offset.fromDirection(
          i * math.pi / 5 + 0.3,
          (i.isOdd ? 15 : 11) * stamens,
        );
        pen.stroke(
          _segment(0, 0, tip.dx, tip.dy),
          const Color(0xFFDB668A),
          1,
          0.9 * stamens,
        );
        pen.dot(tip.dx, tip.dy, 1.7, _gold, stamens);
      }
    },
  );
  final petal = _Pen.petal(9);
  pen.fall(t, _peachPetals, (alpha) => pen.fill(petal, _pink, alpha));
  for (final delay in const <double>[0, 0.18]) {
    pen.ripple(170, splashPhase(t, 2.42 + delay, 3.1 + delay), pen.accent);
  }
}

void _awakeningEyes(_Pen pen, double t) {
  final open = _keyframes(t, _sleepyLids);
  final shocked = splashPhase(t, 2.32, 2.42) * (1 - splashPhase(t, 2.95, 3.1));
  for (final eye in _eyes) {
    pen.at(eye.dx, eye.dy, angle: _eyeTilt, () {
      if (shocked > 0.3) {
        pen.stroke(
          Path()..addOval(
            Rect.fromCircle(
              center: Offset.zero,
              radius: 4.9 * (0.8 + 0.2 * shocked),
            ),
          ),
          pen.accent,
          1.7,
        );
        pen.dot(0, 0, 1.1, pen.accent);
        return;
      }
      if (open < 0.12) {
        pen.stroke(
          _cubic(const <double>[-4.2, -0.4, -2.2, 2.6, 2.2, 2.6, 4.2, -0.4]),
          pen.accent,
          1.9,
        );
        return;
      }
      // 眼皮以上的部分切掉。
      final lid = -3.7 + (1 - math.min(1, open)) * 6.6;
      pen.canvas
        ..save()
        ..clipRect(Rect.fromLTWH(-8, lid, 16, 20));
      pen.canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 5.8, height: 7),
        Paint()..color = pen.accent,
      );
      pen.canvas.restore();
      if (open >= 0.93) return;
      pen.stroke(
        _cubic(<double>[
          -4.3, lid + 0.3, -2, lid - 0.5, 2, lid - 0.5, 4.3, lid + 0.3, //
        ]),
        pen.accent,
        1.6,
      );
    });
  }
}

final Path _wing = _cubic(const <double>[
  0, 0, 6, -16, 20, -16, 17, -4, 15, 3, 6, 2, 0, 1, //
  8, 3, 15, 8, 11, 14, 7, 18, 2, 8, 0, 2,
], close: true);

void _butterfly(
  _Pen pen,
  double x,
  double y,
  double t,
  double scale,
  Color color,
) => pen.at(x, y, angle: 0.3 * math.sin(t * 2), scale: scale, () {
  final flap = 0.35 + 0.65 * math.sin(t * 13).abs();
  for (final side in const <double>[-1, 1]) {
    pen.canvas
      ..save()
      ..scale(side * flap, 1);
    pen.fill(_wing, color, 0.92);
    pen.canvas.restore();
  }
  pen.stroke(_segment(0, -5, 0, 8), pen.accent, 1.8);
});

// ═══ 春分：花枝，一片花瓣落在鼻子上 ═══

final List<_Line> _blossomBranch = <_Line>[
  _Line(
    _cubic(const <double>[
      -26, 168, 40, 150, 70, 120, 120, 112, 180, 102, 220, 84, 296, 38, //
    ]),
  ),
  _Line(_cubic(const <double>[88, 121, 98, 96, 112, 80, 120, 54])),
  _Line(_cubic(const <double>[176, 100, 200, 112, 226, 124, 252, 120])),
  _Line(_cubic(const <double>[214, 85, 216, 64, 210, 44, 198, 24])),
];

/// 每朵花：位置、大小、開的時間。大寒的紅梅左右翻過來共用。
const List<(double, double, double, double)> _blossoms =
    <(double, double, double, double)>[
      (120, 52, 15, 0.9), (98, 92, 11, 1), (58, 137, 12, 0.7), //
      (150, 104, 14, 1.05), (252, 120, 15, 1.35), (212, 110, 10, 1.25),
      (198, 22, 14, 1.4), (213, 56, 10, 1.3), (292, 38, 16, 1.5),
      (256, 64, 12, 1.45), (24, 152, 9, 0.6),
    ];
final List<_Drift> _springPetals = _Drift.scatter(
  4,
  13,
  x: (30, 300),
  y: (30, 110),
  start: (1.5, 2.9),
);

void _drawBranch(_Pen pen, double t, List<_Line> branch, double width) {
  pen.trace(branch[0], _smooth(splashPhase(t, 0.1, 1.1)), width: width);
  const starts = <double>[0.5, 0.75, 0.85];
  for (var i = 0; i < 3; i++) {
    pen.trace(
      branch[i + 1],
      splashPhase(t, starts[i], starts[i] + 0.4),
      width: width * 0.7,
    );
  }
}

void _springEquinox(_Pen pen, double t, bool front) {
  if (front) {
    final f = splashPhase(t, 1.7, 2.9);
    if (f <= 0) return;
    pen.at(
      _nose.dx + (1 - f) * 50 * math.cos(f * 7),
      _nose.dy - 230 * (1 - f),
      angle: -0.5 + (1 - f) * math.sin(f * 9) * 1.5,
      () => pen.fill(_Pen.petal(11), _pink),
    );
    return;
  }
  _drawBranch(pen, t, _blossomBranch, 3.4);
  for (var i = 0; i < _blossoms.length; i++) {
    final (x, y, radius, start) = _blossoms[i];
    pen.blossom(
      x + math.sin(t * 1.8 + i) * 0.8,
      y,
      radius,
      angle: i * 1.1 + math.sin(t * 1.5 + i) * 0.06,
      open: _pop(splashPhase(t, start, start + 0.45)),
      color: _pink,
    );
  }
  final petal = _Pen.petal(8);
  pen.fall(t, _springPetals, (alpha) => pen.fill(petal, _pink, 0.9 * alpha));
}

// ═══ 清明：柳條貼著螢幕頂，他牽著風箏 ═══

/// 柳條從這裡垂下來；夠高，任何螢幕都看不到斷口。
const double _willowTop = -420;

void _clearBright(_Pen pen, double t, bool front) {
  if (!front) {
    const strands = <(double, double, double)>[
      (14, 80, 0.2), (36, 135, 0.35), (58, 50, 0.5), //
      (318, 100, 0.45), (338, 50, 0.6),
    ];
    for (var i = 0; i < strands.length; i++) {
      final (x, bottom, start) = strands[i];
      final grown = splashPhase(t, start, start + 0.9);
      if (grown <= 0) continue;
      final sway = math.sin(t * 1.4 + i) * 7;
      final reach = (bottom - _willowTop) * grown;
      Offset at(double y) =>
          Offset(x + sway * math.pow(y / 560, 1.6), _willowTop + y);
      final strand = Path()..moveTo(x, _willowTop);
      for (var y = 14.0; y < reach; y += 14) {
        strand.lineTo(at(y).dx, at(y).dy);
      }
      pen.stroke(strand, pen.accent, 1.6, 0.75);
      for (var y = 14.0; y < reach; y += 14) {
        for (final side in const <double>[-1, 1]) {
          pen.at(
            at(y).dx,
            at(y).dy,
            angle: math.pi + side * 0.55,
            scale: grown,
            () => pen.leaf(9, const Color(0xFFA8DB99)),
          );
        }
      }
    }
    return;
  }
  final rise = _easeOut(splashPhase(t, 0.1, 1.5));
  final kite = Offset(
    176 + (50 + math.sin(t * 1.5) * 16) * rise,
    260 + (-206 + math.sin(t * 2.1) * 8) * rise,
  );
  pen.stroke(
    _cubic(<double>[
      178, 262, 200, 220, 196 + 10 * math.sin(t * 1.5), 140, //
      kite.dx, kite.dy + 16,
    ]),
    pen.accent,
    1.5,
    0.9,
  );
  pen.at(
    kite.dx,
    kite.dy,
    angle: 0.35 + math.sin(t * 1.5 + 0.6) * 0.14,
    scale: 1.05 * math.min(1, rise * 3),
    () {
      final frame = _polygon(const <double>[0, -34, 25, -6, 0, 28, -25, -6]);
      pen.shape(frame, _red, width: 2.2);
      pen.fill(_polygon(const <double>[0, -34, 25, -6, 0, -6]), _gold, 0.95);
      pen.fill(_polygon(const <double>[0, 28, -25, -6, 0, -6]), _gold, 0.95);
      pen.stroke(_segment(0, -34, 0, 28), pen.accent, 1.6);
      pen.stroke(_segment(-25, -6, 25, -6), pen.accent, 1.6);
      pen.stroke(frame, pen.accent, 2.2);
      for (final side in const <double>[-1, 1]) {
        final tail = Path()..moveTo(0, 28);
        for (var i = 1; i < 16; i++) {
          tail.lineTo(
            side * 3 +
                math.sin(t * 5 + i * 0.5 + side) * i * 0.55 +
                side * i * 0.5,
            28 + i * 3.2,
          );
        }
        pen.stroke(tail, _red, 2, 0.95);
      }
    },
  );
}

// ═══ 穀雨：一筆繞出牡丹 ═══

const Offset _peonyCenter = Offset(168, 92);
final _Line _peonyLine = () {
  // 從左邊的花莖進來，一圈一圈往花心收。
  Offset spiral(int i) {
    final radius = (2 + i * 0.235) * (1 + 0.1 * math.sin(i * 0.8));
    return _peonyCenter + Offset.fromDirection(i * 0.16, radius);
  }

  final rim = spiral(195);
  final path = Path()
    ..moveTo(-26, 176)
    ..cubicTo(60, 190, 150, 170, rim.dx, rim.dy);
  for (var i = 194; i >= 0; i--) {
    path.lineTo(spiral(i).dx, spiral(i).dy);
  }
  return _Line(path);
}();

/// 由外到內：半徑、瓣數、起始角、顏色。
const List<(double, int, double, Color)> _peonyLayers =
    <(double, int, double, Color)>[
      (58, 8, 0.2, Color(0xFFCC5C80)),
      (45, 7, 0.6, Color(0xFFE07594)),
      (32, 6, 0.1, Color(0xFFF094AB)),
      (19, 5, 0.7, Color(0xFFFAB8C4)),
      (8, 4, 0.2, _gold),
    ];
final List<_Drift> _peonyPetals = _Drift.scatter(
  3,
  6,
  x: (110, 230),
  y: (110, 150),
  start: (1.9, 3),
);

Path _scallop(double radius, int lobes, double phase) {
  final step = 2 * math.pi / lobes;
  Offset at(double angle, double r) => Offset.fromDirection(angle, r);
  final first = at(phase, radius);
  final path = Path()..moveTo(first.dx, first.dy);
  for (var i = 1; i <= lobes; i++) {
    final to = phase + i * step;
    final leaving = at(to - step * 0.82, radius * 1.384);
    final arriving = at(to - step * 0.18, radius * 1.384);
    final end = at(to, radius);
    path.cubicTo(
      leaving.dx,
      leaving.dy,
      arriving.dx,
      arriving.dy,
      end.dx,
      end.dy,
    );
  }
  return path..close();
}

void _grainRain(_Pen pen, double t, bool front) {
  if (front) return;
  pen.rain(
    t,
    from: 1.2,
    count: 16,
    seed: 12,
    alpha: 0.38,
    roof: (x) => x > 100 && x < 236 ? 60 : null,
  );
  for (var i = 0; i < _peonyLayers.length; i++) {
    final (radius, lobes, phase, color) = _peonyLayers[i];
    final start = 1 + (4 - i) * 0.13;
    final open = _pop(splashPhase(t, start, start + 0.55));
    pen.at(
      _peonyCenter.dx,
      _peonyCenter.dy,
      angle: math.sin(t * 1.2) * 0.04 + (1 - open) * 0.7,
      scale: open,
      () {
        final ring = _scallop(radius, lobes, phase);
        pen.fill(ring, color, 0.92);
        pen.stroke(ring, const Color(0xFFFFE0E6), 1, 0.55);
      },
    );
  }
  final drawn = _smooth(splashPhase(t, 0.1, 1.15));
  // 花開之後，花上面那段線淡掉，只留花莖。
  final stem = math.min(drawn, 0.22);
  if (drawn > stem) {
    pen.stroke(
      _peonyLine.between(stem, drawn),
      pen.accent,
      2.6,
      0.95 - 0.7 * splashPhase(t, 1.4, 2),
    );
  }
  if (stem > 0) pen.stroke(_peonyLine.between(0, stem), pen.accent, 3, 0.95);
  if (drawn > 0 && drawn < 1) pen.glow(_peonyLine.at(drawn), 13, _gold, 0.9);
  for (final (x, y, angle) in const <(double, double, double)>[
    (60, 182, -0.9),
    (96, 178, 0.5),
  ]) {
    pen.at(
      x,
      y,
      angle: angle,
      scale: _pop(splashPhase(t, 0.7, 1.2)),
      () => pen.leaf(30, const Color(0xFF6BA880)),
    );
  }
  final petal = _Pen.petal(11);
  pen.fall(
    t,
    _peonyPetals,
    (alpha) => pen.fill(petal, const Color(0xFFE6859E), alpha),
  );
}
