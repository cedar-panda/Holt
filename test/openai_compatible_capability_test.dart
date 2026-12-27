import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/openai_compatible_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  final service = OpenAICompatibleService(
    apiKey: 'test',
    baseUrl: 'https://example.com/v1',
  );

  test('ordinary HTTP 400 does not trigger capability downgrade', () {
    final result = service.debugDowngradeBodyForTesting(<String, dynamic>{
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{'role': 'developer', 'content': 'state'},
      ],
    }, '{"error":{"message":"quota exceeded"}}');

    expect(result, isNull);
  });

  test('explicit unsupported developer role downgrades once-ready body', () {
    final result = service.debugDowngradeBodyForTesting(<String, dynamic>{
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{'role': 'developer', 'content': 'state'},
        <String, dynamic>{'role': 'user', 'content': 'hello'},
      ],
    }, '{"error":{"message":"developer role is not supported"}}');

    expect(result, isNotNull);
    expect((result!['messages'] as List).first['role'], 'system');
  });

  test('explicit unsupported cache_control removes only that field', () {
    final result = service.debugDowngradeBodyForTesting(<String, dynamic>{
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{
          'role': 'system',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'text',
              'text': 'stable',
              'cache_control': <String, String>{'type': 'ephemeral'},
            },
          ],
        },
      ],
    }, '{"error":{"message":"unknown field cache_control"}}');

    expect(result, isNotNull);
    expect(result.toString(), isNot(contains('cache_control')));
    expect(result.toString(), contains('stable'));
  });

  test(
    'explicit reasoning effort is sent whether or not thinking is shown',
    () async {
      final enabled = OpenAICompatibleService(
        apiKey: 'test',
        baseUrl: 'https://example.com/v1',
        thinkingEnabled: true,
        reasoningEffort: 'high',
      );
      final automatic = OpenAICompatibleService(
        apiKey: 'test',
        baseUrl: 'https://example.com/v1',
        thinkingEnabled: true,
      );
      final disabled = OpenAICompatibleService(
        apiKey: 'test',
        baseUrl: 'https://example.com/v1',
        thinkingEnabled: false,
        reasoningEffort: 'high',
      );

      final enabledBody = await enabled.debugBuildBodyForTesting(
        messages: const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'hello'},
        ],
        model: 'relay-model',
      );
      final automaticBody = await automatic.debugBuildBodyForTesting(
        messages: const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'hello'},
        ],
        model: 'relay-model',
      );
      final disabledBody = await disabled.debugBuildBodyForTesting(
        messages: const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'hello'},
        ],
        model: 'relay-model',
      );

      expect(enabledBody['reasoning_effort'], 'high');
      expect(automaticBody, isNot(contains('reasoning_effort')));
      // 強度跟顯示分開：不顯示思考也照送選好的強度。
      expect(disabledBody['reasoning_effort'], 'high');
    },
  );

  test('any reasoning-related 400 removes reasoning_effort for one retry', () {
    final result = service.debugDowngradeBodyForTesting(<String, dynamic>{
      'reasoning_effort': 'medium',
      'messages': <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'hello'},
      ],
    }, '{"error":{"message":"reasoning configuration rejected"}}');

    expect(result, isNotNull);
    expect(result, isNot(contains('reasoning_effort')));
  });
}
