part of 'solar_term_splash.dart';

// ═══ 立冬：線飛過來，變成圍巾 ═══

final _Line _scarfFlight = _Line.through(const <double>[
  372, 96, 300, 60, 210, 40, 110, 70, 70, 150, 84, 220, 112, 276, //
]);
final _Line _scarfNeck = _Line(
  _cubic(const <double>[112.5, 274, 128, 285, 152, 284, 170, 268]),
);

void _startOfWinter(_Pen pen, double t, bool front) {
  if (!front) {
    pen.snowfall(t, from: 1.8, count: 10, seed: 31, size: 0.7);
    return;
  }
  final head = _smooth(splashPhase(t, 0.1, 1.2));
  final tail = _smooth(splashPhase(t, 0.95, 1.7));
  if (head > tail) {
    pen.stroke(
      _scarfFlight.between(tail, head),
      _red,
      4 + 8 * splashPhase(t, 0.7, 1.2),
      0.95,
    );
  }
  if (head > 0 && head < 1) pen.glow(_scarfFlight.at(head), 13, _gold, 0.9);
  final worn = _easeOut(splashPhase(t, 1.15, 1.7));
  if (worn <= 0) return;
  pen.underPaws(() => _scarf(pen, t, worn));
  // 圍好之後呼一口氣。
  final breath = (t - 2.1) / 1.1 % 1.2;
  if (t <= 2.1 || breath >= 1) return;
  for (var i = 0; i < 3; i++) {
    pen.dot(
      154 + 14 * breath + i * 4,
      248 - 30 * breath - i * 5,
      (3 + i * 1.6) * (0.6 + breath),
      _snow,
      0.32 * math.sin(breath * math.pi),
    );
  }
}

void _scarf(_Pen pen, double t, double worn) {
  void band(Path path, double width) {
    pen
      ..stroke(path, pen.accent, width + 4.4)
      ..stroke(path, _red, width);
  }

  final hang = splashPhase(t, 1.5, 1.95);
  if (hang > 0) {
    Offset at(int i) =>
        Offset(121 + math.sin(t * 3 + i * 0.25) * i * 0.1, 282 + i * 1.6);
    final last = (22 * hang).floor() + 1;
    band(
      Path()
        ..addPolygon(<Offset>[for (var i = 0; i <= last; i++) at(i)], false),
      10,
    );
    if (hang >= 1) {
      final end = at(last);
      for (final x in const <double>[-3.5, 0, 3.5]) {
        pen.stroke(
          _segment(end.dx + x, end.dy + 4, end.dx + x * 1.2, end.dy + 11),
          _red,
          2,
        );
      }
      for (final i in const <int>[8, 13, 18]) {
        final stripe = at(i);
        pen.stroke(
          _segment(stripe.dx - 5, stripe.dy, stripe.dx + 5, stripe.dy),
          _cream,
          2,
          0.9,
        );
      }
    }
  }
  band(_scarfNeck.between(0, worn), 11);
  for (var i = 1; i < 6; i++) {
    if (worn <= i / 6) continue;
    final at = _scarfNeck.at(i / 6);
    final across = Offset.fromDirection(
      _scarfNeck.angleAt(i / 6) + math.pi / 2,
      5,
    );
    pen.stroke(
      _segment(
        at.dx - across.dx,
        at.dy - across.dy,
        at.dx + across.dx,
        at.dy + across.dy,
      ),
      _cream,
      2,
      0.9,
    );
  }
}

// ═══ 小雪：第一片雪，在鼻子上化掉 ═══

final _Line _firstFlakeRoute = _Line.through(<double>[
  70, -60, 120, 10, 230, 40, 250, 100, 140, 130, 90, 180, 120, 226, //
  _nose.dx, _nose.dy - 3,
]);

Path _flakePath(double radius) {
  final arm = Path()
    ..moveTo(0, 0)
    ..lineTo(0, -radius);
  for (final (at, reach) in const <(double, double)>[
    (0.45, 0.26),
    (0.72, 0.22),
  ]) {
    final tip = -radius * (at + reach * 0.7);
    arm
      ..moveTo(-radius * reach, tip)
      ..lineTo(0, -radius * at)
      ..lineTo(radius * reach, tip);
  }
  return arm;
}

