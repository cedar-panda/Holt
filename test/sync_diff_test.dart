import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/sync_diff.dart';

Map<String, Object?> message(
  String conversation,
  int id,
  bool user,
  String text, {
  String? at,
}) => {
  'conversation_id': conversation,
  'id': id,
  'is_user': user ? 1 : 0,
  'text': text,
  'created_at': at ?? '2026-01-01T00:00:00Z',
};

SyncDiffSummary compare(
  List<Map<String, Object?>> local,
  List<Map<String, Object?>> remote,
) => compareSyncContent(
  localMessages: local,
  remoteMessages: remote,
  localMemories: const [],
  remoteMemories: const [],
);

void main() {
  test('classifies identical windows', () {
    final rows = [message('a', 1, true, 'hi'), message('a', 2, false, 'hello')];
    expect(
      compare(rows, rows).windows.single.relation,
      SyncWindowRelation.same,
    );
  });

  test('classifies remote and local prefixes', () {
    final base = [message('a', 1, true, 'hi')];
    final longer = [...base, message('a', 2, false, 'hello')];
    expect(
      compare(base, longer).windows.single.relation,
      SyncWindowRelation.remoteNewer,
    );
    expect(
      compare(longer, base).windows.single.relation,
      SyncWindowRelation.localNewer,
    );
  });

  test('classifies divergence and one-sided windows', () {
    final result = compare(
      [
        message('a', 1, true, 'same'),
        message('a', 2, false, 'local'),
        message('local', 1, true, 'mine'),
      ],
      [
        message('a', 1, true, 'same'),
        message('a', 2, false, 'remote'),
        message('remote', 1, true, 'theirs'),
      ],
    );
    expect(
      result.windows.where((w) => w.conversationId == 'a').single.relation,
      SyncWindowRelation.diverged,
    );
    expect(
      result.windows.where((w) => w.conversationId == 'local').single.relation,
      SyncWindowRelation.localOnly,
    );
    expect(
      result.windows.where((w) => w.conversationId == 'remote').single.relation,
      SyncWindowRelation.remoteOnly,
    );
    expect(result.hasLocalOnlyContent, isTrue);
  });

  test('ignores broken timestamps and compares memories by content', () {
    final result = compareSyncContent(
      localMessages: [message('a', 1, true, 'same', at: '2099-01-01')],
      remoteMessages: [message('a', 1, true, 'same', at: '1999-01-01')],
      localMemories: const [
        {'content': 'shared'},
        {'content': 'local'},
      ],
      remoteMemories: const [
        {'content': 'shared'},
        {'content': 'remote'},
      ],
    );
    expect(result.windows.single.relation, SyncWindowRelation.same);
    expect(result.localOnlyMemories, 1);
    expect(result.remoteOnlyMemories, 1);
  });

  group('content that would vanish besides messages and memories', () {
    Map<SyncContentKind, int> count({
      Map<String, List<Map<String, Object?>>> tables = const {},
      Map<String, Object?> preferences = const {},
      Map<String, Object?> remote = const {},
      DateTime? since,
    }) => countLocalOnlyContent(
      localTables: tables,
      localPreferences: preferences,
      remote: remote,
      since: since,
    );

    Map<String, Object?> diary(String body, String updatedAt, {int id = 1}) => {
      'id': id,
      'character_id': 'char-a',
      'diary_date': '2026-12-20',
      'title': '海邊',
      'body': body,
      'updated_at': updatedAt,
    };

    test('counts a diary only this device has', () {
      final result = count(
        tables: {
          'character_diaries': [
            diary('共同的', '2026-12-20T10:00:00'),
            diary('只有這台有', '2026-12-22T10:00:00', id: 2),
          ],
        },
        remote: {
          // 對方那份的流水號不同也算同一篇。
          'character_diaries': [diary('共同的', '2026-12-20T10:00:00', id: 9)],
        },
      );
      expect(result, {SyncContentKind.diaries: 1});
    });

    test('ignores what the other device changed since the last relay', () {
      final local = {
        'character_diaries': [diary('舊的寫法', '2026-12-20T10:00:00')],
      };
      final remote = {
        'character_diaries': [diary('對方改過', '2026-12-23T10:00:00')],
      };
      expect(
        count(tables: local, remote: remote, since: DateTime(2026, 12, 21)),
        isEmpty,
      );
      expect(
        count(tables: local, remote: remote, since: DateTime(2026, 12, 19)),
        {SyncContentKind.diaries: 1},
      );
    });

    test('counts calendar days and notes that would be overwritten', () {
      final result = count(
        preferences: {
          'mood_calendar_days_v1:char-a':
              '{"2026-12-20":"e8a0bf","2026-12-21":"e8a0bf"}',
          'mood_journal_v1:char-a:2026-12-19': '{"note":"一起看雪"}',
          // 對方沒有這個 key，套用時不會動到它。
          'mood_journal_v1:char-a:2026-12-18': '{"note":"留得住"}',
        },
        remote: {
          'preferences': {
            'mood_calendar_days_v1:char-a': '{"2026-12-20":"e8a0bf"}',
            'mood_journal_v1:char-a:2026-12-19': '{"note":""}',
          },
        },
      );
      expect(result, {SyncContentKind.calendar: 2});
    });

    test('is enough on its own to ask before replacing', () {
      final diff = compareSyncContent(
        localMessages: const [],
        remoteMessages: const [],
        localMemories: const [],
        remoteMemories: const [],
        localOnlyContent: const {SyncContentKind.characters: 1},
      );
      expect(diff.hasLocalOnlyContent, isTrue);
    });
  });
}
