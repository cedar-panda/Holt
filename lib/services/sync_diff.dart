import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 除了消息和記憶，覆蓋時還會一起消失的東西。
enum SyncContentKind {
  characters,
  personas,
  diaries,
  notes,
  saved,
  stickers,
  timeline,
  rpStories,
  groups,
  calendar,
  anniversaries,
}

/// 每張表看哪些欄位算「同一份內容」，以及哪個欄位記它最後動過的時間。
/// 只列使用者看得到、丟了會心疼的；摘要、用量、向量這類會自己長回來的不列。
const Map<String, ({SyncContentKind kind, List<String> columns, String time})>
syncContentTables = {
  'characters': (
    kind: SyncContentKind.characters,
    columns: [
      'id', 'name', 'remark', 'gender', 'relationship', 'description', //
      'race', 'skill', 'age', 'height', 'rp_gender', 'rp_relationship',
      'rp_description', 'rp_race', 'rp_skill', 'rp_age', 'rp_height',
    ],
    time: 'updated_at',
  ),
  'character_self_notes': (
    kind: SyncContentKind.characters,
    columns: ['character_id', 'content'],
    time: 'updated_at',
  ),
  'user_personas': (
    kind: SyncContentKind.personas,
    columns: ['id', 'display_name', 'pronouns', 'bio', 'prompt_content'],
    time: 'updated_at',
  ),
  'character_diaries': (
    kind: SyncContentKind.diaries,
    columns: ['character_id', 'diary_date', 'title', 'body'],
    time: 'updated_at',
  ),
  'sticky_notes': (
    kind: SyncContentKind.notes,
    columns: ['character_id', 'content'],
    time: 'created_at',
  ),
  'saved_messages': (
    kind: SyncContentKind.saved,
    columns: ['character_id', 'content'],
    time: 'created_at',
  ),
  'saved_voices': (
    kind: SyncContentKind.saved,
    columns: ['name', 'message_id', 'character_id'],
    time: 'created_at',
  ),
  'stickers': (
    kind: SyncContentKind.stickers,
    columns: ['character_id', 'line', 'scene', 'mood', 'tags'],
    time: 'created_at',
  ),
  'character_timeline': (
    kind: SyncContentKind.timeline,
    columns: ['character_id', 'type', 'key', 'value'],
    time: 'updated_at',
  ),
  'rp_storylines': (
    kind: SyncContentKind.rpStories,
    columns: ['character_id', 'id', 'name'],
    time: 'updated_at',
  ),
  'rp_character_timeline': (
    kind: SyncContentKind.rpStories,
    columns: ['character_id', 'continuity_id', 'key', 'value'],
    time: 'updated_at',
  ),
  'rp_story_characters': (
    kind: SyncContentKind.rpStories,
    columns: [
      'character_id', 'continuity_id', 'name', 'identity', 'personality', //
      'appearance', 'relation_to_leads', 'current_stance',
    ],
    time: 'updated_at',
  ),
  'rp_story_states': (
    kind: SyncContentKind.rpStories,
    columns: ['character_id', 'continuity_id', 'state_key', 'value', 'status'],
    time: 'updated_at',
  ),
  'rp_story_relationships': (
    kind: SyncContentKind.rpStories,
    columns: [
      'character_id', 'continuity_id', 'normalized_edge', 'current_relation', //
    ],
    time: 'updated_at',
  ),
  'rp_worldbook_entries': (
    kind: SyncContentKind.rpStories,
    columns: ['character_id', 'continuity_id', 'name', 'content', 'status'],
    time: 'updated_at',
  ),
  'group_chats': (
    kind: SyncContentKind.groups,
    columns: ['id', 'name', 'topic'],
    time: 'updated_at',
  ),
  'group_memories': (
    kind: SyncContentKind.groups,
    columns: ['group_id', 'content'],
    time: 'updated_at',
  ),
};

