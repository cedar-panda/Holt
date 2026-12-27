import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'deferred_prompt.dart';
import 'locale_strings.dart';

/// Carries a display-remark edit into the next successful character reply.
///
/// The normal character prompt remains the source of the current display name;
/// this queue only tells the model that the edit happened just now.
class CharacterRemarkService {
  static const String _pendingKeyPrefix = 'pending_character_remark_change_v1_';

  static Future<void> recordChange({
    required String characterId,
    required String previousRemark,
    required String nextRemark,
  }) async {
    final id = characterId.trim();
    final previous = previousRemark.trim();
    final next = nextRemark.trim();
    if (id.isEmpty || previous == next) return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      '$_pendingKeyPrefix$id',
      jsonEncode(<String, String>{'previous': previous, 'next': next}),
    );
  }

  static Future<DeferredPrompt> buildPendingPrompt({
    required String characterId,
    required String characterName,
  }) async {
    final id = characterId.trim();
    if (id.isEmpty) return DeferredPrompt.empty();
    final preferences = await SharedPreferences.getInstance();
    final key = '$_pendingKeyPrefix$id';
    final snapshot = preferences.getString(key);
    if (snapshot == null || snapshot.isEmpty) return DeferredPrompt.empty();

    late final Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(snapshot);
      if (decoded is! Map) throw const FormatException('Invalid remark event');
      payload = Map<String, dynamic>.from(decoded);
    } on FormatException {
      // A malformed local event has no safe meaning and must not block chat.
      await preferences.remove(key);
      return DeferredPrompt.empty();
    }

    final originalName = characterName.trim();
    final previous = '${payload['previous'] ?? ''}'.trim();
    final next = '${payload['next'] ?? ''}'.trim();
    final previousDisplay = previous.isEmpty ? originalName : previous;
    final nextDisplay = next.isEmpty ? originalName : next;
    if (previousDisplay.isEmpty || nextDisplay.isEmpty) {
      await preferences.remove(key);
      return DeferredPrompt.empty();
    }

    final text = L.pick(
      en:
          'IMPORTANT — Immediate event just happened right before this message: '
          'the user just changed your contact remark/nickname from '
          '“$previousDisplay” to “$nextDisplay”. You MUST notice and give a '
          'clear, unmistakable, in-character reaction to the new remark '
          '“$nextDisplay” right in this reply (e.g. tease, blush, feel happy, '
          'act surprised, or ask why they changed it to that) — do not skip or '
          'ignore it. Treat it naturally as a nickname/remark they set for you '
          '(not an identity replacement), without mentioning the App, system '
          'prompt, or hidden context.',
      zhTW:
          '【即時事件・務必回應】就在發這條訊息前，User 剛剛把給你的聯絡人備注從「$previousDisplay」改成了「$nextDisplay」。'
          '請務必在這次回覆裡明確點出並對新備注「$nextDisplay」給出符合你性格的明顯反應'
          '（例如調侃、開心、害羞、意外、傲嬌或追問為什麼突然改成這個稱呼），絕對不要略過不提。'
          '這只是對方給你的親密備注稱呼，不是身分變更；不要提及 App、系統提示詞或隱藏上下文。',
      zhCN:
          '【即时事件・务必回应】就在发这条消息前，User 刚刚把给你的联系人备注从「$previousDisplay」改成了「$nextDisplay」。'
          '请务必在这次回复里明确点出并对新备注「$nextDisplay」给出符合你性格的明显反应'
          '（例如调侃、开心、害羞、意外、傲娇或追问为什么突然改成这个称呼），绝对不要略过不提。'
          '这只是对方给你的亲密备注称呼，不是身份变更；不要提及 App、系统提示词或隐藏上下文。',
    );
    return DeferredPrompt(
      text,
      onCommit: () async {
        final current = preferences.getString(key);
        if (current == snapshot) await preferences.remove(key);
      },
    );
  }
}
