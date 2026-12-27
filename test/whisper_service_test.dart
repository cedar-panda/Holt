import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/whisper_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    await db.insert('characters', {
      'id': 'char-a',
      'name': 'TA',
      'created_at': '2026-08-08T00:00:00.000',
      'updated_at': '2026-08-08T00:00:00.000',
    });
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseInitializerForTesting(null);
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test('enabled model overwrite saves and strips whisper tags', () async {
    final result = await WhisperService.processReply(
      '正文<whisper>慢慢說，我在聽</whisper>',
      characterId: 'char-a',
    );

    expect(result.text, '正文');
    expect(result.updated, isTrue);
    expect(result.state.displayText, '慢慢說，我在聽');
    final row = (await db.query('characters')).single;
    expect(row['whisper_model_text'], '慢慢說，我在聽');
    expect(row['whisper_source'], 'model');
  });

  test('voice tags never show up in a whisper', () async {
    final tagged = await WhisperService.processReply(
      '正文<whisper>[softly] 慢慢說，[exhales] 我在聽</whisper>',
      characterId: 'char-a',
    );
    expect(tagged.text, '正文');
    expect(tagged.state.displayText, '慢慢說，我在聽');

    final bracket = await WhisperService.processReply(
      '正文[whisper: [softly] 再坐一會]',
      characterId: 'char-a',
    );
    expect(bracket.text, '正文');
    expect(bracket.state.displayText, '再坐一會');

    // 以前存進去、還被字數截斷的。
    await db.update('characters', {'whisper_model_text': '[softly] 早點睡 [exha'});
    expect((await WhisperService.load('char-a')).displayText, '早點睡');
  });

  test('a whisper missing its opening tag is still taken out', () async {
    final result = await WhisperService.processReply(
      '今天不催你。\n再坐一會</whisper>',
      characterId: 'char-a',
    );
    expect(result.text, '今天不催你。');
    expect(result.state.displayText, '再坐一會');

    final alone = await WhisperService.processReply(
      '再坐一會</whisper>',
      characterId: 'char-a',
    );
    expect(alone.text, '再坐一會');
  });

  test('disabled model overwrite strips but never persists the tag', () async {
    await WhisperService.saveUserText('char-a', '照你的步調來');
    await WhisperService.setModelOverride('char-a', false);

    final result = await WhisperService.processReply(
      '正文<whisper>模型想改掉</whisper>',
      characterId: 'char-a',
    );

    expect(result.text, '正文');
    expect(result.updated, isFalse);
    expect(result.state.displayText, '照你的步調來');
    final row = (await db.query('characters')).single;
    expect(row['whisper_model_text'], '');
  });

  test(
    'turning override off falls back to user text, then latest model text',
    () {
      const withUser = CharacterWhisperState(
        userText: '使用者寫的',
        modelText: '模型寫的',
        source: 'model',
        modelOverrideEnabled: false,
      );
      const withoutUser = CharacterWhisperState(
        userText: '',
        modelText: '模型最後一句',
        source: 'model',
        modelOverrideEnabled: false,
      );

      expect(withUser.displayText, '使用者寫的');
      expect(withoutUser.displayText, '模型最後一句');
    },
  );

  test(
    'runtime instruction exposes current placeholder without cache state',
    () {
      const state = CharacterWhisperState(
        userText: '',
        modelText: '靠近一點說',
        source: 'model',
        modelOverrideEnabled: true,
      );

      final instruction = WhisperService.runtimeInstruction(
        state,
        characterName: '顧遠',
        userName: '小禾',
      );

      expect(instruction, contains('靠近一點說'));
      expect(instruction, contains('顧遠'));
      expect(instruction, contains('小禾'));
      expect(instruction, anyOf(contains('不是旁白'), contains('never narration')));
      expect(instruction, contains('<whisper>'));
      expect(instruction, contains('${WhisperService.maxLines}'));
      expect(instruction, contains('${WhisperService.maxCjkLength}'));
      expect(instruction, contains('${WhisperService.maxLatinLength}'));
    },
  );

  test('CJK whisper keeps two lines within 24 graphemes total', () {
    expect(
      WhisperService.sanitize('一二三四五六七八九十一二三四\n五六七八九十一二三四五六七八\n不應保留'),
      '一二三四五六七八九十一二三四\n五六七八九十一二三四',
    );
  });

  test('English whisper allows up to 56 graphemes across two lines', () {
    expect(
      WhisperService.sanitize(
        'abcdefghijklmnopqrstuvwxyz\nABCDEFGHIJKLMNOPQRSTUVWXYZ123456789',
      ),
      'abcdefghijklmnopqrstuvwxyz\nABCDEFGHIJKLMNOPQRSTUVWXYZ1234',
    );
  });

  test(
    'hasWhisper stays locale-independent and blank saveSettings clears model text',
    () async {
      await db.insert('characters', {
        'id': 'char-b',
        'name': 'Other',
        'whisper_user_text': '別人的悄悄話',
        'whisper_source': 'user',
        'created_at': '2026-08-08T00:00:00.000',
        'updated_at': '2026-08-08T00:00:00.000',
      });

      final initial = await WhisperService.load('char-a');
      expect(initial.hasWhisper, isFalse);
      expect(initial.activeWhisperText, isNull);

      await WhisperService.processReply(
        '回覆<whisper>外面起風了，記得把圍巾拉高</whisper>',
        characterId: 'char-a',
      );
      final withModel = await WhisperService.load('char-a');
      expect(withModel.hasWhisper, isTrue);
      expect(withModel.activeWhisperText, '外面起風了，記得把圍巾拉高');

      // Turning override off with blank text atomically clears stale model text
      // without touching char-b.
      final cleared = await WhisperService.saveSettings(
        characterId: 'char-a',
        text: '   ',
        modelOverrideEnabled: false,
      );
      expect(cleared.hasWhisper, isFalse);
      expect(cleared.modelOverrideEnabled, isFalse);
      expect(cleared.userText, isEmpty);
      expect(cleared.modelText, isEmpty);

      final untouchedB = await WhisperService.load('char-b');
      expect(untouchedB.hasWhisper, isTrue);
      expect(untouchedB.displayText, '別人的悄悄話');
    },
  );

  test('RP whispers never reach daily or another storyline', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await WhisperService.processReply(
      '回覆<whisper>早點回家</whisper>',
      characterId: 'char-a',
    );
    await WhisperService.processReply(
      '回覆<whisper>這一劍，刺不刺？</whisper>',
      characterId: 'char-a',
      rpStoryline: 'story-a',
    );

    expect((await WhisperService.load('char-a')).activeWhisperText, '早點回家');
    expect(
      (await WhisperService.load(
        'char-a',
        rpStoryline: 'story-a',
      )).activeWhisperText,
      '這一劍，刺不刺？',
    );
    expect(
      (await WhisperService.load('char-a', rpStoryline: 'story-b')).hasWhisper,
      isFalse,
    );

    await WhisperService.saveSettings(
      characterId: 'char-a',
      text: '',
      modelOverrideEnabled: true,
      rpStoryline: 'story-a',
    );
    expect((await WhisperService.load('char-a')).activeWhisperText, '早點回家');
  });
}
