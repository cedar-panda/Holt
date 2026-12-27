import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'heartbeat_line.dart' show ecgWaveOffset;

/// 2026-12-14 作者定案的四款背景特效（預覽與參數見
/// docs/發包單_背景特效_2026-12-14.md）：ASCII 心臟、字元心電、字元魚缸（當天取代絲綢聲波）、紅線風鈴。
/// 時鐘是 [AmbientParticleField] 給的秒數；reduce motion 時停在 0 秒那一幀。

const List<String> _monoFallback = <String>[
  'Menlo',
  'SF Mono',
  'Roboto Mono',
  'Courier New',
  'monospace',
];

/// 字元畫每幀要畫上千個字：每個（字、顏色、大小、光暈）只排版一次，之後直接重畫。
/// 顏色先量化成有限幾階，快取才不會無限長。
class _Glyphs {
  final Map<String, TextPainter> _cache = <String, TextPainter>{};
  static const int _maxEntries = 600;

  TextPainter get(String ch, Color color, double size, {Color? glow}) {
    final key =
        '$ch|${color.toARGB32()}|${size.toStringAsFixed(1)}|${glow?.toARGB32() ?? 0}';
    final hit = _cache[key];
    if (hit != null) return hit;
    if (_cache.length > _maxEntries) _cache.clear();
    final painter = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          fontFamily: 'Menlo',
          fontFamilyFallback: _monoFallback,
          fontSize: size,
          height: 1,
          color: color,
          shadows: glow == null
              ? null
              : <Shadow>[Shadow(color: glow, blurRadius: size * 0.9)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return _cache[key] = painter;
  }

  /// 以 (x, y) 為字的中心畫。
  void draw(
    Canvas canvas,
    String ch,
    double x,
    double y,
    Color color,
    double size, {
    Color? glow,
  }) {
    final p = get(ch, color, size, glow: glow);
    p.paint(canvas, Offset(x - p.width / 2, y - p.height / 2));
  }
}

/// 透明度量化到 1/16，顏色量化到 1/8 混合，讓快取命中。
Color _q(Color base, double alpha) =>
    base.withValues(alpha: ((alpha.clamp(0.0, 1.0) * 16).round() / 16));
Color _mixQ(Color a, Color b, double k) =>
    Color.lerp(a, b, ((k.clamp(0.0, 1.0) * 8).round() / 8))!;

abstract class _ClockPainter extends CustomPainter {
  _ClockPainter(this.clock) : super(repaint: clock);
  final ValueListenable<double> clock;
  double get ms => clock.value * 1000;
  @override
  bool shouldRepaint(covariant _ClockPainter old) => old.clock != clock;
}

// ─────────────────────────────────────────────────────────────
// 1. ASCII 心臟：第一版的一切，配上下半收尖的心形曲面，只左右擺
// ─────────────────────────────────────────────────────────────

class AsciiHeartWidget extends StatefulWidget {
  const AsciiHeartWidget({super.key, required this.clock});
  final ValueListenable<double> clock;

  @override
  State<AsciiHeartWidget> createState() => _AsciiHeartWidgetState();
}

class _AsciiHeartWidgetState extends State<AsciiHeartWidget> {
  /// 曲面取樣點：x, y(深度), z(上), nx, ny, nz。只在建立時算一次。
  static Float32List? _points;
  late final List<List<double>> _stars;

  static double _f(double x, double y, double z) {
    final q = x * x + 2.25 * y * y + z * z - 1;
    return q * q * q - x * x * z * z * z - .1125 * y * y * z * z * z;
  }

  /// 下半部往尖端收、再拉長一點，底才不會是圓的。
  static double _pinched(double x, double y, double z) {
    final p = 1 - .5 * pow(min(1.0, max(0.0, -z)), 1.15);
    return _f(x / p, y / p, z < 0 ? z * .9 : z);
  }

  static Float32List _sample() {
    final out = <double>[];
    for (var th = .02; th < 3.13; th += .04) {
      for (var ph = 0.0; ph < 2 * pi; ph += .04) {
        final ux = sin(th) * cos(ph), uy = sin(th) * sin(ph), uz = cos(th);
        var lo = 0.0, hi = 1.8;
        for (var k = 0; k < 26; k++) {
          final m = (lo + hi) / 2;
          if (_pinched(ux * m, uy * m, uz * m) < 0) {
            lo = m;
          } else {
            hi = m;
          }
        }
        final px = ux * lo, py = uy * lo, pz = uz * lo;
        const e = .002;
        final nx = _pinched(px + e, py, pz) - _pinched(px - e, py, pz);
        final ny = _pinched(px, py + e, pz) - _pinched(px, py - e, pz);
        final nz = _pinched(px, py, pz + e) - _pinched(px, py, pz - e);
        final nl = sqrt(nx * nx + ny * ny + nz * nz);
        final d = nl == 0 ? 1.0 : nl;
        out.addAll(<double>[px, py, pz, nx / d, ny / d, nz / d]);
      }
    }
    return Float32List.fromList(out);
  }

