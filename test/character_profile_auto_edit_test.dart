import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/character_profile_auto_edit_service.dart';
import 'package:project_yanci/services/model_action_protocol.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/character_profile_diff_sheet.dart';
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

  test('blank creation initializes unnamed character and conversation', () async {
    final created =
        await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
          mode: ContextMode.daily,
        );
    final char = await DatabaseHelper.getCharacter(created.characterId);
    expect(char, isNotNull);
    expect(char!['name'], '');
    expect(
      CharacterProfileAutoEditService.isAutoEditEnabled(
        char,
        ContextMode.daily,
      ),
      isTrue,
    );
    expect(
      CharacterProfileAutoEditService.isAutoEditEnabled(char, ContextMode.rp),
      isFalse,
    );
    expect(CharacterProfileAutoEditService.isRpCustomized(char), isTrue);
    expect(created.conversation.characterId, created.characterId);
    expect(created.conversation.contextMode, ContextMode.daily);
  });

  test(
    'incremental profile.update preserves earlier fields, ignores remark, and isolates Daily vs RP',
    () async {
      final created =
          await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
            mode: ContextMode.daily,
          );
      final charId = created.characterId;
      final convId = created.conversation.id;
      await DatabaseHelper.updateCharacter(charId, <String, dynamic>{
        'remark': '小貓咪',
        'auto_profile_edit_rp': 1,
      });

      final msg1Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '那我就叫林霧吧。',
          isUser: false,
        ),
      );
      final rawReply1 =
          '那我就叫林霧吧。\n${ModelActionProtocol.jsonStart}\n'
          '{"actions":[{"type":"profile.update","arguments":{"name":"林霧","remark":"試圖覆蓋備注","height":"182cm"}}]}\n'
          '${ModelActionProtocol.jsonEnd}';
      expect(ModelActionProtocol.hasExecutableAction(rawReply1), isTrue);

      final rev1 = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msg1Id,
        rawReply: rawReply1,
      );
      expect(rev1, isNotNull);
      expect(rev1!.changedFields, ['name', 'height']);
      expect(rev1.after['name'], '林霧');
      expect(rev1.after['height'], '182cm');

      // Second incremental update in same window must keep height from turn 1.
      final msg2Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '我有點怕黑。',
          isUser: false,
        ),
      );
      final rawReply2 =
          '我有點怕黑。\n${ModelActionProtocol.jsonStart}\n'
          '{"actions":[{"type":"profile.update","arguments":{"description":"溫和但有點怕黑的建築師。"}}]}\n'
          '${ModelActionProtocol.jsonEnd}';
      final rev2 = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msg2Id,
        rawReply: rawReply2,
      );
      expect(rev2, isNotNull);

      final afterDaily = await DatabaseHelper.getCharacter(charId);
      expect(afterDaily!['remark'], '小貓咪'); // User remark untouched!
      final dailyFields = CharacterProfileAutoEditService.effectiveFields(
        afterDaily,
        ContextMode.daily,
      );
      expect(dailyFields.name, '林霧');
      expect(dailyFields.height, '182cm');
      expect(dailyFields.description, '溫和但有點怕黑的建築師。');

      // RP update must NOT pollute Daily fields.
      final msg3Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '在這個世界裡我是半魔劍客。',
          isUser: false,
        ),
      );
      final rawReplyRp =
          '在這個世界裡我是半魔劍客。\n${ModelActionProtocol.jsonStart}\n'
          '{"actions":[{"type":"profile.update","arguments":{"race":"半魔族","description":"孤獨的流浪劍客。"}}]}\n'
          '${ModelActionProtocol.jsonEnd}';
      final revRp = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.rp,
        conversationId: convId,
        messageId: msg3Id,
        rawReply: rawReplyRp,
      );
      expect(revRp, isNotNull);

      final latest = await DatabaseHelper.getCharacter(charId);
      final dailyAfterRp = CharacterProfileAutoEditService.effectiveFields(
        latest,
        ContextMode.daily,
      );
      final rpAfterRp = CharacterProfileAutoEditService.effectiveFields(
        latest,
        ContextMode.rp,
      );
      expect(dailyAfterRp.race, '');
      expect(dailyAfterRp.description, '溫和但有點怕黑的建築師。');
      expect(rpAfterRp.race, '半魔族');
      expect(rpAfterRp.description, '孤獨的流浪劍客。');
      expect(rpAfterRp.name, '林霧'); // Shared name!
    },
  );

  test(
    'turning switch off intercepts immediately; pinned snapshot protects cache until cleared',
    () async {
      final created =
          await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
            mode: ContextMode.daily,
          );
      final charId = created.characterId;
      final convId = created.conversation.id;

      // Pin initial blank snapshot for the active cache round.
      final initialChar = await DatabaseHelper.getCharacter(charId);
      final initialSnap = CharacterProfileAutoEditService.buildSnapshot(
        character: initialChar,
        mode: ContextMode.daily,
      );
      final pinned1 =
          await DatabaseHelper.setConversationPinnedCharacterProfileIfAbsent(
            convId,
            initialSnap.toJsonString(),
          );

      // Model updates profile mid-window.
      final msgId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '好，我叫知行。',
          isUser: false,
        ),
      );
      final rev = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msgId,
        rawReply:
            '好，我叫知行。\n${ModelActionProtocol.jsonStart}\n'
            '{"actions":[{"type":"profile.update","arguments":{"name":"知行","description":"沉穩的書店老闆。"}}]}\n'
            '${ModelActionProtocol.jsonEnd}',
      );
      expect(rev, isNotNull);

      // Active window still reads the exact pinned snapshot (cache preserved!).
      final pinnedStill =
          await DatabaseHelper.getConversationPinnedCharacterProfile(convId);
      expect(pinnedStill, pinned1);

      // Clearing static pins ("繼續這段對話") refreshes snapshot on next turn.
      await DatabaseHelper.clearConversationStaticPins(convId);
      expect(
        await DatabaseHelper.getConversationPinnedCharacterProfile(convId),
        isNull,
      );
      final updatedChar = await DatabaseHelper.getCharacter(charId);
      final nextSnap = CharacterProfileAutoEditService.buildSnapshot(
        character: updatedChar,
        mode: ContextMode.daily,
      );
      expect(nextSnap.name, '知行');
      expect(nextSnap.profileText, contains('沉穩的書店老闆。'));

      // Disabling switch intercepts any further profile.update immediately.
      await DatabaseHelper.updateCharacter(charId, <String, dynamic>{
        'auto_profile_edit_daily': 0,
      });
      final blocked = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msgId,
        rawReply:
            '${ModelActionProtocol.jsonStart}\n'
            '{"actions":[{"type":"profile.update","arguments":{"name":"不該被寫入"}}]}\n'
            '${ModelActionProtocol.jsonEnd}',
      );
      expect(blocked, isNull);
      expect((await DatabaseHelper.getCharacter(charId))!['name'], '知行');
    },
  );

  test(
    'revertRevisionsForMessage rolls back profile fields on delete/regenerate',
    () async {
      final created =
          await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
            mode: ContextMode.daily,
          );
      final charId = created.characterId;
      final convId = created.conversation.id;
      final msgId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '就叫阿辭吧。',
          isUser: false,
        ),
      );
      final rev = await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msgId,
        rawReply:
            '${ModelActionProtocol.jsonStart}\n'
            '{"actions":[{"type":"profile.update","arguments":{"name":"阿辭","relationship":"青梅竹馬"}}]}\n'
            '${ModelActionProtocol.jsonEnd}',
      );
      expect(rev, isNotNull);
      expect((await DatabaseHelper.getCharacter(charId))!['name'], '阿辭');

      final count =
          await CharacterProfileAutoEditService.revertRevisionsForMessage(
            msgId,
          );
      expect(count, 1);
      final revertedChar = await DatabaseHelper.getCharacter(charId);
      expect(revertedChar!['name'], '');
      expect(revertedChar['relationship'], '');
    },
  );

  test(
    'sequential same-field updates unwind cleanly when reverted newest-first',
    () async {
      final created =
          await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
            mode: ContextMode.daily,
          );
      final charId = created.characterId;
      final convId = created.conversation.id;

      final msg1Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '先叫阿霧。',
          isUser: false,
        ),
      );
      await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msg1Id,
        rawReply:
            '${ModelActionProtocol.jsonStart}\n'
            '{"actions":[{"type":"profile.update","arguments":{"name":"阿霧"}}]}\n'
            '${ModelActionProtocol.jsonEnd}',
      );

      final msg2Id = await DatabaseHelper.insertMessage(
        Message(
          conversationId: convId,
          characterId: charId,
          text: '還是叫林霧更正式。',
          isUser: false,
        ),
      );
      await CharacterProfileAutoEditService.applyFromReply(
        characterId: charId,
        contextMode: ContextMode.daily,
        conversationId: convId,
        messageId: msg2Id,
        rawReply:
            '${ModelActionProtocol.jsonStart}\n'
            '{"actions":[{"type":"profile.update","arguments":{"name":"林霧"}}]}\n'
            '${ModelActionProtocol.jsonEnd}',
      );
      expect((await DatabaseHelper.getCharacter(charId))!['name'], '林霧');

      // Reverse order unwinds 林霧 -> 阿霧 -> ''.
      await CharacterProfileAutoEditService.revertRevisionsForMessage(msg2Id);
      expect((await DatabaseHelper.getCharacter(charId))!['name'], '阿霧');
      await CharacterProfileAutoEditService.revertRevisionsForMessage(msg1Id);
      expect((await DatabaseHelper.getCharacter(charId))!['name'], '');
    },
  );

  testWidgets(
    'ProfileAccentDiffText highlights only changed clauses with theme accent',
    (tester) async {
      final segments = CharacterProfileAutoEditService.diffTextSegments(
        '喜歡喝熱拿鐵。平常很安靜。',
        '喜歡喝熱拿鐵。其實有點怕黑，平常很安靜。',
      );
      expect(
        segments.any((s) => !s.highlighted && s.text.contains('喜歡喝熱拿鐵')),
        isTrue,
      );
      expect(
        segments.any((s) => s.highlighted && s.text.contains('其實有點怕黑')),
        isTrue,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileAccentDiffText(
              segments: segments,
              baseStyle: const TextStyle(fontSize: 14, color: Colors.black),
            ),
          ),
        ),
      );
      final rich = tester.widget<Text>(find.byType(Text));
      final span = rich.textSpan! as TextSpan;
      final highlightedSpans = span.children!
          .whereType<TextSpan>()
          .where((child) => child.style?.color == YanciTheme.accent)
          .toList();
      expect(highlightedSpans, isNotEmpty);
      expect(highlightedSpans.first.text, contains('其實有點怕黑'));
    },
  );
}
