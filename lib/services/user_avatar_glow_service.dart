import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'locale_strings.dart';
import 'mood_glow_service.dart';
import 'user_persona_service.dart';

@immutable
class UserAvatarGlowConfig {
  const UserAvatarGlowConfig({
    required this.personaId,
    required this.enabled,
    required this.colorHex,
    required this.presets,
    required this.allowModel,
  });

  final String personaId;
  final bool enabled;
  final String colorHex;
  final List<String> presets;
  final bool allowModel;

  Color get color => UserAvatarGlowService.colorFromHex(colorHex);

  UserAvatarGlowConfig copyWith({
    bool? enabled,
    String? colorHex,
    List<String>? presets,
    bool? allowModel,
  }) => UserAvatarGlowConfig(
    personaId: personaId,
    enabled: enabled ?? this.enabled,
    colorHex: colorHex ?? this.colorHex,
    presets: presets ?? this.presets,
    allowModel: allowModel ?? this.allowModel,
  );
}

/// User-avatar glow settings belong to the persona, while the active color is
/// scoped to persona + bound character. Thus one persona can be used with
/// multiple characters without one character overwriting another's choice.
/// The model receives only an optional request-only capability and may omit
/// the tag.
abstract final class UserAvatarGlowService {
  static const String tagName = 'user_avatar_color';
  static const String defaultColorHex = '#E8A0BF';
  static final RegExp _tag = RegExp(
    r'<user_avatar_color>\s*#?([0-9a-fA-F]{6})\s*</user_avatar_color>',
  );
  static final RegExp _strip = RegExp(
    r'<user_avatar_color>[\s\S]*?(</user_avatar_color>|$)',
  );

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final Map<String, UserAvatarGlowConfig> _cache =
      <String, UserAvatarGlowConfig>{};

  static String _cacheKey(String personaId, String characterId) {
    final persona = personaId.trim();
    final character = characterId.trim();
    return character.isEmpty ? persona : '$persona\u0000$character';
  }

  static String _bindingColorKey(String personaId, String characterId) =>
      'user_avatar_glow_binding_color_v1_'
      '${Uri.encodeComponent(personaId.trim())}_'
      '${Uri.encodeComponent(characterId.trim())}';

  static Future<UserAvatarGlowConfig> load(
    String personaId, {
    String characterId = '',
  }) async {
    final id = personaId.trim();
    final charId = characterId.trim();
    final persona = await UserPersonaService.getPersona(
      id,
      includeArchived: true,
    );
    var colorHex = normalizeHex(persona?.avatarGlowColor) ?? defaultColorHex;
    if (charId.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      colorHex =
          normalizeHex(prefs.getString(_bindingColorKey(id, charId))) ??
          colorHex;
    }
    final config = UserAvatarGlowConfig(
      personaId: id,
      enabled: persona?.avatarGlowEnabled ?? false,
      colorHex: colorHex,
      presets: (persona?.avatarGlowPresets ?? const <String>[])
          .map(normalizeHex)
          .whereType<String>()
          .take(6)
          .toList(growable: false),
      allowModel: persona?.avatarGlowAllowModel ?? false,
    );
    _cache[_cacheKey(id, charId)] = config;
    return config;
  }