  @override
  void initState() {
    super.initState();
    _points ??= _sample();
    final r = Random();
    _stars = List.generate(
      70,
      (_) => <double>[r.nextDouble(), r.nextDouble(), r.nextDouble() * 2 * pi],
    );
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _AsciiHeartPainter(widget.clock, _points!, _stars),
      size: Size.infinite,
    ),
  );
}

class _AsciiHeartPainter extends _ClockPainter {
  _AsciiHeartPainter(super.clock, this.points, this.stars);
  final Float32List points;
  final List<List<double>> stars;
  final _Glyphs _g = _Glyphs();

  static const String _ramp = ' .,-~:;=!*#\$@';
  static const double _charSize = 9;
  // 第一版的配色：暗面深紅 → 亮面暖白，最亮處發橘光。固定，不跟主題。
  static const Color _starInk = Color(0xFFEDE6DD);
  static const Color _glow = Color(0xE6F2A65A);

  @override
  void paint(Canvas canvas, Size size) {
    final t = ms;
    const cs = _charSize, cw = cs * .6;
    final cols = (size.width / cw).floor(), rows = (size.height / cs).floor();
    if (cols < 4 || rows < 4) return;
    for (final s in stars) {
      final a = .12 + .12 * sin(t * .0015 + s[2]);
      _g.draw(
        canvas,
        sin(s[2] * 3) > .5 ? '+' : '.',
        s[0] * size.width,
        s[1] * size.height * .8,
        _q(_starInk, a),
        cs,
      );
    }
    // 兩拍一停（1.6 秒一輪），跟首頁心電同一個節奏。
    final ph = (t % 1600) / 1600;
    final beat =
        1 +
        .07 * exp(-pow(ph - .08, 2) / .002) +
        .05 * exp(-pow(ph - .26, 2) / .002);
    final rot = sin(t * .0005) * .8, cr = cos(rot), sr = sin(rot);
    final zbuf = Float32List(cols * rows)..fillRange(0, cols * rows, -1e9);
    final lum = Float32List(cols * rows);
    final scale = min(cols.toDouble(), rows * 1.6) / 40 * beat * 14;
    const lx = .45, ly = -.5, lz = .75;
    for (var p = 0; p < points.length; p += 6) {
      // 曲面是 z 上、y 深度；換成畫面的 x 右、y 下、z 朝向觀者。
      final x0 = points[p], y0 = -points[p + 2], z0 = -points[p + 1];
      final nx0 = points[p + 3], ny0 = -points[p + 5], nz0 = -points[p + 4];
      final x = x0 * cr + z0 * sr, z = -x0 * sr + z0 * cr;
      final nx = nx0 * cr + nz0 * sr, nz = -nx0 * sr + nz0 * cr;
      final i = (cols / 2 + x * scale).floor();
      final j = (rows * .4 + y0 * scale * .55).floor();
      if (i < 0 || j < 0 || i >= cols || j >= rows) continue;
      final k = j * cols + i;
      if (z > zbuf[k]) {
        zbuf[k] = z;
        lum[k] = max(0.0, nx * lx + ny0 * ly + nz * lz);
      }
    }
    for (var k = 0; k < zbuf.length; k++) {
      if (zbuf[k] == -1e9) continue;
      final l = ((lum[k] * 8).round() / 8).clamp(0.0, 1.0);
      final ch = _ramp[1 + (l * (_ramp.length - 2)).floor()];
      final color = Color.fromARGB(
        ((.35 + .65 * l) * 255).round(),
        (224 + 31 * l).round(),
        (82 + 138 * l * l).round(),
        (95 + 95 * l * l).round(),
      );
      _g.draw(
        canvas,
        ch,
        (k % cols) * cw + cw / 2,
        (k ~/ cols) * cs + cs / 2,
        color,
        cs,
        glow: l > .75 ? _glow : null,
      );
    }
  }
}

// ─────────────────────────────────────────────────────────────
// 2. 字元心電：首頁心電波形用字元掃過去，尾巴散成星點
// ─────────────────────────────────────────────────────────────

class AsciiEcgWidget extends StatelessWidget {
  const AsciiEcgWidget({super.key, required this.clock});
  final ValueListenable<double> clock;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _AsciiEcgPainter(clock), size: Size.infinite),
  );
}

class _AsciiEcgPainter extends _ClockPainter {
  _AsciiEcgPainter(super.clock);
  final _Glyphs _g = _Glyphs();
  final Random _r = Random(7);
  static const double _cs = 10;

