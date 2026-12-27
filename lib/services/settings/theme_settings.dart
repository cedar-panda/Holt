import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../background_image_path_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_presets.dart';

/// 常駐的開屏畫面；[solarTerm]＝正在過的那個節氣，[blower]＝水獺吹捲捲笛。
/// 節日與交節當天要不要自動換，看 [ThemeSettings.getSplashFollowsFestivals]。
enum SplashStyle {
  classic,
  blower,
  solarTerm,
  code,
  christmas,
  newYear,
  lunar,
}

/// 主題與外觀設定（配色、氣泡、星光、字體）
class ThemeSettings {
  // ═══ 主題 ═══
  static const String _keyDarkMode = 'dark_mode';
  static const String _keyThemePreset = 'theme_preset';
  // 沿用舊 key 名稱；現在語意是「我的頁快捷切換綁定的日/夜主題」
  static const String _keyShortcutLightPreset = 'last_light_preset';
  static const String _keyShortcutDarkPreset = 'last_dark_preset';
  static const String _keyBubbleOpacity = 'bubble_opacity';
  static const String _keyBubbleRadius = 'bubble_radius';
  static const String _keyStarEnabled = 'star_enabled';
  static const String _keyCharacterPageBackground = 'character_page_background';
  static const String _keyStarDensity = 'star_density';
  static const String _keyParticleEffect = 'particle_effect';
  static const String _keyParticleEmojis = 'particle_emojis';
  static const String _keyCloudStyle = 'particle_cloud_style';
  static const String _keySkyConstellations =
      'particle_sky_constellations_enabled_v1';
  static const String _keyAquariumColorful = 'particle_aquarium_colorful_v1';
  static const String _keyAiBubbleFlat = 'ai_bubble_flat';
  static const String _keySendButtonStyle = 'send_button_style';
  static const String _keySendButtonCustomPath = 'send_button_custom_path';
  static const String _keySplashStyle = 'splash_style';
  static const String _keySplashDetail = 'splash_style_detail';
  static const String _keySplashFollowsFestivals = 'splash_follows_festivals';
  static const Set<String> _sendButtonStyles = <String>{
    'leaf',
    'paw',
    'shell',
    'custom',
  };

  /// [detail]＝那一類裡指定的一個（節氣或農曆節日的 enum 名），空字串＝不指定。
  static Future<void> saveSplashChoice(
    SplashStyle style, {
    required String detail,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keySplashDetail, detail);
    await p.setString(_keySplashStyle, style.name);
  }

