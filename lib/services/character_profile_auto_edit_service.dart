import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../memory/database.dart';
import '../models/context_mode.dart';
import '../models/message.dart';
import 'locale_strings.dart';
import 'model_action_protocol.dart';
import 'settings/context_mode_settings.dart';
import 'settings/user_settings.dart';
import 'tool_runner.dart';

/// Editable character profile fields per mode (`daily` vs `rp`).
/// `name` is shared across modes; `remark` is user-only and never mutated here.
class CharacterProfileFields {
  const CharacterProfileFields({
    this.name = '',
    this.gender = '',
    this.relationship = '',
    this.description = '',
    this.race = '',
    this.skill = '',
    this.age = '',
    this.height = '',
  });

  final String name;
  final String gender;
  final String relationship;
  final String description;
  final String race;
  final String skill;
  final String age;
  final String height;

  String operator [](String field) => switch (field) {
    'name' => name,
    'gender' => gender,
    'relationship' => relationship,
    'description' => description,
    'race' => race,
    'skill' => skill,
    'age' => age,
    'height' => height,
    _ => '',
  };

  Map<String, String> toMap() => <String, String>{
    'name': name,
    'gender': gender,
    'relationship': relationship,
    'description': description,
    'race': race,
    'skill': skill,
    'age': age,
    'height': height,
  };
}

/// Snapshot pinned at the start of a cache round (`conversations.pinned_character_profile_json`)
/// so mid-window profile edits never invalidate the active Prompt Cache prefix.
class PinnedCharacterProfileSnapshot {
  const PinnedCharacterProfileSnapshot({
    required this.name,
    required this.profileText,
    required this.autoEditEnabled,
  });

  final String name;
  final String profileText;
  final bool autoEditEnabled;

  String toJsonString() => jsonEncode(<String, Object?>{
    'name': name,
    'profile_text': profileText,
    'auto_edit_enabled': autoEditEnabled,
  });

  static PinnedCharacterProfileSnapshot? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return PinnedCharacterProfileSnapshot(
        name: decoded['name']?.toString() ?? '',
        profileText: decoded['profile_text']?.toString() ?? '',
        autoEditEnabled: decoded['auto_edit_enabled'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// One recorded autonomous profile update produced by a model reply.
class CharacterProfileRevision {
  const CharacterProfileRevision({
    required this.id,
    required this.characterId,
    required this.contextMode,
    required this.conversationId,
    required this.messageId,
    required this.before,
    required this.after,
    required this.changedFields,
    required this.status,
    required this.createdAt,
  });

  final int id;
  final String characterId;
  final ContextMode contextMode;
  final String conversationId;
  final int messageId;
  final Map<String, String> before;
  final Map<String, String> after;
  final List<String> changedFields;
  final String status;
  final String createdAt;

  bool get isReverted => status == 'reverted';

  static CharacterProfileRevision? fromRow(Map<String, dynamic> row) {
    final id = row['id'];
    final messageId = row['message_id'];
    if (id is! int || messageId is! int) return null;
    Map<String, String> decodeStringMap(Object? raw) {
      if (raw is! String || raw.isEmpty) return const <String, String>{};
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return const <String, String>{};
        return <String, String>{
          for (final entry in decoded.entries)
            entry.key.toString(): entry.value?.toString() ?? '',
        };
      } catch (_) {
        return const <String, String>{};
      }
    }

    List<String> decodeStringList(Object? raw) {
      if (raw is! String || raw.isEmpty) return const <String>[];
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) return const <String>[];
        return decoded.map((e) => e.toString()).toList(growable: false);
      } catch (_) {
        return const <String>[];
      }
    }

    return CharacterProfileRevision(
      id: id,
      characterId: row['character_id']?.toString() ?? '',
      contextMode: ContextMode.fromStorage(row['context_mode']),
      conversationId: row['conversation_id']?.toString() ?? '',
      messageId: messageId,
      before: decodeStringMap(row['before_json']),
      after: decodeStringMap(row['after_json']),
      changedFields: decodeStringList(row['changed_fields_json']),
      status: row['status']?.toString() ?? 'applied',
      createdAt: row['created_at']?.toString() ?? '',
    );
  }
}

/// Diff segment for highlighting newly added / modified clauses with theme accent.
class ProfileDiffSegment {
  const ProfileDiffSegment({required this.text, required this.highlighted});

