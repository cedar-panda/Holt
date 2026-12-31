import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../memory/database.dart';
import '../models/character_diary_entry.dart';
import '../utils/app_directories.dart';
import 'anniversary_service.dart';
import 'character_diary_service.dart';
import 'locale_strings.dart';
import 'marriage_service.dart';

/// 一個印章圖案。[asset] 為 null 時使用純向量手繪印章。
class MoodStampPreset {
  const MoodStampPreset({
    required this.id,
    required this.label,
    this.labelEn,
    this.labelZhCn,
    this.asset,
  });

  final String id;
  final String label;
  final String? labelEn;
  final String? labelZhCn;
  final String? asset;

  String get localizedLabel =>
      L.pick(en: labelEn ?? label, zhTW: label, zhCN: labelZhCn ?? label);
}

/// 單月聚合資料：印章顏色、對話活躍數、角色日記、手帳筆記／照片、紀念日與收藏句。
class MoodCalendarMonthData {
  const MoodCalendarMonthData({
    this.moodDays = const <int, Color>{},
    this.moodLabels = const <int, String>{},
    this.messageCounts = const <int, int>{},
    this.diaries = const <int, CharacterDiaryEntry>{},
    this.journalNotes = const <int, String>{},
    this.journalPhotoDays = const <int>{},
    this.savedQuotes = const <int, List<String>>{},
    this.milestones = const <int, List<String>>{},
  });

  final Map<int, Color> moodDays;

  /// 角色當天寫下的心情字（`<mood_color label="…">`）；沒寫的日子沒有。
  final Map<int, String> moodLabels;
  final Map<int, int> messageCounts;
  final Map<int, CharacterDiaryEntry> diaries;
  final Map<int, String> journalNotes;
  final Set<int> journalPhotoDays;

  /// 當天收藏的全部內容，新的在前。
  final Map<int, List<String>> savedQuotes;
  final Map<int, List<String>> milestones;

  /// 本月有互動（有印章、有對話、有角色日記或有手帳）的總天數。
  int get accompaniedDayCount {
    final active = <int>{
      ...moodDays.keys,
      ...messageCounts.keys,
      ...diaries.keys,
      ...journalNotes.keys,
      ...journalPhotoDays,
    };
    return active.length;
  }

  /// 本月最具代表性的心情色（出現最多次或最近一次的印泥色），供卡片水彩暈染使用。
  Color? get dominantMoodColor {
    if (moodDays.isEmpty) return null;
    final counts = <int, int>{};
    Color? bestColor;
    var bestScore = -1;
    final sortedDays = moodDays.keys.toList()..sort();
    for (final day in sortedDays) {
      final color = moodDays[day]!;
      final argb = color.toARGB32();
      final next = (counts[argb] ?? 0) + 1;
      counts[argb] = next;
      if (next >= bestScore) {
        bestScore = next;
        bestColor = color;
      }
    }
    return bestColor;
  }

  bool hasJournalEntry(int day) =>
      (journalNotes[day]?.trim().isNotEmpty ?? false) ||
      journalPhotoDays.contains(day);
}

/// 心情日曆：每天記下角色當天最後一次的心情流光顏色，
/// 以及印章圖案、手帳版面、要帶給模型看的截圖與當月拾光回憶聚合。
abstract final class MoodCalendarService {
  // ───────────────────────────────────────────────────────────────
  // 【內建手作向量印章】
  // asset 為 null 時由 MoodStamp 內建 CustomPainter 繪製並隨心情色動態上色；
  // 若未來想替換為透明底白色 PNG，加上 asset 路徑即可無縫覆蓋。
  // ───────────────────────────────────────────────────────────────
  static const List<MoodStampPreset> presets = <MoodStampPreset>[
    MoodStampPreset(
      id: 'seal',
      label: '圓章',
      labelEn: 'Wax Seal',
      labelZhCn: '圆章',
    ),
    MoodStampPreset(
      id: 'paw',
      label: '貓掌',
      labelEn: 'Cat Paw',
      labelZhCn: '猫掌',
    ),
    MoodStampPreset(
      id: 'heart',
      label: '心印',
      labelEn: 'Heart',
      labelZhCn: '心印',
    ),
    MoodStampPreset(
      id: 'flower',
      label: '小花',
      labelEn: 'Blossom',
      labelZhCn: '小花',
    ),
    MoodStampPreset(id: 'leaf', label: '木葉', labelEn: 'Leaf', labelZhCn: '木叶'),
    MoodStampPreset(id: 'moon', label: '星月', labelEn: 'Moon', labelZhCn: '星月'),
  ];