  static Future<String> getSplashDetail() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_keySplashDetail) ?? '';
  }

  static Future<SplashStyle> getSplashStyle() async {
    final p = await SharedPreferences.getInstance();
    return SplashStyle.values.asNameMap()[p.getString(_keySplashStyle)] ??
        SplashStyle.classic;
  }

  static Future<void> saveSplashFollowsFestivals(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keySplashFollowsFestivals, value);
  }

  static Future<bool> getSplashFollowsFestivals() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keySplashFollowsFestivals) ?? true;
  }

  static Future<void> saveDarkMode(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyDarkMode, v);
  }

  static Future<bool> getDarkMode() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyDarkMode) ?? false;
  }

  static Future<void> saveThemePreset(String v) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyThemePreset, v);
    await _syncDarkModeForPreset(p, v);
  }

  static Future<String> getThemePreset() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_keyThemePreset) ?? 'ivory';
  }

  static Future<String> getLastLightPreset() async {
    final p = await SharedPreferences.getInstance();
    return _validPresetForMode(
          p.getString(_keyShortcutLightPreset),
          dark: false,
        ) ??
        'ivory';
  }

  static Future<String> getLastDarkPreset() async {
    final p = await SharedPreferences.getInstance();
    return _validPresetForMode(
          p.getString(_keyShortcutDarkPreset),
          dark: true,
        ) ??
        'nightlamp';
  }

  static Future<void> saveLightShortcutPreset(String id) async {
    final p = await SharedPreferences.getInstance();
    if (_validPresetForMode(id, dark: false) == null) return;
    await p.setString(_keyShortcutLightPreset, id);
  }

  static Future<void> saveDarkShortcutPreset(String id) async {
    final p = await SharedPreferences.getInstance();
    if (_validPresetForMode(id, dark: true) == null) return;
    await p.setString(_keyShortcutDarkPreset, id);
  }

  /// 同時保存日間、夜間快捷主題，以及目前啟用的其中一款。
  ///
  /// 首次設定使用這個入口，避免只改到當前主題、卻留下另一側快捷槽的狀態。
  static Future<void> saveThemePair({
    required String lightPresetId,
    required String darkPresetId,
    required String activePresetId,
  }) async {
    if (_validPresetForMode(lightPresetId, dark: false) == null) {
      throw ArgumentError.value(lightPresetId, 'lightPresetId');
    }
    if (_validPresetForMode(darkPresetId, dark: true) == null) {
      throw ArgumentError.value(darkPresetId, 'darkPresetId');
    }
    if (activePresetId != lightPresetId && activePresetId != darkPresetId) {
      throw ArgumentError.value(activePresetId, 'activePresetId');
    }

    final p = await SharedPreferences.getInstance();
    await p.setString(_keyShortcutLightPreset, lightPresetId);
    await p.setString(_keyShortcutDarkPreset, darkPresetId);
    await p.setString(_keyThemePreset, activePresetId);
    await _syncDarkModeForPreset(p, activePresetId);
  }

  static String? _validPresetForMode(String? id, {required bool dark}) {
    if (id == null || !presets.any((p) => p.id == id)) return null;
    final preset = findPreset(id);
    return preset.isDark == dark ? id : null;
  }

  static Future<void> _syncDarkModeForPreset(
    SharedPreferences p,
    String id,
  ) async {
    if (!presets.any((preset) => preset.id == id)) return;
    final preset = findPreset(id);
    await p.setBool(_keyDarkMode, preset.isDark);
  }

  static Future<void> saveBubbleOpacity(double v) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_keyBubbleOpacity, v);
  }

  static Future<double> getBubbleOpacity() async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_keyBubbleOpacity) ?? 1.0;
  }

  static Future<void> saveBubbleBrightness(double v) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('bubble_brightness', v);
  }

  static Future<double> getBubbleBrightness() async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble('bubble_brightness') ?? 0.0;
  }

  static Future<void> saveBubbleRadius(double v) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_keyBubbleRadius, v);
  }

  static Future<double> getBubbleRadius() async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_keyBubbleRadius) ?? 20.0;
  }

  static Future<void> saveStarEnabled(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyStarEnabled, v);
  }

  static Future<bool> getStarEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyStarEnabled) ?? true;
  }

  static Future<void> saveCharacterPageBackground(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyCharacterPageBackground, v);
  }

  static Future<bool> getCharacterPageBackground() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyCharacterPageBackground) ?? true;
  }

  static Future<void> saveStarDensity(int v) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_keyStarDensity, v);
  }

  static Future<int> getStarDensity() async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(_keyStarDensity) ?? 12;
  }

  static Future<void> saveParticleEffect(String effect) async {
    if (!YanciTheme.particleEffectIds.contains(effect)) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyParticleEffect, effect);
  }

  static Future<String?> getParticleEffect() async {
    final p = await SharedPreferences.getInstance();
    final effect = p.getString(_keyParticleEffect);
    return YanciTheme.particleEffectIds.contains(effect) ? effect : null;
  }

  static Future<void> saveCloudStyle(String style) async {
    if (!YanciTheme.cloudStyleIds.contains(style)) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyCloudStyle, style);
  }

  static Future<String> getCloudStyle() async {
    final p = await SharedPreferences.getInstance();
    final style = p.getString(_keyCloudStyle);
    return YanciTheme.cloudStyleIds.contains(style) ? style! : 'soft';
  }

  static Future<void> saveSkyConstellationsEnabled(bool enabled) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keySkyConstellations, enabled);
  }

  static Future<bool> getSkyConstellationsEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keySkyConstellations) ?? false;
  }

  static Future<void> saveAquariumColorful(bool colorful) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyAquariumColorful, colorful);
  }

  static Future<bool> getAquariumColorful() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyAquariumColorful) ?? false;
  }

  static Future<void> saveParticleEmojis(List<String> emojis) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(
      _keyParticleEmojis,
      emojis.take(YanciTheme.maxParticleEmojis).toList(growable: false),
    );
  }

  static Future<List<String>> getParticleEmojis() async {
    final p = await SharedPreferences.getInstance();
    final stored = p.getStringList(_keyParticleEmojis);
    if (stored == null || stored.isEmpty) {
      return YanciTheme.defaultParticleEmojis;
    }
    final normalized = YanciTheme.normalizeParticleEmojis(stored.join());
    return normalized.isEmpty ? YanciTheme.defaultParticleEmojis : normalized;
  }

  /// AI 氣泡平鋪模式（true = 無氣泡，false = 正常氣泡）
  static Future<void> saveAiBubbleFlat(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyAiBubbleFlat, v);
  }

  static Future<bool> getAiBubbleFlat() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyAiBubbleFlat) ?? false;
  }

  static Future<void> saveSendButtonStyle(String value) async {
    final p = await SharedPreferences.getInstance();
    final normalized = _sendButtonStyles.contains(value) ? value : 'leaf';
    await p.setString(_keySendButtonStyle, normalized);
  }

  static Future<String> getSendButtonStyle() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_keySendButtonStyle);
    return _sendButtonStyles.contains(saved) ? saved! : 'leaf';
  }

  static Future<void> saveSendButtonCustomPath(String path) async {
    final p = await SharedPreferences.getInstance();
    if (path.trim().isEmpty) {
      await p.remove(_keySendButtonCustomPath);
    } else {
      await p.setString(_keySendButtonCustomPath, path);
    }
  }

  static Future<String> getSendButtonCustomPath() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_keySendButtonCustomPath) ?? '';
  }

  // ═══ 自定義圖片背景（首頁 / 對話分開）═══
  static String _backgroundPathKey(String scope) => 'bg_image_${scope}_path';
  static String _backgroundScaleKey(String scope) => 'bg_image_${scope}_scale';
  static String _backgroundOffsetXKey(String scope) =>
      'bg_image_${scope}_offset_x';
  static String _backgroundOffsetYKey(String scope) =>
      'bg_image_${scope}_offset_y';
  static String _backgroundBlurKey(String scope) => 'bg_image_${scope}_blur';

  static Future<void> saveBackgroundImagePath(String scope, String path) async {
    final p = await SharedPreferences.getInstance();
    if (path.isEmpty) {
      await p.remove(_backgroundPathKey(scope));
    } else {
      await p.setString(
        _backgroundPathKey(scope),
        await BackgroundImagePathService.forStorage(path, scope: scope),
      );
    }
  }

  static Future<String> getBackgroundImagePath(String scope) async {
    final p = await SharedPreferences.getInstance();
    return BackgroundImagePathService.resolve(
      p.getString(_backgroundPathKey(scope)) ?? '',
      scope: scope,
    );
  }

  static Future<void> saveBackgroundImageScale(
    String scope,
    double scale,
  ) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_backgroundScaleKey(scope), scale);
  }

  static Future<double> getBackgroundImageScale(String scope) async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_backgroundScaleKey(scope)) ?? 1.0;
  }

  static Future<void> saveBackgroundImageOffset(
    String scope, {
    required double x,
    required double y,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(
      _backgroundOffsetXKey(scope),
      x.clamp(-0.5, 0.5).toDouble(),
    );
    await p.setDouble(
      _backgroundOffsetYKey(scope),
      y.clamp(-0.5, 0.5).toDouble(),
    );
  }

  static Future<double> getBackgroundImageOffsetX(String scope) async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_backgroundOffsetXKey(scope)) ?? 0.0;
  }

  static Future<double> getBackgroundImageOffsetY(String scope) async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_backgroundOffsetYKey(scope)) ?? 0.0;
  }

  static Future<void> saveBackgroundImageBlur(String scope, double blur) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(
      _backgroundBlurKey(scope),
      blur.clamp(0.0, 20.0).toDouble(),
    );
  }

  static Future<double> getBackgroundImageBlur(String scope) async {
    final p = await SharedPreferences.getInstance();
    return (p.getDouble(_backgroundBlurKey(scope)) ?? 0.0)
        .clamp(0.0, 20.0)
        .toDouble();
  }

  // ═══ 對話圖片背景專用配色 ═══
  static const String _keyChatBackgroundAiBubbleColor =
      'bg_image_chat_ai_bubble_color';
  static const String _keyChatBackgroundUserBubbleColor =
      'bg_image_chat_user_bubble_color';
  static const String _keyChatBackgroundBubbleTextColor =
      'bg_image_chat_bubble_text_color';
  static const String _keyChatBackgroundThinkingTextColor =
      'bg_image_chat_thinking_text_color';
  static const String _keyChatBackgroundBubbleOpacity =
      'bg_image_chat_bubble_opacity';

  static Future<void> _saveOptionalColor(String key, int? argb) async {
    final p = await SharedPreferences.getInstance();
    if (argb == null) {
      await p.remove(key);
    } else {
      await p.setInt(key, argb);
    }
  }

  static Future<int?> _getOptionalColor(String key) async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(key);
  }

  static Future<void> saveChatBackgroundAiBubbleColor(int? argb) =>
      _saveOptionalColor(_keyChatBackgroundAiBubbleColor, argb);

  static Future<int?> getChatBackgroundAiBubbleColor() =>
      _getOptionalColor(_keyChatBackgroundAiBubbleColor);

  static Future<void> saveChatBackgroundUserBubbleColor(int? argb) =>
      _saveOptionalColor(_keyChatBackgroundUserBubbleColor, argb);

  static Future<int?> getChatBackgroundUserBubbleColor() =>
      _getOptionalColor(_keyChatBackgroundUserBubbleColor);

  static Future<void> saveChatBackgroundBubbleTextColor(int? argb) =>
      _saveOptionalColor(_keyChatBackgroundBubbleTextColor, argb);

  static Future<int?> getChatBackgroundBubbleTextColor() =>
      _getOptionalColor(_keyChatBackgroundBubbleTextColor);

  static Future<void> saveChatBackgroundThinkingTextColor(int? argb) =>
      _saveOptionalColor(_keyChatBackgroundThinkingTextColor, argb);

  static Future<int?> getChatBackgroundThinkingTextColor() =>
      _getOptionalColor(_keyChatBackgroundThinkingTextColor);

  static Future<void> saveChatBackgroundBubbleOpacity(double? opacity) async {
    final p = await SharedPreferences.getInstance();
    if (opacity == null) {
      await p.remove(_keyChatBackgroundBubbleOpacity);
    } else {
      await p.setDouble(
        _keyChatBackgroundBubbleOpacity,
        opacity.clamp(0.0, 1.0).toDouble(),
      );
    }
  }

  static Future<double?> getChatBackgroundBubbleOpacity() async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_keyChatBackgroundBubbleOpacity);
  }

  // ═══ 每套主題的氣泡配色 ═══

  static String _themeBubbleColorKey(
    String presetId,
    ThemeBubbleColorRole role,
  ) => 'theme_bubble_color_${presetId}_${role.name}';

  static Future<void> restoreThemeBubbleColors(String presetId) async {
    final p = await SharedPreferences.getInstance();
    for (final role in ThemeBubbleColorRole.values) {
      final argb = p.getInt(_themeBubbleColorKey(presetId, role));
      YanciTheme.setBubbleColorOverride(
        presetId,
        role,
        argb == null ? null : Color(argb),
      );
    }
  }

  static Future<void> saveThemeBubbleColor(
    String presetId,
    ThemeBubbleColorRole role,
    Color? color,
  ) async {
    final p = await SharedPreferences.getInstance();
    final key = _themeBubbleColorKey(presetId, role);
    if (color == null) {
      await p.remove(key);
    } else {
      await p.setInt(key, color.toARGB32());
    }
    YanciTheme.setBubbleColorOverride(presetId, role, color);
  }

  // ═══ 自定義色覆蓋 ═══

  static Future<void> saveCustomColor(String key, String hex) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('custom_color_$key', hex);
  }

  static Future<String?> getCustomColor(String key) async {
    final p = await SharedPreferences.getInstance();
    return p.getString('custom_color_$key');
  }

  static Future<void> clearCustomColors() async {
    final p = await SharedPreferences.getInstance();
    final keys = p.getKeys().where((k) => k.startsWith('custom_color_'));
    for (final k in keys) {
      await p.remove(k);
    }
  }

  // ═══ 字體 ═══
  static const String _keyFontChinese = 'font_chinese';
  static const String _keyFontEnglish = 'font_english';
  static const String _keyFontSizeScale = 'font_size_scale';

  static Future<void> saveFontChinese(String v) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyFontChinese, v);
  }

  static Future<String> getFontChinese() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_keyFontChinese);
    return saved == 'Lora' || saved == 'LXGW WenKai TC' ? saved! : 'Lora';
  }

  static Future<void> saveFontEnglish(String v) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyFontEnglish, v);
  }

  static Future<String> getFontEnglish() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_keyFontEnglish);
    return saved == 'Lora' || saved == 'LXGW WenKai TC'
        ? saved!
        : 'LXGW WenKai TC';
  }

  static Future<void> saveFontSizeScale(double v) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_keyFontSizeScale, v);
  }

  static Future<double> getFontSizeScale() async {
    final p = await SharedPreferences.getInstance();
    return p.getDouble(_keyFontSizeScale) ?? 1.0;
  }

  // ═══ 歷史選色 ═══
  static const String _keyColorHistory = 'color_history';

  static Future<void> saveColorHistory(List<String> hexList) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_keyColorHistory, hexList);
  }

  static Future<List<String>> getColorHistory() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_keyColorHistory) ?? [];
  }
}
