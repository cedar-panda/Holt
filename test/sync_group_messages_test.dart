import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/group_chat.dart';
import 'package:project_yanci/services/backup_service.dart';
import 'package:project_yanci/services/local_device_sync_service.dart';
import 'package:project_yanci/services/sync_diff.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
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

  test(
    'a group message only this device has is reported before replacing',
    () async {
      await LocalDeviceSyncService.markSynchronized();
      expect(
        (await LocalDeviceSyncService.status()).hasUnsyncedChanges,
        isFalse,
      );

      await DatabaseGroupChatsExtension.insertGroupMessage(
        GroupMessage(
          conversationId: 'group-window',
          groupId: 'group-1',
          text: '週末一起去看海嗎',
          isUser: true,
          createdAt: DateTime(2026, 12, 24),
        ),
      );

      expect(
        (await LocalDeviceSyncService.status()).hasUnsyncedChanges,
        isTrue,
      );
      final local = await BackupService.loadSyncComparisonData();
      final diff = compareSyncContent(
        localMessages: local.messages,
        remoteMessages: const [],
        localMemories: local.memories,
        remoteMemories: const [],
      );
      expect(diff.localUniqueMessages, 1);
      expect(diff.hasLocalOnlyContent, isTrue);
    },
  );
}