  /// 補蓋心情章時可選的八色溫潤印泥色票。
  static const List<Color> manualInkPalette = <Color>[
    Color(0xFFE58C9A), // 櫻霧粉 Rose Quartz
    Color(0xFFE8A47C), // 暖杏橘 Warm Apricot
    Color(0xFFD9B26F), // 琥珀金 Honey Amber
    Color(0xFF88B397), // 青苔綠 Sage Leaf
    Color(0xFF7CAEC4), // 晴霧藍 Mist Blue
    Color(0xFF8C96D6), // 暮星藍 Periwinkle
    Color(0xFFB48EC9), // 紫藤霧 Wisteria
    Color(0xFFC96F82), // 莓果紅 Berry Wine
  ];

  static const String defaultStampId = 'seal';
  static const String customStampPrefix = 'custom:';

  static const String _stampKey = 'mood_calendar_stamp_v1';

  /// 手帳整本的預設字體（字體庫的 family；空字串＝跟 App 字體）。
  /// 單頁另選的字體存在那一頁的 `font` 欄位。
  static const String _journalFontKey = 'mood_journal_font_family_v1';
  static String _daysKey(String characterId) =>
      'mood_calendar_days_v1:$characterId';
  static String _journalKey(String characterId, String day) =>
      'mood_journal_v1:$characterId:$day';

  /// 日曆資料或印章變動時 +1，畫面聽它重讀。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 要掛到聊天輸入框上方的截圖路徑；聊天頁取走後清空。
  static final ValueNotifier<String?> shareOutbox = ValueNotifier<String?>(
    null,
  );

  static String dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  static String _hex(Color color) =>
      (color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

  static Future<Map<String, dynamic>> _loadDays(String characterId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_daysKey(characterId));
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  /// 一天的紀錄：舊版只存色碼字串，有心情字後存 `{"c": 色碼, "t": 心情字}`。
  static ({String hex, String label})? _parseDay(Object? raw) {
    if (raw is String) return (hex: raw, label: '');
    if (raw is Map) {
      final hex = raw['c']?.toString() ?? '';
      if (hex.isEmpty) return null;
      return (hex: hex, label: raw['t']?.toString().trim() ?? '');
    }
    return null;
  }

  /// 記下指定日期的顏色；同一天後寫的蓋掉先寫的（留當天最後的心情）。
  /// [label] 空白時保留當天已有的心情字（例如手動換印泥色）。
  static Future<void> record(
    String characterId,
    Color color, {
    DateTime? at,
    String label = '',
  }) async {
    final days = await _loadDays(characterId);
    final key = dayKey(at ?? DateTime.now());
    final hex = _hex(color);
    final previous = _parseDay(days[key]);
    final nextLabel = label.trim().isNotEmpty
        ? label.trim()
        : previous?.label ?? '';
    if (previous != null &&
        previous.hex == hex &&
        previous.label == nextLabel) {
      return;
    }
    days[key] = nextLabel.isEmpty
        ? hex
        : <String, String>{'c': hex, 't': nextLabel};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_daysKey(characterId), jsonEncode(days));
    revision.value++;
  }

  /// 該月有印章的日子：日 → 顏色。
  static Future<Map<int, Color>> loadMonth(
    String characterId,
    int year,
    int month,
  ) async {
    final result = <int, Color>{};
    for (final entry in (await _loadMonthDays(
      characterId,
      year,
      month,
    )).entries) {
      final rgb = int.tryParse(entry.value.hex, radix: 16);
      if (rgb != null) result[entry.key] = Color(0xFF000000 | rgb);
    }
    return result;
  }

  /// 該月角色寫下的心情字：日 → 字。
  static Future<Map<int, String>> loadMonthLabels(
    String characterId,
    int year,
    int month,
  ) async {
    return <int, String>{
      for (final entry in (await _loadMonthDays(
        characterId,
        year,
        month,
      )).entries)
        if (entry.value.label.isNotEmpty) entry.key: entry.value.label,
    };
  }

  static Future<Map<int, ({String hex, String label})>> _loadMonthDays(
    String characterId,
    int year,
    int month,
  ) async {
    final days = await _loadDays(characterId);
    final prefix = dayKey(DateTime(year, month)).substring(0, 8);
    final result = <int, ({String hex, String label})>{};
    for (final entry in days.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final day = int.tryParse(entry.key.substring(8));
      final parsed = _parseDay(entry.value);
      if (day != null && parsed != null) result[day] = parsed;
    }
    return result;
  }

