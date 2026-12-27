import 'package:shared_preferences/shared_preferences.dart';

import 'settings/user_settings.dart';

/// 可攜的一次性功能提示。每個 id 只顯示一次，換機還原後不重播。
abstract final class FeatureHintService {
  static const String _prefix = 'hint_seen_';
  static const String _legacyPrefix = 'weak_guidance_seen_';

  static String _key(String id) => '$_prefix${id.trim().toLowerCase()}_v1';

  static Future<bool> shouldShow(String id) async {
    if (!await UserSettings.isWeakGuidanceEnabled()) return false;
    final prefs = await SharedPreferences.getInstance();
    final key = _key(id);
    if (prefs.getBool(key) ?? false) return false;

    final legacyKey = '$_legacyPrefix${id.trim().toLowerCase()}_v1';
    if (prefs.getBool(legacyKey) ?? false) {
      await prefs.setBool(key, true);
      await prefs.remove(legacyKey);
      return false;
    }
    return true;
  }

  static Future<void> markSeen(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(id), true);
  }

  static Future<void> resetAll() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((key) => key.startsWith(_prefix));
    for (final key in keys.toList(growable: false)) {
      await prefs.remove(key);
    }
  }
}
