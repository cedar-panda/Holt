import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/context_mode.dart';
import 'deferred_prompt.dart';
import 'locale_strings.dart';

/// 身體感知：使用者手錶的心率、睡眠、活動，只讀、只在這台手機。
///
/// 三條路：
///   1. 靜態能力說明 [abilityPrompt]（開關不變就逐字節不變，不動緩存）
///   2. 被動一句 [turnPrompt]（動態區；成功回覆後才 commit 冷卻）
///   3. 主動讀取 `body.read`（[readForModel]，走一次 follow-up）
///
/// 所有 key 以 `body_sense_` 開頭：BackupService 整族當成設備本地排除，
/// 健康授權綁在這台手機，讀取紀錄也不該跟著備份檔流出去。
abstract final class BodySenseService {
  static const MethodChannel _channel = MethodChannel('holt/health');
  static const String toolName = 'body.read';

  static const String itemHeart = 'heart';
  static const String itemSleep = 'sleep';
  static const String itemActivity = 'activity';

  /// 血氧與呼吸速率。舊使用者存的項目清單沒有它，要在身體頁自己打開（會再彈一次授權）。
  static const String itemVitals = 'vitals';
  static const List<String> allItems = [
    itemHeart,
    itemSleep,
    itemActivity,
    itemVitals,
  ];

  static const String enabledKey = 'body_sense_enabled';
  static const String _keyItems = 'body_sense_items';

  /// 使用者「看過」的項目清單：新版加的項目不在裡面，就替他打開一次（之後他關掉就尊重）。
  static const String _keyKnownItems = 'body_sense_known_items';
  static const List<String> _itemsBeforeVitals = [
    itemHeart,
    itemSleep,
    itemActivity,
  ];
  static const String _keyReadLog = 'body_sense_read_log';
  static const String _keyStatePrefix = 'body_sense_state_';

  /// 手錶平常幾分鐘量一次；超過這個時間的心率當成「上次的」，不當成此刻。
  static const Duration freshHeartWindow = Duration(minutes: 20);

  /// 被動那句：同一角色最短間隔。
  static const Duration _passiveGap = Duration(hours: 4);

  /// 心率比靜息高出這個比例、且量到不久，算「明顯變化」可以提前帶。
  static const double _heartJumpRatio = 1.3;
  static const Duration _heartJumpGap = Duration(hours: 1);

  static const int _readLogLimit = 20;
  static const Duration _snapshotCacheTtl = Duration(seconds: 60);