  final String text;
  final bool highlighted;
}

abstract final class CharacterProfileAutoEditService {
  static const List<String> allowedFields = <String>[
    'name',
    'gender',
    'relationship',
    'race',
    'skill',
    'age',
    'height',
    'description',
  ];

  static const Set<String> _modeSpecificFields = <String>{
    'gender',
    'relationship',
    'description',
    'race',
    'skill',
    'age',
    'height',
  };

  static bool isAutoEditEnabled(
    Map<String, dynamic>? character,
    ContextMode mode,
  ) {
    if (character == null) return false;
    final column = mode == ContextMode.rp
        ? 'auto_profile_edit_rp'
        : 'auto_profile_edit_daily';
    return (character[column] as int? ?? 0) == 1;
  }

  static bool isRpCustomized(Map<String, dynamic>? character) =>
      (character?['rp_profile_customized'] as int? ?? 0) == 1;

  static CharacterProfileFields effectiveFields(
    Map<String, dynamic>? character,
    ContextMode mode,
  ) {
    if (character == null) return const CharacterProfileFields();
    String read(String col) => (character[col]?.toString() ?? '').trim();
    final useRp = mode == ContextMode.rp && isRpCustomized(character);
    if (useRp) {
      return CharacterProfileFields(
        name: read('name'),
        gender: read('rp_gender'),
        relationship: read('rp_relationship'),
        description: read('rp_description'),
        race: read('rp_race'),
        skill: read('rp_skill'),
        age: read('rp_age'),
        height: read('rp_height'),
      );
    }
    return CharacterProfileFields(
      name: read('name'),
      gender: read('gender'),
      relationship: read('relationship'),
      description: read('description'),
      race: read('race'),
      skill: read('skill'),
      age: read('age'),
      height: read('height'),
    );
  }