  @override
  void paint(Canvas canvas, Size size) {
    final t = ms;
    const cw = _cs * .6;
    final cols = (size.width / cw).floor(), rows = (size.height / _cs).floor();
    final a0 = YanciTheme.starColor, a1 = YanciTheme.starGlow;
    final head = ((t * .00018) % 1.3) - .15;
    final mid = rows * .34, amp = rows * .12;
    for (var i = 0; i < cols; i++) {
      final u = i / cols, dist = head - u;
      if (dist < 0 || dist > .9) continue;
      final a = pow(1 - dist / .9, 2).toDouble();
      // ecgWaveOffset 主峰是 -50；換算成畫面上 4 倍振幅。
      final w = ecgWaveOffset((u * 2.2) % 1) / 50;
      final w2 = ecgWaveOffset((u * 2.2 + .01) % 1) / 50;
      final y = mid + w * amp * 2;
      final j = y.round();
      final steep = (w2 - w).abs() > .02;
      final color = _q(_mixQ(a0, a1, a), a);
      final glow = a > .85 ? a0 : null;
      final x = i * cw + cw / 2;
      final ch = steep
          ? '|'
          : a > .6
          ? '*'
          : a > .3
          ? '+'
          : '·';
      _g.draw(canvas, ch, x, j * _cs, color, _cs, glow: glow);
      if (steep) {
        final dir = (mid - y).sign;
        for (var k = 1; k < 3; k++) {
          _g.draw(canvas, '|', x, (j + k * dir) * _cs, color, _cs);
        }
      }
      if (a < .35 && _r.nextDouble() < .08) {
        final dy = ((_r.nextDouble() - .5) * 6).round();
        _g.draw(canvas, '·', x, (j + dy) * _cs, _q(a1, a * .8), _cs);
      }
    }
  }
}

// ─────────────────────────────────────────────────────────────
// 3. 字元魚缸：手機螢幕就是缸，不畫邊框。流沙、珊瑚、水草、氣泡、魚；點哪裡都撒魚糧
// ─────────────────────────────────────────────────────────────

/// 魚缸座標以「格」為單位，但魚、氣泡、水草、魚糧都畫在小數位置，才會滑著走。
const double _tankFont = 13;
const double _tankCellW = _tankFont * .62;
const double _tankCellH = _tankFont * 1.2;

/// 魚缸每樣東西的墨色。[fish] 每條魚照自己的 tone 挑一個。
class _TankInks {
  const _TankInks({
    required this.fish,
    required this.sand,
    required this.coralA,
    required this.coralB,
    required this.kelp,
    required this.shell,
    required this.bubble,
    required this.food,
    required this.dust,
    this.strength = 1,
  });

  factory _TankInks.theme() {
    final a0 = YanciTheme.starColor, a1 = YanciTheme.starGlow;
    final coral = _mixQ(a0, a1, .75);
    return _TankInks(
      fish: <Color>[for (var i = 0; i <= 8; i++) Color.lerp(a0, a1, i / 8)!],
      sand: _mixQ(a0, a1, .5),
      coralA: coral,
      coralB: coral,
      kelp: _mixQ(a0, a1, .25),
      shell: a1,
      bubble: a1,
      food: a1,
      dust: a0,
    );
  }

  /// 彩色：深色主題用亮色、淺色主題用深一階的同一組顏色，兩邊都看得清楚。
  static const _TankInks colorDark = _TankInks(
    fish: <Color>[
      Color(0xFFFF8A65),
      Color(0xFFFFC857),
      Color(0xFFFF8FB8),
      Color(0xFF6EC8F2),
      Color(0xFF7FE0B0),
      Color(0xFFB79CF5),
    ],
    sand: Color(0xFFE3C692),
    coralA: Color(0xFFFF7F8E),
    coralB: Color(0xFFFFA96B),
    kelp: Color(0xFF6CCB8B),
    shell: Color(0xFFFFE0C2),
    bubble: Color(0xFFA9DEF7),
    food: Color(0xFFFFD27A),
    dust: Color(0xFFA9C6DA),
    strength: 1.5,
  );
  static const _TankInks colorLight = _TankInks(
    fish: <Color>[
      Color(0xFFC4452A),
      Color(0xFF99630A),
      Color(0xFFC23670),
      Color(0xFF1C6CA8),
      Color(0xFF1B7757),
      Color(0xFF714ABF),
    ],
    sand: Color(0xFF8C6A35),
    coralA: Color(0xFFC23B52),
    coralB: Color(0xFFB2561D),
    kelp: Color(0xFF2B7A45),
    shell: Color(0xFFA0552F),
    bubble: Color(0xFF2C769E),
    food: Color(0xFF94570A),
    dust: Color(0xFF4F7288),
    strength: 1.5,
  );

  final List<Color> fish;
  final Color sand, coralA, coralB, kelp, shell, bubble, food, dust;

  /// 景物不透明度的倍率：彩色要濃一點才看得出是什麼顏色。
  final double strength;

  /// 景物的墨；魚和魚糧不走這裡，它們本來就是最實的。
  Color scenery(Color color, double alpha) => _q(color, alpha * strength);
}

class AquariumWidget extends StatefulWidget {
  const AquariumWidget({
    super.key,
    required this.clock,
    required this.fishCount,
    required this.colorful,
  });
  final ValueListenable<double> clock;
  final int fishCount;

  /// false = 跟主題色，true = 彩色。
  final bool colorful;

  @override
  State<AquariumWidget> createState() => _AquariumWidgetState();
}

class _AquariumWidgetState extends State<AquariumWidget> {
  /// 按下到放開移動不超過這麼多、時間不超過這麼久才算「點」：滑聊天不會撒飼料。
  static const double _tapSlop = 10;
  static const Duration _tapTimeout = Duration(milliseconds: 300);

