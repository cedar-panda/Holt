import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/voice_recovery_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late Directory root;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    root = await Directory.systemTemp.createTemp('holt-voice-recovery-');
    for (final id in const <String>['char-a', 'char-b']) {
      await db.insert('characters', <String, Object?>{
        'id': id,
        'name': id == 'char-a' ? '顧遠' : '小禾',
        'created_at': '2026-12-01T00:00:00.000',
        'updated_at': '2026-12-01T00:00:00.000',
      });
      await db.insert('conversations', <String, Object?>{
        'id': 'conv-$id',
        'character_id': id,
        'title': '窗口 $id',
        'created_at': '2026-12-01T00:00:00.000',
        'updated_at': '2026-12-01T00:00:00.000',
      });
    }
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
    await root.delete(recursive: true);
  });

  Future<int> say(String character, String text, DateTime at) =>
      db.insert('messages', <String, Object?>{
        'conversation_id': 'conv-$character',
        'character_id': character,
        'text': text,
        'is_user': 0,
        'created_at': at.toIso8601String(),
      });

  Future<File> write(String path, List<int> bytes) async {
    final file = File(p.join(root.path, path));
    await file.create(recursive: true);
    return file.writeAsBytes(bytes);
  }

  Future<int> recover() => VoiceRecoveryService.recoverIn(
    db,
    root.path,
    fallbackCharacterId: 'char-b',
  );

  test('reconnects lost clips once and leaves registered ones alone', () async {
    final first = DateTime(2026, 12, 2, 10);
    final second = DateTime(2026, 12, 3, 10);
    final spoken = await say('char-a', '今天的風很輕', first);
    await say('char-b', '晚點見', second);

    final matched = first.add(const Duration(days: 5)).millisecondsSinceEpoch;
    final dated = second.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
    await write('voices/voice_$matched.mp3', <int>[1, 2, 3]);
    await write('voice_strip_cache/msg_${spoken}_${'a' * 32}.mp3', <int>[
      1,
      2,
      3,
    ]);
    await write('voices/voice_$dated.mp3', <int>[4, 5, 6, 7]);
    await write('voices/voice_1000.mp3', <int>[8]);
    const oldPath = '/var/mobile/OLD/Documents/voices/voice_1000.mp3';
    await db.insert('saved_voices', <String, Object?>{
      'file_path': oldPath,
      'name': '舊的',
      'character_id': 'char-a',
      'created_at': '2026-12-01T00:00:00.000',
    });

    expect(await recover(), 2);
    final rows = await db.query('saved_voices', orderBy: 'id');
    expect(rows, hasLength(3));
    expect(rows.first['file_path'], oldPath);

    final linked = rows.firstWhere((row) => row['message_id'] != null);
    expect(linked['message_id'], 'msg_$spoken');
    expect(linked['character_id'], 'char-a');
    expect(linked['name'], '今天的風很輕');
    expect(linked['source_conversation_id'], 'conv-char-a');

    final guessed = rows.last['message_id'] == null ? rows.last : rows[1];
    expect(guessed['character_id'], 'char-b');
    expect(guessed['name'], contains('2026-12-03 10:01'));

    expect(await recover(), 0);
  });

  test('ignores a clip that was only just written', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await write('voices/voice_$now.mp3', <int>[1]);
    expect(await recover(), 0);
  });
}
