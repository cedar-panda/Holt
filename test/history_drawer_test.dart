import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/group_chat.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/adaptive_sheet.dart';
import 'package:project_yanci/widgets/history_drawer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('history drawer text', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await L.setLocale('zh_TW');
    });

    test('relative time reads like a person would say it', () {
      final now = DateTime(2026, 12, 12, 15, 30);
      expect(
        historyRelativeTime(DateTime(2026, 12, 12, 15, 29, 40), now: now),
        '剛剛',
      );
      expect(
        historyRelativeTime(DateTime(2026, 12, 12, 9, 5), now: now),
        '今天 09:05',
      );
      expect(
        historyRelativeTime(DateTime(2026, 12, 11, 23, 59), now: now),
        '昨天',
      );
      expect(historyRelativeTime(DateTime(2026, 12, 3, 8), now: now), '12月3日');
      expect(
        historyRelativeTime(DateTime(2025, 12, 3, 8), now: now),
        '2025年12月3日',
      );
      // 跨月的昨天
      expect(
        historyRelativeTime(
          DateTime(2026, 11, 30, 20),
          now: DateTime(2026, 12, 1, 8),
        ),
        '昨天',
      );
    });

    test('preview hides protocol tags and folds into one line', () {
      expect(
        historyPreviewText('<voice>[softly, almost whispering] 晚安</voice>'),
        '[語音] 晚安',
      );
      expect(historyPreviewText('好啊<memo>小禾喜歡草莓</memo>\n\n  一起去吧'), '好啊 一起去吧');
      expect(
        historyPreviewText('<think><voice>[sighs] 私下想法</voice></think>正文'),
        '正文',
      );
    });
  });

  testWidgets('custom background colours reach the rows and delete dialog', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    final colors = AdaptiveSheetColors((
      surface: const Color(0xFF101820),
      text: Colors.white,
    ));
    var deleted = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showHistoryDrawer(
              context,
              load: (_) async => <HistoryDrawerEntry>[
                HistoryDrawerEntry(
                  id: 'w1',
                  title: '測試窗口',
                  updatedAt: DateTime(2026, 12, 1),
                ),
              ],
              colors: colors,
              emptyText: '空',
              onOpen: (_) async {},
              onNew: () async {},
              onRename: (_, _) async {},
              onToggleStar: (_) async {},
              onDelete: (_) async => deleted = true,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('測試窗口')).style?.color, colors.primary);

    await tester.longPress(find.text('測試窗口'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '刪除'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text(L.get('confirm_delete'))).style?.color,
      colors.danger,
    );
    await tester.tap(find.text(L.get('confirm_delete')));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
  });

  group('group conversation history queries', () {
    late Database db;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersionForTesting,
          onCreate: (db, version) => DatabaseHelper.createSchemaForTesting(db),
        ),
      );
      DatabaseHelper.useDatabaseForTesting(db);
      final nowIso = DateTime.now().toIso8601String();
      for (var i = 1; i <= 2; i++) {
        await db.insert('characters', <String, Object?>{
          'id': 'c$i',
          'name': '角色$i',
          'description': '設定$i',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }
    });

    tearDown(() async {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    });

    test(
      'star pins a window, search matches messages, last message is per window',
      () async {
        final group = await DatabaseGroupChatsExtension.createGroupChat(
          name: '讀書會',
          members: const [
            GroupChatMember(groupId: '', characterId: 'c1'),
            GroupChatMember(groupId: '', characterId: 'c2'),
          ],
        );
        final groupId = group.id;
        final old = DateTime(2026, 12, 1);
        for (final (id, title, at) in <(String, String, DateTime)>[
          ('w-old', '舊窗口', old),
          ('w-new', '新窗口', old.add(const Duration(days: 5))),
        ]) {
          await DatabaseGroupChatsExtension.createGroupConversation(
            GroupConversation(
              id: id,
              groupId: groupId,
              title: title,
              createdAt: at,
              updatedAt: at,
            ),
          );
        }
        for (final (conv, text) in <(String, String)>[
          ('w-old', '先說的'),
          ('w-old', '讀詩吧'),
          ('w-new', '今天看什麼'),
        ]) {
          await DatabaseGroupChatsExtension.insertGroupMessage(
            GroupMessage(
              conversationId: conv,
              groupId: groupId,
              speakerCharacterId: 'c1',
              speakerName: '小柏',
              text: text,
              isUser: false,
              createdAt: DateTime.now(),
            ),
          );
        }
        // insertGroupMessage 會刷新 updated_at；這裡只看星標是否排在最前。
        await DatabaseGroupChatsExtension.setGroupConversationStarred(
          'w-old',
          true,
        );
        final ordered = await DatabaseGroupChatsExtension.getGroupConversations(
          groupId,
        );
        expect(ordered.first.id, 'w-old');
        expect(ordered.first.isStarred, isTrue);

        final last = await DatabaseGroupChatsExtension.getLastGroupMessages(
          groupId,
        );
        expect(last['w-old']?.text, '讀詩吧');
        expect(last['w-new']?.text, '今天看什麼');

        final found =
            await DatabaseGroupChatsExtension.searchGroupConversations(
              groupId,
              '讀詩',
            );
        expect(found.map((c) => c.id), <String>['w-old']);
      },
    );
  });
}