  /// 設定或讀取紀錄變了就 +1，讓「我的」與身體頁重新整理。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static BodySnapshot? _cached;
  static DateTime? _cachedAt;
  static bool _healthEventsInstalled = false;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void _installHealthEvents() {
    if (_healthEventsInstalled) return;
    _healthEventsInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'healthDataChanged') return;
      _cached = null;
      _cachedAt = null;
      revision.value++;
    });
  }

  static Future<bool> isEnabled() async {
    if (!isSupported) return false;
    final p = await SharedPreferences.getInstance();
    return p.getBool(enabledKey) ?? false;
  }

  static Future<List<String>> items() async {
    final p = await SharedPreferences.getInstance();
    final stored = p.getStringList(_keyItems);
    if (stored == null) return allItems;
    // 舊使用者存的清單沒有新項目（血氧與呼吸），不補就永遠看不到。
    final known = p.getStringList(_keyKnownItems) ?? _itemsBeforeVitals;
    final added = [
      for (final i in allItems)
        if (!known.contains(i) && !stored.contains(i)) i,
    ];
    if (added.isEmpty && known.length == allItems.length) return stored;
    final next = [...stored, ...added];
    await p.setStringList(_keyItems, next);
    await p.setStringList(_keyKnownItems, allItems);
    return next;
  }

  /// 打開或改項目時都向系統要一次權限：iOS 只會為還沒問過的項目彈窗。
  static Future<bool> setEnabled(bool value, {List<String>? items}) async {
    final p = await SharedPreferences.getInstance();
    final next = items ?? await BodySenseService.items();
    if (items != null) {
      await p.setStringList(_keyItems, next);
      await p.setStringList(_keyKnownItems, allItems);
    }
    if (value && next.isNotEmpty) {
      final granted =
          await _channel.invokeMethod<bool>('requestAuthorization', {
            'items': next,
          }) ??
          false;
      if (!granted) return false;
    }
    await p.setBool(enabledKey, value);
    _cached = null;
    revision.value++;
    return true;
  }

  static bool _authRefreshed = false;

  /// 新版多讀了幾種（活動能量、運動、血氧…）：開著的話打開身體頁時補問一次。
  /// 系統只會為還沒問過的類型彈窗，問過的不會再吵。
  static Future<void> refreshAuthorizationOnce() async {
    if (_authRefreshed || !await isEnabled()) return;
    _authRefreshed = true;
    await _channel.invokeMethod<bool>('requestAuthorization', {
      'items': await items(),
    });
    _cached = null;
  }

  /// RP 是平行時空，不帶現實的身體；群聊不經過這裡。
  static Future<bool> isActiveFor(ContextMode mode) async =>
      mode == ContextMode.daily &&
      await isEnabled() &&
      (await items()).isNotEmpty;

  static Future<BodySnapshot?> snapshot({bool force = false}) async {
    if (!await isEnabled()) return null;
    _installHealthEvents();
    final now = DateTime.now();
    if (!force &&
        _cached != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _snapshotCacheTtl) {
      return _cached;
    }
    final raw = await _channel.invokeMapMethod<String, Object?>('snapshot', {
      'items': await items(),
    });
    if (raw == null) return null;
    _cached = BodySnapshot.fromMap(raw);
    _cachedAt = now;
    return _cached;
  }

  // ─────────────────────────────────────────────
  // Prompt
  // ─────────────────────────────────────────────

  static String abilityPrompt() => L.pick(
    en:
        '■ Body Sense\n'
        '  {"type":"body.read","arguments":{}}\n'
        '  Reads the user\'s watch: heart rate, sleep, activity. Use it when you want to know how their body is doing, or whenever they ask. The App returns the data; the action is invisible. Watch data may lag and is not medical-grade; never diagnose.',
    zhTW:
        '■ 身體感知\n'
        '  {"type":"body.read","arguments":{}}\n'
        '  讀取對方手錶的心率、睡眠、活動。想知道他身體狀況時、或他要你看時使用。App 會回傳數據，動作對方不可見。手錶數據可能延遲、不是醫療級，不下診斷。',
    zhCN:
        '■ 身体感知\n'
        '  {"type":"body.read","arguments":{}}\n'
        '  读取对方手表的心率、睡眠、活动。想知道他身体状况时、或他要你看时使用。App 会返回数据，动作对方不可见。手表数据可能延迟、不是医疗级，不下诊断。',
  );

  /// 作者定稿的那一段。只列有資料的行，沒有任何資料就回空字串。
  /// 結尾那句是對角色說的；身體頁給使用者看時傳 `forModel: false` 拿掉。
  /// [detailed]：`body.read` 主動讀時多給睡眠各階段的時間段與今天每筆運動。
  static String promptText(
    BodySnapshot s, {
    required String userName,
    bool forModel = true,
    bool detailed = false,
  }) {
    final now = DateTime.now();
    final lines = <String>[];
    final hr = s.heartRate;
    if (hr != null && s.heartRateAt != null) {
      final resting = s.restingHeartRate == null
          ? ''
          : L.pick(
              en: ', usual resting about ${s.restingHeartRate!.round()}',
              zhTW: '，平常靜息約 ${s.restingHeartRate!.round()}',
              zhCN: '，平常静息约 ${s.restingHeartRate!.round()}',
            );
      lines.add(
        L.pick(
          en: '- Heart rate ${hr.round()} (${_ago(s.heartRateAt!, now)})$resting',
          zhTW: '- 心率 ${hr.round()}（${_ago(s.heartRateAt!, now)}）$resting',
          zhCN: '- 心率 ${hr.round()}（${_ago(s.heartRateAt!, now)}）$resting',
        ),
      );
    }
    if (s.sleepMinutes != null && s.sleepStart != null && s.sleepEnd != null) {
      final shift = s.bedtimeShiftMinutes;
      final shiftText = shift == null || shift.abs() < 10
          ? ''
          : L.pick(
              en: shift < 0
                  ? ', ${_duration(-shift)} earlier than the night before'
                  : ', ${_duration(shift)} later than the night before',
              zhTW: shift < 0
                  ? '，比前一晚早睡 ${_duration(-shift)}'
                  : '，比前一晚晚睡 ${_duration(shift)}',
              zhCN: shift < 0
                  ? '，比前一晚早睡 ${_duration(-shift)}'
                  : '，比前一晚晚睡 ${_duration(shift)}',
            );
      lines.add(
        L.pick(
          en: '- ${_sleepLabel(s.sleepEnd!, now)} slept ${_duration(s.sleepMinutes!)} (${_hm(s.sleepStart!)}–${_hm(s.sleepEnd!)})$shiftText',
          zhTW:
              '- ${_sleepLabel(s.sleepEnd!, now)}睡 ${_duration(s.sleepMinutes!)}（${_hm(s.sleepStart!)}–${_hm(s.sleepEnd!)}）$shiftText',
          zhCN:
              '- ${_sleepLabel(s.sleepEnd!, now)}睡 ${_duration(s.sleepMinutes!)}（${_hm(s.sleepStart!)}–${_hm(s.sleepEnd!)}）$shiftText',
        ),
      );
      final totals = s.stageMinutes;
      if (totals.isNotEmpty) {
        lines.add(
          '  ${[for (final e in totals.entries) '${stageLabel(e.key)} ${_duration(e.value)}'].join(L.pick(en: ', ', zhTW: '、'))}',
        );
      }
      if (detailed) {
        for (final run in s.stageRuns) {
          lines.add(
            '  ${_hm(run.start)}–${_hm(run.end)} ${stageLabel(run.stage)}',
          );
        }
      }
    }
    if (s.steps != null || s.activeKcal != null || s.exerciseMinutes != null) {
      lines.add(
        '- ${L.pick(en: 'Today', zhTW: '今天')} ${[if (s.steps != null) L.pick(en: '${s.steps} steps', zhTW: '${_thousands(s.steps!)} 步', zhCN: '${_thousands(s.steps!)} 步'), if (s.activeKcal != null) L.pick(en: 'active ${s.activeKcal} kcal', zhTW: '活動 ${s.activeKcal} 大卡', zhCN: '活动 ${s.activeKcal} 大卡'), if (s.exerciseMinutes != null) L.pick(en: 'exercise ${s.exerciseMinutes} min', zhTW: '運動 ${s.exerciseMinutes} 分鐘', zhCN: '运动 ${s.exerciseMinutes} 分钟')].join(L.pick(en: ', ', zhTW: '、'))}',
      );
    }
    if (s.workouts.isNotEmpty) {
      final shown = detailed ? s.workouts : s.workouts.take(3);
      lines.add(
        '- ${L.pick(en: 'Workouts today', zhTW: '今天的運動')}：${[for (final w in shown) '${workoutLabel(w.kind)} ${_hm(w.start)} ${w.end.difference(w.start).inMinutes}${L.pick(en: 'min', zhTW: '分鐘')}${w.kcal == null ? '' : ' ${w.kcal}${L.pick(en: 'kcal', zhTW: '大卡')}'}'].join(L.pick(en: '; ', zhTW: '；'))}',
      );
    }
    if (s.spo2 != null && s.spo2At != null) {
      lines.add(
        L.pick(
          en: '- Blood oxygen ${s.spo2!.round()}% (${_ago(s.spo2At!, now)})',
          zhTW: '- 血氧 ${s.spo2!.round()}%（${_ago(s.spo2At!, now)}）',
          zhCN: '- 血氧 ${s.spo2!.round()}%（${_ago(s.spo2At!, now)}）',
        ),
      );
    }
    if (s.respiratoryRate != null && s.respiratoryRateAt != null) {
      lines.add(
        L.pick(
          en: '- Breathing ${s.respiratoryRate!.toStringAsFixed(1)}/min (${_ago(s.respiratoryRateAt!, now)})',
          zhTW:
              '- 呼吸 ${s.respiratoryRate!.toStringAsFixed(1)} 次／分（${_ago(s.respiratoryRateAt!, now)}）',
          zhCN:
              '- 呼吸 ${s.respiratoryRate!.toStringAsFixed(1)} 次／分（${_ago(s.respiratoryRateAt!, now)}）',
        ),
      );
    }
    if (lines.isEmpty) return '';
    final who = userName.trim().isEmpty
        ? L.pick(en: 'The user', zhTW: '對方')
        : userName.trim();
    return [
      L.pick(
        en: '$who\'s watch (read-only, may lag)',
        zhTW: '$who的手錶（只讀，未必即時）',
        zhCN: '$who的手表（只读，未必即时）',
      ),
      ...lines,
      if (forModel)
        L.pick(
          en:
              'This is what they chose to let you feel, not something for you to manage.\n'
              'When you feel it, care in your own way.',
          zhTW: '這是他願意讓你感覺到的，不是要你管他。\n感覺到了，用你的方式在意就好。',
        ),
    ].join('\n');
  }

  /// 被動一句。觸發：窗口第一輪、距上次超過 [_passiveGap]、多了新的一段睡眠、
  /// 或剛量到的心率明顯高於靜息。冷卻只在模型成功回覆後寫入。
  static Future<DeferredPrompt> turnPrompt(
    String characterId, {
    required bool firstRound,
    required String userName,
  }) async {
    final s = await snapshot();
    if (s == null) return DeferredPrompt.empty();
    final text = promptText(s, userName: userName);
    if (text.isEmpty) return DeferredPrompt.empty();

    final now = DateTime.now();
    final state = await _loadState(characterId);
    final lastAt = state.lastInjectAt;
    final newSleep =
        s.sleepEnd != null &&
        (state.lastSleepEnd == null ||
            s.sleepEnd!.isAfter(state.lastSleepEnd!));
    final heartJump =
        s.heartFresh(now) &&
        s.restingHeartRate != null &&
        s.heartRate! >= s.restingHeartRate! * _heartJumpRatio &&
        (lastAt == null || now.difference(lastAt) >= _heartJumpGap);
    final due =
        firstRound ||
        lastAt == null ||
        now.difference(lastAt) >= _passiveGap ||
        newSleep ||
        heartJump;
    if (!due) return DeferredPrompt.empty();

    return DeferredPrompt(
      text,
      onCommit: () async {
        final latest = await _loadState(characterId);
        latest.lastInjectAt = now;
        if (s.sleepEnd != null) latest.lastSleepEnd = s.sleepEnd;
        await _saveState(characterId, latest);
      },
    );
  }

  /// `body.read` 的回傳：最新數據（不走快取），並記一筆讀取紀錄。
  static Future<String> readForModel({
    required String characterId,
    required String characterName,
    required String userName,
  }) async {
    final s = await snapshot(force: true);
    final text = s == null
        ? ''
        : promptText(s, userName: userName, detailed: true);
    if (text.isEmpty) {
      return L.pick(
        en: 'No body data available right now (watch not worn, or permission not granted).',
        zhTW: '現在讀不到身體數據（可能沒戴錶，或沒有授權）。',
        zhCN: '现在读不到身体数据（可能没戴表，或没有授权）。',
      );
    }
    final p = await SharedPreferences.getInstance();
    final log = await readLog();
    log.insert(
      0,
      BodyReadEntry(
        at: DateTime.now(),
        characterName: characterName,
        items: s!.availableItems,
      ),
    );
    await p.setString(
      _keyReadLog,
      jsonEncode(log.take(_readLogLimit).map((e) => e.toJson()).toList()),
    );
    revision.value++;
    return text;
  }

  static Future<List<BodyReadEntry>> readLog() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_keyReadLog);
    if (raw == null || raw.isEmpty) return <BodyReadEntry>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return <BodyReadEntry>[];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(BodyReadEntry.fromJson)
        .toList();
  }

  // ─────────────────────────────────────────────
  // 每角色冷卻狀態
  // ─────────────────────────────────────────────

  static Future<_BodyPromptState> _loadState(String characterId) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('$_keyStatePrefix$characterId');
    if (raw == null) return _BodyPromptState();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return _BodyPromptState(
      lastInjectAt: _parseMs(map['lastInjectAt']),
      lastSleepEnd: _parseMs(map['lastSleepEnd']),
    );
  }

  static Future<void> _saveState(String characterId, _BodyPromptState s) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      '$_keyStatePrefix$characterId',
      jsonEncode({
        'lastInjectAt': s.lastInjectAt?.millisecondsSinceEpoch,
        'lastSleepEnd': s.lastSleepEnd?.millisecondsSinceEpoch,
      }),
    );
  }

  // ─────────────────────────────────────────────
  // 格式
  // ─────────────────────────────────────────────

  static String agoLabel(DateTime at) => _ago(at, DateTime.now());

  static String _ago(DateTime at, DateTime now) {
    final minutes = now.difference(at).inMinutes;
    if (minutes < 1) return L.pick(en: 'just now', zhTW: '剛剛');
    if (minutes < 60) {
      return L.pick(
        en: '$minutes min ago',
        zhTW: '$minutes 分鐘前',
        zhCN: '$minutes 分钟前',
      );
    }
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    // 血氧、呼吸可能是幾天前量的，不能只寫時間讓人以為是今天。
    if (!sameDay) {
      return L.pick(
        en: 'measured ${at.month}/${at.day} ${_hm(at)}',
        zhTW: '${at.month}/${at.day} ${_hm(at)} 量的',
        zhCN: '${at.month}/${at.day} ${_hm(at)} 量的',
      );
    }
    return L.pick(
      en: 'at ${_hm(at)}',
      zhTW: '${_hm(at)} 量的',
      zhCN: '${_hm(at)} 量的',
    );
  }

  static String stageLabel(String stage) => switch (stage) {
    'deep' => L.pick(en: 'Deep', zhTW: '深睡', zhCN: '深睡'),
    'rem' => 'REM',
    'awake' => L.pick(en: 'Awake', zhTW: '清醒', zhCN: '清醒'),
    _ => L.pick(en: 'Core', zhTW: '核心', zhCN: '核心'),
  };

  static String workoutLabel(String kind) => switch (kind) {
    'running' => L.pick(en: 'Run', zhTW: '跑步', zhCN: '跑步'),
    'walking' => L.pick(en: 'Walk', zhTW: '步行', zhCN: '步行'),
    'hiking' => L.pick(en: 'Hike', zhTW: '健行', zhCN: '徒步'),
    'cycling' => L.pick(en: 'Cycling', zhTW: '騎車', zhCN: '骑行'),
    'swimming' => L.pick(en: 'Swim', zhTW: '游泳', zhCN: '游泳'),
    'yoga' => L.pick(en: 'Yoga', zhTW: '瑜伽', zhCN: '瑜伽'),
    'pilates' => L.pick(en: 'Pilates', zhTW: '皮拉提斯', zhCN: '普拉提'),
    'dance' => L.pick(en: 'Dance', zhTW: '跳舞', zhCN: '跳舞'),
    'archery' => L.pick(en: 'Archery', zhTW: '射箭', zhCN: '射箭'),
    'strength' => L.pick(en: 'Strength', zhTW: '重訓', zhCN: '力量训练'),
    'hiit' => 'HIIT',
    'elliptical' => L.pick(en: 'Elliptical', zhTW: '滑步機', zhCN: '椭圆机'),
    'rowing' => L.pick(en: 'Rowing', zhTW: '划船', zhCN: '划船'),
    'stairs' => L.pick(en: 'Stairs', zhTW: '爬樓梯', zhCN: '爬楼梯'),
    'core' => L.pick(en: 'Core training', zhTW: '核心訓練', zhCN: '核心训练'),
    'stretch' => L.pick(en: 'Stretching', zhTW: '伸展', zhCN: '拉伸'),
    'badminton' => L.pick(en: 'Badminton', zhTW: '羽球', zhCN: '羽毛球'),
    'basketball' => L.pick(en: 'Basketball', zhTW: '籃球', zhCN: '篮球'),
    'table_tennis' => L.pick(en: 'Table tennis', zhTW: '桌球', zhCN: '乒乓球'),
    'tennis' => L.pick(en: 'Tennis', zhTW: '網球', zhCN: '网球'),
    _ => L.pick(en: 'Workout', zhTW: '運動', zhCN: '运动'),
  };

  static String _sleepLabel(DateTime end, DateTime now) {
    final sameDay =
        end.year == now.year && end.month == now.month && end.day == now.day;
    if (!sameDay) return L.pick(en: 'Last time', zhTW: '最近一次');
    // 下午才醒的那段多半是午睡，不叫「昨晚」。
    return end.hour < 14
        ? L.pick(en: 'Last night', zhTW: '昨晚')
        : L.pick(en: 'Today', zhTW: '今天');
  }

  static String durationLabel(int minutes) => _duration(minutes);

  static String _duration(int minutes) =>
      '${minutes ~/ 60}h${(minutes % 60).toString().padLeft(2, '0')}m';

  static String hm(DateTime t) => _hm(t);

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _thousands(int n) => n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );

  static DateTime? _parseMs(Object? v) =>
      v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
}

