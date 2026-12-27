import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/lunar_festival.dart';
import '../services/solar_term.dart';
import 'splash_effects.dart';

part 'solar_term_pen.dart';
part 'solar_term_spring.dart';
part 'solar_term_summer.dart';
part 'solar_term_autumn.dart';
part 'solar_term_winter.dart';
part 'solar_term_lunar.dart';

/// 開屏要知道的：演多久、水獺怎麼動、哪些東西由畫面自己畫。
extension SolarTermScene on SolarTerm {
  /// 這個節氣從開始到退場要演幾秒。
  double get sceneSeconds => this == SolarTerm.minorCold ? 4.2 : 3.5;

  /// 眼睛由畫面自己畫的節氣，logo 原本那兩點要挖掉。
  bool get drawsEyes =>
      this == SolarTerm.awakening || this == SolarTerm.minorCold;

  /// 節氣名畫在霧上，版面裡原本那行只佔位。
  bool get drawsLabel => this == SolarTerm.minorCold;

  /// 水獺被點到、嚇到時上下動多少（往下為正）。
  double otterDip(double t) => switch (this) {
    SolarTerm.awakening =>
      2.4 * (1 - math.min(1, _keyframes(t, _sleepyLids))) -
          7 * math.sin(splashPhase(t, 2.34, 2.7) * math.pi),
    SolarTerm.startOfSummer => _bob(t, 2.5, 2.5, 5, 14),
    SolarTerm.grainInEar => _bob(t, 2.66, 1.6, 4, 12),
    SolarTerm.startOfAutumn => _bob(t, 3, 2.5, 5, 13),
    SolarTerm.startOfWinter => _bob(t, 1.7, 2, 5, 12),
    SolarTerm.minorSnow => _bob(t, 2.6, 2, 6, 15),
    SolarTerm.minorCold =>
      _bob(t, 3.05, 1.6, 4, 13) -
          3 * math.sin(splashPhase(t, 0.3, 0.72) * math.pi),
    _ => 0,
  };
}

double _bob(double t, double at, double height, double damping, double speed) =>
    t <= at
    ? 0
    : height * math.exp(-damping * (t - at)) * math.sin(speed * (t - at));

typedef _TermScene = void Function(_Pen pen, double t, bool front);

_TermScene _sceneOf(SolarTerm term) => switch (term) {
  SolarTerm.startOfSpring => _startOfSpring,
  SolarTerm.rainWater => _rainWater,
  SolarTerm.awakening => _awakening,
  SolarTerm.springEquinox => _springEquinox,
  SolarTerm.clearBright => _clearBright,
  SolarTerm.grainRain => _grainRain,
  SolarTerm.startOfSummer => _startOfSummer,
  SolarTerm.grainBuds => _grainBuds,
  SolarTerm.grainInEar => _grainInEar,
  SolarTerm.summerSolstice => _summerSolstice,
  SolarTerm.minorHeat => _minorHeat,
  SolarTerm.majorHeat => _majorHeat,
  SolarTerm.startOfAutumn => _startOfAutumn,
  SolarTerm.endOfHeat => _endOfHeat,
  SolarTerm.whiteDew => _whiteDew,
  SolarTerm.autumnEquinox => _autumnEquinox,
  SolarTerm.coldDew => _coldDew,
  SolarTerm.frostDescent => _frostDescent,
  SolarTerm.startOfWinter => _startOfWinter,
  SolarTerm.minorSnow => _minorSnow,
  SolarTerm.majorSnow => _majorSnow,
  SolarTerm.winterSolstice => _winterSolstice,
  SolarTerm.minorCold => _minorCold,
  SolarTerm.majorCold => _majorCold,
};

/// 節氣畫面。[front] 為 false 畫在水獺背後（[splashSceneSize]），
/// true 畫在 180×180 的 logo 上；兩層用同一套背景座標。
class SolarTermPainter extends CustomPainter {
  const SolarTermPainter({
    required this.term,
    required this.seconds,
    required this.front,
    required this.accent,
    required this.light,
  });

  final SolarTerm term;
  final double seconds;
  final bool front;
  final Color accent;

  /// 淺色主題：雪、光、雨這些淺色要調深，不然看不見。
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = _Pen(canvas, accent: accent, light: light);
    if (front) {
      if (term == SolarTerm.awakening) _awakeningEyes(pen, seconds);
      if (term == SolarTerm.minorCold) _minorColdEyes(pen, seconds);
      canvas.translate(-_logoOrigin.dx, -_logoOrigin.dy);
    }
    _sceneOf(term)(pen, seconds, front);
  }

  @override
  bool shouldRepaint(SolarTermPainter oldDelegate) =>
      oldDelegate.seconds != seconds ||
      oldDelegate.term != term ||
      oldDelegate.accent != accent;
}

/// logo 原本兩隻眼睛的位置（180×180）。
const List<Offset> _eyes = <Offset>[Offset(55.4, 72.4), Offset(80.8, 60.6)];
const double _eyeTilt = -0.43;

/// logo 左上角在背景座標裡的位置。
const Offset _logoOrigin = Offset(80, 190);

/// 把 logo 的眼睛挖掉，讓 [SolarTermPainter] 接手。
class SolarTermEyeHoles extends CustomClipper<Path> {
  const SolarTermEyeHoles();

  @override
  Path getClip(Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    for (final eye in _eyes) {
      path.addOval(Rect.fromCircle(center: eye, radius: 4.7));
    }
    return path;
  }

  @override
  bool shouldReclip(SolarTermEyeHoles oldClipper) => false;
}

/// 小寒那口白霧：蓋住整個畫面，只擦出臉。
/// 畫在開屏整欄（logo 在最上面、節氣名在最下面）的上層。
class MinorColdFogPainter extends CustomPainter {
  const MinorColdFogPainter({
    required this.seconds,
    required this.accent,
    required this.background,
    required this.light,
    required this.label,
    required this.labelStyle,
    required this.textScaler,
  });

  final double seconds;
  final Color accent;
  final Color background;
  final bool light;

  /// 交節當天才有字；常駐的日子是 null。
  final String? label;
  final TextStyle labelStyle;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) => _paintFog(this, canvas, size);

  @override
  bool shouldRepaint(MinorColdFogPainter oldDelegate) =>
      oldDelegate.seconds != seconds || oldDelegate.accent != accent;
}
