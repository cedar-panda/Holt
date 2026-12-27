import 'dart:convert';
import 'dart:math';
import '../memory/database.dart';
import 'api_adapter.dart';
import 'bio_clock_routine_evidence.dart';
import 'character_timeline_service.dart';
import 'deferred_prompt.dart';
import 'locale_strings.dart';
import 'settings/memory_settings.dart';

/// ═══════════════════════════════════════════════════════════════
/// 生物鐘系統
/// ═══════════════════════════════════════════════════════════════
///
/// 讓角色有自己的作息——不是固定時間表，是帶毛邊的生活習慣。
/// 模型用 `<clock>` 標籤記錄，系統在適當時機注入提示，
/// 模型自己決定要不要用、怎麼用。
///
/// ## 區塊
///   A. 數據模型 + 存儲
///   B. 寫入 + 去重
///   C. 觸發（±2h 窗口、冷卻、白名單）
///   D. 校準（頻率遞減）
///   E. 標籤處理（processReply）
///   F. Ability Prompt
///
/// ## Token 成本
///   觸發注入：每 3h 最多一次，一條短句
///   校準：0~15天每3天 / 15~90天每7天 / 90天+每15天
///   去重提問：偶發，一次幾十字
///
/// ## 存儲
///   characters 表 bio_clock TEXT 欄，JSON 格式，懶建欄。
/// ═══════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════
// A. 數據模型 + 存儲
// ═══════════════════════════════════════════════════════════════

/// 單條習慣
class ClockHabit {
  final int id;
  final int hour;
  final int minute;
  final String content;
  final List<String> keywords;
  final DateTime createdAt;
  final String source;
  final bool paused;
  DateTime? lastTriggeredAt;

  ClockHabit({
    required this.id,
    required this.hour,
    required this.minute,
    required this.content,
    required this.keywords,
    required this.createdAt,
    this.source = 'learned',
    this.paused = false,
    this.lastTriggeredAt,
  });

  ClockHabit copyWith({
    int? hour,
    int? minute,
    String? content,
    List<String>? keywords,
    String? source,
    bool? paused,
    DateTime? lastTriggeredAt,
  }) => ClockHabit(
    id: id,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    content: content ?? this.content,
    keywords: keywords ?? this.keywords,
    createdAt: createdAt,
    source: source ?? this.source,
    paused: paused ?? this.paused,
    lastTriggeredAt: lastTriggeredAt ?? this.lastTriggeredAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'hour': hour,
    'minute': minute,
    'content': content,
    'keywords': keywords,
    'created_at': createdAt.toIso8601String(),
    'source': source,
    'paused': paused,
    'last_triggered_at': lastTriggeredAt?.toIso8601String(),
  };

  static ClockHabit fromJson(Map<String, dynamic> j) => ClockHabit(
    id: j['id'] as int,
    hour: j['hour'] as int,
    minute: j['minute'] as int? ?? 0,
    content: j['content'] as String,
    keywords: (j['keywords'] as List<dynamic>)
        .map((e) => e.toString())
        .toList(),
    createdAt: DateTime.parse(j['created_at'] as String),
    source: j['source'] as String? ?? 'learned',
    paused: j['paused'] as bool? ?? false,
    lastTriggeredAt: j['last_triggered_at'] != null
        ? DateTime.parse(j['last_triggered_at'] as String)
        : null,
  );

  /// 習慣對應的分鐘數（0~1439），用於時間窗口計算
  int get totalMinutes => hour * 60 + minute;
}

/// 待去重項
class PendingDedup {
  final int existingId;
  final ClockHabit newHabit;

  PendingDedup({required this.existingId, required this.newHabit});

  Map<String, dynamic> toJson() => {
    'existing_id': existingId,
    'new_habit': newHabit.toJson(),
  };

  static PendingDedup fromJson(Map<String, dynamic> j) => PendingDedup(
    existingId: j['existing_id'] as int,
    newHabit: ClockHabit.fromJson(j['new_habit'] as Map<String, dynamic>),
  );
}

/// 完整生物鐘數據
class BioClockData {
  List<ClockHabit> habits;
  DateTime? firstClockAt;
  DateTime? lastCalibrateAt;
  DateTime? lastInjectAt;
  String? lastDedupPromptKey;
  DateTime? lastDedupPromptAt;
  int nextId;
  List<PendingDedup> pendingDedup;
  List<String> deliveredSetupKeys;
  DateTime? lastSetupPromptAt;
  DateTime? lastDayPhaseEvaluatedAt;
  String? lastDayPhaseKey;
  int? manualSleepMinutes;
  DateTime? lastManualSleepTriggeredAt;

  BioClockData({
    List<ClockHabit>? habits,
    this.firstClockAt,
    this.lastCalibrateAt,
    this.lastInjectAt,
    this.lastDedupPromptKey,
    this.lastDedupPromptAt,
    this.nextId = 1,
    List<PendingDedup>? pendingDedup,
    List<String>? deliveredSetupKeys,
    this.lastSetupPromptAt,
    this.lastDayPhaseEvaluatedAt,
    this.lastDayPhaseKey,
    this.manualSleepMinutes,
    this.lastManualSleepTriggeredAt,
  }) : habits = habits ?? [],
       pendingDedup = pendingDedup ?? [],
       deliveredSetupKeys = deliveredSetupKeys ?? [];

  Map<String, dynamic> toJson() => {
    'habits': habits.map((h) => h.toJson()).toList(),
    'meta': {
      'first_clock_at': firstClockAt?.toIso8601String(),
      'last_calibrate_at': lastCalibrateAt?.toIso8601String(),
      'last_inject_at': lastInjectAt?.toIso8601String(),
      'last_dedup_prompt_key': lastDedupPromptKey,
      'last_dedup_prompt_at': lastDedupPromptAt?.toIso8601String(),
      'next_id': nextId,
      'delivered_setup_keys': deliveredSetupKeys,
      'last_setup_prompt_at': lastSetupPromptAt?.toIso8601String(),
      'last_day_phase_evaluated_at': lastDayPhaseEvaluatedAt?.toIso8601String(),
      'last_day_phase_key': lastDayPhaseKey,
      'manual_sleep_minutes': manualSleepMinutes,
      'last_manual_sleep_triggered_at': lastManualSleepTriggeredAt
          ?.toIso8601String(),
    },
    'pending_dedup': pendingDedup.map((d) => d.toJson()).toList(),
  };