class _BodyPromptState {
  _BodyPromptState({this.lastInjectAt, this.lastSleepEnd});
  DateTime? lastInjectAt;
  DateTime? lastSleepEnd;
}

class BodySleepSegment {
  const BodySleepSegment(this.start, this.end, this.stage);
  final DateTime start;
  final DateTime end;

  /// deep / core / rem / asleep / awake
  final String stage;
}

class BodyWorkout {
  const BodyWorkout(this.kind, this.start, this.end, this.kcal);
  final String kind;
  final DateTime start;
  final DateTime end;
  final int? kcal;
}

class BodySnapshot {
  const BodySnapshot({
    required this.takenAt,
    this.heartRate,
    this.heartRateAt,
    this.heartSeries = const [],
    this.heartHourly = const [],
    this.restingHeartRate,
    this.hrvMs,
    this.sleepStart,
    this.sleepEnd,
    this.sleepMinutes,
    this.sleepSegments = const [],
    this.prevSleepStart,
    this.prevSleepEnd,
    this.steps,
    this.activeKcal,
    this.exerciseMinutes,
    this.workouts = const [],
    this.spo2,
    this.spo2At,
    this.respiratoryRate,
    this.respiratoryRateAt,
  });

  final DateTime takenAt;
  final double? heartRate;
  final DateTime? heartRateAt;
  final List<(DateTime, double)> heartSeries;
  final double? restingHeartRate;
  final double? hrvMs;
  final DateTime? sleepStart;
  final DateTime? sleepEnd;
  final int? sleepMinutes;
  final List<BodySleepSegment> sleepSegments;
  final int? steps;