  static Future<void> preload(
    Iterable<String?> personaIds, {
    String characterId = '',
  }) async {
    final ids = personaIds
        .map((id) => id?.trim() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    await Future.wait(ids.map((id) => load(id, characterId: characterId)));
  }

  static UserAvatarGlowConfig? cached(
    String? personaId, {
    String characterId = '',
  }) {
    final id = personaId?.trim() ?? '';
    if (id.isEmpty) return null;
    return _cache[_cacheKey(id, characterId)] ?? _cache[id];
  }

  static Color? displayColorFor(String? personaId, {String characterId = ''}) {
    final config = cached(personaId, characterId: characterId);
    if (config == null || !config.enabled) return null;
    return MoodGlowService.displayColor(config.color);
  }

  static Future<UserAvatarGlowConfig> save(
    UserAvatarGlowConfig config, {
    String characterId = '',
  }) async {
    final normalized = config.copyWith(
      colorHex: normalizeHex(config.colorHex) ?? defaultColorHex,
      presets: config.presets
          .map(normalizeHex)
          .whereType<String>()
          .toSet()
          .take(6)
          .toList(growable: false),
    );
    final charId = characterId.trim();
    if (charId.isEmpty) {
      await UserPersonaService.updateAvatarGlow(
        personaId: normalized.personaId,
        enabled: normalized.enabled,
        colorHex: normalized.colorHex,
        presets: normalized.presets,
        allowModel: normalized.allowModel,
      );
      final bindingPrefix = '${normalized.personaId}\u0000';
      for (final entry in _cache.entries.toList(growable: false)) {
        if (!entry.key.startsWith(bindingPrefix)) continue;
        // Binding colors stay independent, while the enable switch, palette
        // and model permission remain settings of the user persona itself.
        _cache[entry.key] = entry.value.copyWith(
          enabled: normalized.enabled,
          presets: normalized.presets,
          allowModel: normalized.allowModel,
        );
      }
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _bindingColorKey(normalized.personaId, charId),
        normalized.colorHex,
      );
    }
    _cache[_cacheKey(normalized.personaId, charId)] = normalized;
    revision.value++;
    return normalized;
  }

  static String promptFor(UserPersona persona, {String characterId = ''}) {
    final config = cached(persona.id, characterId: characterId);
    if (config == null || !config.enabled || !config.allowModel) return '';
    final name = persona.displayName.trim().isEmpty
        ? L.pick(en: 'the user', zhTW: '對方', zhCN: '对方')
        : persona.displayName.trim();
    return L.pick(
      en: 'Choose an avatar-glow color for $name if you want to. You may also choose none; do not choose a color every turn. If $name asks for a color, follow $name\'s preference. To change it, end the reply with <user_avatar_color>#RRGGBB</user_avatar_color>. Do not explain the tag.',
      zhTW:
          '可以替$name選一個 TA 的頭像流光顏色，也可以不給；無需每輪對話都選顏色。若$name對顏色有需求，以$name的需求為準。要修改時，在回覆最後加 <user_avatar_color>#RRGGBB</user_avatar_color>，不要解釋這個標籤。',
      zhCN:
          '可以替$name选一个 TA 的头像流光颜色，也可以不给；无需每轮对话都选颜色。若$name对颜色有需求，以$name的需求为准。要修改时，在回复最后加 <user_avatar_color>#RRGGBB</user_avatar_color>，不要解释这个标签。',
    );
  }

  static Future<String> processReply(
    String text, {
    required UserPersona persona,
    String characterId = '',
  }) async {
    final config =
        cached(persona.id, characterId: characterId) ??
        await load(persona.id, characterId: characterId);
    final match = _tag.firstMatch(text);
    if (match != null && config.enabled && config.allowModel) {
      final colorHex = '#${match.group(1)!.toUpperCase()}';
      await save(config.copyWith(colorHex: colorHex), characterId: characterId);
    }
    return strip(text);
  }

  static String strip(String text) => text.replaceAll(_strip, '').trim();

  static String? normalizeHex(String? raw) {
    final value = raw?.trim().toUpperCase() ?? '';
    if (RegExp(r'^#[0-9A-F]{6}$').hasMatch(value)) return value;
    if (RegExp(r'^[0-9A-F]{6}$').hasMatch(value)) return '#$value';
    return null;
  }

  static Color colorFromHex(String raw) {
    final normalized = normalizeHex(raw) ?? defaultColorHex;
    return Color(int.parse('FF${normalized.substring(1)}', radix: 16));
  }

  static String hexFromColor(Color color) {
    final value = color.toARGB32() & 0x00FFFFFF;
    return '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }
}
