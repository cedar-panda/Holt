import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/memory/spider_web_core.dart';
import 'package:project_yanci/models/memory.dart';
import 'package:project_yanci/services/model_action_protocol.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v87：遺忘改成「記憶深處」＋情緒重量。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  group('emotion weight', () {
    test('normalizes into 0..2', () {
      expect(Memory.normalizeEmotionWeight(null), 0);
      expect(Memory.normalizeEmotionWeight(-3), 0);
      expect(Memory.normalizeEmotionWeight('1'), 1);
      expect(Memory.normalizeEmotionWeight(9), 2);
      expect(
        Memory(
          mode: 'm',
          category: 'c',
          content: 'x',
          emotionWeight: 5,
        ).emotionWeight,
        2,
      );
    });

    test('heavier memories fade more slowly', () {
      final keys = <String>[
        for (var day = 1; day <= 14; day++)
          '2026-10-${day.toString().padLeft(2, '0')}',
      ];
      const last = '2026-09-30T12:00:00';
      final plain = SpiderWebCore.calculateClarity(last, activeDateKeys: keys);
      final heavy = SpiderWebCore.calculateClarity(
        last,
        emotionWeight: 1,
        activeDateKeys: keys,
      );
      final deep = SpiderWebCore.calculateClarity(
        last,
        emotionWeight: 2,
        activeDateKeys: keys,
      );
      expect(plain, closeTo(0.25, 1e-9)); // 14 / 7
      expect(heavy, greaterThan(plain));
      expect(deep, greaterThan(heavy));
    });

    test('active-day counting matches the naive count', () {
      final keys = <String>{'2026-10-03', '2026-10-01', '2026-10-05'};
      expect(
        SpiderWebCore.countActiveDaysSince(
          '2026-10-01T23:00:00',
          activeDateKeys: keys,
        ),
        2,
      );
      expect(
        SpiderWebCore.countActiveDaysSince(
          '2026-10-05T01:00:00',
          activeDateKeys: keys,
        ),
        0,
      );
      // 同一 Set 加入新日期後必須重新排序，而不是沿用舊快取。
      keys.add('2026-10-09');
      expect(
        SpiderWebCore.countActiveDaysSince(
          '2026-10-05T01:00:00',
          activeDateKeys: keys,
        ),
        1,
      );
    });

    test('JSON weight is carried into the legacy memo tag', () {
      const raw = '''正文
[[HOLT_ACTIONS]]
{"actions":[{"type":"memory.propose","arguments":{"category":"重要事件","content":"兩人第一次見面","triggers":["見面"],"weight":2}}]}
[[/HOLT_ACTIONS]]''';
      expect(
        ModelActionProtocol.normalizeForLegacyProcessors(raw),
        '正文\n<memo>[重要事件·2] 兩人第一次見面 @見面</memo>',
      );
    });
  });

  test('v87 upgrade restores decay archives into deep memory', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    const lastAccessed = '2026-01-01T10:00:00.000';
    final base = <String, Object?>{
      'character_id': 'char-a',
      'context_mode': 'daily',
      'continuity_id': 'main',
      'mode': 'daily',
      'category': '重要事件',
      'created_at': lastAccessed,
      'updated_at': lastAccessed,
      'last_accessed': lastAccessed,
      'mention_count': 3,
    };
    // 1) 軟刪後仍在 memories 的衰減封存
    final softId = await db.insert('memories', <String, Object?>{
      ...base,
      'content': '還在表裡的舊記憶',
      'status': 'deleted',
    });
    await db.insert('archive', <String, Object?>{
      'character_id': 'char-a',
      'original_id': softId,
      'original_table': 'memories',
      'content_snapshot': jsonEncode(<String, Object?>{
        ...base,
        'id': softId,
        'content': '還在表裡的舊記憶',
      }),
      'archived_at': lastAccessed,
      'reason': 'spider_web_decay',
    });
    // 2) 只剩快照的衰減封存
    await db.insert('archive', <String, Object?>{
      'character_id': 'char-a',
      'original_id': 9001,
      'original_table': 'memories',
      'content_snapshot': jsonEncode(<String, Object?>{
        ...base,
        'id': 9001,
        'content': '只剩快照的舊記憶',
        'status': 'deleted',
        'column_from_the_future': 'ignored',
      }),
      'archived_at': lastAccessed,
      'reason': 'spider_web_decay',
    });
    // 3) 手動封存不可動
    final manualId = await db.insert('memories', <String, Object?>{
      ...base,
      'content': '使用者自己封存的',
      'status': 'deleted',
    });
    await db.insert('archive', <String, Object?>{
      'character_id': 'char-a',
      'original_id': manualId,
      'original_table': 'memories',
      'content_snapshot': '{}',
      'archived_at': lastAccessed,
      'reason': 'manual',
    });

    await DatabaseHelper.upgradeSchemaForTesting(db, 86);

    final soft = (await db.query(
      'memories',
      where: 'id = ?',
      whereArgs: [softId],
    )).single;
    expect(soft['status'], 'active');
    expect(soft['last_accessed'], lastAccessed);
    expect(soft['mention_count'], 3);

    final restored = (await db.query(
      'memories',
      where: 'id = ?',
      whereArgs: [9001],
    )).single;
    expect(restored['status'], 'active');
    expect(restored['content'], endsWith('只剩快照的舊記憶'));
    expect(restored['last_accessed'], lastAccessed);

    final manual = (await db.query(
      'memories',
      where: 'id = ?',
      whereArgs: [manualId],
    )).single;
    expect(manual['status'], 'deleted');

    final remaining = await db.query('archive');
    expect(remaining.map((row) => row['reason']), <Object?>['manual']);
    await db.close();
  });
}