  static BioClockData fromJson(Map<String, dynamic> j) {
    final meta = j['meta'] as Map<String, dynamic>? ?? {};
    return BioClockData(
      habits: (j['habits'] as List<dynamic>? ?? [])
          .map((e) => ClockHabit.fromJson(e as Map<String, dynamic>))
          .toList(),
      firstClockAt: meta['first_clock_at'] != null
          ? DateTime.parse(meta['first_clock_at'] as String)
          : null,
      lastCalibrateAt: meta['last_calibrate_at'] != null
          ? DateTime.parse(meta['last_calibrate_at'] as String)
          : null,
      lastInjectAt: meta['last_inject_at'] != null
          ? DateTime.parse(meta['last_inject_at'] as String)
          : null,
      lastDedupPromptKey: meta['last_dedup_prompt_key'] as String?,
      lastDedupPromptAt: meta['last_dedup_prompt_at'] != null
          ? DateTime.parse(meta['last_dedup_prompt_at'] as String)
          : null,
      nextId: meta['next_id'] as int? ?? 1,
      deliveredSetupKeys: (meta['delivered_setup_keys'] as List<dynamic>? ?? [])
          .map((value) => value.toString())
          .toList(),
      lastSetupPromptAt: meta['last_setup_prompt_at'] != null
          ? DateTime.parse(meta['last_setup_prompt_at'] as String)
          : null,
      lastDayPhaseEvaluatedAt: meta['last_day_phase_evaluated_at'] != null
          ? DateTime.parse(meta['last_day_phase_evaluated_at'] as String)
          : null,
      lastDayPhaseKey: meta['last_day_phase_key'] as String?,
      manualSleepMinutes: meta['manual_sleep_minutes'] as int?,
      lastManualSleepTriggeredAt: meta['last_manual_sleep_triggered_at'] != null
          ? DateTime.parse(meta['last_manual_sleep_triggered_at'] as String)
          : null,
      pendingDedup: (j['pending_dedup'] as List<dynamic>? ?? [])
          .map((e) => PendingDedup.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// 主服務
// ═══════════════════════════════════════════════════════════════

class BioClockService {
  // ─────────────────────────────────────────────
  // 常量
  // ─────────────────────────────────────────────

  /// 習慣上限
  static const int kMaxHabits = 10;

  /// 觸發窗口（小時）：±2h
  static const int kTriggerWindowHours = 2;

  /// 注入冷卻（小時）：3h 內不重複注入
  static const int kInjectCooldownHours = 3;

  /// 單一習慣冷卻（小時）：16h 內同一習慣不重複觸發
  static const int kHabitCooldownHours = 16;

  /// 習慣不足時仍會繼續學習，但最多每 72h 提供一次學習機會。
  static const int kSetupRetryHours = 72;

  /// 推測作息時最多回看幾天、幾件時間線上的事。
  static const int kTimelineClueDays = 7;
  static const int kTimelineClueEvents = 15;

  /// 粗粒度時段最多每 30 分鐘重新評估一次。
  static const int kDayPhaseEvaluationMinutes = 30;

  /// 未解決的同一組重複習慣，最多每 12h 提醒一次。這只限制整理提示，
  /// 不會擋住當前時段提醒、校準或構建提示。
  static const int kDedupPromptCooldownHours = 12;

  /// 白名單：免 16h 冷卻（可早晚各一次）
  static const kBidailyKeywords = ['洗澡', '刷牙', '上廁所', '運動'];

  /// 校準頻率遞減：(天數門檻, 間隔天數)
  ///   0~14天：每 3 天
  ///   15~89天：每 7 天
  ///   90天+：每 15 天
  static const _calibrateSchedule = [
    (15, 3),
    (90, 7),
    (-1, 15), // -1 = 之後全部
  ];

  // ─────────────────────────────────────────────
  // A. 存儲（懶建欄）
  // ─────────────────────────────────────────────

  static bool _columnEnsured = false;

  /// 確保 characters 表有 bio_clock 欄
  static Future<void> _ensureColumn() async {
    if (_columnEnsured) return;
    final db = await DatabaseHelper.database;
    try {
      await db.rawQuery("SELECT bio_clock FROM characters LIMIT 1");
    } catch (_) {
      await db.execute(
        "ALTER TABLE characters ADD COLUMN bio_clock TEXT DEFAULT ''",
      );
    }
    _columnEnsured = true;
  }

  /// 讀取角色的生物鐘數據
  static Future<BioClockData> _load(String characterId) async {
    await _ensureColumn();
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'characters',
      columns: ['bio_clock'],
      where: 'id = ?',
      whereArgs: [characterId],
    );
    if (rows.isEmpty) return BioClockData();
    final raw = rows.first['bio_clock'] as String? ?? '';
    if (raw.isEmpty) return BioClockData();
    try {
      return BioClockData.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return BioClockData();
    }
  }

  /// 寫回
  static Future<void> _save(String characterId, BioClockData data) async {
    await _ensureColumn();
    final db = await DatabaseHelper.database;
    await db.update(
      'characters',
      {'bio_clock': jsonEncode(data.toJson())},
      where: 'id = ?',
      whereArgs: [characterId],
    );
  }

  static Future<List<ClockHabit>> listHabits(String characterId) async {
    final data = await _load(characterId);
    final habits = data.habits.map((habit) => habit.copyWith()).toList();
    habits.sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
    return habits;
  }

  static Future<int?> manualSleepMinutes(String characterId) async =>
      (await _load(characterId)).manualSleepMinutes;

  static Future<bool> updateHabit(
    String characterId,
    int habitId, {
    required int hour,
    required int minute,
    required String content,
    required List<String> keywords,
  }) async {
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return false;
    final normalizedContent = content.trim();
    final normalizedKeywords = keywords
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();
    if (normalizedContent.isEmpty || normalizedKeywords.isEmpty) return false;
    final data = await _load(characterId);
    final index = data.habits.indexWhere((habit) => habit.id == habitId);
    if (index < 0) return false;
    data.habits[index] = data.habits[index].copyWith(
      hour: hour,
      minute: minute,
      content: normalizedContent,
      keywords: normalizedKeywords,
      source: 'manual',
    );
    await _save(characterId, data);
    return true;
  }

  static Future<void> setHabitPaused(
    String characterId,
    int habitId,
    bool paused,
  ) async {
    final data = await _load(characterId);
    final index = data.habits.indexWhere((habit) => habit.id == habitId);
    if (index < 0 || data.habits[index].paused == paused) return;
    data.habits[index] = data.habits[index].copyWith(paused: paused);
    await _save(characterId, data);
  }

  static Future<void> deleteHabit(String characterId, int habitId) async {
    final data = await _load(characterId);
    data.habits.removeWhere((habit) => habit.id == habitId);
    data.pendingDedup.removeWhere(
      (pending) =>
          pending.existingId == habitId || pending.newHabit.id == habitId,
    );
    await _save(characterId, data);
  }

  static Future<void> setManualSleepTime(
    String characterId, {
    int? hour,
    int? minute,
  }) async {
    if ((hour == null) != (minute == null)) {
      throw ArgumentError('hour and minute must both be set or both be null');
    }
    if (hour != null && (hour < 0 || hour > 23 || minute! < 0 || minute > 59)) {
      throw ArgumentError('invalid sleep time');
    }
    final data = await _load(characterId);
    data.manualSleepMinutes = hour == null ? null : hour * 60 + minute!;
    data.lastManualSleepTriggeredAt = null;
    await _save(characterId, data);
  }

  // ─────────────────────────────────────────────
  // B. 寫入 + 去重
  // ─────────────────────────────────────────────

  /// 寫入一條新習慣。返回 true 表示寫入成功，false 表示已滿或無效。
  /// 關鍵詞重複時不立即刪除，放入 pendingDedup 等下一輪讓模型選。
  static Future<bool> addHabit(
    String characterId, {
    required int hour,
    required int minute,
    required String content,
    required List<String> keywords,
    String source = 'learned',
    String visibleReply = '',
    String userName = '',
  }) async {
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return false;
    if (content.isEmpty || keywords.isEmpty) return false;
    if (source != 'manual' &&
        !BioClockRoutineEvidence.isOwnRoutine(
          visibleReply: visibleReply,
          content: content,
          userName: userName,
        )) {
      return false;
    }

    final data = await _load(characterId);

    // 上限檢查
    if (data.habits.length >= kMaxHabits) return false;

    final now = DateTime.now();
    final habit = ClockHabit(
      id: data.nextId,
      hour: hour,
      minute: minute,
      content: content,
      keywords: keywords,
      createdAt: now,
      source: source,
    );
    data.nextId++;

    // 初次記錄
    data.firstClockAt ??= now;

    // 關鍵詞去重檢測
    final overlap = _findKeywordOverlap(data.habits, keywords);
    if (overlap != null) {
      // 有重複 → 放入待去重，兩條都保留，下一輪讓模型選
      data.habits.add(habit);
      data.pendingDedup.add(
        PendingDedup(existingId: overlap.id, newHabit: habit),
      );
    } else {
      data.habits.add(habit);
    }

    await _save(characterId, data);
    return true;
  }

  /// 找關鍵詞重複的既有習慣
  static ClockHabit? _findKeywordOverlap(
    List<ClockHabit> habits,
    List<String> newKeywords,
  ) {
    for (final h in habits) {
      for (final kw in h.keywords) {
        if (newKeywords.contains(kw)) return h;
      }
    }
    return null;
  }

  /// 去重選擇：保留指定 id 的習慣，刪除 pendingDedup 中的另一條
  static Future<void> resolveDedup(String characterId, int keepId) async {
    final data = await _load(characterId);
    if (data.pendingDedup.isEmpty) return;

    // 找出這次去重涉及的兩個 id
    final pending = data.pendingDedup.firstWhere(
      (d) => d.existingId == keepId || d.newHabit.id == keepId,
      orElse: () => data.pendingDedup.first,
    );

    final removeId = keepId == pending.existingId
        ? pending.newHabit.id
        : pending.existingId;
    data.habits.removeWhere((h) => h.id == removeId);
    data.pendingDedup.removeWhere(
      (d) => d.existingId == keepId || d.newHabit.id == keepId,
    );
    if (data.lastDedupPromptKey == _dedupKey(pending)) {
      data.lastDedupPromptKey = null;
      data.lastDedupPromptAt = null;
    }

    await _save(characterId, data);
  }

  /// 兜底去重：24h 後 app 啟動時調用，概率淘汰未處理的重複
  static Future<void> fallbackDedup(String characterId) async {
    final data = await _load(characterId);
    if (data.pendingDedup.isEmpty) return;

    final rng = Random();
    final toRemove = <int>{};

    for (final d in data.pendingDedup) {
      // 50% 概率留 existing，50% 留 new
      final removeId = rng.nextBool() ? d.newHabit.id : d.existingId;
      toRemove.add(removeId);
    }
    data.habits.removeWhere((h) => toRemove.contains(h.id));
    data.pendingDedup.clear();
    data.lastDedupPromptKey = null;
    data.lastDedupPromptAt = null;

    await _save(characterId, data);
  }

  // ─────────────────────────────────────────────
  // C. 觸發（±2h 窗口、冷卻、白名單）
  // ─────────────────────────────────────────────

  /// 檢查是否該注入生物鐘提示。生成階段只讀；只有請求成功後
  /// [DeferredPrompt.commit] 才更新 lastInjectAt / lastTriggeredAt。
  /// 習慣清單（靜態注入用）。
  /// 模型以前看不到本地已存的習慣 → 反覆記重複條目，dedup 只能事後補救。
  /// 清單放靜態 prompt：模型隨時看得到 ①②③ 全貌，從根上不重複；
  /// 清單變化頻率低，緩存只在真的增刪改時重建一次。
  /// 「此刻時段觸發」的提醒仍走動態（triggerPrompt），職責分開。
  static Future<String> habitListPrompt(String characterId) async {
    final data = await _load(characterId);
    final active = data.habits.where((habit) => !habit.paused).toList();
    if (active.isEmpty && data.manualSleepMinutes == null) return '';
    final sorted = [...active]
      ..sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
    final buf = StringBuffer();
    buf.writeln(
      L.pick(
        en: '【Your own bio-clock habits (${active.length}/$kMaxHabits active, character only — not the user)】',
        zhTW: '【你自己的生物鐘習慣（角色本人作息，非 user；啟用 ${active.length}/$kMaxHabits 條）】',
        zhCN: '【你自己的生物钟习惯（角色本人作息，非 user；启用 ${active.length}/$kMaxHabits 条）】',
      ),
    );
    if (data.manualSleepMinutes case final sleepMinutes?) {
      final hh = (sleepMinutes ~/ 60).toString().padLeft(2, '0');
      final mm = (sleepMinutes % 60).toString().padLeft(2, '0');
      buf.writeln(
        L.pick(
          en: '★ $hh:$mm explicit sleep schedule (always authoritative)',
          zhTW: '★ $hh:$mm 明確設定的睡眠時間（永遠優先）',
          zhCN: '★ $hh:$mm 明确设定的睡眠时间（永远优先）',
        ),
      );
    }
    for (final h in sorted) {
      final hh = h.hour.toString().padLeft(2, '0');
      final mm = h.minute.toString().padLeft(2, '0');
      buf.writeln(
        '${_circledNum(h.id)} $hh:$mm ${h.content}'
        '${h.keywords.isNotEmpty ? ' @${h.keywords.join(",")}' : ''}',
      );
    }
    buf.writeln(
      L.pick(
        en: 'Check this list before adding <clock> — no duplicates. Use <clock_update> to modify, <clock_del> to remove.',
        zhTW:
            '新增 <clock> 前先看這份清單，同類習慣不要重複記；要改用 <clock_update>，要刪用 <clock_del>。',
      ),
    );
    return buf.toString().trimRight();
  }

  /// 當前全部習慣的 id 集合（開窗快照用）
  static Future<Set<int>> habitIds(String characterId) async {
    final data = await _load(characterId);
    return data.habits.map((h) => h.id).toSet();
  }

  /// 窗口增量（動態注入）：列出 id 不在快照裡的習慣＝本窗口新記的。
  /// 快照凍結在靜態保緩存穩定，新增走這裡跟著最新消息走，
  /// 下次開窗快照重拍自然合併——增量方案。
  static Future<String> habitDeltaPrompt(
    String characterId,
    Set<int> knownIds,
  ) async {
    final data = await _load(characterId);
    final fresh =
        data.habits.where((h) => !h.paused && !knownIds.contains(h.id)).toList()
          ..sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
    if (fresh.isEmpty) return '';
    final buf = StringBuffer();
    buf.writeln(
      L.pick(
        en: '【Your routines recorded in this window】',
        zhTW: '【本窗口新記的你的作息】',
        zhCN: '【本窗口新记的你的作息】',
      ),
    );
    for (final h in fresh) {
      final hh = h.hour.toString().padLeft(2, '0');
      final mm = h.minute.toString().padLeft(2, '0');
      buf.writeln(
        '${_circledNum(h.id)} $hh:$mm ${h.content}'
        '${h.keywords.isNotEmpty ? ' @${h.keywords.join(",")}' : ''}',
      );
    }
    return buf.toString().trimRight();
  }

  static Future<DeferredPrompt> triggerPrompt(String characterId) async {
    final data = await _load(characterId);
    final activeHabits = data.habits.where((habit) => !habit.paused).toList();
    if (activeHabits.isEmpty && data.manualSleepMinutes == null) {
      return DeferredPrompt.empty();
    }

    final now = DateTime.now();

    // 3h 注入冷卻
    if (data.lastInjectAt != null) {
      final elapsed = now.difference(data.lastInjectAt!).inHours;
      if (elapsed < kInjectCooldownHours) return DeferredPrompt.empty();
    }

    // 查 ±2h 窗口內的習慣
    final nowMinutes = now.hour * 60 + now.minute;
    final matched = <ClockHabit>[];

    for (final h in activeHabits) {
      if (data.manualSleepMinutes != null && _isSleepHabit(h)) continue;
      if (!_inWindow(nowMinutes, h.totalMinutes, kTriggerWindowHours * 60)) {
        continue;
      }

      // 冷卻檢查
      if (h.lastTriggeredAt != null) {
        final cooldown = now.difference(h.lastTriggeredAt!).inHours;
        final isBidaily = h.keywords.any(
          (kw) => kBidailyKeywords.any((bk) => kw.contains(bk)),
        );
        if (!isBidaily && cooldown < kHabitCooldownHours) continue;
        if (isBidaily && cooldown < 6) continue; // 早晚至少隔 6h
      }

      matched.add(h);
    }

    final manualSleepMinutes = data.manualSleepMinutes;
    if (manualSleepMinutes != null &&
        _inWindow(nowMinutes, manualSleepMinutes, kTriggerWindowHours * 60) &&
        (data.lastManualSleepTriggeredAt == null ||
            now.difference(data.lastManualSleepTriggeredAt!).inHours >=
                kHabitCooldownHours)) {
      matched.add(
        ClockHabit(
          id: -1,
          hour: manualSleepMinutes ~/ 60,
          minute: manualSleepMinutes % 60,
          content: L.pick(
            en: 'your explicit sleep schedule',
            zhTW: '你明確設定的睡眠時間',
          ),
          keywords: const <String>['sleep'],
          createdAt: now,
          source: 'manual',
        ),
      );
    }

    if (matched.isEmpty) return DeferredPrompt.empty();

    // 取最接近當前時間的那條
    matched.sort((a, b) {
      final dA = _minuteDistance(nowMinutes, a.totalMinutes);
      final dB = _minuteDistance(nowMinutes, b.totalMinutes);
      return dA.compareTo(dB);
    });
    final pick = matched.first;

    final pickTime =
        '${pick.hour.toString().padLeft(2, '0')}:${pick.minute.toString().padLeft(2, '0')}';
    final prompt =
        '${L.pick(en: '【Bio Clock Reminder】You have a habit around ', zhTW: '【生物鐘提醒】你在 ')}$pickTime${L.pick(en: ': ', zhTW: ' 左右有習慣：')}${pick.content}${L.pick(en: ' (This is the habit time, not the current time; follow 【Time】 for the current time.)', zhTW: '（這是習慣時間，不是現在的時間，以【時間】為準）')}';
    final pickedId = pick.id;
    return DeferredPrompt(
      prompt,
      onCommit: () async {
        final latest = await _load(characterId);
        if (pickedId == -1) {
          if (latest.manualSleepMinutes != manualSleepMinutes) return;
          if (latest.lastManualSleepTriggeredAt == null ||
              latest.lastManualSleepTriggeredAt!.isBefore(now)) {
            latest.lastManualSleepTriggeredAt = now;
          }
        } else {
          final current = latest.habits
              .where((h) => h.id == pickedId)
              .firstOrNull;
          if (current == null || current.paused) return;
          if (current.lastTriggeredAt == null ||
              current.lastTriggeredAt!.isBefore(now)) {
            current.lastTriggeredAt = now;
          }
        }
        if (latest.lastInjectAt == null || latest.lastInjectAt!.isBefore(now)) {
          latest.lastInjectAt = now;
        }
        await _save(characterId, latest);
      },
    );
  }

  /// 時間窗口判定（處理跨午夜）
  static bool _inWindow(int nowMin, int targetMin, int windowMin) {
    final diff = (nowMin - targetMin).abs();
    return diff <= windowMin || (1440 - diff) <= windowMin;
  }

  /// 分鐘距離（跨午夜安全）
  static int _minuteDistance(int a, int b) {
    final diff = (a - b).abs();
    return diff < 720 ? diff : 1440 - diff;
  }

  static bool _isSleepHabit(ClockHabit habit) => habit.keywords.any((keyword) {
    final value = keyword.toLowerCase();
    return value.contains('睡') || value.contains('sleep');
  });

  // ─────────────────────────────────────────────
  // D. 校準（頻率遞減）
  // ─────────────────────────────────────────────

  /// 檢查是否該發校準 prompt。生成階段只讀；請求成功後才提交時間。
  static Future<DeferredPrompt> calibratePrompt(String characterId) async {
    final data = await _load(characterId);
    final activeHabits = data.habits.where((habit) => !habit.paused).toList();
    if (activeHabits.isEmpty) {
      return DeferredPrompt.empty();
    }

    final now = DateTime.now();

    // 首次寫入前不校準
    if (data.firstClockAt == null) return DeferredPrompt.empty();

    // 計算角色年齡（天）和校準間隔
    final ageDays = now.difference(data.firstClockAt!).inDays;
    int interval = 15; // 預設最長
    for (final (threshold, days) in _calibrateSchedule) {
      if (threshold < 0 || ageDays < threshold) {
        interval = days;
        break;
      }
    }

    // 是否到期
    if (data.lastCalibrateAt == null) {
      final sinceFirst = now.difference(data.firstClockAt!).inDays;
      if (sinceFirst < interval) return DeferredPrompt.empty();
    } else {
      final sinceLast = now.difference(data.lastCalibrateAt!).inDays;
      if (sinceLast < interval) return DeferredPrompt.empty();
    }

    // 組裝校準 prompt
    final buf = StringBuffer();
    buf.writeln(
      L.pick(
        en: '【Bio Clock Calibration】These are your current routines. Use a tag only if you want to adjust one; otherwise leave them unchanged:',
        zhTW: '【生物鐘校準】以下是你目前的作息習慣，如有想調整的用標籤回覆，沒有就不用動：',
        zhCN: '【生物钟校准】以下是你目前的作息习惯，如有想调整的用标签回复，没有就不用动：',
      ),
    );
    for (final h in activeHabits) {
      final timeStr =
          '${h.hour.toString().padLeft(2, '0')}:${h.minute.toString().padLeft(2, '0')}';
      buf.writeln('${_circledNum(h.id)} $timeStr ${h.content}');
    }
    buf.writeln(
      L.pick(
        en: 'Format: <clock_update>${_circledNum(1)}|HH:MM new content @keywords</clock_update> or <clock_del>${_circledNum(1)}</clock_del>, or add <clock>HH:MM content @keywords</clock>.',
        zhTW:
            '格式：<clock_update>${_circledNum(1)}|HH:MM 新內容 @關鍵詞</clock_update> 或 <clock_del>${_circledNum(1)}</clock_del> 或新增 <clock>HH:MM 內容 @關鍵詞</clock>',
        zhCN:
            '格式：<clock_update>${_circledNum(1)}|HH:MM 新内容 @关键词</clock_update> 或 <clock_del>${_circledNum(1)}</clock_del> 或新增 <clock>HH:MM 内容 @关键词</clock>',
      ),
    );
    buf.writeln(
      L.pick(
        en: 'Change only what you genuinely think should change; no update is required.',
        zhTW: '只改你真的覺得該改的，不需要每次都動。',
      ),
    );
    buf.writeln(_routineEvidenceRule());
    final clue = await _timelineClue(characterId, now);
    if (clue.isNotEmpty) buf.writeln(clue);
    buf.write(
      L.pick(
        en: 'Put tags directly at the end of the reply. Do not discuss or plan routine adjustments in the thought process.',
        zhTW: '標籤直接打在回覆末尾，不要在思考過程中討論或規劃習慣的調整。',
        zhCN: '标签直接打在回复末尾，不要在思考过程中讨论或规划习惯的调整。',
      ),
    );

    return DeferredPrompt(
      buf.toString(),
      onCommit: () async {
        final latest = await _load(characterId);
        if (latest.lastCalibrateAt == null ||
            latest.lastCalibrateAt!.isBefore(now)) {
          latest.lastCalibrateAt = now;
          await _save(characterId, latest);
        }
      },
    );
  }

  /// 去重提問 prompt（pendingDedup 非空時注入）。生成階段只讀；同一組
  /// 重複項只有在提示成功送達後才進入冷卻，失敗請求仍可重試。
  static Future<DeferredPrompt> dedupPrompt(String characterId) async {
    final data = await _load(characterId);
    if (data.pendingDedup.isEmpty) return DeferredPrompt.empty();

    final d = data.pendingDedup.first;
    final dedupKey = _dedupKey(d);
    final existing = data.habits.where((h) => h.id == d.existingId).firstOrNull;
    if (existing == null) {
      // 已被清理，跳過
      data.pendingDedup.removeAt(0);
      if (data.lastDedupPromptKey == dedupKey) {
        data.lastDedupPromptKey = null;
        data.lastDedupPromptAt = null;
      }
      await _save(characterId, data);
      return DeferredPrompt.empty();
    }

    final now = DateTime.now();
    if (data.lastDedupPromptKey == dedupKey &&
        data.lastDedupPromptAt != null &&
        now.difference(data.lastDedupPromptAt!).inHours <
            kDedupPromptCooldownHours) {
      return DeferredPrompt.empty();
    }

    final tA =
        '${existing.hour.toString().padLeft(2, '0')}:${existing.minute.toString().padLeft(2, '0')}';
    final tB =
        '${d.newHabit.hour.toString().padLeft(2, '0')}:${d.newHabit.minute.toString().padLeft(2, '0')}';

    final header = L.pick(
      en: '【Bio Clock Cleanup】You recorded duplicate routines:',
      zhTW: '【生物鐘整理】你記錄了以下重複的習慣：',
    );
    final instruction = L.pick(
      en: 'Use <clock_keep>①</clock_keep> or <clock_keep>②</clock_keep> to choose which one to keep; the other will be removed.\nPut the tag directly at the end of the reply and do not discuss it in the thought process.',
      zhTW:
          '請用 <clock_keep>①</clock_keep> 或 <clock_keep>②</clock_keep> 選擇保留哪一條，另一條會被移除。\n標籤直接打在回覆末尾，不要在思考過程中討論。',
      zhCN:
          '请用 <clock_keep>①</clock_keep> 或 <clock_keep>②</clock_keep> 选择保留哪一条，另一条会被移除。\n标签直接打在回复末尾，不要在思考过程中讨论。',
    );
    final prompt =
        '$header\n① $tA ${existing.content}\n② $tB ${d.newHabit.content}\n$instruction';
    return DeferredPrompt(
      prompt,
      onCommit: () async {
        final latest = await _load(characterId);
        final stillPending = latest.pendingDedup.any(
          (pending) => _dedupKey(pending) == dedupKey,
        );
        if (!stillPending) return;
        if (latest.lastDedupPromptKey != dedupKey ||
            latest.lastDedupPromptAt == null ||
            latest.lastDedupPromptAt!.isBefore(now)) {
          latest.lastDedupPromptKey = dedupKey;
          latest.lastDedupPromptAt = now;
          await _save(characterId, latest);
        }
      },
    );
  }

  static String _dedupKey(PendingDedup pending) =>
      '${pending.existingId}:${pending.newHabit.id}';

  static String _circledNum(int n) {
    const nums = ['①', '②', '③', '④', '⑤', '⑥', '⑦', '⑧', '⑨', '⑩'];
    return n > 0 && n <= nums.length ? nums[n - 1] : '($n)';
  }

  // ─────────────────────────────────────────────
  // E. 標籤處理（processReply）
  // ─────────────────────────────────────────────

  static final _clockRe = RegExp(r'<clock>([\s\S]*?)</clock>', multiLine: true);
  static final _clockKeepRe = RegExp(
    r'<clock_keep>([\s\S]*?)</clock_keep>',
    multiLine: true,
  );
  static final _clockUpdateRe = RegExp(
    r'<clock_update\b[^>]*>([\s\S]*?)</clock_update>',
    multiLine: true,
  );
  static final _clockDelRe = RegExp(
    r'<clock_del>([\s\S]*?)</clock_del>',
    multiLine: true,
  );
  static final _toolCallsRe = RegExp(
    r'<tool_calls?>[\s\S]*?</tool_calls?>',
    multiLine: true,
    caseSensitive: false,
  );

  /// 本輪處理日誌
  static final List<String> lastActionLog = <String>[];

  /// Returns this turn's UI log exactly once, then clears it. Calling this
  /// while the ability is disabled also discards any stale previous-turn log.
  static List<String> consumeLastActionLog() {
    final result = List<String>.unmodifiable(lastActionLog);
    lastActionLog.clear();
    return result;
  }

  /// 處理回覆中的 clock 標籤。返回剝離後的文本。
  static Future<String> processReply(
    String text, {
    required String characterId,
    String userName = '',
  }) async {
    lastActionLog.clear();
    if (!text.contains('<clock') &&
        !text.contains('<clock_keep>') &&
        !text.toLowerCase().contains('<tool_call')) {
      return text;
    }
    var out = text;
    final visibleReply = VisibleModelOutput.finalOnly(
      text.toLowerCase().contains('<inner_voice')
          ? ThinkingModePolicy.keepHandwrittenThinking(text)
          : text,
    );

    // <clock>HH:MM 內容 @關鍵詞</clock> → 寫入新習慣
    for (final m in _clockRe.allMatches(text)) {
      final raw = m.group(1)!.trim();
      final parsed = _parseClockTag(raw);
      if (parsed == null) continue;
      final ok = await addHabit(
        characterId,
        hour: parsed.hour,
        minute: parsed.minute,
        content: parsed.content,
        keywords: parsed.keywords,
        visibleReply: visibleReply,
        userName: userName,
      );
      if (ok) {
        lastActionLog.add(
          '🕐 記錄習慣 ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')} ${parsed.content}',
        );
      }
    }
    out = out.replaceAll(_clockRe, '');

    // <clock_keep>①</clock_keep> → 去重選擇
    for (final m in _clockKeepRe.allMatches(text)) {
      final choice = m.group(1)!.trim();
      final data = await _load(characterId);
      if (data.pendingDedup.isEmpty) continue;

      final d = data.pendingDedup.first;
      final keepId = choice.contains('①') ? d.existingId : d.newHabit.id;
      await resolveDedup(characterId, keepId);
      lastActionLog.add('🕐 去重保留 #$keepId');
    }
    out = out.replaceAll(_clockKeepRe, '');

    // <clock_update>①|HH:MM 新內容 @關鍵詞</clock_update> → 校準更新
    for (final m in _clockUpdateRe.allMatches(text)) {
      final raw = m.group(1)!.trim();
      final pipeIdx = raw.indexOf('|');
      if (pipeIdx < 0) continue;

      final idxStr = raw.substring(0, pipeIdx).trim();
      final idx = _parseCircledIdx(idxStr);
      if (idx == null) continue;

      final newContent = raw.substring(pipeIdx + 1).trim();
      final parsed = _parseClockTag(newContent);
      if (parsed == null) continue;
      await _updateLearnedHabit(
        characterId,
        idx + 1,
        parsed,
        visibleReply,
        userName,
      );
    }
    out = out.replaceAll(_clockUpdateRe, '');

    // <clock_del>①</clock_del> → 校準刪除
    for (final m in _clockDelRe.allMatches(text)) {
      final idxStr = m.group(1)!.trim();
      final idx = _parseCircledIdx(idxStr);
      if (idx == null) continue;

      final data = await _load(characterId);
      final habitId = idx + 1;
      final pos = data.habits.indexWhere((h) => h.id == habitId);
      if (pos == -1) continue;
      final removed = data.habits.removeAt(pos);
      data.pendingDedup.removeWhere(
        (pending) =>
            pending.existingId == habitId || pending.newHabit.id == habitId,
      );
      await _save(characterId, data);
      lastActionLog.add('🕐 刪除習慣 ${removed.content}');
    }
    out = out.replaceAll(_clockDelRe, '');

    for (final m in _toolCallsRe.allMatches(text)) {
      await _processToolCallBlock(
        characterId,
        m.group(0)!,
        visibleReply,
        userName,
      );
    }
    out = out.replaceAll(_toolCallsRe, '');

    return out.trim();
  }

  static Future<void> _updateLearnedHabit(
    String characterId,
    int habitId,
    _ClockParsed parsed,
    String visibleReply,
    String userName,
  ) async {
    if (!BioClockRoutineEvidence.isOwnRoutine(
      visibleReply: visibleReply,
      content: parsed.content,
      userName: userName,
    )) {
      return;
    }
    final data = await _load(characterId);
    // 圈號為持久 habit ID，刪過記錄後不能用列表位置更新。
    final pos = data.habits.indexWhere((habit) => habit.id == habitId);
    if (pos == -1) return;
    data.habits[pos] = data.habits[pos].copyWith(
      hour: parsed.hour,
      minute: parsed.minute,
      content: parsed.content,
      keywords: parsed.keywords,
    );
    await _save(characterId, data);
    lastActionLog.add('🕐 更新習慣 ${_circledNum(habitId)} → ${parsed.content}');
  }

  /// 解析 `<clock>` 標籤內容：HH:MM 內容 @關鍵詞1,關鍵詞2
  static _ClockParsed? _parseClockTag(String raw) {
    // 格式：20:00 洗澡 @洗澡,浴室
    final timeMatch = RegExp(r'^(\d{1,2}):(\d{2})\s+').firstMatch(raw);
    if (timeMatch == null) return null;

    final hour = int.tryParse(timeMatch.group(1)!);
    final minute = int.tryParse(timeMatch.group(2)!);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    final rest = raw.substring(timeMatch.end);
    final atIdx = rest.indexOf('@');
    String content;
    List<String> keywords;

    if (atIdx >= 0) {
      content = rest.substring(0, atIdx).trim();
      keywords = rest
          .substring(atIdx + 1)
          .split(RegExp(r'[,，]'))
          .map((k) => k.trim())
          .where((k) => k.isNotEmpty)
          .toList();
    } else {
      content = rest.trim();
      // 沒有 @，用內容本身做關鍵詞
      keywords = [content];
    }

    if (content.isEmpty) return null;
    return _ClockParsed(
      hour: hour,
      minute: minute,
      content: content,
      keywords: keywords,
    );
  }

  static Future<void> _processToolCallBlock(
    String characterId,
    String block,
    String visibleReply,
    String userName,
  ) async {
    final nameMatch = RegExp(
      r'''name\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(block);
    final name = nameMatch?.group(1)?.trim().toLowerCase();
    if (name == null) return;

    String? param(String key) {
      final m = RegExp(
        '<parameter\\s+name\\s*=\\s*["\\\']$key["\\\']\\s*>([\\s\\S]*?)</parameter>',
        caseSensitive: false,
      ).firstMatch(block);
      return m?.group(1)?.trim();
    }

    if (name == 'clock') {
      final time = param('time') ?? param('at') ?? '';
      final content = param('content') ?? param('activity') ?? '';
      final keywordsRaw = param('keywords') ?? param('keyword') ?? content;
      final parsed = _parseClockTag(
        '${time.trim()} ${content.trim()} @${keywordsRaw.trim()}',
      );
      if (parsed == null) return;
      final ok = await addHabit(
        characterId,
        hour: parsed.hour,
        minute: parsed.minute,
        content: parsed.content,
        keywords: parsed.keywords,
        visibleReply: visibleReply,
        userName: userName,
      );
      if (ok) {
        lastActionLog.add(
          '🕐 記錄習慣 ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')} ${parsed.content}',
        );
      }
      return;
    }

    if (name == 'clock_keep') {
      final choice = param('choice') ?? param('keep') ?? '';
      final data = await _load(characterId);
      if (data.pendingDedup.isEmpty) return;
      final d = data.pendingDedup.first;
      final keepId = choice.contains('①') || choice == '1'
          ? d.existingId
          : d.newHabit.id;
      await resolveDedup(characterId, keepId);
      lastActionLog.add('🕐 去重保留 #$keepId');
      return;
    }

    if (name == 'clock_update') {
      final idx = _parseCircledIdx(param('index') ?? param('id') ?? '');
      final time = param('time') ?? '';
      final content = param('content') ?? '';
      final keywordsRaw = param('keywords') ?? param('keyword') ?? content;
      final parsed = _parseClockTag('$time $content @$keywordsRaw');
      if (idx == null || parsed == null) return;
      await _updateLearnedHabit(
        characterId,
        idx + 1,
        parsed,
        visibleReply,
        userName,
      );
      return;
    }

    if (name == 'clock_del') {
      final idx = _parseCircledIdx(param('index') ?? param('id') ?? '');
      if (idx == null) return;
      final data = await _load(characterId);
      // 同 clock_update：圈號=durable id，按 id 刪
      final habitId = idx + 1;
      final pos = data.habits.indexWhere((h) => h.id == habitId);
      if (pos == -1) return;
      final removed = data.habits.removeAt(pos);
      data.pendingDedup.removeWhere(
        (pending) =>
            pending.existingId == habitId || pending.newHabit.id == habitId,
      );
      await _save(characterId, data);
      lastActionLog.add('🕐 刪除習慣 ${removed.content}');
    }
  }

  /// 解析圈號 ①②③... → 0-based index
  static int? _parseCircledIdx(String s) {
    const map = {
      '①': 0,
      '②': 1,
      '③': 2,
      '④': 3,
      '⑤': 4,
      '⑥': 5,
      '⑦': 6,
      '⑧': 7,
      '⑨': 8,
      '⑩': 9,
    };
    if (map.containsKey(s)) return map[s];
    // fallback: 純數字，或 _circledNum 對 id>10 產生的 "(n)" 括號格式
    // （id 單調遞增不重用，刪 N 條加 N 條後 id 會超過 10）
    final cleaned = s.replaceAll(RegExp(r'[()（）\s]'), '');
    final n = int.tryParse(cleaned);
    return n != null ? n - 1 : null;
  }

  // ─────────────────────────────────────────────
  // F. Ability Prompt
  // ─────────────────────────────────────────────

  /// 自動新增與更新共用同一個規則，與本地寫入檢查（只擋別人的、一次性的）對齊。
  static String _routineEvidenceRule() => L.pick(
    en: 'If something is part of your own regular life, record it with an approximate time; you do not have to state the habit in your visible reply. Write only what you do (e.g. 08:00, "drink coffee"). Skip the user\'s or anyone else\'s routine, one-off events and future plans.',
    zhTW:
        '屬於你自己生活裡固定會做的事，有大概的時間就可以記或更新，不必在正文裡特地說出來。內容只寫你做的事（例如 08:00、喝咖啡）。user 或別人的作息、只發生一次的事、還沒開始的計劃不要記。',
    zhCN:
        '属于你自己生活里固定会做的事，有大概的时间就可以记或更新，不必在正文里特地说出来。内容只写你做的事（例如 08:00、喝咖啡）。user 或别人的作息、只发生一次的事、还没开始的计划不要记。',
  );

  /// 教模型使用 clock.record（工具清單式）。
  static String abilityPrompt() {
    final prompt = L.pick(
      en: '''■ Bio Clock (Character's Own Routine)
  {"type":"clock.record","arguments":{"time":"HH:MM","content":"activity","keywords":["keyword"]}}
  Record ONLY YOUR OWN (the character's) stable daily routines when they naturally appear: sleep, meals, shower, work, commute, exercise, medicine, recurring care.
  Never record the user's schedule or habits into your bio clock. Private actions are invisible; never explain them in the normal reply. Up to 10 habits.''',
      zhTW: '''■ 生物鐘（角色本人的作息）
  {"type":"clock.record","arguments":{"time":"HH:MM","content":"活動內容","keywords":["關鍵詞"]}}
  只記錄「你自己（角色本人）」自然出現的穩定作息：睡覺、吃飯、洗澡、工作、通勤、運動、吃藥、固定照顧等。
  不要把 user 的作息記進你的生物鐘。私有動作對 user 不可見；正文不要解釋你在記錄。上限 10 條。''',
      zhCN: '''■ 生物钟（角色本人的作息）
  {"type":"clock.record","arguments":{"time":"HH:MM","content":"活动内容","keywords":["关键词"]}}
  只记录“你自己（角色本人）”自然出现的稳定作息：睡觉、吃饭、洗澡、工作、通勤、运动、吃药、固定照顾等。
  不要把 user 的作息记进你的生物钟。私有动作对 user 不可见；正文不要解释你在记录。上限 10 条。''',
    );
    return '$prompt\n${_routineEvidenceRule()}';
  }

  // ─────────────────────────────────────────────
  // G. 疲勞追蹤（作息偏差 → 健康影響）
  // ─────────────────────────────────────────────

  /// 舊版 API 保留給既有呼叫點；v2 不再從聊天時間推測疲勞或健康狀況。
  static Future<void> recordLastChatTime(String characterId) async {}

  static Future<int> fatigueLevel(String characterId) async => 0;

  static Future<String> fatiguePrompt(String characterId) async => '';

  static Future<DeferredPrompt> dayPhasePrompt(
    String characterId, {
    DateTime? at,
  }) async {
    final data = await _load(characterId);
    final now = at ?? DateTime.now();
    if (data.lastDayPhaseEvaluatedAt != null &&
        now.difference(data.lastDayPhaseEvaluatedAt!).inMinutes <
            kDayPhaseEvaluationMinutes) {
      return DeferredPrompt.empty();
    }
    if (data.lastInjectAt != null &&
        now.difference(data.lastInjectAt!).inHours < kInjectCooldownHours) {
      return DeferredPrompt.empty();
    }

    final phase = switch (now.hour) {
      >= 5 && < 9 => ('early_morning', 'early morning', '清晨'),
      >= 9 && < 12 => ('morning', 'morning', '上午'),
      >= 12 && < 14 => ('noon', 'midday', '中午'),
      >= 14 && < 18 => ('afternoon', 'afternoon', '午後'),
      >= 18 && < 22 => ('evening', 'evening', '傍晚到夜間'),
      _ => ('late_night', 'late night', '深夜'),
    };
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final phaseKey = '$date:${phase.$1}';
    if (data.lastDayPhaseKey == phaseKey) {
      data.lastDayPhaseEvaluatedAt = now;
      await _save(characterId, data);
      return DeferredPrompt.empty();
    }

    final prompt = L.pick(
      en: '【Daily rhythm】It is ${phase.$2} locally. This is neutral context, not a health inference; use it only if it fits naturally.',
      zhTW: '【生活節律】本地現在是${phase.$3}。這只是中性的時段背景，不是健康推測；自然合適時才引用，也可以忽略。',
      zhCN:
          '【生活节律】本地现在是${L.simplifyPromptTemplate(phase.$3)}。这只是中性的时段背景，不是健康推测；自然合适时才引用，也可以忽略。',
    );
    return DeferredPrompt(
      prompt,
      onCommit: () async {
        final latest = await _load(characterId);
        latest.lastDayPhaseKey = phaseKey;
        latest.lastDayPhaseEvaluatedAt = now;
        if (latest.lastInjectAt == null || latest.lastInjectAt!.isBefore(now)) {
          latest.lastInjectAt = now;
        }
        await _save(characterId, latest);
      },
    );
  }

  // ─────────────────────────────────────────────
  // H. 前 7 天生物鐘構建提示
  // ─────────────────────────────────────────────

  /// 本輪生物鐘提示的單一入口。實際時段提醒永遠優先；同一組去重提示
  /// 成功送達後會冷卻，不能長期阻塞校準與構建提示。
  static Future<DeferredPrompt> turnPrompt(String characterId) async {
    final trigger = await triggerPrompt(characterId);
    if (trigger.isNotEmpty) return trigger;

    final dedup = await dedupPrompt(characterId);
    if (dedup.isNotEmpty) return dedup;

    final calibration = await calibratePrompt(characterId);
    if (calibration.isNotEmpty) return calibration;

    final setup = await setupPrompt(characterId);
    if (setup.isNotEmpty) return setup;

    return dayPhasePrompt(characterId);
  }

  /// 時間線上近期的事，給角色推測自己的作息；只跟著學習與校準提示走，不是每輪都帶。
  ///
  /// 時間線只存日期，鐘點取自來源訊息；事情不是當天說的就不寫鐘點。
  static Future<String> _timelineClue(String characterId, DateTime now) async {
    if (!await MemorySettings.getTimelineEnabled()) return '';
    final events = await CharacterTimelineService.getEvents(
      characterId,
      from: now.subtract(const Duration(days: kTimelineClueDays)),
      limit: kTimelineClueEvents,
    );
    // 只有一件看不出規律。
    if (events.length < 2) return '';

    final sourceIds = events
        .map((event) => event['source_message_id'])
        .whereType<int>()
        .toSet()
        .toList();
    final saidAt = <int, DateTime>{};
    if (sourceIds.isNotEmpty) {
      final db = await DatabaseHelper.database;
      final rows = await db.query(
        'messages',
        columns: ['id', 'created_at'],
        where: 'id IN (${List.filled(sourceIds.length, '?').join(',')})',
        whereArgs: sourceIds,
      );
      for (final row in rows) {
        saidAt[row['id'] as int] = DateTime.parse(
          row['created_at'] as String,
        ).toLocal();
      }
    }

    String two(int value) => value.toString().padLeft(2, '0');
    final lines = events.reversed.map((event) {
      final day = DateTime.parse(event['created_at'] as String);
      final said = saidAt[event['source_message_id']];
      final sameDay =
          said != null &&
          said.year == day.year &&
          said.month == day.month &&
          said.day == day.day;
      final clock = sameDay ? ' ${two(said.hour)}:${two(said.minute)}' : '';
      return '· ${two(day.month)}-${two(day.day)}$clock ${event['value']}';
    });
    final intro = L.pick(
      en: 'Recent events on your timeline (clock times are when they were mentioned, not the current time). If things YOU do keep recurring around similar times, you may infer your own routine and record it with an approximate time. One occurrence is not a routine; if no pattern shows, record nothing:',
      zhTW:
          '你時間線上近期的事（鐘點是聊到它的時間，不是現在的時間）。裡面如果有你自己反覆在做、時段也相近的事，可以推測成你的作息，抓個大概時間記下。只出現一次的不算；看不出規律就不要記：',
      zhCN:
          '你时间线上近期的事（钟点是聊到它的时间，不是现在的时间）。里面如果有你自己反复在做、时段也相近的事，可以推测成你的作息，抓个大概时间记下。只出现一次的不算；看不出规律就不要记：',
    );
    return '$intro\n${lines.join('\n')}';
  }

  /// 習慣不足三條時持續提供低頻學習機會；不再於第七天永久停止。
  /// 最多每 72 小時成功送達一次，失敗請求不消耗機會。
  static Future<DeferredPrompt> setupPrompt(
    String characterId, {
    DateTime? at,
  }) async {
    final data = await _load(characterId);
    final activeCount = data.habits.where((habit) => !habit.paused).length;
    if (activeCount >= 3) return DeferredPrompt.empty();

    final now = at ?? DateTime.now();
    if (data.lastSetupPromptAt != null &&
        now.difference(data.lastSetupPromptAt!).inHours < kSetupRetryHours) {
      return DeferredPrompt.empty();
    }

    final hour = now.hour;
    final slot = switch (hour) {
      >= 6 && < 9 => 'breakfast',
      >= 11 && < 13 => 'lunch',
      >= 17 && < 19 => 'dinner',
      >= 22 || < 2 => 'sleep',
      _ => 'routine',
    };
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final deliveryKey = '$date:$slot';
    if (data.deliveredSetupKeys.contains(deliveryKey)) {
      return DeferredPrompt.empty();
    }

    late final String prompt;

    if (L.locale == 'en') {
      if (hour >= 6 && hour < 9) {
        prompt =
            '【Bio Clock Setup】Morning time. If your own breakfast/morning routine comes up naturally, record YOUR routine (not the user\'s) silently with <clock>HH:MM activity @keywords</clock>.';
      } else if (hour >= 11 && hour < 13) {
        prompt =
            '【Bio Clock Setup】Lunchtime. If your own midday meal routine comes up naturally, record YOUR routine (not the user\'s) silently with <clock>HH:MM activity @keywords</clock>.';
      } else if (hour >= 17 && hour < 19) {
        prompt =
            '【Bio Clock Setup】Evening mealtime. If your own dinner routine comes up naturally, record YOUR routine (not the user\'s) silently with <clock>HH:MM activity @keywords</clock>.';
      } else if (hour >= 22 || hour < 2) {
        prompt =
            '【Bio Clock Setup】Late evening. If your own sleep schedule comes up naturally, record YOUR routine (not the user\'s) silently with <clock>HH:MM activity @keywords</clock>.';
      } else {
        prompt =
            '【Bio Clock Setup】If this conversation naturally reveals one of YOUR OWN (the character\'s) stable routines, record it silently with <clock>HH:MM activity @keywords</clock>. Never record the user\'s routine; do not mention the tag.';
      }
    } else if (hour >= 6 && hour < 9) {
      prompt = L.pick(
        en: '',
        zhTW:
            '【生物鐘構建】早上時段，如果對話中自然帶出你自己的早餐或晨間固定作息，可用 <clock>HH:MM 活動內容 @關鍵詞</clock> 靜默記下（只記角色本人，不記 user）。',
        zhCN:
            '【生物钟构建】早上时段，如果对话中自然带出你自己的早餐或晨间固定作息，可用 <clock>HH:MM 活动内容 @关键词</clock> 静默记下（只记角色本人，不记 user）。',
      );
    } else if (hour >= 11 && hour < 13) {
      prompt = L.pick(
        en: '',
        zhTW:
            '【生物鐘構建】中午飯點了，如果自然聊到你自己的午餐固定作息，可用 <clock>HH:MM 活動內容 @關鍵詞</clock> 靜默記下（只記角色本人，不記 user）。',
        zhCN:
            '【生物钟构建】中午饭点了，如果自然聊到你自己的午餐固定作息，可用 <clock>HH:MM 活动内容 @关键词</clock> 静默记下（只记角色本人，不记 user）。',
      );
    } else if (hour >= 17 && hour < 19) {
      prompt = L.pick(
        en: '',
        zhTW:
            '【生物鐘構建】快到晚餐時間了，如果自然聊到你自己的晚餐固定作息，可用 <clock>HH:MM 活動內容 @關鍵詞</clock> 靜默記下（只記角色本人，不記 user）。',
        zhCN:
            '【生物钟构建】快到晚餐时间了，如果自然聊到你自己的晚餐固定作息，可用 <clock>HH:MM 活动内容 @关键词</clock> 静默记下（只记角色本人，不记 user）。',
      );
    } else if ((hour >= 22 || hour < 2) && data.manualSleepMinutes == null) {
      prompt = L.pick(
        en: '',
        zhTW:
            '【生物鐘構建】夜深了，如果自然聊到你自己的睡覺時間，可用 <clock>HH:MM 活動內容 @關鍵詞</clock> 靜默記下（只記角色本人，不記 user）。',
        zhCN:
            '【生物钟构建】夜深了，如果自然聊到你自己的睡觉时间，可用 <clock>HH:MM 活动内容 @关键词</clock> 静默记下（只记角色本人，不记 user）。',
      );
    } else {
      prompt = L.pick(
        en: '',
        zhTW:
            '【生物鐘構建】如果這輪自然出現你自己的固定作息線索，請在回覆末尾用 <clock>HH:MM 活動內容 @關鍵詞</clock> 靜默記錄（只記角色本人，不要記 user 的作息；正文不要說你在記錄）。',
        zhCN:
            '【生物钟构建】如果这一轮自然出现你自己的固定作息线索，请在回复末尾用 <clock>HH:MM 活动内容 @关键词</clock> 静默记录（只记角色本人，不要记 user 的作息；正文不要说你在记录）。',
      );
    }

    final clue = await _timelineClue(characterId, now);
    return DeferredPrompt(
      [prompt, _routineEvidenceRule(), if (clue.isNotEmpty) clue].join('\n'),
      onCommit: () async {
        final latest = await _load(characterId);
        if (latest.deliveredSetupKeys.contains(deliveryKey)) return;
        latest.deliveredSetupKeys.add(deliveryKey);
        latest.lastSetupPromptAt = now;
        if (latest.lastInjectAt == null || latest.lastInjectAt!.isBefore(now)) {
          latest.lastInjectAt = now;
        }
        if (latest.deliveredSetupKeys.length > 32) {
          latest.deliveredSetupKeys.removeRange(
            0,
            latest.deliveredSetupKeys.length - 32,
          );
        }
        await _save(characterId, latest);
      },
    );
  }

  // ─────────────────────────────────────────────
  // 工具：導出
  // ─────────────────────────────────────────────

  /// 導出完整數據（研究用）
  static Future<String> exportJson(String characterId) async {
    final data = await _load(characterId);
    return const JsonEncoder.withIndent('  ').convert(data.toJson());
  }
}

/// 內部解析結果
class _ClockParsed {
  final int hour;
  final int minute;
  final String content;
  final List<String> keywords;

  _ClockParsed({
    required this.hour,
    required this.minute,
    required this.content,
    required this.keywords,
  });
}
