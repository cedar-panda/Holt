import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/context_mode.dart';
import 'locale_strings.dart';

/// 隱私天氣感知（iOS／Android）：
/// - 預設關閉，可針對單一角色開啟。
/// - 不把城市名、區縣、經緯度或 IP 交給聊天模型，只傳純天氣體感。
/// - 跟隨「窗口內快取」（開窗讀一次放進 windowPart，窗內不變動、不破緩存）。
abstract final class WeatherSenseService {
  static const MethodChannel _channel = MethodChannel('com.yanci.holt/weather');
  static const String enabledKey = 'weather_sense_global_enabled';
  static const String _keyPrefix = 'weather_sense_enabled_';

  static bool get isSupported =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  static Future<bool> isGlobalEnabled() async {
    if (!isSupported) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<void> setGlobalEnabled(bool enabled) async {
    if (!isSupported) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, enabled);
  }

  static Future<bool> isEnabledForCharacter(String characterId) async {
    if (!isSupported || characterId.trim().isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final key = '$_keyPrefix${characterId.trim()}';
    if (prefs.containsKey(key)) {
      return prefs.getBool(key) ?? false;
    }
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<void> setEnabledForCharacter(
    String characterId,
    bool enabled,
  ) async {
    if (!isSupported || characterId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_keyPrefix${characterId.trim()}', enabled);
  }

  /// 僅在日常模式且該角色開啟時生效，讀取一次純體感天氣（不含任何地區／座標資訊）。
  static Future<String> buildWindowSection({
    required String characterId,
    required ContextMode mode,
  }) async {
    if (mode != ContextMode.daily ||
        !await isEnabledForCharacter(characterId)) {
      return '';
    }
    try {
      final raw = await _channel.invokeMethod<String>('fetchSensoryWeather');
      if (raw == null || raw.trim().isEmpty) return '';
      return buildSectionFromPayload(raw);
    } catch (_) {
      return '';
    }
  }

  @visibleForTesting
  static String buildSectionFromPayload(String raw) {
    final parts = raw.split('|');
    if (parts.length < 5) return '';
    final cond = _conditionText(parts[0]);
    final temp = parts[1];
    final apparent = parts[2];
    final humidity = parts[3];
    final windKmh = int.tryParse(parts[4]) ?? 0;
    final windDesc = windKmh >= 28
        ? L.pick(en: 'strong wind', zhTW: '風較大', zhCN: '风较大')
        : windKmh >= 15
        ? L.pick(en: 'breezy', zhTW: '有風', zhCN: '有风')
        : L.pick(en: 'light breeze', zhTW: '微風', zhCN: '微风');

    return L.pick(
      en:
          '■ Local Weather (sensory only, location hidden)\n'
          'Outside right now: $cond, $temp°C (feels like $apparent°C), $windDesc, humidity $humidity%.\n'
          'Never infer, guess, or state the user\'s location from this weather. Use a place only if the user explicitly disclosed it in conversation.\n'
          'If the user asks about the current weather or temperature, answer directly from this local reading without using web search.',
      zhTW:
          '■ 窗外天氣（僅體感，已隱藏地區與定位）\n'
          '對方那邊現在：$cond、$temp°C（體感 $apparent°C）、$windDesc、濕度 $humidity%。\n'
          '不得由這份天氣推測、猜測或聲稱對方所在地；只有對方在對話中主動告知時才可使用地名。\n'
          '若對方問現在天氣、氣溫或冷不冷，請直接依這份本地體感回答，不需要聯網搜尋。',
      zhCN:
          '■ 窗外天气（仅体感，已隐藏地区与定位）\n'
          '对方那边现在：$cond、$temp°C（体感 $apparent°C）、$windDesc、湿度 $humidity%。\n'
          '不得由这份天气推测、猜测或声称对方所在地；只有对方在对话中主动告知时才可使用地名。\n'
          '若对方问现在天气、气温或冷不冷，请直接依这份本地体感回答，不需要联网搜索。',
    );
  }

  static String _conditionText(String code) => switch (code) {
    'clear' => L.pick(en: 'clear', zhTW: '晴朗', zhCN: '晴朗'),
    'partly_cloudy' => L.pick(en: 'partly cloudy', zhTW: '多雲時晴', zhCN: '多云转晴'),
    'cloudy' => L.pick(en: 'cloudy', zhTW: '陰天', zhCN: '阴天'),
    'foggy' => L.pick(en: 'foggy', zhTW: '有霧', zhCN: '有雾'),
    'rain' => L.pick(en: 'light rain', zhTW: '下雨', zhCN: '下雨'),
    'heavy_rain' => L.pick(en: 'heavy rain', zhTW: '大雨', zhCN: '大雨'),
    'thunderstorm' => L.pick(en: 'thunderstorm', zhTW: '雷雨', zhCN: '雷雨'),
    'snow' => L.pick(en: 'snow', zhTW: '下雪', zhCN: '下雪'),
    'windy' => L.pick(en: 'windy', zhTW: '起風', zhCN: '起风'),
    'hot' => L.pick(en: 'hot', zhTW: '炎熱', zhCN: '炎热'),
    'frigid' => L.pick(en: 'freezing cold', zhTW: '嚴寒', zhCN: '严寒'),
    _ => L.pick(en: 'cloudy', zhTW: '陰天', zhCN: '阴天'),
  };
}