  late final _Tank _tank = _Tank(widget.fishCount);
  final Stopwatch _downTime = Stopwatch();
  int? _pointer;
  Offset _downAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    // 背景包在 IgnorePointer 裡，前景的列表與按鈕也會先接走點擊。
    // 全域路由只旁聽、不參與手勢競爭：點哪裡都撒得到，原本的操作照常。
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _pointer = event.pointer;
      _downAt = event.position;
      _downTime
        ..reset()
        ..start();
      return;
    }
    if (event is! PointerUpEvent || event.pointer != _pointer) return;
    _pointer = null;
    if ((event.position - _downAt).distance > _tapSlop ||
        _downTime.elapsed > _tapTimeout) {
      return;
    }
    // 上面蓋著別的頁面（通話、設定）時不撒。
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final local = box.globalToLocal(event.position);
    if (!(Offset.zero & box.size).contains(local)) return;
    _tank.drop(local.dx / _tankCellW, local.dy / _tankCellH);
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: CustomPaint(
        painter: _AquariumPainter(
          widget.clock,
          _tank,
          !widget.colorful
              ? _TankInks.theme()
              : YanciTheme.isDark
              ? _TankInks.colorDark
              : _TankInks.colorLight,
        ),
        size: Size.infinite,
      ),
    ),
  );
}

class _Fish {
  _Fish(
    Random r, {
    required this.small,
    required this.tone,
    required this.dir,
    required this.y,
  }) : face = dir.toDouble(),
       goalY = y,
       cruise = (small ? 5.0 : 3.2) + r.nextDouble() * 2.5,
       phase = r.nextDouble() * 2 * pi,
       wander = 2 + r.nextDouble() * 4;

  final bool small;
  final double cruise, phase, tone;

  /// 身體中心（格）。
  double x = 0, y;

  /// 想去的深度；沒飼料時隔幾秒換一次。
  double goalY, wander;

  /// 要往哪邊；[face] 慢慢跟過去，中間經過 0，看起來就是在轉身。
  int dir;
  double face;
  double speed = 0;

  /// 擺尾的相位：游得越快擺得越快。
  double swim = 0;

  /// 剛吃到，瞇眼的剩餘秒數。
  double joy = 0;

  /// 這條魚認領的那顆飼料。
  _Pellet? meal;

  String get sprite =>
      small ? (face >= 0 ? '><>' : '<><') : (face >= 0 ? '><(((º>' : '<º)))><');
  double get half => (small ? 3 : 7) / 2;

  bool covers(double cx, double cy) =>
      (cx - x).abs() < half * face.abs() + .3 && (cy - y).abs() < .75;
}

class _Pellet {
  _Pellet(this.x, this.y, this.phase);
  double x, y;
  final double phase;

  /// 沉到沙上後躺了幾秒。
  double rest = 0;
}

class _Bubble {
  _Bubble(this.x, this.y, this.phase);
  final double x, phase;
  double y;
  double age = 0;
}

/// 一叢會慢慢變樣的珊瑚：在幾個樣子之間，一次只換一個字。
class _Coral {
  _Coral(this.shapes, this.left, this.top, Random r)
    : _shape = r.nextInt(shapes.length),
      _wait = 3 + r.nextDouble() * 5 {
    cells = shapes[_shape].join().split('');
  }

  /// 每個樣子都是同樣大小的字元格，才能一格一格對著換。
  final List<List<String>> shapes;
  final double left, top;
  late final List<String> cells;
  int _shape;
  double _wait;

  /// 正在換的那一格：前半段舊字淡出，後半段新字淡入。
  int? _changing;
  String _next = ' ';
  double _progress = 0;

  static const double _changeSeconds = 1.6;
  static const int width = 7;

  double alphaAt(int i) => i == _changing ? (_progress * 2 - 1).abs() : 1;

  void step(double dt, Random r) {
    final i = _changing;
    if (i != null) {
      _progress += dt / _changeSeconds;
      if (_progress >= .5) cells[i] = _next;
      if (_progress >= 1) _changing = null;
      return;
    }
    _wait -= dt;
    if (_wait > 0) return;
    final target = shapes[_shape].join();
    final pending = <int>[
      for (var i = 0; i < cells.length; i++)
        if (cells[i] != target[i]) i,
    ];
    if (pending.isEmpty) {
      // 長成了就停一陣子，再慢慢往下一個樣子變。
      _shape = (_shape + 1 + r.nextInt(shapes.length - 1)) % shapes.length;
      _wait = 12 + r.nextDouble() * 18;
      return;
    }
    _changing = pending[r.nextInt(pending.length)];
    _next = target[_changing!];
    _progress = 0;
    _wait = 1 + r.nextDouble() * 2.5;
  }
}

/// 一株水草：一節一節長高，也會一節一節縮回去。
class _Kelp {
  _Kelp(this.x, this.maxHeight, Random r)
    : goal = _minHeight + r.nextInt(maxHeight - _minHeight + 1) {
    height = goal.toDouble();
    wait = 4 + r.nextDouble() * 10;
  }
  static const int _minHeight = 3;
  final double x;
  final int maxHeight;
  int goal;

