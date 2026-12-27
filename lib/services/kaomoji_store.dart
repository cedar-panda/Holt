import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 顏文字庫：一份清單，單聊與群聊共用，跟著偏好設定備份。
abstract final class KaomojiStore {
  static const String _key = 'user_kaomoji_v1';
  static const int _maxLength = 60;

  /// 存過就加一，開著的貼貼選單跟著更新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 只在從沒存過時出現；刪光就是空的，不會長回來。
  static const List<String> _starters = <String>[
    '( ˘•ω•˘ )',
    '(つ´ω`)つ',
    '(｡•́︿•̀｡)',
    '(*´▽`*)',
    '(╯°□°)╯',
  ];

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return List<String>.of(prefs.getStringList(_key) ?? _starters);
  }

  static Future<void> save(List<String> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, items);
    revision.value++;
  }

  /// 貼上的文字一行算一個；太長的多半是誤貼的正文，不收。
  static List<String> parse(String text) => <String>{
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty && line.trim().length <= _maxLength)
        line.trim(),
  }.toList();
}
