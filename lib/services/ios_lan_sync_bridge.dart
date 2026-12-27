import 'dart:io';

import 'package:flutter/services.dart';

/// Native iOS LAN sync transport that binds TCP connections directly to the
/// physical Wi-Fi (or wired Ethernet) interface via `NWConnection`, allowing
/// same-Wi-Fi QR sync to bypass TUN-mode VPN routing when iOS permits local
/// network traffic.
class IosLanSyncBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.yanci.holt/lan_sync',
  );

  static bool get isSupported => Platform.isIOS;

  /// 接力頁開著時別讓螢幕自動鎖定；鎖了 App 會被暫停，傳到一半就斷。
  /// Android 也走這條。
  static Future<void> keepScreenAwake(bool awake) async {
    try {
      await _channel.invokeMethod<void>('keepScreenAwake', <String, Object>{
        'awake': awake,
      });
    } on MissingPluginException {
      // 桌面與測試環境沒有原生端，也不會自動鎖定。
    }
  }

  static Future<bool> probe({
    required String host,
    required int port,
    String interfaceType = 'wifi',
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    if (!isSupported) return false;
    try {
      final result = await _channel
          .invokeMethod<bool>('probe', <String, Object>{
            'host': host,
            'port': port,
            'interfaceType': interfaceType,
            'timeoutMs': timeout.inMilliseconds,
          });
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 短請求（挑戰碼、回報結果），[path] 含 query。
  static Future<({int statusCode, String body})> fetchChallenge({
    required String host,
    required int port,
    required String path,
    String interfaceType = 'wifi',
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final result = await _channel
        .invokeMapMethod<String, dynamic>('fetchChallenge', <String, Object>{
          'host': host,
          'port': port,
          'path': path,
          'interfaceType': interfaceType,
          'timeoutMs': timeout.inMilliseconds,
        });
    if (result == null) {
      throw const SocketException('Empty native challenge response.');
    }
    return (
      statusCode: (result['statusCode'] as num?)?.toInt() ?? 0,
      body: (result['body'] as String?) ?? '',
    );
  }

  static Future<
    ({
      int statusCode,
      int received,
      int contentLength,
      String generation,
      String writer,
    })
  >
  downloadTransfer({
    required String host,
    required int port,
    required String proof,
    required String outputPath,
    required int maxBytes,
    String interfaceType = 'wifi',
    Duration timeout = const Duration(seconds: 20),
    void Function(int received, int? total)? onProgress,
  }) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'transferProgress' && onProgress != null) {
        final args = call.arguments;
        if (args is Map) {
          final received = (args['received'] as num?)?.toInt() ?? 0;
          final total = (args['total'] as num?)?.toInt() ?? -1;
          onProgress(received, total < 0 ? null : total);
        }
      }
      return null;
    });
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'downloadTransfer',
        <String, Object>{
          'host': host,
          'port': port,
          'proof': proof,
          'outputPath': outputPath,
          'maxBytes': maxBytes,
          'interfaceType': interfaceType,
          'timeoutMs': timeout.inMilliseconds,
        },
      );
      if (result == null) {
        throw const SocketException('Empty native transfer response.');
      }
      return (
        statusCode: (result['statusCode'] as num?)?.toInt() ?? 0,
        received: (result['received'] as num?)?.toInt() ?? 0,
        contentLength: (result['contentLength'] as num?)?.toInt() ?? -1,
        generation: (result['generation'] as String?) ?? '',
        writer: (result['writer'] as String?) ?? '',
      );
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }
}