  /// 小數部分就是最上面那一節的濃淡。
  late double height;
  late double wait;

  void step(double dt, Random r) {
    height += (goal - height).clamp(-.4 * dt, .4 * dt);
    wait -= dt;
    if (wait > 0) return;
    wait = 6 + r.nextDouble() * 12;
    goal = (goal + (r.nextBool() ? 1 : -1)).clamp(_minHeight, maxHeight);
  }
}

class _Tank {
  _Tank(this.fishCount);
  final int fishCount;
  final Random r = Random();

  static const int _pelletsPerTap = 3;
  static const int _maxPellets = 30;
  static const double _pelletRestSeconds = 10;
  static const int _sandRows = 3;
  static const List<List<String>> _branchCoral = <List<String>>[
    <String>[r'  , ,  ', r' \(|)/ ', r'  \|/  ', r'   |   '],
    <String>[r' , . , ', r' (\|/) ', r'  )|(  ', r'   |   '],
    <String>[r' \ , / ', r'  \|/, ', r" '-|-' ", r'   |   '],
    <String>[r'   .   ', r'  \|/  ', r'  (|)  ', r'   |   '],
  ];
  static const List<List<String>> _tubeCoral = <List<String>>[
    <String>[r' _  _  ', r'( )( ) ', r' \\//  ', r'  ||   '],
    <String>[r'  __   ', r'( .. ) ', r' \\//  ', r'  ||   '],
    <String>[r' o  o  ', r'(_)(_) ', r' \\//  ', r'  ||   '],
    <String>[r' .oOo. ', r'( )( ) ', r' (())  ', r'  ||   '],
  ];
  static const String _sandChars = '~.,·:.';

  double cols = 0, rows = 0;
  double _last = -1;

  /// 每條新魚的顏色往前跳一個黃金比例：同時在畫面上的魚幾乎不會撞色。
  static const double _toneStep = .618;
  late double _tone = r.nextDouble();
  final List<_Fish> fish = <_Fish>[];

  /// 每個空位再過幾秒會有魚游進來。
  final List<double> _arrivals = <double>[];
  final List<_Pellet> food = <_Pellet>[];
  final List<_Bubble> bubbles = <_Bubble>[];
  final List<_Kelp> kelp = <_Kelp>[];

  /// 先枝狀、後管狀，顏色照這個順序。
  List<_Coral> corals = const <_Coral>[];
  final List<({double x, double y, double phase})> dust =
      <({double x, double y, double phase})>[];

  /// 不動的景：只在換尺寸時擺一次。
  final List<(double, double, String)> sand = <(double, double, String)>[];
  final List<(double, double, String)> shells = <(double, double, String)>[];

  /// 沙面的高度；水在它上面。沙子貼著螢幕底。
  double get sandTop => rows - _sandRows;

  void resize(Size size) {
    final c = size.width / _tankCellW, rw = size.height / _tankCellH;
    if (c == cols && rw == rows) return;
    cols = c;
    rows = rw;

    corals = <_Coral>[
      for (final (shapes, at) in [(_branchCoral, .2), (_tubeCoral, .66)])
        _Coral(shapes, cols * at, sandTop - shapes.first.length, r),
    ];

    kelp.clear();
    final plants = max(2, cols ~/ 7);
    final tallest = (sandTop / 4).floor().clamp(4, 10);
    for (var i = 0; i < plants; i++) {
      final x = (i + .5) / plants * cols + r.nextDouble() * 2 - 1;
      // 珊瑚前面不長草，字疊在一起會糊。
      if (corals.any((c) => x > c.left - 2 && x < c.left + _Coral.width + 1)) {
        continue;
      }
      kelp.add(_Kelp(x, tallest, r));
    }

    shells.clear();
    for (var i = 0; i < max(2, cols ~/ 12); i++) {
      shells.add((
        r.nextInt(cols.floor()) + .5,
        sandTop + r.nextInt(2) + .5,
        r.nextDouble() < .6 ? '@' : '☆',
      ));
    }
    sand.clear();
    for (var row = 0; row < _sandRows; row++) {
      for (var c = 0; c < cols; c++) {
        final x = c + .5, y = sandTop + row + .5;
        if (shells.any((s) => s.$1 == x && s.$2 == y)) continue;
        sand.add((x, y, _sandChars[r.nextInt(_sandChars.length)]));
      }
    }
    dust
      ..clear()
      ..addAll(
        List.generate(
          (cols * rows * .012).round(),
          (_) => (
            x: r.nextDouble() * cols,
            y: r.nextDouble() * (sandTop - 1),
            phase: r.nextDouble() * 2 * pi,
          ),
        ),
      );

    // 換尺寸（轉向、分割畫面）就重新放魚，一條一條游進來。
    fish.clear();
    food.clear();
    bubbles.clear();
    _arrivals
      ..clear()
      ..addAll(List.generate(fishCount, (i) => i * .9 + r.nextDouble()));
  }

