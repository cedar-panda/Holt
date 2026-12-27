import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'locale_strings.dart';
import 'model_action_protocol.dart';

/// iOS 原生行事曆與提醒事項（EventKit）：
/// 預設關閉，開啟後角色可依對話約定幫使用者新增提醒事項或行事曆行程。
abstract final class IosEventKitService {
  static const MethodChannel _channel = MethodChannel(
    'com.yanci.holt/eventkit',
  );
  static const String toolName = 'schedule.add';
  static const String enabledKey = 'ios_eventkit_enabled';

  /// 每個窗口最多記住幾筆已寫入的行程，超過時丟掉最早的。
  static const int _maxLoggedPerWindow = 12;

  static String logKey(String conversationId) =>
      'window_schedule_v1:$conversationId';

  static bool get isSupported => !kIsWeb && Platform.isIOS;

  static Future<bool> isEnabled() async {
    if (!isSupported) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<void> setEnabled(bool enabled) async {
    if (!isSupported) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, enabled);
  }

  static String abilityPrompt() => L.pick(
    en:
        '■ iPhone Reminders & Calendar\n'
        '  {"type":"schedule.add","arguments":{"kind":"reminder","title":"Take medicine","at":"2026-12-20 08:00","notes":""}}\n'
        '  Adds a reminder ("reminder") or calendar event ("event") to the user\'s iPhone when they ask or agree to a plan. Format "at" as "YYYY-MM-DD HH:mm" (or "" for an undated reminder).',
    zhTW:
        '■ iPhone 提醒事項與行事曆\n'
        '  {"type":"schedule.add","arguments":{"kind":"reminder","title":"吃藥","at":"2026-12-20 08:00","notes":""}}\n'
        '  當對方要求或你們約好具體行程時，寫入他的 iPhone「提醒事項」(kind="reminder") 或「行事曆」(kind="event")。時間格式為 "YYYY-MM-DD HH:mm"（無時間可留空）。',
    zhCN:
        '■ iPhone 提醒事项与日历\n'
        '  {"type":"schedule.add","arguments":{"kind":"reminder","title":"吃药","at":"2026-12-20 08:00","notes":""}}\n'
        '  当对方要求或你们约好具体行程时，写入他的 iPhone「提醒事项」(kind="reminder") 或「日历」(kind="event")。时间格式为 "YYYY-MM-DD HH:mm"（无时间可留空）。',
  );

  /// 執行回覆裡的 `schedule.add`；寫成功的記到這個窗口名下，供
  /// [windowPrompt] 告訴模型。聊天與通話共用。
  static Future<List<({bool ok, bool isEvent, String title})>> runActions(
    String reply, {
    required String conversationId,
  }) async {
    if (!await isEnabled()) return const [];
    final outcomes = <({bool ok, bool isEvent, String title})>[];
    for (final action in ModelActionProtocol.decodeJson(
      reply,
    ).where((action) => action.type == toolName)) {
      final outcome = await executeAdd(action.arguments);
      outcomes.add(outcome);
      if (outcome.ok) {
        await logForWindow(
          conversationId,
          isEvent: outcome.isEvent,
          title: outcome.title,
          at: _parseLocalDateTime(
            (action.arguments['at']?.toString() ?? '').trim(),
          ),
        );
      }
    }
    return outcomes;
  }

  @visibleForTesting
  static Future<void> logForWindow(
    String conversationId, {
    required bool isEvent,
    required String title,
    DateTime? at,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = logKey(conversationId);
    final entries = <String>[
      ...?prefs.getStringList(key),
      jsonEncode(<String, Object?>{
        'e': isEvent,
        't': title,
        if (at != null) 'at': at.toIso8601String(),
      }),
    ];
    await prefs.setStringList(
      key,
      entries.length > _maxLoggedPerWindow
          ? entries.sublist(entries.length - _maxLoggedPerWindow)
          : entries,
    );
  }

  /// 這個窗口已經寫進他手機的行程。模型看不到自己寫出的私有動作，沒有這段
  /// 會重複寫、或說不出記過什麼。只進本輪 request-only 動態區；過期一天的不送。
  static Future<String> windowPrompt(
    String conversationId, {
    required DateTime now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final lines = <String>[];
    for (final raw
        in prefs.getStringList(logKey(conversationId)) ?? const <String>[]) {
      final Object? entry;
      try {
        entry = jsonDecode(raw);
      } on FormatException {
        continue;
      }
      if (entry is! Map) continue;
      final at = DateTime.tryParse(entry['at']?.toString() ?? '');
      if (at != null && now.difference(at) > const Duration(days: 1)) continue;
      final kind = entry['e'] == true
          ? L.pick(en: 'Calendar', zhTW: '行事曆', zhCN: '日历')
          : L.pick(en: 'Reminder', zhTW: '提醒事項', zhCN: '提醒事项');
      lines.add(
        '- $kind${at == null ? '' : ' ${_formatAt(at)}'} ${entry['t']}',
      );
    }
    if (lines.isEmpty) return '';
    return <String>[
      L.pick(
        en: 'Already written to their iPhone from this window:',
        zhTW: '這個窗口裡已經寫進對方 iPhone 的：',
        zhCN: '这个窗口里已经写进对方 iPhone 的：',
      ),
      ...lines,
      L.pick(
        en: 'These are saved; do not add them again.',
        zhTW: '這些已經存好，不用再寫一次。',
        zhCN: '这些已经存好，不用再写一次。',
      ),
    ].join('\n');
  }

  static String _formatAt(DateTime at) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${at.year}/${two(at.month)}/${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  static Future<({bool ok, bool isEvent, String title})> executeAdd(
    Map<String, dynamic> arguments,
  ) async {
    final kind = (arguments['kind']?.toString() ?? 'reminder')
        .trim()
        .toLowerCase();
    final isEvent = kind == 'event' || kind == 'calendar';
    final title = (arguments['title']?.toString() ?? '').trim();
    final notes = (arguments['notes']?.toString() ?? '').trim();
    final rawAt = (arguments['at']?.toString() ?? '').trim();
    if (!isSupported || title.isEmpty) {
      return (ok: false, isEvent: isEvent, title: title);
    }
    final parsed = _parseLocalDateTime(rawAt);
    try {
      final method = isEvent ? 'addCalendarEvent' : 'addReminder';
      final ok =
          await _channel.invokeMethod<bool>(method, {
            'title': title,
            'notes': notes,
            if (parsed != null) 'timestampMs': parsed.millisecondsSinceEpoch,
          }) ??
          false;
      return (ok: ok, isEvent: isEvent, title: title);
    } catch (_) {
      return (ok: false, isEvent: isEvent, title: title);
    }
  }

  static DateTime? _parseLocalDateTime(String raw) {
    if (raw.isEmpty) return null;
    final normalized = raw.replaceFirst(' ', 'T');
    return DateTime.tryParse(normalized);
  }
}