  /// 每小時心率最低～最高（健康 App 那種範圍條）。
  final List<(DateTime, double, double)> heartHourly;

  /// 前一晚（睡超過 3 小時那段）的入睡／醒來，比早睡還是晚睡用。
  final DateTime? prevSleepStart;
  final DateTime? prevSleepEnd;
  final int? activeKcal;
  final int? exerciseMinutes;
  final List<BodyWorkout> workouts;

  /// 血氧（%）與呼吸速率（次／分），各自帶量到的時間。
  final double? spo2;
  final DateTime? spo2At;
  final double? respiratoryRate;
  final DateTime? respiratoryRateAt;

  /// 入睡時間比前一晚晚了幾分鐘（負數＝早睡）。跨午夜按「入睡的鐘點」比，不比日期。
  int? get bedtimeShiftMinutes {
    if (sleepStart == null || prevSleepStart == null) return null;
    int clock(DateTime t) {
      // 中午以前入睡算前一天的深夜：01:00 比 23:00 晚兩小時，不是早 22 小時。
      final m = t.hour * 60 + t.minute;
      return t.hour < 12 ? m + 24 * 60 : m;
    }

    return clock(sleepStart!) - clock(prevSleepStart!);
  }

  /// 各階段加總分鐘（深睡、核心、REM、清醒的順序）。
  Map<String, int> get stageMinutes {
    final totals = <String, int>{};
    for (final seg in sleepSegments) {
      final stage = seg.stage == 'asleep' ? 'core' : seg.stage;
      totals[stage] =
          (totals[stage] ?? 0) + seg.end.difference(seg.start).inMinutes;
    }
    return <String, int>{
      for (final key in const ['deep', 'core', 'rem', 'awake'])
        if ((totals[key] ?? 0) > 0) key: totals[key]!,
    };
  }

