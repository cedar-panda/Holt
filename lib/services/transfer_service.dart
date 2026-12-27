import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'locale_strings.dart';
import 'scratch_service.dart';

/// 轉帳服務 — 雙向轉帳（user ↔ character）。
///
/// TransferData 保持原 JSON 格式；messageId 同時是 wallet operation 的冪等鍵。
class TransferService {
  static Future<void> _serialTail = Future<void>.value();

  /// 角色轉給用戶、這麼久都沒被收下或退還，就自動退回。
  /// 錢在收下時才會從角色扣，退回只改狀態，不動錢包。
  static const Duration pendingToUserTtl = Duration(hours: 24);

  /// 上輪角色發起轉帳被攔截或降額時的一輪動態提示（消費即清）。
  static String? pendingTransferFailureNote;

  /// 用戶剛領取或退還角色發來的轉帳時的一輪動態提示（消費即清）。
  static String? pendingUserTransferDecisionNote;

  /// 根據角色目前餘額與場上尚未領取的待領轉帳總額，計算本次可實際轉出的上限。
  ///
  /// - 若可用餘額 <= 0，回傳 0（不應建立無法領取的轉帳卡片）。
  /// - 若請求金額超過可用餘額，自動壓平至可用餘額，確保使用者一定領得到。
  static int resolveOutgoingCharTransferAmount({
    required int requestedAmount,
    required int characterCoins,
    int pendingOutgoingReserved = 0,
  }) {
    if (requestedAmount <= 0) return 0;
    final available = max<int>(
      0,
      characterCoins - max<int>(0, pendingOutgoingReserved),
    );
    if (available <= 0) return 0;
    return min<int>(requestedAmount, available);
  }

  /// 構建「待領取轉帳」動態提示：當角色先前的轉帳既未被領取也未被退還時提醒角色。
  static String buildPendingToUserTransferPrompt({
    required List<int> pendingAmounts,
  }) {
    final valid = pendingAmounts.where((a) => a > 0).toList(growable: false);
    if (valid.isEmpty) return '';
    final total = valid.fold<int>(0, (sum, a) => sum + a);
    if (valid.length == 1) {
      return L.pick(
        en: 'Your earlier transfer of $total shells to the user is still pending (the user has neither accepted nor declined it yet). If it fits the moment, you may naturally mention it, gently nudge them to accept it, or react to it.',
        zhTW:
            '你先前轉給對方的 $total 貝殼目前仍處於「待領取」狀態（對方既還沒點收下，也沒有退還）。如果符合當下語境，你可以自然地提一句、輕輕催對方收下，或表達你在意對方沒領。',
        zhCN:
            '你先前转给对方的 $total 贝壳目前仍处于“待领取”状态（对方既还没点收下，也没有退还）。如果符合当下语境，你可以自然地提一句、轻轻催对方收下，或表达你在意对方没领。',
      );
    }
    return L.pick(
      en: 'You still have ${valid.length} pending transfers to the user totaling $total shells (neither accepted nor declined yet). If it fits the moment, you may naturally bring it up or react to it.',
      zhTW:
          '你先前轉給對方還有 ${valid.length} 筆共 $total 貝殼處於「待領取」狀態（對方既沒收下也沒退還）。如果符合當下語境，你可以自然地提一句或表達在意。',
      zhCN:
          '你先前转给对方还有 ${valid.length} 笔共 $total 贝壳处于“待领取”状态（对方既没收下也没退还）。如果符合当下语境，你可以自然地提一句或表达在意。',
    );
  }