void _minorSnow(_Pen pen, double t, bool front) {
  if (!front) {
    pen.snowfall(t, from: 0.6, count: 9, seed: 17, size: 0.7, slow: 1.2);
    return;
  }
  final raw = splashPhase(t, 0.1, 2.6);
  final f = raw * (1.35 - 0.35 * raw);
  final faded = 0.45 * splashPhase(t, 2.6, 3.2);
  final from = math.max(0.0, f - 0.45) + faded;
  if (f > from) {
    pen.stroke(_firstFlakeRoute.between(from, f), pen.accent, 1.8, 0.55);
  }
  final at = _firstFlakeRoute.at(f);
  final melt = splashPhase(t, 2.75, 3.5);
  if (melt < 1) {
    pen.glow(at, 26, _snow, 0.35 * (1 - melt));
    final arm = _flakePath(
      (17 - 8 * splashPhase(t, 1.9, 2.6)) * (1 - melt * 0.5),
    );
    for (var i = 0; i < 6; i++) {
      pen.at(
        at.dx,
        at.dy,
        angle: t * 1.1 + i * math.pi / 3,
        () => pen.stroke(arm, _snow, 2, 1 - melt),
      );
    }
  }
  final burst = splashPhase(t, 2.7, 3.5);
  if (burst > 0 && burst < 1) {
    for (var i = 0; i < 6; i++) {
      final spark =
          _nose +
          Offset.fromDirection(i * math.pi / 3 + 0.3, 22 * _easeOut(burst));
      pen.dot(spark.dx, spark.dy - 3, 1.8 * (1 - burst), _snow, 1 - burst);
    }
  }
  pen.dewdrop(_nose.dx, _nose.dy - 3, 3.2 * melt);
}

// ═══ 大雪：雪山，雪人坐著浮冰 ═══

final _Line _ridge = _Line(
  _polygon(const <double>[
    -26, 190, 40, 110, 66, 140, 136, 34, 188, 104, 216, 74, 300, 172, //
    326, 150, 372, 196,
  ], close: false),
);

/// 三座山頭的積雪，下緣鋸齒。
final List<Path> _snowCaps = <Path>[
  for (final (peak, left, right) in const <(Offset, Offset, Offset)>[
    (Offset(40, 110), Offset(18, 137), Offset(56, 129)),
    (Offset(136, 34), Offset(100, 88), Offset(164, 72)),
    (Offset(216, 74), Offset(200, 90), Offset(246, 109)),
  ])
    Path()..addPolygon(<Offset>[
      left,
      peak,
      right,
      for (var i = 1; i < 4; i++)
        Offset.lerp(right, left, i / 4)! + Offset(0, i.isOdd ? 7 : -3),
    ], true),
];

void _majorSnow(_Pen pen, double t, bool front) {
  if (front) {
    _snowman(pen, t);
    return;
  }
  for (final cap in _snowCaps) {
    pen.fill(cap, _snow, 0.88 * splashPhase(t, 0.9, 1.5));
  }
  pen.trace(_ridge, _smooth(splashPhase(t, 0.1, 1.1)));
  for (final (x, height, start) in const <(double, double, double)>[
    (10, 44, 0.8),
    (34, 30, 0.95),
    (320, 40, 0.9),
    (296, 28, 1.05),
  ]) {
    pen.at(x, 226, scale: _pop(splashPhase(t, start, start + 0.45)), () {
      for (var i = 0; i < 3; i++) {
        final down = i * height * 0.28;
        final half = height * (0.2 + 0.07 * i);
        pen.fill(
          _polygon(<double>[
            0, -height + down, half, -height * 0.55 + down, //
            -half, -height * 0.55 + down,
          ]),
          const Color(0xFF5C8F85),
        );
        pen.fill(
          _polygon(<double>[
            0, -height + down, height * 0.1, -height * 0.8 + down, //
            -height * 0.1, -height * 0.8 + down,
          ]),
          _snow,
          0.95,
        );
      }
    });
  }
  pen.snowfall(t, from: 0.9, count: 95, seed: 19, size: 1.25, slow: 0.85);
}

