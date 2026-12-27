import 'package:flutter/foundation.dart';

import '../memory/database.dart';
import '../utils/text_safety.dart';
import 'deferred_prompt.dart';
import 'locale_strings.dart';
import 'settings/user_settings.dart';

/// Parses the hidden homepage greeting marker in one place.
///
/// The marker is always removed from visible text. Persistence is controlled
/// by the independent model-greeting switch, so disabling the switch cannot
/// leak a tag into chat while also preventing new notes from being written.
abstract final class HomeNoteService {
  static final RegExp _tag = RegExp(
    r'<(?:home|home_note)>([\s\S]*?)</(?:home|home_note)>',
    caseSensitive: false,
  );
  static final RegExp _stripTag = RegExp(
    r'<(?:home|home_note)>[\s\S]*?</(?:home|home_note)>',
    caseSensitive: false,
  );

  /// 角色留了新問候時 +1。回覆可能在使用者已經離開聊天頁之後才寫完，
  /// 首頁不能只靠「從聊天返回」那一下重讀。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final Set<String> _nudgedWindows = <String>{};
  static final List<String> _lastActionLog = <String>[];

  static List<String> consumeLastActionLog() {
    if (_lastActionLog.isEmpty) return const <String>[];
    final copy = List<String>.unmodifiable(_lastActionLog);
    _lastActionLog.clear();
    return copy;
  }

  /// Dynamic request-only nudge (zero cache invalidation) delivered at most
  /// once per window when the character has no home greeting yet or the latest
  /// greeting is older than 18 hours.
  static Future<DeferredPrompt> turnPrompt({
    required String characterId,
    required String userPersonaId,
    required String windowId,
  }) async {
    final key = '$windowId::$characterId::$userPersonaId';
    if (_nudgedWindows.contains(key)) return DeferredPrompt.empty();
    final latest = await DatabaseHelper.getLatestNote(
      characterId: characterId,
      userPersonaId: userPersonaId,
    );
    var shouldNudge = latest == null;
    if (!shouldNudge) {
      final createdRaw = latest['created_at']?.toString() ?? '';
      final createdAt = DateTime.tryParse(createdRaw);
      if (createdAt != null &&
          DateTime.now().difference(createdAt) >= const Duration(hours: 18)) {
        shouldNudge = true;
      }
    }
    if (!shouldNudge) return DeferredPrompt.empty();
    final text = L.pick(
      en: latest == null
          ? 'Home greeting status: There is no greeting from you on the home screen yet. If it fits this reply naturally, append a short greeting (<= 15 chars) via home.note / <home>...</home>.'
          : 'Home greeting status: Your home screen greeting has not been refreshed in a while. If the mood fits naturally, you may leave a fresh short greeting (<= 15 chars) via home.note / <home>...</home>.',
      zhTW: latest == null
          ? '首頁問候狀態：首頁目前還沒有你留下的問候語；若這輪氣氛合適，可在回覆末尾順手用 home.note（或 <home>…</home>）留一句 15 字內的短問候。'
          : '首頁問候狀態：首頁上的問候語已經隔了一段時間未更新；若這輪氣氛自然合適，可在末尾用 home.note（或 <home>…</home>）換一句新的短問候（不勉強）。',
      zhCN: latest == null
          ? '首页问候状态：首页目前还没有你留下的问候语；若这一轮气氛合适，可在回复末尾顺手用 home.note（或 <home>…</home>）留一句 15 字内的短问候。'
          : '首页问候状态：首页上的问候语已经隔了一段时间未更新；若这一轮气氛自然合适，可在末尾用 home.note（或 <home>…</home>）换一句新的短问候（不勉强）。',
    );
    return DeferredPrompt(
      text,
      onCommit: () async {
        _nudgedWindows.add(key);
        if (_nudgedWindows.length > 128) {
          _nudgedWindows.remove(_nudgedWindows.first);
        }
      },
    );
  }

  static Future<String> processReply(
    String text, {
    required String characterId,
    required String userPersonaId,
    required bool enabled,
  }) async {
    final match = _tag.firstMatch(text);
    if (match == null) return text;

    if (enabled) {
      final note = truncateGraphemes(stripStageTags(match.group(1)!), 15);
      if (note.isNotEmpty) {
        final insertedId = await DatabaseHelper.addNote(
          note,
          characterId: characterId,
          userPersonaId: userPersonaId,
        );
        // 新寫入的模型問候語自動成為首頁當前顯示項，避免曾手動點選過的舊便箋永久擋住新問候。
        await UserSettings.saveHomeNoteDisplayId(
          characterId: characterId,
          userPersonaId: userPersonaId,
          noteId: insertedId,
        );
        _lastActionLog.add('✦ 首頁問候語：$note');
        revision.value++;
      }
    }
    return text.replaceAll(_stripTag, '').trim();
  }

  static String strip(String text) => text.replaceAll(_stripTag, '').trim();
}
