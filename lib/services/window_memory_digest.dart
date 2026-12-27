import 'dart:convert';

import '../memory/database.dart';
import '../models/memory_action_proposal.dart';
import 'locale_strings.dart';

/// 本窗口已記下／已提出的記憶關鍵詞。
///
/// 模型看不到自己上一輪寫出的私有動作，所以同一件事會被反覆提出。這裡把
/// 「這個窗口已經記過什麼」以關鍵詞形式放進本輪 request-only 動態區：
/// 不進固定前綴、不進歷史，也不帶正文與編號。
abstract final class WindowMemoryDigest {
  /// 每類最多讀取的條目數（由新到舊）。
  static const int maxEntries = 24;

  /// 兩類關鍵詞合計的字元上限；超過時保留較新的。
  static const int maxCharacters = 360;

  /// 單條最多取幾個觸發詞當標籤。
  static const int _maxTriggersPerEntry = 2;

  /// 沒有觸發詞時，用正文開頭這麼多字當標籤。
  static const int _fallbackLabelChars = 12;

  static final RegExp _triggerSeparator = RegExp(r'[,，、;；|｜\n]');

  static Future<String> buildPrompt(String conversationId) async {
    final id = conversationId.trim();
    if (id.isEmpty) return '';
    final db = await DatabaseHelper.database;
    final saved = await db.query(
      'memories',
      columns: const <String>['triggers', 'content'],
      where: 'source_conversation_id = ? AND status = ?',
      whereArgs: <Object?>[id, 'active'],
      orderBy: 'id DESC',
      limit: maxEntries,
    );
    final pending = await db.query(
      'pending_memory_actions',
      columns: const <String>['payload_json'],
      where: 'source_conversation_id = ? AND status = ? AND action = ?',
      whereArgs: <Object?>[id, 'pending', MemoryActionProposal.actionCreate],
      orderBy: 'created_at DESC',
      limit: maxEntries,
    );
    return compose(
      saved: <String>[
        for (final row in saved)
          labelFor(
            triggers: row['triggers']?.toString() ?? '',
            content: row['content']?.toString() ?? '',
          ),
      ],
      pending: <String>[
        for (final row in pending) _pendingLabel(row['payload_json']),
      ],
    );
  }

  static String _pendingLabel(Object? payloadJson) {
    try {
      final decoded = jsonDecode(payloadJson?.toString() ?? '');
      final candidate = decoded is Map ? decoded['candidate'] : null;
      if (candidate is! Map) return '';
      return labelFor(
        triggers: candidate['triggers']?.toString() ?? '',
        content: candidate['content']?.toString() ?? '',
      );
    } on FormatException {
      return '';
    }
  }

  /// 一條記憶的短標籤：優先用觸發詞，沒有才截正文開頭。
  static String labelFor({required String triggers, required String content}) {
    final words = triggers
        .split(_triggerSeparator)
        .map((word) => word.trim())
        .where((word) => word.isNotEmpty)
        .take(_maxTriggersPerEntry)
        .toList(growable: false);
    if (words.isNotEmpty) return words.join('／');
    final text = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';
    final chars = text.runes.toList(growable: false);
    return chars.length <= _fallbackLabelChars
        ? text
        : '${String.fromCharCodes(chars.take(_fallbackLabelChars))}…';
  }

  /// [saved]、[pending] 皆為由新到舊的標籤。兩者皆空時回傳空字串。
  static String compose({
    required List<String> saved,
    required List<String> pending,
  }) {
    var remaining = maxCharacters;
    final seen = <String>{};
    List<String> fit(List<String> labels) {
      final kept = <String>[];
      for (final raw in labels) {
        final label = raw.trim();
        if (label.isEmpty || !seen.add(label)) continue;
        if (label.length > remaining) break;
        remaining -= label.length;
        kept.add(label);
      }
      return kept;
    }

    final savedLabels = fit(saved);
    final pendingLabels = fit(pending);
    if (savedLabels.isEmpty && pendingLabels.isEmpty) return '';

    final separator = L.pick(en: ', ', zhTW: '、', zhCN: '、');
    final lines = <String>[
      if (savedLabels.isNotEmpty)
        L.pick(
          en: 'Already saved in this window: ${savedLabels.join(separator)}',
          zhTW: '本窗口已記下：${savedLabels.join(separator)}',
          zhCN: '本窗口已记下：${savedLabels.join(separator)}',
        ),
      if (pendingLabels.isNotEmpty)
        L.pick(
          en: 'Already proposed, awaiting their confirmation: ${pendingLabels.join(separator)}',
          zhTW: '已提出、等對方確認：${pendingLabels.join(separator)}',
          zhCN: '已提出、等对方确认：${pendingLabels.join(separator)}',
        ),
      L.pick(
        en: 'Do not record these again. Write a memory only for something new, or when one of these has genuinely changed.',
        zhTW: '以上不用再記。只有新的事，或其中某件事確實有了變化，才寫記憶。',
        zhCN: '以上不用再记。只有新的事，或其中某件事确实有了变化，才写记忆。',
      ),
    ];
    return lines.join('\n');
  }
}
