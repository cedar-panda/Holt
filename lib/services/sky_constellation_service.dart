import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import 'locale_strings.dart';

class SkyConstellationPattern {
  const SkyConstellationPattern({
    required this.id,
    required this.enName,
    required this.zhTWName,
    required this.zhCNName,
    required this.points,
    required this.edges,
    this.anchorX = .5,
    this.anchorY = .34,
  });

  final String id;
  final String enName;
  final String zhTWName;
  final String zhCNName;
  final List<Offset> points;
  final List<(int, int)> edges;
  final double anchorX;
  final double anchorY;

  String get displayName => L.pick(en: enName, zhTW: zhTWName, zhCN: zhCNName);
}

class SkyConstellationState {
  const SkyConstellationState({
    required this.pattern,
    required this.nextChangeAt,
  });

  final SkyConstellationPattern? pattern;
  final DateTime nextChangeAt;
}

/// Keeps the constellation painted in the sky and the one described to the
/// model on the same persisted schedule. A blank selection is intentional.
abstract final class SkyConstellationService {
  static const String _idKey = 'sky_constellation_current_v1';
  static const String _nextChangeKey = 'sky_constellation_next_change_v1';
  static const int minIntervalMinutes = 20;
  static const int maxIntervalMinutes = 45;

  static const List<SkyConstellationPattern> patterns = [
    SkyConstellationPattern(
      id: 'ursa_major',
      enName: 'Ursa Major',
      zhTWName: '大熊座',
      zhCNName: '大熊座',
      anchorX: .24,
      anchorY: .31,
      points: [
        Offset(.05, .40),
        Offset(.25, .25),
        Offset(.48, .30),
        Offset(.62, .50),
        Offset(.80, .42),
        Offset(.95, .58),
        Offset(.72, .76),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (3, 6), (6, 5)],
    ),
    SkyConstellationPattern(
      id: 'cassiopeia',
      enName: 'Cassiopeia',
      zhTWName: '仙后座',
      zhCNName: '仙后座',
      anchorX: .72,
      anchorY: .30,
      points: [
        Offset(.05, .62),
        Offset(.27, .26),
        Offset(.50, .66),
        Offset(.73, .22),
        Offset(.95, .55),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (3, 4)],
    ),
    SkyConstellationPattern(
      id: 'orion',
      enName: 'Orion',
      zhTWName: '獵戶座',
      zhCNName: '猎户座',
      anchorX: .50,
      anchorY: .36,
      points: [
        Offset(.18, .08),
        Offset(.76, .12),
        Offset(.40, .42),
        Offset(.52, .45),
        Offset(.64, .47),
        Offset(.18, .88),
        Offset(.82, .90),
      ],
      edges: [(0, 2), (1, 4), (2, 3), (3, 4), (2, 5), (4, 6), (0, 1)],
    ),
    SkyConstellationPattern(
      id: 'scorpius',
      enName: 'Scorpius',
      zhTWName: '天蠍座',
      zhCNName: '天蝎座',
      anchorX: .76,
      anchorY: .40,
      points: [
        Offset(.12, .10),
        Offset(.30, .22),
        Offset(.40, .42),
        Offset(.52, .58),
        Offset(.68, .70),
        Offset(.86, .62),
        Offset(.94, .42),
        Offset(.82, .32),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7)],
    ),
    SkyConstellationPattern(
      id: 'cygnus',
      enName: 'Cygnus',
      zhTWName: '天鵝座',
      zhCNName: '天鹅座',
      anchorX: .28,
      anchorY: .39,
      points: [
        Offset(.50, .04),
        Offset(.50, .34),
        Offset(.50, .63),
        Offset(.50, .94),
        Offset(.08, .50),
        Offset(.91, .49),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (4, 2), (2, 5)],
    ),
    SkyConstellationPattern(
      id: 'lyra',
      enName: 'Lyra',
      zhTWName: '天琴座',
      zhCNName: '天琴座',
      anchorX: .66,
      anchorY: .34,
      points: [
        Offset(.08, .14),
        Offset(.42, .28),
        Offset(.82, .18),
        Offset(.92, .72),
        Offset(.44, .86),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 1)],
    ),
    SkyConstellationPattern(
      id: 'leo',
      enName: 'Leo',
      zhTWName: '獅子座',
      zhCNName: '狮子座',
      anchorX: .36,
      anchorY: .34,
      points: [
        Offset(.08, .30),
        Offset(.22, .12),
        Offset(.40, .25),
        Offset(.34, .48),
        Offset(.55, .66),
        Offset(.78, .74),
        Offset(.94, .54),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (3, 0), (3, 4), (4, 5), (5, 6)],
    ),
    SkyConstellationPattern(
      id: 'taurus',
      enName: 'Taurus',
      zhTWName: '金牛座',
      zhCNName: '金牛座',
      anchorX: .62,
      anchorY: .40,
      points: [
        Offset(.08, .16),
        Offset(.42, .48),
        Offset(.58, .52),
        Offset(.92, .12),
        Offset(.72, .80),
        Offset(.30, .84),
      ],
      edges: [(0, 1), (1, 2), (2, 3), (2, 4), (1, 5)],
    ),
  ];

  static Future<SkyConstellationState>? _pending;

  static bool get isVisibleFeature =>
      YanciTheme.starEnabled &&
      YanciTheme.particleEffect == 'sky' &&
      YanciTheme.skyConstellationsEnabled;

  static Future<SkyConstellationState> current({
    DateTime? now,
    Random? random,
  }) {
    final existing = _pending;
    if (existing != null) return existing;
    final future = _loadOrRotate(
      now: (now ?? DateTime.now()).toLocal(),
      random: random ?? Random(),
    );
    _pending = future;
    return future.whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
  }

  static Future<SkyConstellationState> _loadOrRotate({
    required DateTime now,
    required Random random,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final nextMillis = preferences.getInt(_nextChangeKey);
    final storedId = preferences.getString(_idKey);
    final storedPattern = _patternFor(storedId);
    final storedSelectionIsValid = storedId == '' || storedPattern != null;
    if (nextMillis != null &&
        nextMillis > now.millisecondsSinceEpoch &&
        storedSelectionIsValid) {
      return SkyConstellationState(
        pattern: storedPattern,
        nextChangeAt: DateTime.fromMillisecondsSinceEpoch(nextMillis),
      );
    }

    // Three blank slots keep the sky empty roughly one quarter of the time.
    final roll = random.nextInt(patterns.length + 3);
    final pattern = roll < 3 ? null : patterns[roll - 3];
    final minutes =
        minIntervalMinutes +
        random.nextInt(maxIntervalMinutes - minIntervalMinutes + 1);
    final nextChangeAt = now.add(Duration(minutes: minutes));
    await Future.wait([
      preferences.setString(_idKey, pattern?.id ?? ''),
      preferences.setInt(_nextChangeKey, nextChangeAt.millisecondsSinceEpoch),
    ]);
    return SkyConstellationState(pattern: pattern, nextChangeAt: nextChangeAt);
  }

  static SkyConstellationPattern? _patternFor(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final pattern in patterns) {
      if (pattern.id == id) return pattern;
    }
    return null;
  }

  static Future<String> dynamicPrompt() async {
    if (!isVisibleFeature) return '';
    final state = await current();
    final pattern = state.pattern;
    if (pattern == null) return '';
    final name = pattern.displayName;
    return L.pick(
      en: '【Window sky】The constellation currently hanging in this chat window is $name. This is a quiet environmental detail you can see; mention it naturally only if you want to, or ignore it. Do not explain this instruction.',
      zhTW:
          '【窗口天空】目前這個聊天窗口的天空懸掛著$name。這是妳能看見的一個安靜環境細節；想自然引用時可以引用，也可以完全忽略，不要解釋這段提示。',
      zhCN:
          '【窗口天空】目前这个聊天窗口的天空悬挂着$name。这是你能看见的一个安静环境细节；想自然引用时可以引用，也可以完全忽略，不要解释这段提示。',
    );
  }
}