/// 本機有、對方那份沒有的內容各幾筆。
///
/// [since] 是上次接力的時間：之前就有、現在對方沒有的，是對方刪改過，不算
/// 本機獨有；null（還沒接力過）就全部算。
Map<SyncContentKind, int> countLocalOnlyContent({
  required Map<String, Iterable<Map<String, Object?>>> localTables,
  required Map<String, Object?> localPreferences,
  required Map<String, Object?> remote,
  required DateTime? since,
}) {
  final counts = <SyncContentKind, int>{};
  void add(SyncContentKind kind, int count) {
    if (count > 0) counts[kind] = (counts[kind] ?? 0) + count;
  }

  int missing(
    Iterable<Map<Object?, Object?>> local,
    Iterable<Map<Object?, Object?>> remoteRows,
    List<String> columns,
    String time,
  ) {
    String content(Map<Object?, Object?> row) => jsonEncode([
      for (final column in columns) row[column]?.toString() ?? '',
    ]);
    final known = remoteRows.map(content).toSet();
    return local.where((row) {
      final touched = DateTime.tryParse(row[time]?.toString() ?? '');
      final isRecent =
          since == null || touched == null || touched.isAfter(since);
      return isRecent && !known.contains(content(row));
    }).length;
  }

  for (final MapEntry(key: table, value: spec) in syncContentTables.entries) {
    add(
      spec.kind,
      missing(
        localTables[table] ?? const [],
        _maps(remote[table]),
        spec.columns,
        spec.time,
      ),
    );
  }

  final remotePreferences = remote['preferences'];
  if (remotePreferences is! Map) return counts;
  final replacedDays = <String>{};
  for (final MapEntry(:key, :value) in localPreferences.entries) {
    // 對方沒有這個 key 就不會被蓋掉。
    if (!remotePreferences.containsKey(key)) continue;
    final mine = _decoded(value);
    final theirs = _decoded(remotePreferences[key]);
    if (key.startsWith(_calendarPrefix) && mine is Map && theirs is Map) {
      final character = key.substring(_calendarPrefix.length);
      for (final day in mine.keys) {
        if (!theirs.containsKey(day)) replacedDays.add('$character:$day');
      }
    } else if (key.startsWith(_journalPrefix) && mine is Map) {
      final note = mine['note']?.toString() ?? '';
      if (note.isNotEmpty && (theirs is! Map || theirs['note'] != note)) {
        replacedDays.add(key.substring(_journalPrefix.length));
      }
    } else if (key == _anniversaryKey) {
      add(
        SyncContentKind.anniversaries,
        missing(_maps(mine), _maps(theirs), const [
          'character_id',
          'title',
          'start_date',
        ], 'updated_at'),
      );
    }
  }
  add(SyncContentKind.calendar, replacedDays.length);
  return counts;
}

const String _calendarPrefix = 'mood_calendar_days_v1:';
const String _journalPrefix = 'mood_journal_v1:';
const String _anniversaryKey = 'anniversary_entries_v1';

Iterable<Map<Object?, Object?>> _maps(Object? rows) =>
    rows is List ? rows.whereType<Map<Object?, Object?>>() : const [];

Object? _decoded(Object? raw) {
  if (raw is! String) return null;
  try {
    return jsonDecode(raw);
  } on FormatException {
    return null;
  }
}

enum SyncWindowRelation {
  same,
  remoteNewer,
  localNewer,
  diverged,
  localOnly,
  remoteOnly,
}

class SyncWindowDiff {
  const SyncWindowDiff({required this.conversationId, required this.relation});

  final String conversationId;
  final SyncWindowRelation relation;
}

class SyncDiffSummary {
  const SyncDiffSummary({
    required this.windows,
    required this.remoteExtraMessages,
    required this.remoteExtraWindows,
    required this.localUniqueMessages,
    required this.localUniqueWindows,
    required this.remoteOnlyMemories,
    required this.localOnlyMemories,
    this.localOnlyContent = const <SyncContentKind, int>{},
  });

  final List<SyncWindowDiff> windows;
  final int remoteExtraMessages;
  final int remoteExtraWindows;
  final int localUniqueMessages;
  final int localUniqueWindows;
  final int remoteOnlyMemories;
  final int localOnlyMemories;

  /// 只列有的種類。
  final Map<SyncContentKind, int> localOnlyContent;

  bool get hasLocalOnlyContent =>
      localUniqueMessages > 0 ||
      localUniqueWindows > 0 ||
      localOnlyMemories > 0 ||
      localOnlyContent.isNotEmpty;
}