void _snowman(_Pen pen, double t) => pen.at(
  298,
  322 + math.sin(t * 1.9) * 1.5,
  angle: math.sin(t * 1.5) * 0.03,
  () {
    pen.at(
      0,
      0,
      scale: _pop(splashPhase(t, 1.5, 1.9)),
      () => pen.shape(
        _polygon(const <double>[
          -34, 0, -26, -8, 28, -8, 36, 1, 20, 9, -22, 9, //
        ]),
        const Color(0xFFC7E0F7),
        alpha: 1,
      ),
    );
    for (final (y, radius, start) in const <(double, double, double)>[
      (-24, 17, 1.7),
      (-49, 12, 1.95),
    ]) {
      pen.at(
        0,
        y,
        scale: _pop(splashPhase(t, start, start + 0.35)),
        () => pen.shape(
          Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: radius)),
          const Color(0xFFF5F7FF),
          width: 2.2,
          alpha: 1,
        ),
      );
    }
    final dressed = splashPhase(t, 2.25, 2.5);
    if (dressed <= 0) return;
    for (final (x, y) in const <(double, double)>[
      (-4.5, -51),
      (3.5, -51),
      (0, -28),
      (0, -21),
    ]) {
      pen.dot(x, y, 1.5, const Color(0xFF33334D), dressed);
    }
    pen.fill(
      _polygon(const <double>[-1, -48, -11, -46, -1, -45.5]),
      const Color(0xFFF29452),
      dressed,
    );
    for (final side in const <double>[-1, 1]) {
      pen.stroke(
        _segment(side * 15, -28, side * 28, -39 - side * math.sin(t * 5) * 4),
        const Color(0xFF9E7A6B),
        2,
        dressed,
      );
    }
    pen.stroke(
      _cubic(const <double>[-10, -39, -4, -35, 4, -35, 10, -39]),
      _red,
      4.5,
      dressed,
    );
  },
);

// ═══ 冬至：大雪花；雪落到頭上才一點一點堆起來 ═══

const Offset _flakeCenter = Offset(170, 92);
final List<_Line> _flakeArm = <_Line>[
  _Line(_segment(0, 0, 0, -66)),
  for (final (at, reach) in const <(double, double)>[
    (24, 13),
    (42, 17),
    (56, 9),
  ])
    _Line(
      _polygon(<double>[
        -reach * 0.8, -at - reach * 0.62, 0, -at, //
        reach * 0.8, -at - reach * 0.62,
      ], close: false),
    ),
];
final _Line _flakeHeart = _Line(
  Path()..addPolygon(<Offset>[
    for (var i = 0; i < 6; i++)
      Offset.fromDirection(i * math.pi / 3 - math.pi / 2, 13),
  ], true),
);

/// 頭頂的弧線，雪堆的底。
final List<Offset> _crown = () {
  final line = _Line.through(<double>[
    for (final (x, y) in const <(double, double)>[
      (192, 312), (206, 280), (232, 248), (268, 226), (306, 215), //
      (340, 213), (374, 220), (404, 234),
    ]) ...<double>[80 + x / 5, 190 + y / 5],
  ]);
  return <Offset>[for (var i = 0; i <= 28; i++) line.at(i / 28)];
}();

/// 會落在頭上的雪：哪一刻落到、落在弧線哪裡、晃的相位、大小。
final List<(double, double, double, double)> _headFlakes = () {
  final random = math.Random(14);
  return <(double, double, double, double)>[
    for (var i = 0; i < 46; i++)
      (
        1.35 + random.nextDouble() * 2,
        // 兩個隨機數平均，中間落得多。
        0.05 + 0.9 * (random.nextDouble() + random.nextDouble()) / 2,
        random.nextDouble() * 6,
        1.6 + random.nextDouble(),
      ),
  ];
}();

