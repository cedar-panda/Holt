import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });
  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test(
    'runtime repair cleans stored chat, summary, and keyword pollution',
    () async {
      const now = '2026-11-20T00:00:00.000Z';
      await db.insert('messages', <String, Object?>{
        'conversation_id': 'conv-a',
        'character_id': 'char-a',
        'text': '正常回覆\n\n```json\n\n```',
        'is_user': 0,
        'created_at': now,
      });
      await db.insert('context_summaries', <String, Object?>{
        'character_id': 'char-a',
        'content':
            '<think>可保留的事件</think>\n'
            '[msg:8 | local_time:2026-11-16 18:58 | speaker:user]',
        'token_count': 12,
        'created_at': now,
      });
      await db.insert('context_keywords', <String, Object?>{
        'character_id': 'char-a',
        'keywords': '<think>先分析。最終回答只輸出列表。</think>新能源技術翻譯，711',
        'token_count': 8,
        'source_summary_content':
            '<think>來源事實</think>\n'
            '[msg:9 | local_time:2026-11-16 19:01 | speaker:char]',
        'created_at': now,
      });

      await DatabaseHelper.ensureRuntimeSchemaForTesting(db);

      expect((await db.query('messages')).single['text'], '正常回覆');
      expect((await db.query('context_summaries')).single['content'], '可保留的事件');
      final keyword = (await db.query('context_keywords')).single;
      expect(keyword['keywords'], '新能源技術翻譯, 711');
      expect(keyword['source_summary_content'], '來源事實');
    },
  );
}