  void drop(double x, double y) {
    if (cols == 0) return;
    for (var i = 0; i < _pelletsPerTap; i++) {
      food.add(
        _Pellet(
          (x + (r.nextDouble() - .5) * 6).clamp(1.0, cols - 1),
          (y - r.nextDouble() * 1.5).clamp(1.0, sandTop - .5),
          r.nextDouble() * 2 * pi,
        ),
      );
    }
    if (food.length > _maxPellets) {
      food.removeRange(0, food.length - _maxPellets);
    }
  }

  void _spawn() {
    _tone = (_tone + _toneStep) % 1;
    final dir = r.nextBool() ? 1 : -1;
    final f = _Fish(
      r,
      small: r.nextDouble() < .35,
      tone: _tone,
      dir: dir,
      y: 2 + r.nextDouble() * (sandTop - 4),
    );
    f.x = dir == 1 ? -f.half : cols + f.half;
    fish.add(f);
  }

  /// 最近的一顆還沒被別條魚認走的飼料：一條一顆，不會全擠去同一個點。
  _Pellet? _claim(_Fish f) {
    _Pellet? best;
    var bestD = double.infinity;
    for (final p in food) {
      final d = (p.x - f.x).abs() + (p.y - f.y).abs() * 2;
      if (d < bestD && !fish.any((o) => identical(o.meal, p))) {
        bestD = d;
        best = p;
      }
    }
    return best;
  }

  /// 回傳 false 表示游出畫面了。
  bool _swim(_Fish f, double t, double dt) {
    f.joy = max(0, f.joy - dt);
    if (!food.contains(f.meal)) f.meal = _claim(f);
    final meal = f.meal;

    double want;
    if (meal == null) {
      // 滑一段、慢一段，偶爾換個深度。
      want = f.cruise * (.8 + .35 * sin(t * .9 + f.phase));
      f.wander -= dt;
      if (f.wander <= 0) {
        f.wander = 3 + r.nextDouble() * 5;
        f.goalY = (f.y + (r.nextDouble() - .5) * 8).clamp(2.0, sandTop - 2);
      }
    } else {
      final dx = meal.x - f.x;
      // 飼料在身體範圍內就不急著轉身，不然會在它上面左右抽動。
      if (dx.abs() > f.half + .6 || (dx * f.dir < 0 && dx.abs() > 1)) {
        f.dir = dx > 0 ? 1 : -1;
      }
      // 越近越慢；嘴超過頭了就退一點。
      final gap = (meal.x - (f.x + f.dir * f.half)) * f.dir;
      want = f.cruise * (gap * .55).clamp(-.35, 1.9);
      f.goalY = meal.y;
    }

    f.face += (f.dir - f.face).clamp(-5 * dt, 5 * dt);
    f.speed += (want * f.face - f.speed) * min(1, dt * (meal == null ? 2 : 5));
    f.x += f.speed * dt;
    f.y +=
        ((f.goalY - f.y) * 1.6).clamp(-1.0, 1.0) *
        (meal == null ? .8 : 3.2) *
        dt;
    f.swim += dt * (3.5 + f.speed.abs() * 1.1);

    if (meal != null) {
      final mouth = f.x + f.dir * f.half;
      if ((meal.x - mouth).abs() < .9 && (meal.y - f.y).abs() < .8) {
        food.remove(meal);
        f.meal = null;
        f.joy = 1.1;
        bubbles.add(_Bubble(mouth, f.y - 1, r.nextDouble() * 2 * pi));
      }
      return true;
    }
    return f.dir == 1 ? f.x - f.half < cols + 1 : f.x + f.half > -1;
  }

  void step(double t) {
    final dt = _last < 0 ? 0.0 : (t - _last).clamp(0.0, .1);
    _last = t;
    if (dt == 0) return;

    for (var i = _arrivals.length - 1; i >= 0; i--) {
      _arrivals[i] -= dt;
      if (_arrivals[i] <= 0) {
        _arrivals.removeAt(i);
        _spawn();
      }
    }

    for (var i = fish.length - 1; i >= 0; i--) {
      if (!_swim(fish[i], t, dt)) {
        fish.removeAt(i);
        _arrivals.add(2 + r.nextDouble() * 5);
      }
    }

    for (final c in corals) {
      c.step(dt, r);
    }
    for (final k in kelp) {
      k.step(dt, r);
    }

    for (var i = food.length - 1; i >= 0; i--) {
      final p = food[i];
      if (p.y < sandTop - .5) {
        p.y += 1.4 * dt;
        p.x += sin(t * 3 + p.phase) * .9 * dt;
      } else {
        p.rest += dt;
        if (p.rest > _pelletRestSeconds) food.removeAt(i);
      }
    }

    if (kelp.isNotEmpty && r.nextDouble() < dt * .35 * kelp.length) {
      final k = kelp[r.nextInt(kelp.length)];
      bubbles.add(
        _Bubble(k.x, sandTop - k.height - 1, r.nextDouble() * 2 * pi),
      );
    }
    for (final b in bubbles) {
      b.y -= (3 + min(b.age, 2) * 2) * dt;
      b.age += dt;
    }
    bubbles.removeWhere((b) => b.y < -1);
  }
}

