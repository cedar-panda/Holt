import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/themed_notice.dart';
import 'locale_strings.dart';

/// 選字後的「翻譯」。iOS 開系統翻譯面板（17.4+）；Android 沒有共用面板，
/// 交給手機裡裝的翻譯 App（`TranslationBridge.kt`）。
abstract final class SystemTranslationService {
  static const MethodChannel _channel = MethodChannel(
    'com.yanci.holt/translation',
  );

  static bool get isSupported => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  static Future<void> present(BuildContext context, String text) async {
    final trimmed = text.trim();
    if (!isSupported || trimmed.isEmpty) return;
    try {
      final ok =
          await _channel.invokeMethod<bool>(
            'presentTranslation',
            <String, String>{'text': trimmed},
          ) ??
          false;
      if (!ok && context.mounted) {
        showThemedPillNotice(
          context,
          Platform.isAndroid
              ? L.pick(
                  en: 'No translation app found. Install Google Translate to use this.',
                  zhTW: '手機裡沒有翻譯 App，裝 Google 翻譯後就能用',
                  zhCN: '手机里没有翻译 App，装 Google 翻译后就能用',
                )
              : L.pick(
                  en: 'System translation requires iOS 17.4 or later',
                  zhTW: '系統翻譯需要 iOS 17.4 以上版本',
                  zhCN: '系统翻译需要 iOS 17.4 以上版本',
                ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        showThemedPillNotice(
          context,
          L.pick(
            en: 'Unable to open translation',
            zhTW: '無法開啟翻譯',
            zhCN: '无法打开翻译',
          ),
        );
      }
    }
  }
}