double _pileHeight(double u, double t) {
  var height = 0.0;
  for (final (landing, at, _, _) in _headFlakes) {
    if (t <= landing) continue;
    height +=
        0.5 *
        _easeOut(math.min(1, (t - landing) / 0.25)) *
        math.exp(-math.pow((u - at) / 0.22, 2));
  }
  return height * math.pow(math.max(0, math.sin(u * math.pi)), 0.45);
}

void _winterSolstice(_Pen pen, double t, bool front) {
  if (!front) {
    pen.glow(_flakeCenter, 105, _snow, 0.13 * splashPhase(t, 1, 1.6));
    pen.at(
      _flakeCenter.dx,
      _flakeCenter.dy,
      angle: 0.12 * math.sin(t * 0.8) * splashPhase(t, 1.2, 2.2),
      () {
        for (var i = 0; i < 6; i++) {
          final start = 0.1 + i * 0.13;
          pen.at(0, 0, angle: i * math.pi / 3, () {
            pen.trace(
              _flakeArm[0],
              splashPhase(t, start, start + 0.35),
              width: 2.8,
            );
            for (var j = 1; j < _flakeArm.length; j++) {
              final at = start + 0.14 + j * 0.06;
              pen.trace(
                _flakeArm[j],
                splashPhase(t, at, at + 0.25),
                width: 2.2,
                tip: false,
              );
            }
          });
        }
        pen.trace(_flakeHeart, splashPhase(t, 0.7, 1.1), width: 2);
      },
    );
    pen.snowfall(t, from: 0.8, count: 60, seed: 9);
    return;
  }
  final top = <Offset>[
    for (var i = 0; i < _crown.length; i++)
      () {
        final along =
            _crown[math.min(_crown.length - 1, i + 1)] -
            _crown[math.max(0, i - 1)];
        final outward = Offset(along.dy, -along.dx) / along.distance;
        final height = _pileHeight(i / (_crown.length - 1), t);
        return _crown[i] + Offset(outward.dx * 0.55, outward.dy - 0.2) * height;
      }(),
  ];
  if (t > _headFlakes.map((flake) => flake.$1).reduce(math.min)) {
    pen.shape(
      Path()..addPolygon(<Offset>[..._crown, ...top.reversed], true),
      const Color(0xFFF2F7FF),
      width: 1.6,
      alpha: 1,
      outline: _snow,
    );
  }
  for (final (landing, u, phase, radius) in _headFlakes) {
    final f = (t - landing + 1.5) / 1.5;
    if (f <= 0 || f >= 1) continue;
    final at = top[(u * (_crown.length - 1)).floor()];
    pen.dot(
      at.dx + math.sin(f * 6 + phase) * 13 * (1 - f),
      _snowTop + (at.dy - _snowTop) * f,
      radius,
      _snow,
      0.95 * math.min(1, f * 8),
    );
  }
}

// ═══ 小寒：呵一口白霧蓋住整個畫面，再擦出笑臉 ═══

void _minorCold(_Pen pen, double t, bool front) {
  if (!front) pen.snowfall(t, from: -0.4, count: 16, seed: 41, size: 0.8);
}

void _minorColdEyes(_Pen pen, double t) {
  // 換成笑眼的時候整個畫面都在霧裡，看不到切換。
  final smiling = t >= 1.75;
  final squeeze = splashPhase(t, 0.55, 0.7) * (1 - splashPhase(t, 1, 1.15));
  for (final eye in _eyes) {
    pen.at(eye.dx, eye.dy, angle: _eyeTilt, () {
      if (smiling) {
        pen.stroke(
          _cubic(const <double>[-4.9, 2.2, -3.2, -3.9, 3.2, -3.9, 4.9, 2.2]),
          pen.accent,
          2.2,
        );
      } else {
        pen.fill(
          Path()..addOval(
            Rect.fromCenter(
              center: Offset.zero,
              width: 5.8,
              height: 7 * (1 - 0.72 * squeeze),
            ),
          ),
          pen.accent,
        );
      }
    });
  }
  if (!smiling) return;
  for (final cheek in const <Offset>[Offset(47, 84), Offset(92, 64)]) {
    pen.glow(cheek, 8, const Color(0xFFF58F99), 0.42);
  }
}

