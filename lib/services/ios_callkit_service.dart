import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum IosCallKitOutcome { answered, declined, failed }

/// iOS 原生來電（CallKit）服務。
///
/// 開關由使用者自行決定（預設關閉）；關閉時維持原本 App 內響鈴畫面，
/// 不會觸發系統電話介面，也不會在 iOS 通話紀錄留下條目。
abstract final class IosCallKitService {
  static const MethodChannel _channel = MethodChannel('com.yanci.holt/callkit');
  static const String _prefKeyEnabled = 'ios_callkit_incoming_enabled';

  static bool _handlerRegistered = false;
  static String? _pendingUuid;
  static Completer<IosCallKitOutcome>? _pendingOutcome;
  static VoidCallback? _onRemoteEnd;
  static String? lastError;

  static bool get isSupported => !kIsWeb && Platform.isIOS;

  static Future<bool> isEnabled() async {
    if (!isSupported) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKeyEnabled) ?? false;
  }

  static Future<void> setEnabled(bool value) async {
    if (!isSupported) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKeyEnabled, value);
  }

  static void setOnRemoteEnd(VoidCallback? callback) {
    _onRemoteEnd = callback;
  }

  static void _ensureHandler() {
    if (_handlerRegistered || !isSupported) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments is Map
          ? Map<String, Object?>.from(call.arguments as Map)
          : const <String, Object?>{};
      final uuid = args['uuid']?.toString();
      switch (call.method) {
        case 'onCallAnswered':
          if (_pendingOutcome != null &&
              !_pendingOutcome!.isCompleted &&
              (_pendingUuid == null || uuid == _pendingUuid)) {
            _pendingOutcome!.complete(IosCallKitOutcome.answered);
          }
        case 'onCallEnded':
          final wasAnswered = args['wasAnswered'] == true;
          if (_pendingOutcome != null &&
              !_pendingOutcome!.isCompleted &&
              (_pendingUuid == null || uuid == _pendingUuid)) {
            _pendingOutcome!.complete(
              wasAnswered
                  ? IosCallKitOutcome.answered
                  : IosCallKitOutcome.declined,
            );
          } else if (wasAnswered) {
            _onRemoteEnd?.call();
          }
      }
    });
  }

  /// 觸發 iOS 原生來電介面並等待使用者接聽或拒接。
  /// 若失敗（例如系統拒絕或非 iOS），回傳 [IosCallKitOutcome.failed] 讓呼叫端退回 App 內響鈴。
  static Future<IosCallKitOutcome> presentIncomingCall({
    required String callerName,
  }) async {
    if (!isSupported) return IosCallKitOutcome.failed;
    _ensureHandler();

    if (_pendingOutcome != null && !_pendingOutcome!.isCompleted) {
      _pendingOutcome!.complete(IosCallKitOutcome.declined);
    }
    final completer = Completer<IosCallKitOutcome>();
    _pendingOutcome = completer;
    _pendingUuid = null;
    lastError = null;

    try {
      final uuid = await _channel.invokeMethod<String>('reportIncomingCall', {
        'callerName': callerName.trim().isEmpty ? 'Holt' : callerName.trim(),
      });
      if (uuid == null || uuid.isEmpty) {
        if (!completer.isCompleted) {
          completer.complete(IosCallKitOutcome.failed);
        }
        return IosCallKitOutcome.failed;
      }
      _pendingUuid = uuid;
      return await completer.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          unawaited(endActiveCall());
          return IosCallKitOutcome.declined;
        },
      );
    } on PlatformException catch (e) {
      lastError = e.message ?? e.code;
      debugPrint('IosCallKitService failed: $lastError');
      if (!completer.isCompleted) {
        completer.complete(IosCallKitOutcome.failed);
      }
      return IosCallKitOutcome.failed;
    } catch (e) {
      lastError = e.toString();
      debugPrint('IosCallKitService failed: $lastError');
      if (!completer.isCompleted) {
        completer.complete(IosCallKitOutcome.failed);
      }
      return IosCallKitOutcome.failed;
    } finally {
      if (identical(_pendingOutcome, completer)) {
        _pendingOutcome = null;
      }
    }
  }

  /// 結束目前作用中的 CallKit 通話，讓 iOS 頂部綠色通話條立刻消失。
  static Future<void> endActiveCall() async {
    if (!isSupported) return;
    _pendingUuid = null;
    try {
      await _channel.invokeMethod<bool>('endActiveCall');
    } catch (_) {
      // 忽略原生端已經結束的狀態。
    }
  }
}
