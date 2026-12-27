part of 'solar_term_splash.dart';

// ═══ 顏色 ═══
const Color _gold = Color(0xFFF7D58C);
const Color _red = Color(0xFFDB5C5C);
const Color _snow = Color(0xFFEDF2FF);
const Color _blue = Color(0xFFB3D9F7);
const Color _cream = Color(0xFFFFF2DB);
const Color _moon = Color(0xFFF7DB9E);
const Color _pink = Color(0xFFF7BDCC);
const Color _green = Color(0xFF78B885);
const Color _maple = Color(0xFFED8C5C);
const List<Color> _mapleColors = <Color>[
  _maple,
  Color(0xFFE06B57),
  Color(0xFFF2B861),
];

/// 淺色主題底下的替代色；沒列的按亮度壓深一點。
final Map<Color, Color> _onLight = <Color, Color>{
  _gold: const Color(0xFFDBA138),
  _snow: const Color(0xFFA8BFDE),
  _blue: const Color(0xFF75A8D4),
  _cream: const Color(0xFFCCAD75),
  _moon: const Color(0xFFEDC266),
  _pink: const Color(0xFFED9EB3),
};

// ═══ 常用位置 ═══
const double _water = 318;

/// 雪從畫布上方多高開始落，要落得到螢幕頂端附近。
const double _snowTop = -140;
const Offset _headTop = Offset(141, 232);
const Offset _nose = Offset(150, 256);

double _easeOut(double x) => 1 - math.pow(1 - x, 3).toDouble();
double _smooth(double x) => Curves.easeInOutSine.transform(x);

/// 彈出來：衝過頭一點再回來。
double _pop(double x) {
  if (x <= 0) return 0;
  final u = math.min(1.0, x) - 1;
  return 1 + 2.2 * u * u * u + 1.2 * u * u;
}

double _keyframes(double t, List<(double, double)> keys) {
  if (t <= keys.first.$1) return keys.first.$2;
  for (var i = 1; i < keys.length; i++) {
    final (at, value) = keys[i];
    if (t >= at) continue;
    final (from, start) = keys[i - 1];
    return start + (value - start) * _smooth((t - from) / (at - from));
  }
  return keys.last.$2;
}

/// `x, y` 接著每六個數一段貝茲曲線。
Path _cubic(List<double> v, {bool close = false}) {
  final path = Path()..moveTo(v[0], v[1]);
  for (var i = 2; i < v.length; i += 6) {
    path.cubicTo(v[i], v[i + 1], v[i + 2], v[i + 3], v[i + 4], v[i + 5]);
  }
  if (close) path.close();
  return path;
}

Path _polygon(List<double> v, {bool close = true}) {
  final path = Path()..moveTo(v[0], v[1]);
  for (var i = 2; i < v.length; i += 2) {
    path.lineTo(v[i], v[i + 1]);
  }
  if (close) path.close();
  return path;
}

Path _segment(double x0, double y0, double x1, double y1) => Path()
  ..moveTo(x0, y0)
  ..lineTo(x1, y1);

/// 那根線：量好長度，可以只畫其中一段。
class _Line {
  _Line(this.path) : _metric = path.computeMetrics().first;

  /// 平滑穿過每個點。
  factory _Line.through(List<double> v) {
    final points = <Offset>[
      for (var i = 0; i < v.length; i += 2) Offset(v[i], v[i + 1]),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final before = points[math.max(0, i - 1)];
      final after = points[math.min(points.length - 1, i + 2)];
      final leaving = points[i] + (points[i + 1] - before) / 6;
      final arriving = points[i + 1] - (after - points[i]) / 6;
      path.cubicTo(
        leaving.dx,
        leaving.dy,
        arriving.dx,
        arriving.dy,
        points[i + 1].dx,
        points[i + 1].dy,
      );
    }
    return _Line(path);
  }

  final Path path;
  final ui.PathMetric _metric;

  double get length => _metric.length;
  ui.Tangent _tangent(double f) =>
      _metric.getTangentForOffset(length * f.clamp(0.0, 1.0))!;
  Offset at(double f) => _tangent(f).position;

  /// 往前走的方向，螢幕座標的弧度。
  double angleAt(double f) => _tangent(f).vector.direction;
  Path between(double from, double to) => _metric.extractPath(
    length * from.clamp(0.0, 1.0),
    length * to.clamp(0.0, 1.0),
  );
}

/// 飄落的東西：起點、出發時間、落多久、左右晃的相位。
class _Drift {
  const _Drift(this.x, this.y, this.start, this.span, this.phase);

  static List<_Drift> scatter(
    int seed,
    int count, {
    required (double, double) x,
    required (double, double) y,
    required (double, double) start,
  }) {
    final random = math.Random(seed);
    double pick((double, double) range) =>
        range.$1 + random.nextDouble() * (range.$2 - range.$1);
    return <_Drift>[
      for (var i = 0; i < count; i++)
        _Drift(pick(x), pick(y), pick(start), pick((1.5, 2.1)), pick((0, 6))),
    ];
  }

