import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/token_tracker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test('counts every request but trusts only provider-reported cost', () async {
    final tracker = TokenTracker();

    await tracker.recordRealUsage(
      provider: 'gemini',
      model: 'summary-model',
      usage: const ApiUsage(),
      requestKind: ApiRequestKind.summary,
      requestStatus: 'failure',
    );
    await tracker.recordRealUsage(
      provider: 'openrouter',
      model: 'chat-model',
      usage: const ApiUsage(promptTokens: 100, completionTokens: 50),
      requestKind: ApiRequestKind.chat,
    );
    await tracker.recordRealUsage(
      provider: 'openrouter',
      model: 'chat-model',
      usage: const ApiUsage(
        promptTokens: 30,
        completionTokens: 20,
        cacheCreation1hTokens: 12,
        reasoningTokens: 9,
        diagnostics: <String, Object?>{
          'actual_cost_usd': 0.012,
          'actual_cost_source': 'openrouter_byok_combined',
          'router_cost_usd': 0.002,
          'upstream_cost_usd': 0.01,
        },
      ),
      requestKind: ApiRequestKind.chat,
    );

    final now = DateTime.now();
    final from = now.subtract(const Duration(days: 1));
    final to = now.add(const Duration(days: 1));
    final summary = await DatabaseHelper.getUsageSummary(from, to);
    final kinds = await DatabaseHelper.getUsageByRequestKind(from, to);

    expect(summary['total_requests'], 3);
    expect(summary['total_prompt'], 130);
    expect(summary['total_completion'], 70);
    expect(summary['known_cost_requests'], 1);
    expect((summary['total_cost'] as num).toDouble(), closeTo(0.012, 0.000001));

    final rows = await db.query('usage_logs', orderBy: 'id');
    expect(rows.first['request_status'], 'failure');
    expect(rows.last['cost_source'], 'openrouter_byok_combined');
    expect(rows.last['cache_creation_1h_tokens'], 12);
    expect(rows.last['reasoning_tokens'], 9);
    expect(rows.last['router_cost_usd'], 0.002);
    expect(rows.last['upstream_cost_usd'], 0.01);

    final byKind = <String, int>{
      for (final row in kinds)
        row['request_kind'] as String: (row['requests'] as num).toInt(),
    };
    expect(byKind[ApiRequestKind.summary], 1);
    expect(byKind[ApiRequestKind.chat], 2);
  });

  test(
    'unpriced usage keeps billed requests out and splits the rest',
    () async {
      final tracker = TokenTracker();
      await tracker.recordRealUsage(
        provider: 'gemini',
        model: 'chat-model',
        usage: const ApiUsage(
          promptTokens: 100,
          completionTokens: 20,
          cacheReadTokens: 300,
        ),
      );
      await tracker.recordRealUsage(
        provider: 'gemini',
        model: 'chat-model',
        usage: const ApiUsage(
          promptTokens: 900,
          diagnostics: <String, Object?>{'actual_cost_usd': 0.01},
        ),
      );
      await tracker.recordBillableOperation(
        provider: 'openrouter',
        model: 'image-model',
        estimatedCost: 0.04,
        promptTokens: 50,
      );
      await tracker.recordBillableOperation(
        provider: 'elevenlabs',
        model: 'voice-model',
        estimatedCost: 0,
        requestKind: ApiRequestKind.tts,
      );

      final now = DateTime.now();
      final rows = {
        for (final row in await DatabaseHelper.getUnpricedUsage(
          now.subtract(const Duration(days: 1)),
          now.add(const Duration(days: 1)),
        ))
          row['model']: row,
      };
      expect(rows['chat-model']!['prompt'], 100);
      expect(rows['chat-model']!['cache_read'], 300);
      expect(rows['chat-model']!['token_requests'], 1);
      expect(rows['image-model']!['recorded_cost'], closeTo(0.04, 1e-9));
      expect(rows['image-model']!['prompt'], 0);
      expect(rows['image-model']!['token_requests'], 0);
      expect(rows['voice-model']!['untracked_requests'], 1);
    },
  );

  test(
    'estimates cache rate from provider-reported chat and call tokens',
    () async {
      final tracker = TokenTracker();
      await tracker.recordRealUsage(
        provider: 'aihubmix',
        model: 'claude-sonnet-5-5',
        usage: const ApiUsage(
          promptTokens: 100,
          cacheReadTokens: 300,
          cacheCreationTokens: 100,
        ),
        requestKind: ApiRequestKind.chat,
      );
      await tracker.recordRealUsage(
        provider: 'aihubmix',
        model: 'claude-sonnet-5-5',
        usage: const ApiUsage(promptTokens: 50, cacheReadTokens: 50),
        requestKind: ApiRequestKind.call,
      );
      await tracker.recordRealUsage(
        provider: 'aihubmix',
        model: 'summary-model',
        usage: const ApiUsage(promptTokens: 100, cacheReadTokens: 900),
        requestKind: ApiRequestKind.summary,
      );

      final now = DateTime.now();
      final summary = await DatabaseHelper.getUsageSummary(
        now.subtract(const Duration(days: 1)),
        now.add(const Duration(days: 1)),
      );

      expect(summary['cache_rate_input'], 600);
      expect(summary['cache_rate_hit'], 350);
    },
  );
}