  /// Formats the character profile for the system prompt.
  /// Keeps pure `description` untouched when structured fields are empty so
  /// existing cards preserve byte-identical prompt prefixes.
  static String formatPromptProfile(CharacterProfileFields fields) {
    final attrs = <String>[];
    void addAttr(String label, String value) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) attrs.add('$label：$trimmed');
    }

    addAttr(L.pick(en: 'Gender', zhTW: '性別', zhCN: '性别'), fields.gender);
    addAttr(
      L.pick(en: 'Relationship', zhTW: '關係', zhCN: '关系'),
      fields.relationship,
    );
    addAttr(L.pick(en: 'Age', zhTW: '年齡', zhCN: '年龄'), fields.age);
    addAttr(L.pick(en: 'Height', zhTW: '身高', zhCN: '身高'), fields.height);
    addAttr(L.pick(en: 'Race', zhTW: '種族', zhCN: '种族'), fields.race);
    addAttr(L.pick(en: 'Skills', zhTW: '技能', zhCN: '技能'), fields.skill);

    final desc = fields.description.trim();
    if (attrs.isEmpty) return desc;
    if (desc.isEmpty) return attrs.join('\n');
    return '${attrs.join('\n')}\n\n$desc';
  }

  /// Builds the snapshot that should be pinned for a fresh cache round.
  static PinnedCharacterProfileSnapshot buildSnapshot({
    required Map<String, dynamic>? character,
    required ContextMode mode,
  }) {
    final fields = effectiveFields(character, mode);
    return PinnedCharacterProfileSnapshot(
      name: fields.name,
      profileText: formatPromptProfile(fields),
      autoEditEnabled: isAutoEditEnabled(character, mode),
    );
  }

  /// Prompt instruction appended to the tool section only when this window's
  /// pinned snapshot has `autoEditEnabled == true`.
  static String abilityPrompt({required ContextMode mode}) {
    final rpBoundaryEn = mode == ContextMode.rp
        ? ' In RP mode, write only durable character identity, traits, background, and long-term relationship positioning—never temporary scene states, injuries, or one-off plot events.'
        : '';
    final rpBoundaryTw = mode == ContextMode.rp
        ? ' 在 RP 模式下，只寫入角色的固定核心人設、背景與長期關係定位，不要把當下場景、臨時傷勢或單次劇情事件寫進檔案。'
        : '';
    final rpBoundaryCn = mode == ContextMode.rp
        ? ' 在 RP 模式下，只写入角色的固定核心人设、背景与长期关系定位，不要把当下场景、临时伤势或单次剧情事件写入档案。'
        : '';

    return L.pick(
      en:
          'Character Profile Autonomous Update (profile.update):\n'
          '- When you and the user have explicitly discussed and agreed on your name, personality, background, relationship, or other profile details, you may update your own character profile via:\n'
          '  {"type":"profile.update","arguments":{"name":"...","gender":"...","relationship":"...","race":"...","skill":"...","age":"...","height":"...","description":"..."}}\n'
          '- Only include fields that actually changed; omit unchanged fields. Never invent or unilaterally change profile fields without agreement with the user. You may refine or rewrite description when appropriate.$rpBoundaryEn\n'
          '- Changes are saved immediately and take effect in the next window or after continuing the dialogue; never mention JSON, tools, or system mechanics in your visible reply.',
      zhTW:
          '角色檔案自主更改（profile.update）：\n'
          '- 當你與 User 在對話中明確商量並達成共識（例如敲定名字、性格、背景、關係或其他檔案設定）時，可透過以下動作更新自己的檔案：\n'
          '  {"type":"profile.update","arguments":{"name":"...","gender":"...","relationship":"...","race":"...","skill":"...","age":"...","height":"...","description":"..."}}\n'
          '- 只傳入本次有變動的欄位，未變動欄位請省略；嚴禁在未與 User 商量好時自行偷改。修改 description 時可視情況微調或重寫。$rpBoundaryTw\n'
          '- 更改會立刻寫入檔案，並於新窗口或繼續對話後正式載入底層；可見回覆中不要提及 JSON、工具或系統機制。',
      zhCN:
          '角色档案自主更改（profile.update）：\n'
          '- 当你与 User 在对话中明确商量并达成共识（例如敲定名字、性格、背景、关系或其他档案设定）时，可通过以下动作更新自己的档案：\n'
          '  {"type":"profile.update","arguments":{"name":"...","gender":"...","relationship":"...","race":"...","skill":"...","age":"...","height":"...","description":"..."}}\n'
          '- 只传入本次有变动的字段，未变动字段请省略；严禁在未与 User 商量好时自行偷改。修改 description 时可视情况微调或重写。$rpBoundaryCn\n'
          '- 更改会立刻写入档案，并于新窗口或继续对话后正式载入底层；可见回复中不要提及 JSON、工具或系统机制。',
    );
  }

  /// Extracts `profile.update` field patches from the model's raw response.
  static Map<String, String> extractPatch(
    String rawReply, {
    Iterable<ToolCall> toolCalls = const <ToolCall>[],
  }) {
    final actions = <HoltAction>[
      ...ModelActionProtocol.decodeToolCalls(toolCalls),
      ...ModelActionProtocol.decodeJson(rawReply),
    ];
    final patch = <String, String>{};
    for (final action in actions) {
      if (action.type != 'profile.update') continue;
      for (final field in allowedFields) {
        if (!action.arguments.containsKey(field)) continue;
        final rawValue = action.arguments[field];
        if (rawValue == null) continue;
        final text = rawValue.toString().trim();
        if (text.isEmpty) continue;
        // Bound single-field size defensively.
        final maxRunes = field == 'description' ? 12000 : 120;
        patch[field] = String.fromCharCodes(text.runes.take(maxRunes));
      }
    }
    return patch;
  }

  /// Applies any `profile.update` action found in [rawReply].
  /// Checks the live DB toggle immediately so turning off the switch blocks
  /// writes even within an already-cached window.
  static Future<CharacterProfileRevision?> applyFromReply({
    required String characterId,
    required ContextMode contextMode,
    required String conversationId,
    required int messageId,
    required String rawReply,
    Iterable<ToolCall> toolCalls = const <ToolCall>[],
  }) async {
    final patch = extractPatch(rawReply, toolCalls: toolCalls);
    if (patch.isEmpty) return null;

    final character = await DatabaseHelper.getCharacter(characterId);
    if (character == null) return null;
    if (!isAutoEditEnabled(character, contextMode)) return null;

    final current = effectiveFields(character, contextMode);
    final before = <String, String>{};
    final after = <String, String>{};
    final changedFields = <String>[];
    final dbUpdates = <String, dynamic>{};

    // When RP is customized for the first time, materialize all current
    // effective RP fields into rp_* columns so untouched fields aren't lost.
    if (contextMode == ContextMode.rp && !isRpCustomized(character)) {
      dbUpdates['rp_profile_customized'] = 1;
      for (final field in _modeSpecificFields) {
        dbUpdates['rp_$field'] = current[field];
      }
    }

    for (final field in allowedFields) {
      final incoming = patch[field];
      if (incoming == null) continue;
      final previous = current[field];
      if (incoming == previous) continue;
      before[field] = previous;
      after[field] = incoming;
      changedFields.add(field);
      final dbColumn =
          contextMode == ContextMode.rp && _modeSpecificFields.contains(field)
          ? 'rp_$field'
          : field;
      dbUpdates[dbColumn] = incoming;
    }

    if (changedFields.isEmpty) return null;

    final revisionId = await DatabaseHelper.applyCharacterProfileRevision(
      characterId: characterId,
      updates: dbUpdates,
      contextMode: contextMode,
      conversationId: conversationId,
      messageId: messageId,
      beforeJson: jsonEncode(before),
      afterJson: jsonEncode(after),
      changedFieldsJson: jsonEncode(changedFields),
    );
    // 偏好不在 SQLite 交易裡，等資料庫確定寫入後再同步。
    if (after.containsKey('name')) {
      final activeId = await UserSettings.getActiveCharacterId();
      if (activeId == characterId) {
        await UserSettings.saveCharacterName(after['name']!);
      }
    }
    final row = await DatabaseHelper.getCharacterProfileRevisionById(
      revisionId,
    );
    return row == null ? null : CharacterProfileRevision.fromRow(row);
  }

  /// Reverts a single applied revision by restoring only the fields it changed.
  static Future<bool> revertRevision(int revisionId) async {
    final row = await DatabaseHelper.getCharacterProfileRevisionById(
      revisionId,
    );
    if (row == null) return false;
    final revision = CharacterProfileRevision.fromRow(row);
    if (revision == null || revision.isReverted) return false;

    final character = await DatabaseHelper.getCharacter(revision.characterId);
    if (character != null && revision.changedFields.isNotEmpty) {
      final dbUpdates = <String, dynamic>{};
      for (final field in revision.changedFields) {
        if (!allowedFields.contains(field)) continue;
        final previous = revision.before[field] ?? '';
        final dbColumn =
            revision.contextMode == ContextMode.rp &&
                _modeSpecificFields.contains(field)
            ? 'rp_$field'
            : field;
        dbUpdates[dbColumn] = previous;
      }
      if (dbUpdates.isNotEmpty) {
        await DatabaseHelper.updateCharacter(revision.characterId, dbUpdates);
        if (dbUpdates.containsKey('name')) {
          final activeId = await UserSettings.getActiveCharacterId();
          if (activeId == revision.characterId) {
            await UserSettings.saveCharacterName(dbUpdates['name'] as String);
          }
        }
      }
    }
    return DatabaseHelper.markCharacterProfileRevisionReverted(revisionId);
  }

  /// Automatically rolls back all applied revisions attached to a deleted or
  /// regenerated assistant message.
  static Future<int> revertRevisionsForMessage(int messageId) async {
    final rows =
        await DatabaseHelper.getAppliedCharacterProfileRevisionsForMessage(
          messageId,
        );
    var reverted = 0;
    for (final row in rows) {
      final id = row['id'];
      if (id is int && await revertRevision(id)) {
        reverted++;
      }
    }
    return reverted;
  }

  /// Creates a blank character with no name/profile and opens a fresh
  /// conversation in [mode] with autonomous profile editing enabled.
  static Future<({String characterId, Conversation conversation})>
  createBlankCharacterAndConversation({required ContextMode mode}) async {
    final id = const Uuid().v4();
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    await DatabaseHelper.insertCharacter(<String, Object?>{
      'id': id,
      'name': '',
      'remark': '',
      'gender': '',
      'relationship': '',
      'description': '',
      'race': '',
      'skill': '',
      'age': '',
      'height': '',
      'avatar_path': '',
      'tts_voice_id': '',
      'tts_voice_ids_json': '{}',
      'draw_anchor_user': '',
      'draw_anchor_char': '',
      'draw_style': '',
      'is_spider_web_enabled': 1,
      'preferred_context_mode': mode.storageValue,
      'whisper_model_override': 1,
      'auto_profile_edit_daily': mode == ContextMode.daily ? 1 : 0,
      'auto_profile_edit_rp': mode == ContextMode.rp ? 1 : 0,
      'rp_profile_customized': 1,
      'rp_gender': '',
      'rp_relationship': '',
      'rp_description': '',
      'rp_race': '',
      'rp_skill': '',
      'rp_age': '',
      'rp_height': '',
      'created_at': nowIso,
      'updated_at': nowIso,
    });
    await UserSettings.saveActiveCharacterId(id);
    await UserSettings.saveCharacterName('');
    await ContextModeSettings.setCharacterPreferredMode(id, mode);

    final conv = Conversation(
      id: const Uuid().v4(),
      characterId: id,
      contextMode: mode,
      continuityId: 'main',
      title: L.pick(en: 'New Chat', zhTW: '新對話', zhCN: '新对话'),
      createdAt: now,
      updatedAt: now,
    );
    await DatabaseHelper.createConversation(conv);
    return (characterId: id, conversation: conv);
  }

  static String fieldLabel(String field) => switch (field) {
    'name' => L.pick(en: 'Name', zhTW: '名字', zhCN: '名字'),
    'gender' => L.pick(en: 'Gender', zhTW: '性別', zhCN: '性别'),
    'relationship' => L.pick(en: 'Relationship', zhTW: '關係', zhCN: '关系'),
    'race' => L.pick(en: 'Race', zhTW: '種族', zhCN: '种族'),
    'skill' => L.pick(en: 'Skills', zhTW: '技能', zhCN: '技能'),
    'age' => L.pick(en: 'Age', zhTW: '年齡', zhCN: '年龄'),
    'height' => L.pick(en: 'Height', zhTW: '身高', zhCN: '身高'),
    'description' => L.pick(en: 'Profile', zhTW: '人設描述', zhCN: '人设描述'),
    _ => field,
  };

  static String formatChangedFieldsSummary(List<String> fields) {
    final separator = L.pick(en: ', ', zhTW: '、', zhCN: '、');
    return fields.map(fieldLabel).join(separator);
  }

  /// Splits [after] into clauses/sentences and marks segments not present in
  /// the LCS against [before] as `highlighted = true` so the UI can paint them
  /// with the active theme accent color.
  static List<ProfileDiffSegment> diffTextSegments(
    String before,
    String after,
  ) {
    if (after.isEmpty) return const <ProfileDiffSegment>[];
    if (before.trim().isEmpty) {
      return <ProfileDiffSegment>[
        ProfileDiffSegment(text: after, highlighted: true),
      ];
    }
    final oldTokens = _tokenizeClauses(before);
    final newTokens = _tokenizeClauses(after);
    if (oldTokens.isEmpty || newTokens.isEmpty) {
      return <ProfileDiffSegment>[
        ProfileDiffSegment(text: after, highlighted: before != after),
      ];
    }

    // Standard LCS over clause tokens (keeps O(M*N) tiny for profile text).
    final m = oldTokens.length;
    final n = newTokens.length;
    if (m * n > 40000) {
      return <ProfileDiffSegment>[
        ProfileDiffSegment(text: after, highlighted: before != after),
      ];
    }
    final dp = List<List<int>>.generate(
      m + 1,
      (_) => List<int>.filled(n + 1, 0),
    );
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (oldTokens[i] == newTokens[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }

    final matchedNew = List<bool>.filled(n, false);
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (oldTokens[i] == newTokens[j]) {
        matchedNew[j] = true;
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }

    final merged = <ProfileDiffSegment>[];
    for (var k = 0; k < n; k++) {
      final highlighted = !matchedNew[k];
      final token = newTokens[k];
      if (merged.isNotEmpty && merged.last.highlighted == highlighted) {
        final prev = merged.removeLast();
        merged.add(
          ProfileDiffSegment(
            text: '${prev.text}$token',
            highlighted: highlighted,
          ),
        );
      } else {
        merged.add(ProfileDiffSegment(text: token, highlighted: highlighted));
      }
    }
    return merged;
  }

  static List<String> _tokenizeClauses(String text) {
    final matches = RegExp(
      r'[^\n。！？；，、,.!?;]+[\n。！？；，、,.!?;]*|\n+',
    ).allMatches(text);
    return matches.map((m) => m.group(0)!).toList(growable: false);
  }
}