class _AquariumPainter extends _ClockPainter {
  _AquariumPainter(super.clock, this.tank, this.inks);
  final _Tank tank;
  final _TankInks inks;
  final _Glyphs _g = _Glyphs();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < _tankCellW * 16 || size.height < _tankCellH * 12) return;
    final t = clock.value;
    tank
      ..resize(size)
      ..step(t);
    final sandTop = tank.sandTop;

    /// (x, y) 是字中心，單位是格。
    void put(double x, double y, String ch, Color ink, {Color? glow}) =>
        _g.draw(
          canvas,
          ch,
          x * _tankCellW,
          y * _tankCellH,
          ink,
          _tankFont,
          glow: glow,
        );

    /// 魚身後面的字不畫：字沒有底色，疊在一起兩邊都看不清。
    void behind(double x, double y, String ch, Color ink) {
      if (!tank.fish.any((f) => f.covers(x, y))) put(x, y, ch, ink);
    }

    // 沙子留在原地，一道光慢慢掃過去
    for (final (x, y, ch) in tank.sand) {
      final shine = max(0.0, sin(x * .22 - t * .7 + y));
      put(x, y, ch, inks.scenery(inks.sand, .22 + .16 * shine));
    }
    final shellInk = inks.scenery(inks.shell, .5);
    for (final (x, y, ch) in tank.shells) {
      put(x, y, ch, shellInk);
    }
    for (final (coral, color) in [
      (tank.corals[0], inks.coralA),
      (tank.corals[1], inks.coralB),
    ]) {
      for (final (i, ch) in coral.cells.indexed) {
        if (ch == ' ') continue;
        behind(
          coral.left + i % _Coral.width,
          coral.top + i ~/ _Coral.width + .5,
          ch,
          inks.scenery(color, .5 * coral.alphaAt(i)),
        );
      }
    }

    // 水中微粒：慢慢飄、慢慢明滅
    for (final d in tank.dust) {
      final glint = .5 + .5 * sin(t * 1.1 + d.phase);
      behind(
        (d.x + t * .25) % tank.cols,
        d.y + sin(t * .5 + d.phase) * .5,
        '·',
        inks.scenery(inks.dust, .1 + .2 * glint),
      );
    }

    // 水草：根不動，越往上彎得越多
    for (final (i, k) in tank.kelp.indexed) {
      for (var j = 0; j < k.height; j++) {
        final sway = sin(t * 1.3 + i * 1.3 - j * .45);
        behind(
          k.x + sway * j * .17,
          sandTop - .5 - j,
          sway > .35 ? ')' : (sway < -.35 ? '(' : '|'),
          inks.scenery(
            inks.kelp,
            (.35 + .25 * j / k.height) * min(1, k.height - j),
          ),
        );
      }
    }

    // 氣泡：越往上越大
    final bubbleInk = inks.scenery(inks.bubble, .45);
    for (final b in tank.bubbles) {
      put(
        b.x + sin(b.age * 2.4 + b.phase) * .6,
        b.y,
        b.age < .6 ? '.' : (b.age < 1.8 ? 'o' : 'O'),
        bubbleInk,
      );
    }

    final foodGlow = _q(inks.food, .9);
    for (final p in tank.food) {
      final fade = p.rest > 7 ? 1 - (p.rest - 7) / 3 : 1.0;
      put(p.x, p.y, '•', _q(inks.food, .9 * fade), glow: foodGlow);
    }

    // 魚：身長不變，一道波從頭傳到尾，尾巴甩得最大
    for (final f in tank.fish) {
      final happy = f.joy > 0;
      final body = happy ? f.sprite.replaceFirst('º', '^') : f.sprite;
      final n = body.length;
      // 轉身時字距收窄；留一點寬度，正面看也還是一條魚。
      final width = max(.12, f.face.abs());
      final bob = sin(t * 1.7 + f.phase) * .18;
      final ink = _q(
        inks.fish[(f.tone * inks.fish.length).floor()],
        happy ? 1 : .82,
      );
      for (var i = 0; i < n; i++) {
        final fromHead = (f.face >= 0 ? n - 1 - i : i) / (n - 1);
        final wave =
            sin(f.swim - fromHead * 2.8) *
            pow(fromHead, 1.4) *
            (f.small ? .16 : .3);
        put(f.x + (i - (n - 1) / 2) * width, f.y + bob + wave, body[i], ink);
      }
    }
  }
}

// ─────────────────────────────────────────────────────────────
// 4. 紅線與風鈴：幾條紅線 ±10° 自然下垂地橫過去，掛著圓頂風鈴
// ─────────────────────────────────────────────────────────────

class ThreadChimeWidget extends StatefulWidget {
  const ThreadChimeWidget({super.key, required this.clock});
  final ValueListenable<double> clock;

  @override
  State<ThreadChimeWidget> createState() => _ThreadChimeWidgetState();
}

class _Thread {
  _Thread(Random r)
    : y = .12 + r.nextDouble() * .42,
      angle = (r.nextDouble() * 2 - 1) * 10 * pi / 180,
      sag = .02 + r.nextDouble() * .06,
      phase = r.nextDouble() * 2 * pi;
  final double y, angle, sag, phase;
}