  /// 載入該月完整拾光資料（零 API 消耗，全取自本機 SQLite 與偏好設定）。
  static Future<MoodCalendarMonthData> loadMonthRichData(
    String characterId,
    int year,
    int month,
  ) async {
    final moodDays = await loadMonth(characterId, year, month);
    final moodLabels = await loadMonthLabels(characterId, year, month);
    final dayCount = DateTime(year, month + 1, 0).day;
    final monthPrefix =
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-';

    // 1) 手帳筆記與照片標記
    final journalNotes = <int, String>{};
    final journalPhotoDays = <int>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      for (var d = 1; d <= dayCount; d++) {
        final key = _journalKey(
          characterId,
          '$monthPrefix${d.toString().padLeft(2, '0')}',
        );
        final raw = prefs.getString(key);
        if (raw == null || raw.isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) continue;
        final note = (decoded['note'] as String?)?.trim() ?? '';
        if (note.isNotEmpty) {
          journalNotes[d] = note;
        }
        final photo = (decoded['photo'] as String?)?.trim() ?? '';
        if (photo.isNotEmpty && File(photo).existsSync()) {
          journalPhotoDays.add(d);
        }
      }
    } catch (_) {
      // 單筆損毀不影響月曆顯示
    }

    // 2) 紀念日與結婚紀念
    final milestones = <int, List<String>>{};
    void addMilestone(int day, String text) {
      if (day < 1 || day > dayCount || text.trim().isEmpty) return;
      final list = milestones.putIfAbsent(day, () => <String>[]);
      if (!list.contains(text)) list.add(text);
    }

    try {
      final entries = await AnniversaryService.listForCharacter(characterId);
      for (final entry in entries) {
        if (entry.startDate.month != month) continue;
        final targetDate = DateTime(year, month, entry.startDate.day);
        if (targetDate.month != month || targetDate.isBefore(entry.startDate)) {
          continue;
        }
        final daysTogether = AnniversaryService.naturalDayNumber(
          entry.startDate,
          now: targetDate,
        );
        final label = entry.startDate.year == year
            ? entry.title
            : L.pick(
                en: '${entry.title} · Day $daysTogether',
                zhTW: '${entry.title} · 第 $daysTogether 天',
                zhCN: '${entry.title} · 第 $daysTogether 天',
              );
        addMilestone(entry.startDate.day, label);
      }

      if (await MarriageService.isMarried(characterId)) {
        final marriedRaw = await MarriageService.marriageDate(characterId);
        final marriedDate = AnniversaryService.parseStorageDate(marriedRaw);
        if (marriedDate != null && marriedDate.month == month) {
          final targetDate = DateTime(year, month, marriedDate.day);
          if (targetDate.month == month && !targetDate.isBefore(marriedDate)) {
            final label = marriedDate.year == year
                ? L.pick(
                    en: 'Marriage Certificate Signed',
                    zhTW: '簽下結婚證書的日子',
                    zhCN: '签下结婚证书的日子',
                  )
                : L.pick(
                    en: 'Wedding Anniversary',
                    zhTW: '結婚紀念日',
                    zhCN: '结婚纪念日',
                  );
            addMilestone(marriedDate.day, label);
          }
        }
      }
    } catch (error) {
      debugPrint('心情日曆紀念日讀取失敗: $error');
    }

    // 3) SQLite：當月對話數、角色日記、收藏金句
    final messageCounts = <int, int>{};
    final diaries = <int, CharacterDiaryEntry>{};
    final savedQuotes = <int, List<String>>{};