/// 霧的座標：欄寬 390，logo 那格的上緣在 y=250。
const double _fogLogoTop = 250;
final _Line _wipeLine = _Line.through(const <double>[
  130, 342, 170, 328, 208, 334, 168, 346, 126, 360, 172, 354, 216, 354, //
  172, 368, 130, 380, 174, 376, 208, 372, 182, 388, 152, 396,
]);

/// 擦過的邊緣流下來的水：位置、什麼時候開始流、流多長。
const List<(double, double, double, double)> _fogDrips =
    <(double, double, double, double)>[
      (142, 402, 2.95, 44),
      (194, 396, 3.1, 62),
      (219, 368, 3, 30),
    ];

/// 由寬到窄疊著擦，每次只多擦一點，擦痕的邊才是軟的、看不出一圈一圈。
final List<(double, double)> _wipePasses = () {
  const steps = 14;
  double left(int step) => 1 - _smooth(step / steps);
  return <(double, double)>[
    for (var i = 1; i <= steps; i++)
      (44 - 20 * i / steps, 1 - left(i) / left(i - 1)),
  ];
}();

double _dripReach(double t, double start, double length) {
  final f = splashPhase(t, start, start + 1.1);
  return length * f * (2 - f);
}

void _paintFog(MinorColdFogPainter fog, Canvas canvas, Size size) {
  final t = fog.seconds;
  final spread = splashPhase(t, 0.75, 1.75);
  if (spread <= 0) return;
  final color = Color.lerp(
    fog.background,
    fog.light ? const Color(0xFFCCDEED) : const Color(0xFFDBE6FA),
    fog.light ? 0.7 : 0.54,
  )!;
  final wiped = _smooth(splashPhase(t, 2.15, 3.05));
  canvas
    ..save()
    ..translate(size.width / 2 - 195, -_fogLogoTop)
    ..saveLayer(null, Paint());

  void puff(Offset center, double radius) => canvas.drawCircle(
    center,
    radius,
    Paint()
      ..shader = ui.Gradient.radial(
        center,
        radius,
        <Color>[color, color.withValues(alpha: 0)],
        const <double>[0.45, 1],
      ),
  );
  final mouth = Offset(172, 364 - 26 * splashPhase(t, 0.75, 1.3));
  final radius = 10 + 760 * math.pow(spread, 2.6).toDouble();
  for (var i = 0; i < 11; i++) {
    puff(
      mouth +
          Offset.fromDirection(i * 2 * math.pi / 11 + t * 0.5, radius * 0.62),
      radius * (0.62 + 0.14 * math.sin(i * 2.3)),
    );
  }
  puff(mouth, radius * 1.05);

  final settled = splashPhase(t, 1.7, 2);
  if (settled > 0) {
    // 不管螢幕多大都補滿。
    canvas.drawPaint(Paint()..color = color.withValues(alpha: 0.98 * settled));
    for (final (center, reach) in const <(Offset, double)>[
      (Offset(60, 120), 150),
      (Offset(330, 250), 170),
      (Offset(120, 560), 190),
      (Offset(320, 600), 140),
    ]) {
      paintSplashGlow(canvas, center, reach, Colors.white, 0.07 * settled);
    }
    final random = math.Random(77);
    final bead = Paint()
      ..color = Colors.white.withValues(alpha: 0.16 * settled);
    for (var i = 0; i < 150; i++) {
      canvas.drawCircle(
        Offset(
          -20 + random.nextDouble() * 430,
          -90 + random.nextDouble() * 850,
        ),
        0.7 + random.nextDouble() * 1.4,
        bead,
      );
    }
  }

  void erase(Path path, List<(double, double)> passes) {
    for (final (width, alpha) in passes) {
      canvas.drawPath(
        path,
        Paint()
          ..blendMode = BlendMode.dstOut
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = width
          ..color = Colors.black.withValues(alpha: alpha),
      );
    }
  }

  if (wiped > 0) {
    erase(_wipeLine.between(0, wiped), _wipePasses);
    for (final (x, y, start, length) in _fogDrips) {
      final reach = _dripReach(t, start, length);
      if (reach <= 0) continue;
      erase(
        _cubic(<double>[
          x, y - 8, x + 1.5, y + reach * 0.4, //
          x - 1.5, y + reach * 0.7, x, y + reach,
        ]),
        const <(double, double)>[(3.4, 0.5), (2, 1)],
      );
    }
  }
  canvas.restore();
  final pen = _Pen(canvas, accent: fog.accent, light: fog.light);
  for (final (x, y, start, length) in _fogDrips) {
    final reach = _dripReach(t, start, length);
    if (reach > 0) pen.dewdrop(x, y + reach, 2.4);
  }
  canvas.restore();

  final shown = _smooth(splashPhase(t, 2.95, 3.75));
  if (shown <= 0 || fog.label == null) return;
  final text = TextPainter(
    text: TextSpan(
      text: fog.label,
      style: fog.labelStyle.copyWith(
        // 霧的顏色跟主題色很近，往亮（淺色主題往暗）拉開才讀得到。
        color: Color.lerp(
          fog.accent,
          fog.light ? Colors.black : Colors.white,
          fog.light ? 0.25 : 0.7,
        )!.withValues(alpha: shown),
        shadows: <Shadow>[
          Shadow(
            color: Colors.black.withValues(alpha: 0.4 * shown),
            blurRadius: 2,
          ),
        ],
      ),
    ),
    textDirection: TextDirection.ltr,
    textScaler: fog.textScaler,
  )..layout();
  text.paint(
    canvas,
    Offset((size.width - text.width) / 2, size.height - text.height),
  );
  text.dispose();
}