class _Chime {
  _Chime(Random r, this.thread)
    : u = .12 + r.nextDouble() * .76,
      cord = 3 + r.nextInt(4),
      glass = r.nextDouble() < .45,
      phase = r.nextDouble() * 2 * pi;
  final int thread;
  final double u;
  final int cord;
  final bool glass;
  final double phase;
}

class _ThreadChimeWidgetState extends State<ThreadChimeWidget> {
  late final List<_Thread> _threads;
  late final List<_Chime> _chimes;

  @override
  void initState() {
    super.initState();
    final r = Random();
    _threads = List.generate(5, (_) => _Thread(r));
    _chimes = <_Chime>[
      for (var i = 0; i < _threads.length; i++)
        ...List.generate(1 + r.nextInt(3), (_) => _Chime(r, i)),
    ];
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _ThreadChimePainter(widget.clock, _threads, _chimes),
      size: Size.infinite,
    ),
  );
}

class _ThreadChimePainter extends _ClockPainter {
  _ThreadChimePainter(super.clock, this.threads, this.chimes);
  final List<_Thread> threads;
  final List<_Chime> chimes;
  final _Glyphs _g = _Glyphs();
  static const double _cs = 10;
  static const Color _glassInk = Color(0xFFEDE6DD);

  Offset _at(_Thread th, double u, Size s, double t) {
    final x0 = -.05 * s.width, len = 1.1 * s.width;
    final x = x0 + u * len;
    var y = th.y * s.height + tan(th.angle) * (u - .5) * len;
    y +=
        sin(u * pi) * th.sag * s.height * (1 + .15 * sin(t * .0007 + th.phase));
    return Offset(x, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = ms;
    const cs = _cs, cw = cs * .6;
    final red = YanciTheme.redThread;
    final accent = YanciTheme.starColor, light = YanciTheme.starGlow;
    final wind = sin(t * .0004) * .5 + sin(t * .0011) * .25;
    final threadInk = _q(red, .75);

    for (final th in threads) {
      var prev = _at(th, 0, size, t);
      for (var u = .004; u <= 1; u += .004) {
        final p = _at(th, u, size, t);
        final d = p - prev;
        if (d.distance < cw * .9) continue;
        final sl = atan2(d.dy, d.dx), a = sl.abs();
        final ch = a < .35 || a > 2.79
            ? '-'
            : a > 1.2 && a < 1.94
            ? '|'
            : (sl > 0) == (a < pi / 2)
            ? '\\'
            : '/';
        _g.draw(canvas, ch, p.dx, p.dy, threadInk, cs);
        prev = p;
      }
    }

    for (final c in chimes) {
      final anchor = _at(threads[c.thread], c.u, size, t);
      final sw = sin(t * .0018 + c.phase) * .12 + wind * .25;
      final ink = c.glass ? _glassInk : accent;
      for (var k = 1; k <= c.cord; k++) {
        _g.draw(
          canvas,
          ':',
          anchor.dx + sin(sw) * k * cs * .8,
          anchor.dy + cos(sw) * k * cs * .8,
          _q(red, .45),
          cs,
        );
      }
      final bell = anchor + Offset(sin(sw), cos(sw)) * ((c.cord + 1) * cs * .8);
      canvas.save();
      canvas.translate(bell.dx, bell.dy);
      canvas.rotate(-sw);
      // 圓頂風鈴：主題色的實心發光，透明的只留輪廓。
      if (c.glass) {
        final glassInk = _q(ink, .35);
        _g.draw(canvas, '.-.', 0, 0, glassInk, cs);
        _g.draw(canvas, '(   )', 0, cs * .85, glassInk, cs);
        _g.draw(canvas, "'-'", 0, cs * 1.6, glassInk, cs);
        if (sin(t * .002 + c.phase * 3) > .96) {
          _g.draw(canvas, '*', -cw * 1.1, cs * .6, _q(Colors.white, .85), cs);
        }
      } else {
        final solid = _q(ink, .9);
        _g.draw(canvas, '.-.', 0, 0, solid, cs, glow: ink);
        _g.draw(canvas, '(@@@)', 0, cs * .85, solid, cs, glow: ink);
        _g.draw(canvas, "'-'", 0, cs * 1.6, solid, cs, glow: ink);
      }
      _g.draw(canvas, '.', 0, cs * 2.2, _q(ink, c.glass ? .4 : .7), cs);
      // 短冊比鈴本身晃得大。
      var sx = 0.0, sy = cs * 2.6;
      for (var k = 0; k < 5; k++) {
        final fl =
            sin(t * .004 + c.phase + k * .7) * .25 * (k + 1) / 5 +
            wind * .3 * (k + 1) / 5;
        sx += sin(fl) * cs * .55;
        sy += cos(fl) * cs * .55;
        final stripInk = c.glass ? _glassInk : Color.lerp(accent, light, .5)!;
        _g.draw(
          canvas,
          k == 4 ? '~' : '|',
          sx,
          sy,
          _q(stripInk, (c.glass ? .3 : .75) * (1 - k * .1)),
          cs,
        );
      }
      canvas.restore();
    }
  }
}
