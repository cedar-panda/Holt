import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/home_note_service.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test('home greetings are isolated by character and user persona', () async {
    expect(
      await HomeNoteService.processReply(
        '晚安 <home>給 A 的問候</home>',
        characterId: 'char-a',
        userPersonaId: 'persona-a',
        enabled: true,
      ),
      '晚安',
    );
    await HomeNoteService.processReply(
      '<home>給 B 的問候</home>',
      characterId: 'char-a',
      userPersonaId: 'persona-b',
      enabled: true,
    );

    final forA = await DatabaseHelper.getLatestNote(
      characterId: 'char-a',
      userPersonaId: 'persona-a',
    );
    final forB = await DatabaseHelper.getLatestNote(
      characterId: 'char-a',
      userPersonaId: 'persona-b',
    );
    expect(forA?['content'], '給 A 的問候');
    expect(forB?['content'], '給 B 的問候');
  });

  test('a saved greeting tells the home screen to refresh', () async {
    var changes = 0;
    void count() => changes++;
    HomeNoteService.revision.addListener(count);
    addTearDown(() => HomeNoteService.revision.removeListener(count));

    Future<void> reply(String text, {required bool enabled}) =>
        HomeNoteService.processReply(
          text,
          characterId: 'char-a',
          userPersonaId: 'persona-a',
          enabled: enabled,
        );
    await reply('<home>早點回來</home>', enabled: true);
    expect(changes, 1);
    await reply('沒有留言', enabled: true);
    await reply('<home>關掉了</home>', enabled: false);
    expect(changes, 1);
  });

  test('disabled greeting strips the tag without writing a note', () async {
    final visible = await HomeNoteService.processReply(
      '正文<home>不保存</home>',
      characterId: 'char-a',
      userPersonaId: 'persona-a',
      enabled: false,
    );

    expect(visible, '正文');
    expect(
      await DatabaseHelper.getLatestNote(
        characterId: 'char-a',
        userPersonaId: 'persona-a',
      ),
      isNull,
    );
  });

  test('historical home-note selection is isolated by persona', () async {
    final noteA = await DatabaseHelper.addNote(
      'A 的舊便利貼',
      characterId: 'char-a',
      userPersonaId: 'persona-a',
    );
    await DatabaseHelper.addNote(
      'B 的便利貼',
      characterId: 'char-a',
      userPersonaId: 'persona-b',
    );

    await UserSettings.saveHomeNoteDisplayId(
      characterId: 'char-a',
      userPersonaId: 'persona-a',
      noteId: noteA,
    );

    expect(
      await UserSettings.getHomeNoteDisplayId(
        characterId: 'char-a',
        userPersonaId: 'persona-a',
      ),
      noteA,
    );
    expect(
      await UserSettings.getHomeNoteDisplayId(
        characterId: 'char-a',
        userPersonaId: 'persona-b',
      ),
      isNull,
    );
    expect(
      (await DatabaseHelper.getNoteById(
        noteA,
        characterId: 'char-a',
        userPersonaId: 'persona-a',
      ))?['content'],
      'A 的舊便利貼',
    );
    expect(
      await DatabaseHelper.getNoteById(
        noteA,
        characterId: 'char-a',
        userPersonaId: 'persona-b',
      ),
      isNull,
    );
  });
}
