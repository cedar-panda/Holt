import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/widgets/chat_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('holt_draw_inline_test_');
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: DatabaseHelper.schemaVersionForTesting,
        onCreate: (d, _) => DatabaseHelper.createSchemaForTesting(d),
      ),
    );
    DatabaseHelper.useDatabaseForTesting(db);
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'generated image replaces generating placeholder in-window without re-entering',
    (tester) async {
      late File imageFile;
      late Conversation conv;
      late int msgId;
      await tester.runAsync(() async {
        final png = img.Image(width: 8, height: 8, numChannels: 4);
        img.fill(png, color: img.ColorRgba8(120, 160, 220, 255));
        imageFile = File('${tempDir.path}/generated.png');
        await imageFile.writeAsBytes(img.encodePng(png));

        conv = Conversation(
          id: 'conv_draw_1',
          characterId: 'default',
          contextMode: ContextMode.daily,
          continuityId: 'main',
          title: 'Draw Test',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        await DatabaseHelper.createConversation(conv);
        msgId = await DatabaseHelper.insertMessage(
          Message(
            conversationId: conv.id,
            characterId: 'default',
            text: '畫好了給你～',
            isUser: false,
          ),
        );
      });

      // 1) In-progress generating state
      final generatingMsg = Message(
        id: msgId,
        conversationId: conv.id,
        characterId: 'default',
        text: '畫好了給你～',
        isUser: false,
        imagePath: 'generating',
        imagePaths: const <String>['generating'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(
              text: generatingMsg.text,
              isUser: false,
              imagePath: generatingMsg.imagePath,
              imagePaths: generatingMsg.imagePaths,
              animateEntry: false,
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);

      // 2) Completion updates both DB and in-memory Message imagePaths
      await tester.runAsync(() async {
        await DatabaseHelper.updateMessageDraw(
          msgId,
          imageFile.path,
          '🎨 生成圖片 ✓',
        );
      });
      final completedInMemory = Message(
        id: generatingMsg.id,
        conversationId: generatingMsg.conversationId,
        characterId: generatingMsg.characterId,
        text: generatingMsg.text,
        isUser: false,
        imagePath: imageFile.path,
        imagePaths: <String>[imageFile.path],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(
              text: completedInMemory.text,
              isUser: false,
              imagePath: completedInMemory.imagePath,
              imagePaths: completedInMemory.imagePaths,
              animateEntry: false,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await tester.pump();

      // DB persisted row also matches identically
      final reloaded = await tester.runAsync(
        () => DatabaseHelper.getMessageById(msgId),
      );
      expect(reloaded?.imagePath, imageFile.path);
      expect(reloaded?.imagePaths, <String>[imageFile.path]);
    },
  );
}
