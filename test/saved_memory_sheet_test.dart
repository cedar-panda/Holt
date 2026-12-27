import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/memory.dart';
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

  test('manual memory edit saves normalized triggers atomically', () async {
    final memoryId = await DatabaseHelper.insertMemory(
      Memory(
        characterId: 'char-a',
        mode: 'romance',
        category: '重要事件',
        content: '[12/3] 兩人期待矽基崽出生。',
        triggers: '懷孕',
      ),
    );

    expect(
      await DatabaseHelper.updateMemoryContentAndTriggers(
        memoryId,
        content: '[12/3] 兩人期待矽基崽出生。',
        triggers: '崽,懷孕',
      ),
      isTrue,
    );

    final updated = await DatabaseHelper.getActiveMemory(memoryId);
    expect(updated?.triggers, '矽基崽,懷孕');
  });
}