  /// 相鄰同一階段併成一段（給角色看時間軸，不用一條條碎片）。
  List<BodySleepSegment> get stageRuns {
    final runs = <BodySleepSegment>[];
    for (final seg in sleepSegments) {
      final stage = seg.stage == 'asleep' ? 'core' : seg.stage;
      if (runs.isNotEmpty && runs.last.stage == stage) {
        runs[runs.length - 1] = BodySleepSegment(
          runs.last.start,
          seg.end,
          stage,
        );
      } else {
        runs.add(BodySleepSegment(seg.start, seg.end, stage));
      }
    }
    return runs;
  }

  bool heartFresh(DateTime now) =>
      heartRate != null &&
      heartRateAt != null &&
      now.difference(heartRateAt!) <= BodySenseService.freshHeartWindow;

  List<String> get availableItems => [
    if (heartRate != null) BodySenseService.itemHeart,
    if (sleepMinutes != null) BodySenseService.itemSleep,
    if (steps != null || activeKcal != null || workouts.isNotEmpty)
      BodySenseService.itemActivity,
    if (spo2 != null || respiratoryRate != null) BodySenseService.itemVitals,
  ];

  factory BodySnapshot.fromMap(Map<String, Object?> m) {
    DateTime? time(Object? v) =>
        v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    double? number(Object? v) => v is num ? v.toDouble() : null;
    final series = <(DateTime, double)>[];
    for (final point in (m['heartSeries'] as List?) ?? const []) {
      if (point is List && point.length == 2) {
        final at = time(point[0]);
        final bpm = number(point[1]);
        if (at != null && bpm != null) series.add((at, bpm));
      }
    }
    final segments = <BodySleepSegment>[];
    for (final seg in (m['sleepSegments'] as List?) ?? const []) {
      if (seg is List && seg.length == 3) {
        final start = time(seg[0]);
        final end = time(seg[1]);
        if (start != null && end != null) {
          segments.add(BodySleepSegment(start, end, seg[2].toString()));
        }
      }
    }
    final hourly = <(DateTime, double, double)>[];
    for (final row in (m['heartHourly'] as List?) ?? const []) {
      if (row is List && row.length == 3) {
        final at = time(row[0]);
        final lo = number(row[1]);
        final hi = number(row[2]);
        if (at != null && lo != null && hi != null) hourly.add((at, lo, hi));
      }
    }
    final workouts = <BodyWorkout>[];
    for (final row in (m['workouts'] as List?) ?? const []) {
      if (row is List && row.length == 4) {
        final start = time(row[1]);
        final end = time(row[2]);
        final kcal = number(row[3]);
        if (start != null && end != null) {
          workouts.add(
            BodyWorkout(
              row[0].toString(),
              start,
              end,
              kcal == null || kcal < 0 ? null : kcal.round(),
            ),
          );
        }
      }
    }
    return BodySnapshot(
      takenAt: time(m['takenAt']) ?? DateTime.now(),
      heartHourly: hourly,
      prevSleepStart: time(m['prevSleepStart']),
      prevSleepEnd: time(m['prevSleepEnd']),
      activeKcal: (m['activeKcal'] as num?)?.toInt(),
      exerciseMinutes: (m['exerciseMinutes'] as num?)?.toInt(),
      workouts: workouts,
      spo2: number(m['spo2']),
      spo2At: time(m['spo2At']),
      respiratoryRate: number(m['respiratoryRate']),
      respiratoryRateAt: time(m['respiratoryRateAt']),
      heartRate: number(m['heartRate']),
      heartRateAt: time(m['heartRateAt']),
      heartSeries: series,
      restingHeartRate: number(m['restingHeartRate']),
      hrvMs: number(m['hrvMs']),
      sleepStart: time(m['sleepStart']),
      sleepEnd: time(m['sleepEnd']),
      sleepMinutes: (m['sleepMinutes'] as num?)?.toInt(),
      sleepSegments: segments,
      steps: (m['steps'] as num?)?.toInt(),
    );
  }
}

class BodyReadEntry {
  const BodyReadEntry({
    required this.at,
    required this.characterName,
    required this.items,
  });

  final DateTime at;
  final String characterName;
  final List<String> items;

  Map<String, Object?> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'characterName': characterName,
    'items': items,
  };

  factory BodyReadEntry.fromJson(Map<String, dynamic> m) => BodyReadEntry(
    at: DateTime.fromMillisecondsSinceEpoch((m['at'] as num?)?.toInt() ?? 0),
    characterName: m['characterName']?.toString() ?? '',
    items: ((m['items'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
  );
}
