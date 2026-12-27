import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 貼貼第一排的六個常用 emoji，跟著偏好設定備份。
abstract final class StampEmojiStore {
  static const String _key = 'stamp_emojis_v1';

  static const List<String> defaults = <String>[
    '❤️',
    '😂',
    '🥺',
    '😡',
    '👍',
    '😘',
  ];

  /// 換過就加一，開著的選單跟著更新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_key);
    return saved == null || saved.length != defaults.length
        ? List<String>.of(defaults)
        : List<String>.of(saved);
  }

  static Future<void> save(List<String> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, items);
    revision.value++;
  }
}
