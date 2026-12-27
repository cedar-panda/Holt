import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/user_avatar_glow_service.dart';
import 'package:project_yanci/services/user_persona_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test(
    'model color prompt is optional and bound to one user persona',
    () async {
      final persona = await UserPersonaService.createPersona(
        id: 'glow-prompt-persona',
        displayName: '小禾',
      );
      var config = await UserAvatarGlowService.load(persona.id);
      expect(UserAvatarGlowService.promptFor(persona), isEmpty);

      config = await UserAvatarGlowService.save(
        config.copyWith(enabled: true, allowModel: true),
      );
      final prompt = UserAvatarGlowService.promptFor(persona);
      expect(prompt, contains('小禾'));
      expect(prompt, contains('無需每輪'));
      expect(
        prompt,
        contains('<user_avatar_color>#RRGGBB</user_avatar_color>'),
      );
      expect(config.allowModel, isTrue);
    },
  );

  test('valid model tag updates the color and never remains visible', () async {
    final persona = await UserPersonaService.createPersona(
      id: 'glow-model-persona',
      displayName: 'Z',
    );
    final config = await UserAvatarGlowService.load(persona.id);
    await UserAvatarGlowService.save(
      config.copyWith(enabled: true, allowModel: true),
    );

    final visible = await UserAvatarGlowService.processReply(
      '晚安。<user_avatar_color>#12abEF</user_avatar_color>',
      persona: persona,
    );

    expect(visible, '晚安。');
    expect(UserAvatarGlowService.cached(persona.id)?.colorHex, '#12ABEF');
  });

  test('disabled model control strips a tag without accepting it', () async {
    final persona = await UserPersonaService.createPersona(
      id: 'glow-disabled-persona',
    );
    final before = await UserAvatarGlowService.load(persona.id);

    final visible = await UserAvatarGlowService.processReply(
      '保留文字<user_avatar_color>#000000</user_avatar_color>',
      persona: persona,
    );

    expect(visible, '保留文字');
    expect(UserAvatarGlowService.cached(persona.id)?.colorHex, before.colorHex);
  });

  test(
    'one persona keeps independent glow colors for multiple characters',
    () async {
      final persona = await UserPersonaService.createPersona(
        id: 'multi-character-glow-persona',
        displayName: 'Z',
      );
      final base = await UserAvatarGlowService.load(persona.id);
      await UserAvatarGlowService.save(
        base.copyWith(enabled: true, allowModel: true),
      );

      await UserAvatarGlowService.load(persona.id, characterId: 'char-a');
      await UserAvatarGlowService.processReply(
        '<user_avatar_color>#AA1122</user_avatar_color>',
        persona: persona,
        characterId: 'char-a',
      );
      await UserAvatarGlowService.load(persona.id, characterId: 'char-b');
      await UserAvatarGlowService.processReply(
        '<user_avatar_color>#2233BB</user_avatar_color>',
        persona: persona,
        characterId: 'char-b',
      );

      expect(
        UserAvatarGlowService.cached(
          persona.id,
          characterId: 'char-a',
        )?.colorHex,
        '#AA1122',
      );
      expect(
        UserAvatarGlowService.cached(
          persona.id,
          characterId: 'char-b',
        )?.colorHex,
        '#2233BB',
      );
    },
  );

  test(
    'saved palette normalizes, deduplicates, and caps at six colors',
    () async {
      final persona = await UserPersonaService.createPersona(
        id: 'glow-palette-persona',
      );
      final config = await UserAvatarGlowService.load(persona.id);
      final saved = await UserAvatarGlowService.save(
        config.copyWith(
          presets: const <String>[
            'ff0000',
            '#FF0000',
            '#00FF00',
            '#0000FF',
            '#FFFF00',
            '#00FFFF',
            '#FF00FF',
            '#111111',
          ],
        ),
      );

      expect(saved.presets, hasLength(6));
      expect(saved.presets.first, '#FF0000');
    },
  );
}