SyncDiffSummary compareSyncContent({
  required Iterable<Map<String, Object?>> localMessages,
  required Iterable<Map<String, Object?>> remoteMessages,
  required Iterable<Map<String, Object?>> localMemories,
  required Iterable<Map<String, Object?>> remoteMemories,
  Map<SyncContentKind, int> localOnlyContent = const <SyncContentKind, int>{},
}) {
  final local = _groupMessages(localMessages);
  final remote = _groupMessages(remoteMessages);
  final ids = {...local.keys, ...remote.keys}.toList()..sort();
  final windows = <SyncWindowDiff>[];
  var remoteExtraMessages = 0;
  var remoteExtraWindows = 0;
  var localUniqueMessages = 0;
  var localUniqueWindows = 0;

  for (final id in ids) {
    final left = local[id];
    final right = remote[id];
    if (left == null) {
      remoteExtraWindows++;
      remoteExtraMessages += right!.length;
      windows.add(
        SyncWindowDiff(
          conversationId: id,
          relation: SyncWindowRelation.remoteOnly,
        ),
      );
      continue;
    }
    if (right == null) {
      localUniqueWindows++;
      localUniqueMessages += left.length;
      windows.add(
        SyncWindowDiff(
          conversationId: id,
          relation: SyncWindowRelation.localOnly,
        ),
      );
      continue;
    }
    final prefix = _commonPrefix(left, right);
    final same =
        left.length == right.length &&
        _fingerprint(left) == _fingerprint(right);
    final relation = same
        ? SyncWindowRelation.same
        : prefix == left.length
        ? SyncWindowRelation.remoteNewer
        : prefix == right.length
        ? SyncWindowRelation.localNewer
        : SyncWindowRelation.diverged;
    if (relation == SyncWindowRelation.remoteNewer ||
        relation == SyncWindowRelation.diverged) {
      remoteExtraMessages += right.length - prefix;
      remoteExtraWindows++;
    }
    if (relation == SyncWindowRelation.localNewer ||
        relation == SyncWindowRelation.diverged) {
      localUniqueMessages += left.length - prefix;
      localUniqueWindows++;
    }
    windows.add(SyncWindowDiff(conversationId: id, relation: relation));
  }

  final localMemoryHashes = _memoryHashes(localMemories);
  final remoteMemoryHashes = _memoryHashes(remoteMemories);
  return SyncDiffSummary(
    windows: windows,
    remoteExtraMessages: remoteExtraMessages,
    remoteExtraWindows: remoteExtraWindows,
    localUniqueMessages: localUniqueMessages,
    localUniqueWindows: localUniqueWindows,
    remoteOnlyMemories: remoteMemoryHashes.difference(localMemoryHashes).length,
    localOnlyMemories: localMemoryHashes.difference(remoteMemoryHashes).length,
    localOnlyContent: localOnlyContent,
  );
}

Map<String, List<_SyncMessage>> _groupMessages(
  Iterable<Map<String, Object?>> rows,
) {
  final result = <String, List<_SyncMessage>>{};
  for (final row in rows) {
    final id = row['conversation_id']?.toString() ?? '';
    if (id.isEmpty) continue;
    (result[id] ??= <_SyncMessage>[]).add(
      _SyncMessage(
        order: int.tryParse(row['id']?.toString() ?? '') ?? 0,
        isUser:
            row['is_user'] == true ||
            row['is_user'] == 1 ||
            row['is_user'] == '1',
        text: row['text']?.toString() ?? '',
      ),
    );
  }
  for (final messages in result.values) {
    messages.sort((a, b) => a.order.compareTo(b.order));
  }
  return result;
}

int _commonPrefix(List<_SyncMessage> a, List<_SyncMessage> b) {
  final limit = a.length < b.length ? a.length : b.length;
  var index = 0;
  while (index < limit && a[index].sameContent(b[index])) {
    index++;
  }
  return index;
}

String _fingerprint(List<_SyncMessage> messages) {
  final tail = messages.skip(messages.length > 20 ? messages.length - 20 : 0);
  final content = tail
      .map((message) => '${message.isUser ? 1 : 0}\u0000${message.text}')
      .join('\u0001');
  return '${messages.length}:${sha256.convert(utf8.encode(content))}';
}

Set<String> _memoryHashes(Iterable<Map<String, Object?>> rows) => rows
    .map((row) => row['content']?.toString() ?? '')
    .where((content) => content.isNotEmpty)
    .map((content) => sha256.convert(utf8.encode(content)).toString())
    .toSet();

class _SyncMessage {
  const _SyncMessage({
    required this.order,
    required this.isUser,
    required this.text,
  });

  final int order;
  final bool isUser;
  final String text;

  bool sameContent(_SyncMessage other) =>
      isUser == other.isUser && text == other.text;
}
