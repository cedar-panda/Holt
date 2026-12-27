import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/background_foreground_service.dart';
import '../services/background_preset_service.dart';
import 'gradient_background.dart';

/// 聊天頁的自訂背景和由它推出來的配色，三樣一起換。
///
/// 開窗前先 warm：設定、配色、圖片解碼都要等，等聊天頁開了才做，
/// 第一眼就會是沒有背景的主題底色，再跳成自訂背景。
class ChatBackdrop {
  const ChatBackdrop._({this.preset, this.palette, this.foreground});

  final BackgroundPreset? preset;
  final ChatBubblePalette? palette;
  final BackgroundForegroundPalette? foreground;

  /// 最多等這麼久；再慢就照樣開，不讓點擊像沒反應。
  static const Duration _longestWait = Duration(milliseconds: 300);

  static final Map<String, ChatBackdrop> _warm = <String, ChatBackdrop>{};

  static String _characterKey(String id) => 'character:$id';
  static String _groupKey(String id) => 'group:$id';

  /// 已經備好的；null＝還沒備過，照舊等載入。
  static ChatBackdrop? peekCharacter(String? id) =>
      id == null ? null : _warm[_characterKey(id)];
  static ChatBackdrop? peekGroup(String id) => _warm[_groupKey(id)];

  static Future<ChatBackdrop> forCharacter(String id) async =>
      _warm[_characterKey(id)] = await _resolve(
        await BackgroundPresetService.boundPresetForCharacter(id),
      );

  static Future<ChatBackdrop> forGroup(String id) async =>
      _warm[_groupKey(id)] = await _resolve(
        await BackgroundPresetService.boundPresetForGroup(id),
      );

  static Future<void> warmCharacter(BuildContext context, String id) =>
      _warmUp(context, forCharacter(id));

  static Future<void> warmGroup(BuildContext context, String id) =>
      _warmUp(context, forGroup(id));

  static Future<ChatBackdrop> _resolve(BackgroundPreset? preset) async {
    final path = preset?.chatPath.trim() ?? '';
    if (path.isEmpty) return ChatBackdrop._(preset: preset);
    return ChatBackdrop._(
      preset: preset,
      palette: await BackgroundForegroundService.resolveChatBubblePalette(path),
      foreground: await BackgroundForegroundService.resolve(path),
    );
  }

  static Future<void> _warmUp(
    BuildContext context,
    Future<ChatBackdrop> resolving,
  ) {
    Future<void> load() async {
      final preset = (await resolving).preset;
      if (preset == null || preset.chatPath.trim().isEmpty) return;
      if (!context.mounted) return;
      await prepareChatBackgroundImages(context, preset);
    }

    return load()
        .timeout(_longestWait, onTimeout: () {})
        // 背景備不好也要能開聊天；聊天頁載入時會再讀一次。
        .catchError((Object error) {
          debugPrint('Chat backdrop warm-up failed: $error');
        });
  }
}