    try {
      final db = await DatabaseHelper.database;
      final queryStart = DateTime(
        year,
        month,
        1,
      ).subtract(const Duration(days: 2)).toUtc().toIso8601String();
      final queryEnd = DateTime(year, month + 1, 2).toUtc().toIso8601String();

      final msgRows = await db.rawQuery(
        'SELECT created_at FROM messages '
        'WHERE character_id = ? AND created_at >= ? AND created_at <= ?',
        <Object?>[characterId, queryStart, queryEnd],
      );
      for (final row in msgRows) {
        final raw = row['created_at']?.toString();
        if (raw == null || raw.isEmpty) continue;
        final dt = DateTime.tryParse(raw)?.toLocal();
        if (dt == null || dt.year != year || dt.month != month) continue;
        messageCounts[dt.day] = (messageCounts[dt.day] ?? 0) + 1;
      }

      final allDiaries = await CharacterDiaryService.listEntries(characterId);
      for (final entry in allDiaries) {
        if (!entry.diaryDate.startsWith(monthPrefix)) continue;
        final day = int.tryParse(entry.diaryDate.substring(8));
        if (day != null && day >= 1 && day <= dayCount) {
          diaries.putIfAbsent(day, () => entry);
        }
      }

      final savedRows = await db.rawQuery(
        'SELECT content, created_at FROM saved_messages '
        'WHERE character_id = ? AND created_at >= ? AND created_at <= ? '
        'ORDER BY created_at DESC',
        <Object?>[characterId, queryStart, queryEnd],
      );
      for (final row in savedRows) {
        final raw = row['created_at']?.toString();
        final content = row['content']?.toString().trim() ?? '';
        if (raw == null || content.isEmpty) continue;
        final dt = DateTime.tryParse(raw)?.toLocal();
        if (dt == null || dt.year != year || dt.month != month) continue;
        savedQuotes
            .putIfAbsent(dt.day, () => <String>[])
            .add(content.replaceAll(RegExp(r'\s+'), ' '));
      }
    } catch (error) {
      debugPrint('心情日曆資料庫讀取失敗: $error');
    }

    return MoodCalendarMonthData(
      moodDays: moodDays,
      moodLabels: moodLabels,
      messageCounts: messageCounts,
      diaries: diaries,
      journalNotes: journalNotes,
      journalPhotoDays: journalPhotoDays,
      savedQuotes: savedQuotes,
      milestones: milestones,
    );
  }

  static Future<String> getStampId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_stampKey) ?? defaultStampId;
  }

  static Future<void> saveStampId(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_stampKey, id);
    revision.value++;
  }

  static Future<Directory> _dir(String name) async {
    final documents = await getAppDocumentsDirectory();
    return Directory(p.join(documents.path, name)).create(recursive: true);
  }

  /// 把一個檔複製進 app 自己的資料夾；[replaceOld] 時先刪同前綴的舊檔。
  static Future<String> _adopt(
    String sourcePath, {
    required String folder,
    required String prefix,
    List<int>? bytes,
    bool replaceOld = true,
  }) async {
    final dir = await _dir(folder);
    if (replaceOld) {
      await for (final entity in dir.list()) {
        if (entity is File && p.basename(entity.path).startsWith(prefix)) {
          await entity.delete();
        }
      }
    }
    final extension = p.extension(sourcePath).isEmpty
        ? '.png'
        : p.extension(sourcePath);
    final target = File(
      p.join(
        dir.path,
        '$prefix${DateTime.now().microsecondsSinceEpoch}$extension',
      ),
    );
    if (bytes != null) {
      await target.writeAsBytes(bytes, flush: true);
    } else {
      await File(sourcePath).copy(target.path);
    }
    return target.path;
  }

  /// 使用者自選的白色 PNG 印章。回傳要存的 stamp id。
  static Future<String> adoptCustomStamp(String sourcePath) async {
    final path = await _adopt(
      sourcePath,
      folder: 'mood_stamps',
      prefix: 'custom_',
    );
    final id = '$customStampPrefix$path';
    await saveStampId(id);
    return id;
  }

  /// 手帳用的照片：每個角色每一天一張，換圖時舊檔一併刪除。
  static Future<String> adoptJournalPhoto(
    String sourcePath, {
    required String characterId,
    required String day,
  }) => _adopt(
    sourcePath,
    folder: 'mood_journal',
    prefix: '${characterId}_${day}_',
  );

  /// 存一張截圖並放進 [shareOutbox]；下次進聊天頁會掛在輸入框上方。
  static Future<void> shareImage(List<int> pngBytes) async {
    shareOutbox.value = await _adopt(
      'share.png',
      folder: 'mood_calendar',
      prefix: 'share_',
      bytes: pngBytes,
      // 發出去的訊息可能直接引用這個路徑，舊截圖不能刪。
      replaceOld: false,
    );
  }

  static Future<String> getJournalFontFamily() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_journalFontKey) ?? '';
  }

  static Future<void> saveJournalFontFamily(String family) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_journalFontKey, family);
  }

  static Future<Map<String, dynamic>> loadJournal(
    String characterId,
    String day,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_journalKey(characterId, day));
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  static Future<void> saveJournal(
    String characterId,
    String day,
    Map<String, dynamic> layout,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_journalKey(characterId, day), jsonEncode(layout));
    revision.value++;
  }
}
