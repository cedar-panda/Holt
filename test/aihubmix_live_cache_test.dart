import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/aihubmix_service.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final apiKey = Platform.environment['AIHUBMIX_API_KEY']?.trim() ?? '';
  final model =
      Platform.environment['AIHUBMIX_CACHE_MODEL']?.trim().isNotEmpty == true
      ? Platform.environment['AIHUBMIX_CACHE_MODEL']!.trim()
      : 'claude-opus-4-6';

  test(
    'AIHubMix live ordinary Claude request returns and reports usage',
    () async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await MemorySettings.saveEnablePromptCaching(true);
      CacheSession.conversationId = 'aihubmix-live-cache-probe';
      final service = AihubMixService(apiKey: apiKey);
      final stablePrefix = List<String>.filled(4800, 'cache').join(' ');

      Future<ApiUsage> request(String liveState) async {
        var usage = const ApiUsage();
        final reply = await service.sendMessage(
          messages: <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'Reply with OK only.'},
          ],
          model: model,
          structuredPrompt: StructuredPrompt(
            staticPart: 'Stable cache verification context. $stablePrefix',
            controlPart: 'Answer the latest user request exactly.',
            liveStatePart: liveState,
          ),
          onUsage: (value) => usage = value,
        );
        expect(reply.trim(), isNotEmpty);
        return usage;
      }

      final created = await request('Probe turn one.');
      final hit = await request('Probe turn two.');

      // ignore: avoid_print
      print(
        'AIHubMix usage reported: created=${created.cacheCreationTokens}, '
        'read=${hit.cacheReadTokens}',
      );
      // 0／0 也算過的話就是假綠燈：第一次要建立（或已在別處建立過而直接命中），
      // 第二次一定要讀到。
      expect(
        created.cacheCreationTokens + created.cacheReadTokens,
        greaterThan(0),
        reason: 'first request reported no cache counters',
      );
      expect(hit.cacheReadTokens, greaterThan(0));
      expect(hit.diagnostics['cache_usage_unconfirmed'], isNot(true));
    },
    skip: apiKey.isEmpty
        ? 'Set AIHUBMIX_API_KEY for paid live testing.'
        : false,
  );
}
