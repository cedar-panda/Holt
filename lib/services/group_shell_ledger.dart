import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../memory/database.dart';
import '../models/group_chat.dart';
import 'scratch_service.dart';

/// 群聊轉帳／拼手氣紅包：錢包操作與群聊事件必須一起成立。
///
/// 順序：先把「要寫的事件」存成待辦 → 動錢包 → 寫事件 → 標記錢包完成 → 刪待辦。
/// 中途閃退時，[recover] 看錢包 journal：錢已動但還沒標記完成，就補寫事件
/// （已寫過的不重複）；錢沒動或早已完成，只清掉待辦。
abstract final class GroupShellLedger {
  static const String _pendingPrefix = 'group_shell_pending_v1:';

  /// `funded` 為 false 表示餘額不足、什麼都沒動；`event` 是寫入（或已存在）的事件。
  static Future<({bool funded, GroupMessage? event})> settle({
    required String groupId,
    required String conversationId,
    required String actorName,
    required String userAccountId,
    required Map<String, int> memberShares,
    required String eventKind,
    required String eventText,
  }) async {
    final operationId = 'group_shell:${const Uuid().v4()}';
    final pending = <String, Object?>{
      'group_id': groupId,
      'conversation_id': conversationId,
      'actor_name': actorName,
      'event_kind': eventKind,
      'text': eventText,
    };
    final prefs = await SharedPreferences.getInstance();
    final key = '$_pendingPrefix$operationId';
    await prefs.setString(key, jsonEncode(pending));
    final total = memberShares.values.fold<int>(0, (sum, v) => sum + v);
    final result = await ScratchService.applyWalletOperation(
      operationId: operationId,
      deltas: <String, int>{userAccountId: -total, ...memberShares},
    );
    if (result == WalletOperationResult.insufficientFunds) {
      await prefs.remove(key);
      return (funded: false, event: null);
    }
    final event = await _appendIfMissing(operationId, pending);
    await ScratchService.completeWalletOperation(operationId);
    await prefs.remove(key);
    return (funded: true, event: event);
  }

  /// 開群聊窗口時呼叫：處理這個窗口上次沒走完的交易。
  static Future<void> recover(String conversationId) async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs
        .getKeys()
        .where((key) => key.startsWith(_pendingPrefix))
        .toList(growable: false);
    for (final key in keys) {
      final pending = _decode(prefs.getString(key));
      if (pending == null) {
        await prefs.remove(key);
        continue;
      }
      if (pending['conversation_id'] != conversationId) continue;
      final operationId = key.substring(_pendingPrefix.length);
      if (await ScratchService.isWalletOperationApplied(operationId)) {
        await _appendIfMissing(operationId, pending);
        await ScratchService.completeWalletOperation(operationId);
      }
      await prefs.remove(key);
    }
  }

  static Map<String, Object?>? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  /// 同一筆交易的事件只寫一次：事件帶著 operationId 存，先按它查。
  /// 內容相同的兩筆轉帳各有自己的 operationId，不會互相認錯。
  static Future<GroupMessage?> _appendIfMissing(
    String operationId,
    Map<String, Object?> pending,
  ) async {
    final existing =
        await DatabaseGroupChatsExtension.getGroupMessageByOperationId(
          operationId,
        );
    if (existing != null) return existing;
    return DatabaseGroupChatsExtension.appendGroupRoomEvent(
      groupId: '${pending['group_id']}',
      conversationId: '${pending['conversation_id']}',
      actorName: '${pending['actor_name']}',
      eventKind: '${pending['event_kind']}',
      text: '${pending['text']}',
      operationId: operationId,
    );
  }
}
