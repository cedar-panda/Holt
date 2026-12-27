import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'settings/user_settings.dart';

/// iOS Core Haptics 細膩觸覺回饋服務（與「回覆震動」開關統一控制）。
abstract final class IosHapticsService {
  static const MethodChannel _channel = MethodChannel('com.yanci.holt/haptics');

  static bool get isSupported => !kIsWeb && Platform.isIOS;

  /// 「碰了一下你的脈搏」：依心率輕震兩下「咚、咚」。
  static Future<void> playPulseTap({double? bpm}) async {
    if (!isSupported) return;
    if (!await UserSettings.getEnableVibration()) return;
    try {
      await _channel.invokeMethod<bool>('pulseTap', {'bpm': ?bpm});
    } catch (_) {
      // 不支援或非實機時靜默略過。
    }
  }

  static Future<void> playGentleNudge() async {
    if (!isSupported) return;
    if (!await UserSettings.getEnableVibration()) return;
    try {
      await _channel.invokeMethod<bool>('gentleNudge');
    } catch (_) {}
  }
}