// ═══ 大寒：雪壓紅梅 ═══

const Color _plumRed = Color(0xFFE04D5C);

void _majorCold(_Pen pen, double t, bool front) {
  if (front) {
    final f = splashPhase(t, 1.9, 3);
    if (f <= 0) return;
    pen.blossom(
      _headTop.dx - 2 + (1 - f) * 52 * math.cos(f * 6),
      _headTop.dy - 3 - 190 * (1 - f),
      11,
      angle: -0.4 + (1 - f) * 4,
      open: 1,
      color: _plumRed,
    );
    return;
  }
  // 春分那枝左右翻過來。
  pen.canvas
    ..save()
    ..translate(340, 0)
    ..scale(-1, 1);
  _drawBranch(pen, t, _blossomBranch, 4);
  final piled = _easeOut(splashPhase(t, 1.3, 3.2));
  if (piled > 0) {
    const steps = 60;
    final points = <Offset>[
      for (var i = 0; i <= steps; i++)
        _blossomBranch.first.at(0.18 + 0.74 * i / steps),
    ];
    pen.fill(
      Path()..addPolygon(<Offset>[
        for (final point in points) point.translate(0, -1),
        for (var i = steps; i >= 0; i--)
          points[i].translate(
            0,
            -1.5 -
                5.5 *
                    piled *
                    (0.55 + 0.45 * math.sin(i / steps * 23)) *
                    math.pow(math.max(0, math.sin(i / steps * math.pi)), 0.4),
          ),
      ], true),
      _snow,
      0.95,
    );
  }
  for (var i = 0; i < _blossoms.length; i++) {
    final (x, y, radius, start) = _blossoms[i];
    pen.blossom(
      x,
      y,
      radius * 0.95,
      angle: i * 1.1,
      open: _pop(splashPhase(t, start, start + 0.45)),
      color: i % 3 == 0 ? const Color(0xFFF27A80) : _plumRed,
    );
  }
  pen.canvas.restore();
  pen.snowfall(t, from: 0.8, count: 46, seed: 23);
}
