import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/message.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 「繼續在這聊」：隱藏標記不進 prompt，銜接取標記前最後的完整回合。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  test('continue marker is invisible to the model', () {
    final marker = Message(
      conversationId: 'c',
      text: Message.windowContinueMarker,
      isUser: true,
    );
    expect(marker.isWindowContinueMarker, isTrue);
    expect(marker.promptVisibleText, isEmpty);
    final normal = Message(conversationId: 'c', text: '早安', isUser: true);
    expect(normal.isWindowContinueMarker, isFalse);
  });

  test('bridge turns come from before the marker in the same window', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    final now = DateTime.now().toIso8601String();
    await db.insert('characters', <String, Object?>{
      'id': 'char-a',
      'name': 'A',
      'created_at': now,
      'updated_at': now,
    });
    await DatabaseHelper.createConversation(
      Conversation(
        id: 'w1',
        characterId: 'char-a',
        contextMode: ContextMode.daily,
      ),
    );
    Future<int> add(String text, bool isUser) => DatabaseHelper.insertMessage(
      Message(
        conversationId: 'w1',
        characterId: 'char-a',
        text: text,
        isUser: isUser,
      ),
    );
    await add('一', true);
    await add('回一', false);
    await add('二', true);
    await add('回二', false);
    await add('三', true);
    await add('回三', false);
    final markerId = await add(Message.windowContinueMarker, true);
    await add('新的一輪', true);

    final bridge = await DatabaseHelper.getTurnsBeforeMessage('w1', markerId);
    expect(bridge.map((m) => m.text), <String>['二', '回二', '三', '回三']);
    await db.close();
  });
}
