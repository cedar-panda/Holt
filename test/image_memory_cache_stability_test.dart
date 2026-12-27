import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/context_compressor.dart';
import 'package:project_yanci/services/image_description_service.dart';
import 'package:project_yanci/services/manual_summary_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await L.setLocale('zh_TW');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    await db.insert('conversations', <String, Object?>{
      'id': 'image-memory-conversation',
      'character_id': 'char-a',
      'context_mode': 'daily',
      'continuity_id': 'main',
      'created_at': '2026-12-01T12:00:00.000Z',
      'updated_at': '2026-12-01T12:00:00.000Z',
    });
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseInitializerForTesting(null);
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  Future<Message> insertImageMessage({String text = ''}) async {
    final source = Message(
      conversationId: 'image-memory-conversation',
      characterId: 'char-a',
      text: text,
      isUser: true,
      imagePaths: const <String>['/tmp/a.png', '/tmp/b.png'],
      createdAt: DateTime.utc(2026, 12, 1, 12),
    );
    final id = await DatabaseHelper.insertMessage(source);
    return (await DatabaseHelper.getMessageById(id))!;
  }

  test(
    'historical image serialization remains byte-stable after lock',
    () async {
      final source = await insertImageMessage(text: '幫我比較');
      final saved = await DatabaseHelper.saveMessageImageDescriptionsIfUnlocked(
        source.id!,
        const <String>['黑貓坐在窗邊，左上角寫著 12:30。', '白貓趴在藍色毯子上。'],
        lock: true,
      );
      expect(saved.locked, isTrue);

      final locked = (await DatabaseHelper.getMessageById(source.id!))!;
      final first = jsonEncode(locked.toPromptHistoryEntry());
      await DatabaseHelper.saveMessageImageDescriptionsIfUnlocked(
        source.id!,
        const <String>['惡意遲到改寫', '另一個改寫'],
        lock: true,
      );
      final second = jsonEncode(
        (await DatabaseHelper.getMessageById(
          source.id!,
        ))!.toPromptHistoryEntry(),
      );

      expect(second, first);
      expect(second, contains('黑貓坐在窗邊'));
      expect(second, isNot(contains('惡意遲到改寫')));
    },
  );

  test('timeout placeholder cannot be changed by a late description', () async {
    final source = await insertImageMessage();
    await DatabaseHelper.lockMessageImageDescriptions(<int>[source.id!]);

    final late = await DatabaseHelper.saveMessageImageDescriptionsIfUnlocked(
      source.id!,
      const <String>['遲到內容', '遲到內容'],
    );
    final locked = (await DatabaseHelper.getMessageById(source.id!))!;

    expect(late.locked, isTrue);
    expect(locked.imageDescriptions, <String>['', '']);
    expect(locked.promptTextWithImageContext, '（這裡曾發送2張圖片）');
  });

  test('image descriptions reach summary and search consumers', () async {
    final source = await insertImageMessage();
    await DatabaseHelper.saveMessageImageDescriptionsIfUnlocked(
      source.id!,
      const <String>['收據顯示總額 128 元。', '桌面上有紫色弓把。'],
      lock: true,
    );
    final message = (await DatabaseHelper.getMessageById(source.id!))!;

    expect(
      ManualSummaryService.buildExcerpt(<Message>[message]),
      contains('總額 128 元'),
    );
    expect(
      ContextCompressor.formatSourceMessageForTesting(
        message,
        userName: '小禾',
        characterName: '顧遠',
      ),
      contains('紫色弓把'),
    );
    final rows = await DatabaseHelper.searchMessages(
      keyword: '128 元',
      characterId: 'char-a',
    );
    expect(rows, hasLength(1));
    expect(rows.single['text'], contains('收據顯示總額 128 元'));
  });

  test('vision response parser preserves image indexes and bounds text', () {
    final parsed = ImageDescriptionService.parseDescriptions(
      '{"images":["第一張 OCR 文字","第二張場景"]}',
      2,
    );
    expect(parsed, <String>['第一張 OCR 文字', '第二張場景']);
    expect(
      ImageDescriptionService.parseDescriptions(
        '結果如下：{"images":["甲圖","乙圖"]}\n以上。',
        2,
      ),
      <String>['甲圖', '乙圖'],
    );

    final long = ImageDescriptionService.parseDescriptions(
      List<String>.filled(260, '甲').join(),
      1,
    );
    expect(long.single.runes.length, 220);
  });
}
