import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/message.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(sqfliteFfiInit);

  test('message round-trip keeps the reply provider and model', () {
    final message = Message(
      conversationId: 'window-a',
      text: '回覆',
      isUser: false,
      replyProvider: 'aihubmix',
      replyModel: 'claude-sonnet-5-5',
    );

    final restored = Message.fromMap(message.toMap());

    expect(restored.replyProvider, 'aihubmix');
    expect(restored.replyModel, 'claude-sonnet-5-5');
  });

  test('incomplete reply round-trip keeps its generation route', () {
    final message = Message(
      conversationId: 'window-incomplete',
      text: 'A partial fictional reply.',
      isUser: false,
      status: Message.statusIncomplete,
      replyProvider: 'provider_fictional',
      replyModel: 'model_fictional',
    );

    final restored = Message.fromMap(message.toMap());

    expect(restored.status, Message.statusIncomplete);
    expect(restored.replyProvider, 'provider_fictional');
    expect(restored.replyModel, 'model_fictional');
  });

  test('v89 migration adds reply metadata without guessing old rows', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('''
      CREATE TABLE messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        conversation_id TEXT NOT NULL,
        text TEXT NOT NULL,
        is_user INTEGER NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.insert('messages', <String, Object?>{
      'conversation_id': 'old-window',
      'text': '舊回覆',
      'is_user': 0,
      'created_at': DateTime(2026, 11, 1).toIso8601String(),
    });

    await DatabaseHelper.upgradeSchemaForTesting(db, 88);

    final columns = await db.rawQuery("PRAGMA table_info('messages')");
    final names = columns.map((row) => row['name']).toSet();
    expect(names, containsAll(<String>{'reply_provider', 'reply_model'}));
    final row = (await db.query('messages')).single;
    expect(row['reply_provider'], '');
    expect(row['reply_model'], '');
  });
}
