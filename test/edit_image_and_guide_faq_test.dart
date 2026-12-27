import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/guide_manual.dart';
import 'package:project_yanci/services/guide_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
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
  });

  test(
    'updateMessageText removes edited images and keeps remaining descriptions aligned',
    () async {
      final conv = Conversation(
        id: 'conv_edit_img',
        characterId: 'default',
        contextMode: ContextMode.daily,
        continuityId: 'main',
        title: 'Edit Image',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await DatabaseHelper.createConversation(conv);
      final msgId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: conv.id,
          characterId: 'default',
          text: '看看這兩張',
          isUser: true,
          imagePath: '/tmp/a.png',
          imagePaths: const <String>['/tmp/a.png', '/tmp/b.png'],
          imageDescriptions: const <String>['貓咪', '咖啡'],
        ),
      );

      // Remove first image, keep second image
      await DatabaseHelper.updateMessageText(
        msgId,
        '只留第二張',
        imagePaths: const <String>['/tmp/b.png'],
      );
      final updated = await DatabaseHelper.getMessageById(msgId);
      expect(updated!.text, '只留第二張');
      expect(updated.imagePath, '/tmp/b.png');
      expect(updated.imagePaths, const <String>['/tmp/b.png']);
      expect(updated.imageDescriptions, const <String>['咖啡']);

      // Remove all images
      await DatabaseHelper.updateMessageText(
        msgId,
        '改純文字',
        imagePaths: const <String>[],
      );
      final textOnly = await DatabaseHelper.getMessageById(msgId);
      expect(textOnly!.text, '改純文字');
      expect(textOnly.imagePath, isNull);
      expect(textOnly.imagePaths, isEmpty);
      expect(textOnly.imageDescriptions, isEmpty);
    },
  );

  test(
    'prepareUserResend strips removed images so text-only models can resend',
    () async {
      final conv = Conversation(
        id: 'conv_resend_img',
        characterId: 'default',
        contextMode: ContextMode.daily,
        continuityId: 'main',
        title: 'Resend Image',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await DatabaseHelper.createConversation(conv);
      final userId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: conv.id,
          characterId: 'default',
          text: '幫我看這張圖',
          isUser: true,
          imagePath: '/tmp/photo.png',
          imagePaths: const <String>['/tmp/photo.png'],
        ),
      );

      final resent = await ReplyVariants.prepareUserResend(
        userId,
        '改用文字問你',
        imagePaths: const <String>[],
      );
      expect(resent, isNotNull);
      expect(resent!.text, '改用文字問你');
      expect(resent.imagePath, isNull);
      expect(resent.imagePaths, isEmpty);
    },
  );

  test(
    'photo-only resend and variant switch preserve/restore image attachments',
    () async {
      final conv = Conversation(
        id: 'conv_variant_img',
        characterId: 'default',
        contextMode: ContextMode.daily,
        continuityId: 'main',
        title: 'Variant Image',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await DatabaseHelper.createConversation(conv);
      final userId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: conv.id,
          characterId: 'default',
          text: '',
          isUser: true,
          imagePath: '/tmp/only_photo.png',
          imagePaths: const <String>['/tmp/only_photo.png'],
        ),
      );
      // Photo-only resend without modifying imagePaths (imagePaths == null) must succeed
      final photoOnlyResend = await ReplyVariants.prepareUserResend(userId, '');
      expect(photoOnlyResend, isNotNull);
      expect(photoOnlyResend!.imagePaths, const <String>[
        '/tmp/only_photo.png',
      ]);

      // Now add a reply to the image-bearing prompt, then edit prompt keeping same
      // text (empty -> '看這個') or removing image while keeping text identical:
      await DatabaseHelper.updateMessageText(userId, '幫我看');
      await DatabaseHelper.insertMessage(
        Message(
          conversationId: conv.id,
          characterId: 'default',
          text: '看到照片了！',
          isUser: false,
        ),
      );

      // User removes image while keeping text '幫我看' identical and gets a second reply
      final stripped = await ReplyVariants.prepareUserResend(
        userId,
        '幫我看',
        imagePaths: const <String>[],
      );
      expect(stripped!.imagePaths, isEmpty);
      final reply2Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: conv.id,
          characterId: 'default',
          text: '你沒附圖喔～',
          isUser: false,
        ),
      );

      // Switching back to archived Reply 1 must also restore '/tmp/only_photo.png' on user prompt!
      final variantIndex = await ReplyVariants.index(reply2Id);
      final firstArchiveId = variantIndex.archiveIds.firstWhere(
        (id) => id != null,
      )!;
      final restoredReply = await ReplyVariants.select(
        reply2Id,
        firstArchiveId,
      );
      expect(restoredReply?.text, '看到照片了！');
      final restoredPrompt = await DatabaseHelper.getMessageById(userId);
      expect(restoredPrompt?.imagePaths, const <String>['/tmp/only_photo.png']);
    },
  );

  test(
    'GuideService keyword auto-reply handles image sending questions offline',
    () async {
      for (final query in const <String>[
        '為什麼我圖片發不出去',
        '照片發不出去怎麼辦',
        '哪些模型不支持图片？',
        "Why can't I send a photo?",
      ]) {
        final hit = GuideService.tryLocalKeywordAutoReply(query);
        expect(hit, isNotNull, reason: 'Expected auto-reply for: $query');
        expect(hit!.visibleText, contains('DeepSeek'));
      }

      expect(GuideService.tryLocalKeywordAutoReply('你好'), isNull);
      expect(GuideService.tryLocalKeywordAutoReply('怎麼開新窗口'), isNull);

      // End-to-end GuideService.answer works immediately without API credentials
      final conv = await GuideService.ensureConversation();
      String streamed = '';
      final answer = await GuideService.answer(
        '為什麼我圖片發不出去？',
        conversationId: conv.id,
        onProgress: (text) => streamed = text,
      );
      expect(answer.visibleText, isNotEmpty);
      expect(streamed, answer.visibleText);
      final sysAnswer = await GuideService.systemAnswer('照片發不出去');
      expect(sysAnswer.visibleText, contains('DeepSeek'));
      expect(
        GuideManual.sections.any((section) => section.id == 'image_support'),
        isTrue,
      );
    },
  );
}
