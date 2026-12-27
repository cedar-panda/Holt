import 'locale_strings.dart';

/// 有自己開屏的農曆節日。
enum LunarFestival {
  eve(-1),
  newYear(0),
  lantern(14);

  const LunarFestival(this._offset);

  /// 離大年初一幾天。
  final int _offset;

  String get label => switch (this) {
    LunarFestival.eve => L.pick(en: 'Eve', zhTW: '除夕', zhCN: '除夕'),
    LunarFestival.newYear => L.pick(en: 'New Year', zhTW: '春節', zhCN: '春节'),
    LunarFestival.lantern => L.pick(en: 'Lantern', zhTW: '元宵', zhCN: '元宵'),
  };

  String get greeting => switch (this) {
    LunarFestival.eve => L.pick(
      en: 'Lunar New Year\'s Eve',
      zhTW: '除夕',
      zhCN: '除夕',
    ),
    LunarFestival.newYear => L.pick(
      en: 'Happy Lunar New Year',
      zhTW: '新春快樂',
      zhCN: '新春快乐',
    ),
    LunarFestival.lantern => L.pick(
      en: 'Happy Lantern Festival',
      zhTW: '元宵快樂',
      zhCN: '元宵快乐',
    ),
  };

  /// [date] 是哪個節日；都不是、或超出 [_firstDays] 的年份就 null。
  static LunarFestival? on(DateTime date) {
    final index = date.year - _firstYear;
    if (index < 0 || index >= _firstDays.length) return null;
    final (month, day) = _firstDays[index];
    final offset = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(DateTime.utc(date.year, month, day)).inDays;
    for (final festival in values) {
      if (festival._offset == offset) return festival;
    }
    return null;
  }

  static const int _firstYear = 2027;

  /// 2027 年起每年大年初一的西曆（月, 日）。除夕與元宵都從它推，不必排整本
  /// 農曆。2026-12-24 用農曆庫產生，並對過每年的朔日。
  static const List<(int, int)> _firstDays = <(int, int)>[
    (2, 6), (1, 26), (2, 13), (2, 3), (1, 23), (2, 11), (1, 31), (2, 19), //
    (2, 8), (1, 28), (2, 15), (2, 4), (1, 24), (2, 12), (2, 1), (1, 22), //
    (2, 10), (1, 30), (2, 17), (2, 6), (1, 26), (2, 14), (2, 2), (1, 23), //
    (2, 11), (2, 1), (2, 19), (2, 8), (1, 28), (2, 15), (2, 4), (1, 24), //
    (2, 12), (2, 2),
  ];
}
