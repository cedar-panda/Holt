import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/chat_diagnostic_event.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/services/context_compressor.dart';
import 'package:project_yanci/services/context_summary_repair_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/chat_diagnostic_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'rp_worldbook_auto_write_v1': false,
    });
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });
  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test('legacy raw safety diagnostics quarantine source and anchor', () {
    final legacy = ChatDiagnosticEvent(
      conversationId: 'conv',
      sourceMessageId: 10,
      anchorMessageId: 11,
      category: 'invalid_request',
      rawLog: "request may violate the Claude model's safety policy",
      createdAt: DateTime(2026),
    );

    expect(legacy.isSafetyBlock, isTrue);
    expect(
      ChatDiagnosticEvent.safetyQuarantinedMessageIds(<ChatDiagnosticEvent>[
        legacy,
      ]),
      <int>{10, 11},
    );
    expect(
      ChatDiagnosticEvent.safetyQuarantinedMessageIds(<ChatDiagnosticEvent>[
        legacy,
      ], activeRetrySourceMessageId: 10),
      isEmpty,
    );
  });

  test('pending summary counts exclude quarantined messages', () async {
    await _insertConversation(db, 'conv-count');
    await _insertMessage(db, id: 1, conversationId: 'conv-count', isUser: true);
    await _insertMessage(db, id: 2, conversationId: 'conv-count', isUser: true);
    await _insertMessage(
      db,
      id: 3,
      conversationId: 'conv-count',
      isUser: false,
    );
    await _insertMessage(
      db,
      id: 4,
      conversationId: 'conv-count',
      isUser: false,
      status: 'incomplete',
    );
    await DatabaseHelper.upsertChatDiagnostic(
      ChatDiagnosticEvent(
        conversationId: 'conv-count',
        sourceMessageId: 1,
        anchorMessageId: 4,
        category: 'permission',
        rawLog: 'prompt was blocked by the upstream safety policy',
        createdAt: DateTime(2026),
      ),
    );

    expect(await ContextCompressor.pendingMessageCount('conv-count'), 2);
  });

  test('continuation paging filters before applying the turn limit', () async {
    await _insertConversation(db, 'conv-turns');
    for (var id = 1; id <= 34; id++) {
      await _insertMessage(
        db,
        id: id,
        conversationId: 'conv-turns',
        isUser: id.isOdd,
      );
      if (id >= 5) {
        await DatabaseHelper.upsertChatDiagnostic(
          ChatDiagnosticEvent(
            conversationId: 'conv-turns',
            sourceMessageId: id,
            anchorMessageId: id,
            category: 'safety',
            rawLog: 'finish_reason: content_filter',
            createdAt: DateTime(2026),
          ),
        );
      }
    }

    final turns = await DatabaseHelper.getTurnsBeforeMessage(
      'conv-turns',
      100,
      turnCount: 2,
    );
    expect(turns.map((message) => message.id), <int>[1, 2, 3, 4]);
  });

  test(
    'quarantine invalidates sourced summaries and clears matching pins',
    () async {
      await _insertConversation(db, 'conv-source');
      await _insertConversation(db, 'conv-pinned', pinnedSummary: 'poisoned');
      for (var id = 1; id <= 4; id++) {
        await _insertMessage(
          db,
          id: id,
          conversationId: 'conv-source',
          isUser: id.isOdd,
        );
      }
      final summaryId =
          await DatabaseHelper.insertContextSummaryAndAdvanceCursor(
            characterId: 'char-a',
            content: 'poisoned',
            tokenCount: 8,
            conversationId: 'conv-source',
            cursorMessageId: 4,
            contextMode: ContextMode.daily,
          );
      await DatabaseHelper.upsertChatDiagnostic(
        ChatDiagnosticEvent(
          conversationId: 'conv-source',
          sourceMessageId: 1,
          anchorMessageId: 1,
          category: 'safety',
          rawLog: 'content_filter',
          createdAt: DateTime(2026),
        ),
      );

      await DatabaseHelper.invalidateSummariesForSafetyQuarantine(
        'conv-source',
        <int>[1],
      );

      final summary = (await db.query(
        'context_summaries',
        where: 'id = ?',
        whereArgs: <Object?>[summaryId],
      )).single;
      expect(summary['revision_status'], 'invalidated');
      expect(summary['invalidation_reason'], 'safety_quarantine');
      expect(
        (await db.query(
          'conversations',
          where: 'id = ?',
          whereArgs: <Object?>['conv-pinned'],
        )).single['pinned_static_summary'],
        isNull,
      );

      final repairSources = <int>[];
      await ContextSummaryRepairService.processPendingForConversation(
        'conv-source',
        runner: (job, sourceMessages) async {
          repairSources.addAll(sourceMessages.map((message) => message.id!));
          return 1;
        },
      );
      expect(repairSources, <int>[2, 3, 4]);
    },
  );

  testWidgets('old safety card hides in-place retry', (tester) async {
    await L.setLocale('en');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatDiagnosticCard(
            event: ChatDiagnosticEvent(
              conversationId: 'conv',
              sourceMessageId: 1,
              anchorMessageId: 1,
              category: 'safety',
              rawLog: 'content_filter',
              createdAt: DateTime(2026),
            ),
            onRetry: null,
          ),
        ),
      ),
    );

    expect(find.text('Skipped in later turns'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });
}

Future<void> _insertConversation(
  Database db,
  String id, {
  String? pinnedSummary,
}) {
  const now = '2026-12-03T10:00:00.000';
  return db.insert('conversations', <String, Object?>{
    'id': id,
    'character_id': 'char-a',
    'context_mode': 'daily',
    'continuity_id': 'main',
    'pinned_static_summary': pinnedSummary,
    'created_at': now,
    'updated_at': now,
  });
}

Future<void> _insertMessage(
  Database db, {
  required int id,
  required String conversationId,
  required bool isUser,
  String status = '',
}) {
  return db.insert('messages', <String, Object?>{
    'id': id,
    'conversation_id': conversationId,
    'character_id': 'char-a',
    'text': 'message $id',
    'is_user': isUser ? 1 : 0,
    'status': status,
    'created_at': '2026-12-03T10:${id.toString().padLeft(2, '0')}:00.000',
  });
}
