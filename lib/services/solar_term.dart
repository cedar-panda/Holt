import 'dart:math' as math;

import 'locale_strings.dart';

/// 二十四節氣，從立春排起。
enum SolarTerm {
  startOfSpring('立春', '立春', 'Start of Spring'),
  rainWater('雨水', '雨水', 'Rain Water'),
  awakening('驚蟄', '惊蛰', 'Awakening of Insects'),
  springEquinox('春分', '春分', 'Spring Equinox'),
  clearBright('清明', '清明', 'Clear and Bright'),
  grainRain('穀雨', '谷雨', 'Grain Rain'),
  startOfSummer('立夏', '立夏', 'Start of Summer'),
  grainBuds('小滿', '小满', 'Grain Buds'),
  grainInEar('芒種', '芒种', 'Grain in Ear'),
  summerSolstice('夏至', '夏至', 'Summer Solstice'),
  minorHeat('小暑', '小暑', 'Minor Heat'),
  majorHeat('大暑', '大暑', 'Major Heat'),
  startOfAutumn('立秋', '立秋', 'Start of Autumn'),
  endOfHeat('處暑', '处暑', 'End of Heat'),
  whiteDew('白露', '白露', 'White Dew'),
  autumnEquinox('秋分', '秋分', 'Autumn Equinox'),
  coldDew('寒露', '寒露', 'Cold Dew'),
  frostDescent('霜降', '霜降', "Frost's Descent"),
  startOfWinter('立冬', '立冬', 'Start of Winter'),
  minorSnow('小雪', '小雪', 'Minor Snow'),
  majorSnow('大雪', '大雪', 'Major Snow'),
  winterSolstice('冬至', '冬至', 'Winter Solstice'),
  minorCold('小寒', '小寒', 'Minor Cold'),
  majorCold('大寒', '大寒', 'Major Cold');

  const SolarTerm(this._zhTW, this._zhCN, this._en);

  final String _zhTW;
  final String _zhCN;
  final String _en;

  String get label => labelIn(L.locale);

  String labelIn(String locale) => switch (locale) {
    'en' => _en,
    'zh_CN' => _zhCN,
    _ => _zhTW,
  };

  /// 正在過的節氣：從交節那天起，到下一個交節的前一天。
  static SolarTerm current(DateTime date) => _at(_julianMidnight(date) + 1);

  /// [date] 正好是交節日就回那個節氣，否則 null。整天都算。
  static SolarTerm? startingOn(DateTime date) {
    final midnight = _julianMidnight(date);
    final before = _at(midnight);
    final after = _at(midnight + 1);
    return before == after ? null : after;
  }

  /// 節氣以東八區的日子為準，跟農民曆一致。
  static double _julianMidnight(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch /
          Duration.millisecondsPerDay +
      2440587.5 -
      8 / 24;

  static SolarTerm _at(double julianDay) =>
      values[((_sunLongitude(julianDay) + 45) % 360) ~/ 15];

  /// 太陽視黃經（度），315° 是立春。Meeus 低精度公式加上行星與月球的
  /// 攝動；少了攝動，交節剛好在午夜前後的年份會差一天。
  static double _sunLongitude(double julianDay) {
    // 地球自轉比均勻時慢約 69 秒。
    const deltaT = 69 / Duration.secondsPerDay;
    final centuries = (julianDay + deltaT - 2451545) / 36525;
    final since1900 = centuries + 1;
    double sinOf(double degrees) => math.sin(degrees * math.pi / 180);
    double cosOf(double degrees) => math.cos(degrees * math.pi / 180);
    final mean =
        280.46646 + 36000.76983 * centuries + 0.0003032 * centuries * centuries;
    final anomaly =
        357.52911 + 35999.05029 * centuries - 0.0001537 * centuries * centuries;
    final center =
        (1.914602 - 0.004817 * centuries) * sinOf(anomaly) +
        (0.019993 - 0.000101 * centuries) * sinOf(2 * anomaly) +
        0.000289 * sinOf(3 * anomaly);
    final perturbation =
        0.00134 * cosOf(153.23 + 22518.7541 * since1900) +
        0.00154 * cosOf(216.57 + 45037.5082 * since1900) +
        0.00200 * cosOf(312.69 + 32964.3577 * since1900) +
        0.00179 *
            sinOf(
              350.74 +
                  445267.1142 * since1900 -
                  0.00144 * since1900 * since1900,
            ) +
        0.00178 * sinOf(231.19 + 20.20 * since1900);
    return (mean +
            center +
            perturbation -
            0.00569 -
            0.00478 * sinOf(125.04 - 1934.136 * centuries)) %
        360;
  }
}