  static Future<T> _serialized<T>(Future<T> Function() action) async {
    final previous = _serialTail;
    final release = Completer<void>();
    _serialTail = release.future;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
    }
  }

  static String _operationId(String messageId) => 'transfer_accept:$messageId';

  static TransferData? _readData(SharedPreferences prefs, String messageId) {
    final raw = prefs.getString('transfer_$messageId');
    if (raw == null) return null;
    return TransferData.fromJson(jsonDecode(raw));
  }

  static Future<void> _writeData(
    SharedPreferences prefs,
    String messageId,
    TransferData data,
  ) async {
    await prefs.setString('transfer_$messageId', jsonEncode(data.toJson()));
  }

  static Future<TransferData?> getData(String messageId) {
    return _serialized(() async {
      final prefs = await SharedPreferences.getInstance();
      return _readData(prefs, messageId);
    });
  }

  static Future<void> saveData(String messageId, TransferData data) {
    return _serialized(() async {
      final prefs = await SharedPreferences.getInstance();
      await _writeData(prefs, messageId, data);
    });
  }

  static Future<bool> acceptTransfer(
    String messageId,
    String characterId, {
    String fallbackUserPersonaId = 'default',
  }) {
    return _serialized(() async {
      final prefs = await SharedPreferences.getInstance();
      var data = _readData(prefs, messageId);
      if (data == null || data.status != 'pending' || data.amount <= 0) {
        return false;
      }
      final operationId = _operationId(messageId);
      if (data.direction == 'toUser' &&
          !await ScratchService.isWalletOperationApplied(operationId)) {
        // 防呆：模型可能寫出超過餘額的數字，或錢在待領取期間被花掉。
        // 收下時以角色現有的全部為上限；先存下調整後的金額，重試時才會一致。
        final charCoins = await ScratchService.getCoins(characterId);
        if (charCoins <= 0) return false;
        if (charCoins < data.amount) {
          data = data.copyWith(amount: charCoins);
          await _writeData(prefs, messageId, data);
        }
      }

      final personaId = data.userPersonaId.trim().isEmpty
          ? fallbackUserPersonaId
          : data.userPersonaId;
      final userAccountId = await ScratchService.prepareUserAccountId(
        personaId,
      );
      final Map<String, int> deltas;
      if (data.direction == 'toUser') {
        deltas = {characterId: -data.amount, userAccountId: data.amount};
      } else if (data.direction == 'toChar') {
        deltas = {userAccountId: -data.amount, characterId: data.amount};
      } else {
        return false;
      }

      final result = await ScratchService.applyWalletOperation(
        operationId: operationId,
        deltas: deltas,
      );
      if (result == WalletOperationResult.insufficientFunds) return false;

      // Persist the domain state before discarding the wallet receipt. If this
      // write fails, retrying the same messageId sees an already-applied receipt
      // and only finishes the status update.
      await _writeData(
        prefs,
        messageId,
        data.copyWith(status: 'accepted', userPersonaId: personaId),
      );
      await ScratchService.completeWalletOperation(operationId);
      return true;
    });
  }

  /// 角色轉給用戶、超過 [pendingToUserTtl] 還沒處理的，自動退回（同退還）。
  static Future<TransferData> expireIfStale(
    String messageId,
    TransferData data, {
    required DateTime createdAt,
    DateTime? now,
  }) async {
    if (data.direction != 'toUser' || data.status != 'pending') return data;
    if ((now ?? DateTime.now()).difference(createdAt) < pendingToUserTtl) {
      return data;
    }
    await declineTransfer(messageId);
    return await getData(messageId) ?? data;
  }

  static Future<void> declineTransfer(String messageId) {
    return _serialized(() async {
      final prefs = await SharedPreferences.getInstance();
      final data = _readData(prefs, messageId);
      if (data == null || data.status != 'pending') return;

      final operationId = _operationId(messageId);
      // A crash may have moved both balances before status='accepted' was
      // saved. In that case decline must finalize acceptance, never undo only
      // one side or label a completed transfer as declined.
      if (await ScratchService.isWalletOperationApplied(operationId)) {
        await _writeData(prefs, messageId, data.copyWith(status: 'accepted'));
        await ScratchService.completeWalletOperation(operationId);
        return;
      }

      await _writeData(prefs, messageId, data.copyWith(status: 'declined'));
    });
  }
}

class TransferData {
  final int amount;

  /// 'toUser' = 角色轉給用戶, 'toChar' = 用戶轉給角色
  final String direction;

  /// 'pending' | 'accepted' | 'declined'
  final String status;
  final String userPersonaId;

  const TransferData({
    required this.amount,
    required this.direction,
    this.status = 'pending',
    this.userPersonaId = '',
  });

  TransferData copyWith({int? amount, String? status, String? userPersonaId}) =>
      TransferData(
        amount: amount ?? this.amount,
        direction: direction,
        status: status ?? this.status,
        userPersonaId: userPersonaId ?? this.userPersonaId,
      );

  Map<String, dynamic> toJson() => {
    'amount': amount,
    'direction': direction,
    'status': status,
    'user_persona_id': userPersonaId,
  };

  factory TransferData.fromJson(Map<String, dynamic> json) => TransferData(
    amount: json['amount'] as int,
    direction: json['direction'] as String,
    status: json['status'] as String? ?? 'pending',
    userPersonaId: json['user_persona_id'] as String? ?? '',
  );
}
