import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/memory/emotion_coordinates.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await L.setLocale('en');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });
  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  EmotionPoint point(
    String type,
    double concentration, {
    String scope = 'character',
    DateTime? time,
    String status = 'active',
  }) => EmotionPoint(
    characterId: scope,
    type: type,
    x: 40,
    y: 20,
    concentration: concentration,
    createdAt: time,
    updatedAt: time,
    status: status,
  );

  test('anticipation keeps the original caps and resolution', () async {
    await EmotionCoordinates.addPoint(point('期待感', 95));
    expect((await EmotionCoordinates.bars('character'))['期待感'], 80);
    await EmotionCoordinates.addPoint(point('負面情緒', 70, scope: 'negative'));
    await EmotionCoordinates.addPoint(point('期待感', 95, scope: 'negative'));
    expect(
      (await EmotionCoordinates.activePoints(
        'negative',
        type: '期待感',
      )).single.concentration,
      50,
    );
    expect((await EmotionCoordinates.bars('negative'))['期待感'], 0);
    await EmotionCoordinates.processReply(
      '<emo_resolve>Anticipation</emo_resolve>',
      characterId: 'negative',
    );
    expect(
      (await EmotionCoordinates.activePoints(
        'negative',
        type: '期待感',
      )).single.concentration,
      10,
    );
  });

  test('anticipation fades linearly from its cap over 48 hours', () async {
    await EmotionCoordinates.addPoint(
      point(
        '期待感',
        80,
        time: DateTime.now().subtract(const Duration(hours: 12)),
      ),
    );
    await EmotionCoordinates.tickDecay('character');
    expect(
      (await EmotionCoordinates.activePoints('character')).single.concentration,
      closeTo(60, 0.001),
    );
  });

  test('anticipation stays readable until it fades', () async {
    final now = DateTime.now();
    for (final value in <double>[25, 40]) {
      await db.insert(
        'emotion_points',
        point(
          '期待感',
          value,
          time: now.subtract(const Duration(hours: 30)),
        ).toMap(),
      );
    }
    await db.insert(
      'emotion_points',
      point('戲謔', 33, time: now.subtract(const Duration(hours: 30))).toMap(),
    );
    for (var i = 0; i < 7; i++) {
      await db.insert('emotion_points', point('愜意', 20, time: now).toMap());
    }

    final prompt = await EmotionCoordinates.statePrompt('character');

    expect(prompt, contains('Anticipation 40'));
    expect(prompt, isNot(contains('Anticipation 25')));
    expect(prompt, isNot(contains('Banter 33')));
  });

  test(
    'legacy desire rows are archived and model actions cannot reactivate them',
    () async {
      final originalRows = <Map<String, Object?>>[];
      for (final label in ['慾望', '欲望', 'DESIRE']) {
        final id = await db.insert('emotion_points', point(label, 80).toMap());
        originalRows.add(
          (await db.query(
            'emotion_points',
            where: 'id = ?',
            whereArgs: [id],
          )).single,
        );
      }
      final inactiveId = await db.insert(
        'emotion_points',
        point(
          '慾望',
          20,
          time: DateTime.now().subtract(const Duration(days: 120)),
          status: 'resolved',
        ).toMap(),
      );
      originalRows.add(
        (await db.query(
          'emotion_points',
          where: 'id = ?',
          whereArgs: [inactiveId],
        )).single,
      );
      final reply = await EmotionCoordinates.processReply(
        'Ready.\n<emo>Desire|40,20|80|</emo>\n<emo>欲望|40,20|80|</emo>\n<emo>慾望|40,20|80|</emo>\n<emo>Libido|40,20|80|</emo>\n<emo>Anticipation|40,20|70|</emo>',
        characterId: 'character',
      );
      expect(reply, 'Ready.');
      final active = await EmotionCoordinates.activePoints('character');
      expect(active.map((p) => p.type), ['期待感']);
      expect((await EmotionCoordinates.bars('character')).keys, kV2Dimensions);
      final prompt = await EmotionCoordinates.statePrompt('character');
      expect(prompt, contains('Anticipation'));
      expect(prompt, isNot(contains('Desire')));
      expect(prompt, isNot(contains('慾望')));

      await EmotionCoordinates.processReply(
        '<emo_resolve>Desire</emo_resolve>',
        characterId: 'character',
      );
      await EmotionCoordinates.tickDecay('character');
      await EmotionCoordinates.resetAll('character');
      await EmotionCoordinates.startupMaintenance('character');
      expect(
        await db.query(
          'emotion_points',
          where: "lower(trim(type)) IN ('慾望', '欲望', 'desire')",
          orderBy: 'id',
        ),
        originalRows,
      );
    },
  );
}