  final double x;
  final double y;
  final double start;
  final double span;
  final double phase;
}

class _Pen {
  _Pen(this.canvas, {required this.accent, required this.light});

  final Canvas canvas;
  final Color accent;
  final bool light;

  Color tone(Color color) {
    if (!light || color == accent) return color;
    final replacement = _onLight[color];
    if (replacement != null) return replacement;
    final lightness = HSLColor.fromColor(color).lightness;
    return Color.lerp(
      color,
      Colors.black,
      0.45 * math.max(0, lightness - 0.6),
    )!;
  }

  Color _ink(Color color, double alpha) =>
      tone(color).withValues(alpha: alpha.clamp(0.0, 1.0));

  void at(
    double x,
    double y,
    VoidCallback draw, {
    double angle = 0,
    double scale = 1,
    double squash = 1,
  }) {
    if (scale == 0) return;
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(angle)
      ..scale(scale, scale * squash);
    draw();
    canvas.restore();
  }

  void fill(Path path, Color color, [double alpha = 1]) =>
      canvas.drawPath(path, Paint()..color = _ink(color, alpha));

  void stroke(Path path, Color color, double width, [double alpha = 1]) =>
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = _ink(color, alpha),
      );

  /// 填色加主題色外框。有外框就看得清楚，填色不必為淺色主題調深。
  void shape(
    Path path,
    Color color, {
    double width = 2,
    double alpha = 0.9,
    Color? outline,
  }) {
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: alpha));
    stroke(path, outline ?? accent, width);
  }

  void dot(double x, double y, double radius, Color color, [double alpha = 1]) {
    if (radius <= 0 || alpha <= 0) return;
    canvas.drawCircle(
      Offset(x, y),
      radius,
      Paint()..color = _ink(color, alpha),
    );
  }

  void glow(Offset center, double radius, Color color, double alpha) {
    if (radius <= 0 || alpha <= 0) return;
    paintSplashGlow(canvas, center, radius, tone(color), alpha);
  }

  /// 線畫到 [f]，線頭帶一點金光。
  void trace(
    _Line line,
    double f, {
    Color? color,
    double width = 3,
    double alpha = 0.95,
    bool tip = true,
  }) {
    if (f <= 0) return;
    stroke(line.between(0, f), color ?? accent, width, alpha);
    if (!tip || f >= 1) return;
    stroke(line.between(f - 28 / line.length, f), _gold, width, 0.45);
    stroke(line.between(f - 12 / line.length, f), _gold, width, 0.8);
    glow(line.at(f), 13, _gold, 0.9);
  }

  void ripple(double x, double f, Color color, [double y = _water]) {
    if (f <= 0 || f >= 1) return;
    final radius = 3 + 13 * f;
    stroke(
      Path()..addOval(
        Rect.fromCenter(
          center: Offset(x, y),
          width: radius * 2,
          height: radius * 0.6,
        ),
      ),
      color,
      1.2,
      0.65 * (1 - f),
    );
  }

  void leaf(double radius, Color color) {
    final r = radius;
    final small = r <= 12;
    shape(
      _cubic(<double>[
        0, 0, r * 0.5, -r * 0.3, r * 0.45, -r * 0.8, 0, -r * 1.2, //
        -r * 0.45, -r * 0.8, -r * 0.5, -r * 0.3, 0, 0,
      ], close: true),
      color,
      width: small ? 0.6 : 1.4,
      outline: small ? const Color(0xFF6BA870) : null,
    );
  }

  /// 往上長的一片花瓣，尖端有個小缺口。
  static Path petal(double r) => Path()
    ..moveTo(0, 0)
    ..cubicTo(-r * 0.58, -r * 0.42, -r * 0.44, -r * 1.04, -r * 0.1, -r)
    ..lineTo(0, -r * 0.86)
    ..lineTo(r * 0.1, -r)
    ..cubicTo(r * 0.44, -r * 1.04, r * 0.58, -r * 0.42, 0, 0)
    ..close();

  void blossom(
    double x,
    double y,
    double radius, {
    required double angle,
    required double open,
    required Color color,
  }) {
    if (open <= 0) return;
    final one = petal(radius);
    at(x, y, angle: angle, scale: open, () {
      for (var i = 0; i < 5; i++) {
        at(0, 0, angle: i * 2 * math.pi / 5, () => fill(one, color, 0.88));
      }
      for (var i = 0; i < 5; i++) {
        final a = i * 2 * math.pi / 5 + 0.6;
        dot(
          math.cos(a) * radius * 0.25,
          math.sin(a) * radius * 0.25,
          1.1,
          _gold,
        );
      }
    });
  }

  /// 東西飄下來，落到水面變漣漪。[draw] 在它自己的座標裡畫。
  void fall(double t, List<_Drift> drifts, void Function(double alpha) draw) {
    for (final d in drifts) {
      final f = (t - d.start) / d.span;
      if (f <= 0) continue;
      if (f >= 1) {
        ripple(
          d.x + math.sin(7 + d.phase) * 16 + 16,
          (f - 1) * d.span / 0.6,
          _gold,
        );
        continue;
      }
      at(
        d.x + math.sin(f * 7 + d.phase) * 16 + f * 16,
        d.y + (_water - d.y) * f,
        angle: math.sin(f * 8 + d.phase) * 1.3,
        squash: 0.5 + 0.5 * math.cos(f * 9 + d.phase).abs(),
        () => draw(math.min(1, f * 6)),
      );
    }
  }

  /// [roof] 回那個 x 上方擋雨的高度，沒遮就回 null。
  void rain(
    double t, {
    required double from,
    required int count,
    required int seed,
    (double, double) span = const (0, 340),
    double top = -60,
    double alpha = 0.5,
    double? Function(double x)? roof,
    bool splash = false,
  }) {
    if (t <= from) return;
    final random = math.Random(seed);
    for (var i = 0; i < count; i++) {
      final x = span.$1 + random.nextDouble() * (span.$2 - span.$1);
      final start = random.nextDouble() * 1.1;
      final time = 0.5 + random.nextDouble() * 0.13;
      final cycle = (t - from - start) / time;
      if (cycle < 0) continue;
      final f = cycle % 2;
      final cover = roof?.call(x);
      if (f >= 1) {
        if (cover == null) ripple(x, (f - 1) / 0.8, _blue);
        continue;
      }
      final y = top + (_water - top) * f;
      if (cover == null || y < cover) {
        stroke(
          _segment(x, y, x - 1, y - 10),
          _blue,
          1.2,
          alpha * math.min(1, (t - from) * 2),
        );
      } else if (splash && y < cover + 34) {
        final z = (y - cover) / 34;
        for (final side in const <double>[-1, 1]) {
          dot(
            x + side * 7 * z,
            cover - 9 * math.sin(z * math.pi),
            1.2,
            _blue,
            1 - z,
          );
        }
      }
    }
  }

  void snowfall(
    double t, {
    required double from,
    required int count,
    required int seed,
    double size = 1,
    double slow = 1,
  }) {
    final random = math.Random(seed);
    for (var i = 0; i < count; i++) {
      final x = -10 + random.nextDouble() * 360;
      final start = random.nextDouble() * 2.2;
      final span = (2 + random.nextDouble() * 1.2) * slow;
      final phase = random.nextDouble() * 6;
      final radius = (1.1 + random.nextDouble() * 1.6) * size;
      final f = (t - from - start) / span;
      if (f <= 0 || f >= 1) continue;
      dot(
        x + math.sin(f * 5 + phase) * 12,
        _snowTop + (_water - _snowTop) * f,
        radius,
        _snow,
        0.85 * math.min(1, f * 8),
      );
    }
  }

  void dewdrop(double x, double y, double radius) {
    if (radius <= 0) return;
    glow(Offset(x, y), radius * 3, _blue, 0.35);
    dot(x, y, radius, const Color(0xFFCCE8FF), 0.9);
    canvas.drawCircle(
      Offset(x - radius * 0.3, y - radius * 0.35),
      radius * 0.3,
      Paint()..color = Colors.white,
    );
  }

  /// 爪子和腳掌（900×900 的 logo 座標）。穿戴的東西要從它們底下過。
  static final Path _paws = () {
    final path = Path();
    for (final outline in const <List<double>>[
      <double>[
        268, 500, 284, 466, 312, 444, 345, 436, 374, 448, 386, 474, //
        380, 498, 354, 518, 348, 556, 330, 556, 300, 530,
      ],
      <double>[
        548, 478, 556, 440, 578, 418, 600, 412, 626, 424, 640, 454, //
        640, 500, 636, 570, 600, 560, 576, 528, 552, 500,
      ],
    ]) {
      path.addPath(
        _polygon(<double>[
          for (var i = 0; i < outline.length; i++)
            (i.isEven ? _logoOrigin.dx : _logoOrigin.dy) + outline[i] / 5,
        ]),
        Offset.zero,
      );
    }
    return path
      ..addOval(Rect.fromCircle(center: const Offset(177, 272), radius: 11.6));
  }();

  /// [tucked] 0～1：還在飛的時候在前面，落定了才塞到爪子底下。
  void underPaws(VoidCallback draw, [double tucked = 1]) {
    canvas.saveLayer(null, Paint());
    draw();
    canvas
      ..drawPath(
        _paws,
        Paint()
          ..blendMode = BlendMode.dstOut
          ..color = Colors.black.withValues(alpha: tucked),
      )
      ..restore();
  }
}
