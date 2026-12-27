import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/context_mode.dart';
import 'user_persona_service.dart';

/// 一則「自定義預設方式」：可重複套用到任何 user 角色的相處方式（交流指南）。
class ProfileGuidePreset {
  const ProfileGuidePreset({
    required this.id,
    required this.name,
    required this.content,
  });

  final String id;
  final String name;
  final String content;

  ProfileGuidePreset copyWith({String? name, String? content}) =>
      ProfileGuidePreset(
        id: id,
        name: name ?? this.name,
        content: content ?? this.content,
      );

  Map<String, String> toJson() => <String, String>{
    'id': id,
    'name': name,
    'content': content,
  };

  static ProfileGuidePreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final name = '${raw['name'] ?? ''}'.trim();
    final content = '${raw['content'] ?? ''}';
    if (id.isEmpty || name.isEmpty) return null;
    return ProfileGuidePreset(id: id, name: name, content: content);
  }
}

/// 預設方式清單：全域一份（所有 user 角色、日常與 RP 共用），存在
/// SharedPreferences，會跟著可攜備份走。套用時只是把內容寫進目前角色、
/// 目前模式的交流指南；預設本身不綁任何角色。
abstract final class ProfileGuidePresetService {
  static const String _key = 'profile_guide_presets_v1';
  static const int maxNameLength = 24;
  static const Uuid _uuid = Uuid();

  static Future<List<ProfileGuidePreset>> list() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null || raw.trim().isEmpty) return <ProfileGuidePreset>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <ProfileGuidePreset>[];
      return decoded
          .map(ProfileGuidePreset.fromJson)
          .whereType<ProfileGuidePreset>()
          .toList();
    } catch (_) {
      return <ProfileGuidePreset>[];
    }
  }

  static Future<void> _save(List<ProfileGuidePreset> presets) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _key,
      jsonEncode(presets.map((preset) => preset.toJson()).toList()),
    );
  }

  static String normalizeName(String name) {
    final trimmed = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    return trimmed.length > maxNameLength
        ? trimmed.substring(0, maxNameLength)
        : trimmed;
  }

  static Future<ProfileGuidePreset?> add({
    required String name,
    required String content,
  }) async {
    final normalized = normalizeName(name);
    if (normalized.isEmpty) return null;
    final preset = ProfileGuidePreset(
      id: _uuid.v4(),
      name: normalized,
      content: content,
    );
    final presets = await list()
      ..add(preset);
    await _save(presets);
    return preset;
  }

  static Future<void> update(ProfileGuidePreset preset) async {
    final normalized = normalizeName(preset.name);
    if (normalized.isEmpty) return;
    final presets = await list();
    final index = presets.indexWhere((item) => item.id == preset.id);
    if (index < 0) return;
    presets[index] = preset.copyWith(name: normalized);
    await _save(presets);
  }

  static Future<void> remove(String id) async {
    final presets = await list()
      ..removeWhere((item) => item.id == id);
    await _save(presets);
  }

  /// 目前內容正好等於哪一則預設（用來顯示勾選狀態）；都不是則回 null。
  static String? matchingPresetId(
    List<ProfileGuidePreset> presets,
    String currentContent,
  ) {
    final current = currentContent.trim();
    if (current.isEmpty) return null;
    for (final preset in presets) {
      if (preset.content.trim() == current) return preset.id;
    }
    return null;
  }

  /// Applies the selected preset through the same per-persona/per-mode store
  /// that chat generation resolves for the next turn. Keeping this at the
  /// service boundary prevents a UI-only selection state from looking active
  /// without ever reaching prompt injection.
  static Future<void> apply({
    required ProfileGuidePreset preset,
    required String personaId,
    required ContextMode contextMode,
  }) async {
    await UserPersonaService.saveProfileGuide(
      personaId,
      contextMode,
      preset.content,
    );
  }
}
