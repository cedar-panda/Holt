import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/aihubmix_service.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/openai_compatible_service.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/token_estimator.dart';
import 'package:project_yanci/services/vertex_claude_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'AIHubMix Claude uses one cached system message with a live tail',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      final service = AihubMixService(apiKey: 'sk-aihubmix-test');

      final body = await service.debugBuildBodyForTesting(
        messages: <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'previous question'},
          <String, String>{'role': 'assistant', 'content': 'previous reply'},
          <String, String>{'role': 'user', 'content': 'latest question'},
        ],
        model: 'claude-sonnet-5-5',
        structuredPrompt: StructuredPrompt(
          staticPart: 'static',
          profilePart: 'profile',
          windowPart: 'window',
          controlPart: 'control',
          liveStatePart: 'LIVE_STATE_SENTINEL',
        ),
      );

      expect(_containsKey(body, 'cache_control'), isTrue);
      expect(body, isNot(contains('max_tokens')));
      expect(body, isNot(contains('prompt_cache_key')));
      final messages = body['messages'] as List<dynamic>;
      expect(
        messages.where((message) => message['role'] == 'system'),
        hasLength(1),
      );
      final systemBlocks = messages.first['content'] as List<dynamic>;
      expect(systemBlocks.take(3).map((block) => block['text']), <String>[
        'static',
        'profile',
        'window',
      ]);
      expect('${systemBlocks[3]['text']}', contains('control'));
      expect(systemBlocks[4]['text'], 'LIVE_STATE_SENTINEL');
      expect(systemBlocks[3]['cache_control'], <String, String>{
        'type': 'ephemeral',
        'ttl': '1h',
      });
      expect(systemBlocks.last, isNot(contains('cache_control')));
    },
  );

  test('AIHubMix Claude preserves history roles as content blocks', () async {
    await MemorySettings.saveEnablePromptCaching(true);
    final body = await AihubMixService(apiKey: 'sk-aihubmix-test')
        .debugBuildBodyForTesting(
          messages: <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'first'},
            <String, String>{'role': 'user', 'content': 'second'},
            <String, String>{'role': 'assistant', 'content': 'reply'},
            <String, String>{'role': 'user', 'content': 'latest'},
          ],
          model: 'claude-sonnet-5-5',
          structuredPrompt: StructuredPrompt(staticPart: 'stable'),
        );

    final messages = body['messages'] as List<dynamic>;
    final history = messages.skip(1).toList(growable: false);
    expect(history.map((message) => message['role']), <String>[
      'user',
      'user',
      'assistant',
      'user',
    ]);
    expect(history.map((message) => _text(message['content'])), <String>[
      'first',
      'second',
      'reply',
      'latest',
    ]);
  });

  test(
    'AIHubMix does not put Claude cache markers on other families',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      final body = await AihubMixService(apiKey: 'sk-aihubmix-test')
          .debugBuildBodyForTesting(
            messages: <Map<String, String>>[
              <String, String>{'role': 'user', 'content': 'hello'},
            ],
            model: 'gemini-3.1-pro',
            structuredPrompt: StructuredPrompt(staticPart: 'stable'),
          );

      expect(_containsKey(body, 'cache_control'), isFalse);
      expect(body, isNot(contains('prompt_cache_key')));
    },
  );

  test('AIHubMix cache switch off omits explicit controls', () async {
    await MemorySettings.saveEnablePromptCaching(false);
    CacheSession.conversationId = 'window-off';
    final service = AihubMixService(apiKey: 'sk-aihubmix-test');
    final claude = await service.debugBuildBodyForTesting(
      messages: <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'hello'},
      ],
      model: 'claude-sonnet-4-6',
      structuredPrompt: StructuredPrompt(
        staticPart: 'stable',
        liveStatePart: 'LIVE_STATE_WITHOUT_CACHE',
      ),
    );
    final gpt = await service.debugBuildBodyForTesting(
      messages: <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'hello'},
      ],
      model: 'gpt-5.6-sol',
      structuredPrompt: StructuredPrompt(staticPart: 'stable'),
    );

    expect(_containsKey(claude, 'cache_control'), isFalse);
    final claudeMessages = claude['messages'] as List<dynamic>;
    final liveState = claudeMessages.singleWhere(
      (message) =>
          _text(message['content']).contains('LIVE_STATE_WITHOUT_CACHE'),
    );
    expect(liveState['role'], 'system');
    expect(gpt, isNot(contains('prompt_cache_key')));
  });

  test('AIHubMix retries only the exact Claude safety termination', () {
    final service = AihubMixService(apiKey: 'sk-aihubmix-test');

    expect(
      service.debugShouldRetryWithoutLiveStateForTesting(
        'claude-opus-4-6',
        "This request may violate the Claude model's safety policy and has "
            'been terminated early.',
      ),
      isTrue,
    );
    expect(
      service.debugShouldRetryWithoutLiveStateForTesting(
        'claude-opus-4-6',
        'messages: roles must alternate',
      ),
      isFalse,
    );
    expect(
      service.debugShouldRetryWithoutLiveStateForTesting(
        'gemini-3.1-pro',
        "This request may violate the Claude model's safety policy and has "
            'been terminated early.',
      ),
      isFalse,
    );
  });

  test('AIHubMix permits the exact Claude live-state retry on 403 only', () {
    final service = AihubMixService(apiKey: 'sk-aihubmix-test');
    final prompt = StructuredPrompt(
      staticPart: 'stable',
      liveStatePart: 'request-only state',
    );
    const safety =
        "This request may violate the Claude model's safety policy and has "
        'been terminated early.';

    expect(
      service.debugShouldRetryFailureWithoutLiveStateForTesting(
        statusCode: 403,
        model: 'claude-opus-4-6',
        errorBody: safety,
        structuredPrompt: prompt,
      ),
      isTrue,
    );
    expect(
      service.debugShouldRetryFailureWithoutLiveStateForTesting(
        statusCode: 403,
        model: 'claude-opus-4-6',
        errorBody: 'permission denied',
        structuredPrompt: prompt,
      ),
      isFalse,
    );
    expect(
      service.debugShouldRetryFailureWithoutLiveStateForTesting(
        statusCode: 500,
        model: 'claude-opus-4-6',
        errorBody: safety,
        structuredPrompt: prompt,
      ),
      isFalse,
    );
  });

  test(
    'AIHubMix Claude AWS 400 safety retry strips cache_control and live state',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      final service = AihubMixService(apiKey: 'sk-aihubmix-test');
      final messages = <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'earlier question'},
        <String, String>{'role': 'assistant', 'content': 'earlier reply'},
        <String, String>{'role': 'user', 'content': 'benign edited prompt'},
      ];
      final prompt = StructuredPrompt(
        staticPart: 'stable character',
        liveStatePart: 'LIVE_STATE_SENTINEL',
      );
      final initialBody = await service.debugBuildBodyForTesting(
        messages: messages,
        model: 'claude-sonnet-4-6',
        structuredPrompt: prompt,
      );
      expect(_containsKey(initialBody, 'cache_control'), isTrue);

      final retryBody = await service.debugRetryBodyForFailureForTesting(
        statusCode: 400,
        body: initialBody,
        errorBody:
            '{"error":{"message":"Output blocked by content filtering policy"}}',
        messages: messages,
        model: 'claude-sonnet-4-6',
        structuredPrompt: prompt,
      );

      expect(retryBody, isNotNull);
      expect(_containsKey(retryBody, 'cache_control'), isFalse);
      final retryMessages = retryBody!['messages'] as List<dynamic>;
      expect(
        _text(retryMessages.first['content']),
        contains('stable character'),
      );
      expect(
        _text(retryMessages.first['content']),
        isNot(contains('LIVE_STATE_SENTINEL')),
      );
      expect(_text(retryMessages.last['content']), 'benign edited prompt');
    },
  );

  test(
    'AIHubMix Claude AWS 400 safety retry still drops cache_control when live state is empty',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      final service = AihubMixService(apiKey: 'sk-aihubmix-test');
      final messages = <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'benign edited prompt'},
      ];
      final prompt = StructuredPrompt(staticPart: 'stable character');
      final initialBody = await service.debugBuildBodyForTesting(
        messages: messages,
        model: 'claude-opus-4-6',
        structuredPrompt: prompt,
      );
      expect(_containsKey(initialBody, 'cache_control'), isTrue);

      final retryBody = await service.debugRetryBodyForFailureForTesting(
        statusCode: 400,
        body: initialBody,
        errorBody:
            '{"error":{"message":"Output blocked by content filtering policy"}}',
        messages: messages,
        model: 'claude-opus-4-6',
        structuredPrompt: prompt,
      );

      expect(retryBody, isNotNull);
      expect(_containsKey(retryBody, 'cache_control'), isFalse);
    },
  );

  test('AIHubMix publishes the documented Claude cache threshold', () {
    final info = TokenEstimator.cacheThresholdInfoForModel(
      provider: 'aihubmix',
      model: 'claude-opus-4-6',
    );

    expect(info.kind, CacheThresholdKind.fixed);
    expect(info.minimumTokens, 4096);
    expect(
      TokenEstimator.isClaudePromptCacheModel(
        provider: 'aihubmix',
        model: 'claude-sonnet-4-6',
      ),
      isTrue,
    );
    expect(
      TokenEstimator.supportsCloseWindowKeepAlive(
        provider: 'aihubmix',
        model: 'claude-opus-4-6',
      ),
      isTrue,
    );
    expect(
      TokenEstimator.supportsCloseWindowKeepAlive(
        provider: 'aihubmix',
        model: 'claude-sonnet-4-6',
      ),
      isTrue,
    );
  });

  test('AIHubMix GPT 5.6 cache key is stable per window and channel', () async {
    await MemorySettings.saveEnablePromptCaching(true);
    CacheSession.conversationId = 'window-a';
    final service = AihubMixService(apiKey: 'sk-aihubmix-test');

    Future<Map<String, dynamic>> build(String live, String channel) {
      return service.debugBuildBodyForTesting(
        messages: <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'hello'},
        ],
        model: 'gpt-5.6-sol',
        structuredPrompt: StructuredPrompt(
          staticPart: 'stable prefix',
          liveStatePart: live,
          cacheChannel: channel,
        ),
      );
    }

    final first = await build('time 10:00', 'text');
    final second = await build('time 10:01', 'text');
    final call = await build('time 10:01', 'call');

    expect(first['prompt_cache_key'], startsWith('holt-aihubmix-'));
    expect(second['prompt_cache_key'], first['prompt_cache_key']);
    expect(call['prompt_cache_key'], isNot(first['prompt_cache_key']));
    expect('${first['prompt_cache_key']}', isNot(contains('window-a')));
  });

  test('AIHubMix cache usage reads gateway cache write counters', () {
    final stats = OpenAICompatibleService.debugExtractUsageForTesting(
      <String, dynamic>{
        'usage': <String, dynamic>{
          'prompt_tokens': 120,
          'completion_tokens': 8,
          'prompt_tokens_details': <String, dynamic>{
            'cached_tokens': 80,
            'cache_write_tokens': 32,
          },
        },
      },
    );

    expect(stats?['cache_read'], 80);
    expect(stats?['cache_creation'], 32);
    final usage = ApiUsage.fromStats(
      stats!,
      promptIncludesCache: stats['prompt_includes_cache'] == 1,
    );
    expect(usage.promptTokens, 8);
    expect(usage.cacheReadTokens, 80);
    expect(usage.cacheCreationTokens, 32);
  });

  test('AIHubMix streamed requests ask the gateway to return usage', () async {
    final body = await AihubMixService(apiKey: 'sk-aihubmix-test')
        .debugBuildBodyForTesting(
          messages: <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'hello'},
          ],
          model: 'gemini-3.1-pro',
          stream: true,
        );

    expect(body['stream_options'], <String, bool>{'include_usage': true});
  });

  test(
    'AIHubMix marks eligible Claude zero-zero cache usage as unconfirmed',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      late Map<String, dynamic> requestBody;
      final service = OpenAICompatibleService(
        apiKey: 'sk-aihubmix-test',
        baseUrl: AihubMixService.apiBaseUrl,
        providerId: 'aihubmix',
        providerLabel: 'AIHubMix',
        httpClient: MockClient((request) async {
          requestBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            'data: {"choices":[{"delta":{"content":"OK"},"finish_reason":"stop"}]}\n\n'
            'data: {"usage":{"prompt_tokens":5000,"completion_tokens":1}}\n\n'
            'data: [DONE]\n\n',
            200,
          );
        }),
      );
      var usage = const ApiUsage();

      final chunks = await service
          .sendMessageStream(
            messages: const <Map<String, String>>[
              <String, String>{'role': 'user', 'content': 'hello'},
            ],
            model: 'claude-opus-4-6',
            structuredPrompt: StructuredPrompt(staticPart: 'stable'),
            onUsage: (value) => usage = value,
          )
          .toList();

      expect(chunks.join(), 'OK');
      expect(_containsKey(requestBody, 'cache_control'), isTrue);
      expect(usage.diagnostics['cache_marker_sent'], isTrue);
      expect(usage.diagnostics['cache_usage_unconfirmed'], isTrue);
      expect(usage.diagnostics['cache_bypassed_for_retry'], isFalse);
    },
  );

  test('AIHubMix reads Claude gateway cache creation and hit counters', () {
    final created = OpenAICompatibleService.debugExtractUsageForTesting(
      <String, dynamic>{
        'usage': <String, dynamic>{
          'prompt_tokens': 22,
          'completion_tokens': 8,
          'claude_cache_tokens_details': <String, dynamic>{
            'cache_creation_input_tokens': 6266,
            'cache_read_input_tokens': 0,
            'cache_write_5_minutes_input_tokens': 0,
            'cache_write_1_hour_input_tokens': 6266,
          },
        },
      },
    );
    final hit = OpenAICompatibleService.debugExtractUsageForTesting(
      <String, dynamic>{
        'usage': <String, dynamic>{
          'prompt_tokens': 22,
          'completion_tokens': 8,
          'claude_cache_tokens_details': <String, dynamic>{
            'cache_creation_input_tokens': 0,
            'cache_read_input_tokens': 6266,
          },
        },
      },
    );

    expect(created?['cache_creation'], 6266);
    expect(created?['cache_write_1h'], 6266);
    expect(hit?['cache_read'], 6266);
  });

  test(
    'AIHubMix discovers models with its own key and fixed endpoint',
    () async {
      final visited = <String>[];
      final models = await AihubMixService.fetchModels(
        'sk-aihubmix-test',
        client: MockClient((request) async {
          visited.add(request.url.toString());
          expect(request.url.toString(), AihubMixService.modelsUrl);
          expect(request.headers['Authorization'], 'Bearer sk-aihubmix-test');
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, String>{'id': 'claude-sonnet-4-6'},
              ],
            }),
            200,
          );
        }),
      );

      expect(visited, <String>[AihubMixService.modelsUrl]);
      expect(models.single.id, 'claude-sonnet-4-6');
    },
  );

  test(
    'AIHubMix preserves image output metadata from model discovery',
    () async {
      final models = await AihubMixService.fetchModels(
        'sk-aihubmix-test',
        client: MockClient((_) async {
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, Object>{
                  'id': 'gpt-image-2.6-flare',
                  'name': 'GPT Image 2.6 Flare',
                  'output_modalities': <String>['image'],
                  'supported_parameters': <String>['quality'],
                },
              ],
            }),
            200,
          );
        }),
      );

      expect(models.single.supportsImageOutput, isTrue);
      expect(models.single.outputModalities, <String>['image']);
    },
  );
  test(
    'AIHubMix Claude native gateway follows the documented Messages API',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      late http.Request sent;
      final service = VertexClaudeService.anthropicGateway(
        apiKey: 'sk-aihubmix-test',
        baseUrl: AihubMixService.anthropicBaseUrl,
        modelId: 'claude-opus-4-6',
        providerId: 'aihubmix',
        httpClient: MockClient((request) async {
          sent = request;
          return http.Response(
            'data: {"type":"message_start","message":{"usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}\n\n'
            'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"OK"}}\n\n',
            200,
          );
        }),
      );
      var usage = const ApiUsage();

      final chunks = await service
          .sendMessageStream(
            messages: const <Map<String, String>>[
              <String, String>{'role': 'user', 'content': 'hello'},
            ],
            model: 'claude-opus-4-6',
            structuredPrompt: StructuredPrompt(staticPart: 'stable'),
            onUsage: (value) => usage = value,
          )
          .toList();

      expect(chunks.join(), 'OK');
      // 送了標記、達標、卻回 0／0：要標成無法確認，不能靜默。
      expect(usage.diagnostics['cache_marker_sent'], isTrue);
      expect(usage.diagnostics['cache_usage_unconfirmed'], isTrue);
      expect(sent.url.toString(), 'https://aihubmix.com/v1/messages');
      expect(sent.headers['x-api-key'], 'sk-aihubmix-test');
      expect(sent.headers['anthropic-version'], '2023-06-01');
      expect(sent.headers.containsKey('Authorization'), isFalse);
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['model'], 'claude-opus-4-6');
      expect(body.containsKey('anthropic_version'), isFalse);
      expect(_containsKey(body['system'], 'cache_control'), isTrue);
      expect(
        ((body['system'] as List<dynamic>).last
            as Map<String, dynamic>)['cache_control'],
        <String, String>{'type': 'ephemeral', 'ttl': '1h'},
      );
    },
  );

  test(
    'AIHubMix native Claude rewrites blocked think tags at the gateway',
    () async {
      await MemorySettings.saveEnablePromptCaching(true);
      final gateway = VertexClaudeService.anthropicGateway(
        apiKey: 'sk-aihubmix-test',
        baseUrl: AihubMixService.anthropicBaseUrl,
        modelId: 'claude-opus-4-6',
        providerId: 'aihubmix',
      );
      final gatewayBody = await gateway.debugBuildBodyForTesting(
        messages: const <Map<String, String>>[
          <String, String>{
            'role': 'assistant',
            'content': '<think>old thought</think>old reply',
          },
          <String, String>{'role': 'user', 'content': 'continue'},
        ],
        structuredPrompt: StructuredPrompt(
          staticPart:
              'Use <think>thought</think>; keep <thinking>, '
              '<inner_voice>, and rethink unchanged.',
          liveStatePart: 'Do not emit <think> or </think>.',
        ),
        stream: true,
      );

      final gatewayJson = jsonEncode(gatewayBody);
      expect(gatewayJson, isNot(contains('<think>')));
      expect(gatewayJson, isNot(contains('</think>')));
      expect(gatewayJson, contains('<inner>thought</inner>'));
      expect(gatewayJson, contains('<inner>old thought</inner>'));
      expect(gatewayJson, contains('<thinking>'));
      expect(gatewayJson, contains('<inner_voice>'));
      expect(gatewayJson, contains('rethink unchanged'));

      final vertexBody =
          await VertexClaudeService(
            serviceAccountJson: '{}',
            modelId: 'claude-opus-4-6',
          ).debugBuildBodyForTesting(
            messages: const <Map<String, String>>[
              <String, String>{
                'role': 'assistant',
                'content': '<think>keep on Vertex</think>',
              },
            ],
            structuredPrompt: StructuredPrompt(
              staticPart: 'Keep <think>Vertex tags</think>.',
            ),
          );
      expect(jsonEncode(vertexBody), contains('<think>Vertex tags</think>'));
    },
  );

  test('AIHubMix native Claude restores split inner response tags', () async {
    final service = VertexClaudeService.anthropicGateway(
      apiKey: 'sk-aihubmix-test',
      baseUrl: AihubMixService.anthropicBaseUrl,
      modelId: 'claude-opus-4-6',
      providerId: 'aihubmix',
      httpClient: MockClient((_) async {
        return http.Response(
          'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"<in"}}\n\n'
          'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ner>quiet</in"}}\n\n'
          'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ner>reply"}}\n\n'
          'data: {"type":"content_block_stop"}\n\n',
          200,
        );
      }),
    );

    final chunks = await service
        .sendMessageStream(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'hello'},
          ],
          model: 'claude-opus-4-6',
        )
        .toList();

    expect(chunks.join(), '<think>quiet</think>reply');
  });

  test('AIHubMix Opus native gateway requests the one-hour cache', () async {
    await MemorySettings.saveEnablePromptCaching(true);
    late Map<String, dynamic> requestBody;
    final service = VertexClaudeService.anthropicGateway(
      apiKey: 'sk-aihubmix-test',
      baseUrl: AihubMixService.anthropicBaseUrl,
      modelId: 'claude-opus-4-6',
      providerId: 'aihubmix',
      httpClient: MockClient((request) async {
        requestBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          'data: {"type":"message_start","message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":5000,"cache_read_input_tokens":0}}}\n\n'
          'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"OK"}}\n\n',
          200,
        );
      }),
    );
    var usage = const ApiUsage();
    await service
        .sendMessageStream(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'hello'},
          ],
          model: 'claude-opus-4-6',
          structuredPrompt: StructuredPrompt(staticPart: 'stable'),
          onUsage: (value) => usage = value,
        )
        .toList();

    expect(usage.cacheCreationTokens, 5000);
    expect(usage.cacheCreation1hTokens, 0);
    expect(usage.diagnostics['cache_usage_unconfirmed'], isFalse);
    expect(
      ((requestBody['system'] as List<dynamic>).last
          as Map<String, dynamic>)['cache_control'],
      <String, String>{'type': 'ephemeral', 'ttl': '1h'},
    );
  });

  for (final statusCode in <int>[400, 403]) {
    test(
      'AIHubMix native Claude $statusCode safety retries once without cache',
      () async {
        await MemorySettings.saveEnablePromptCaching(true);
        final requests = <Map<String, dynamic>>[];
        var calls = 0;
        final service = VertexClaudeService.anthropicGateway(
          apiKey: 'sk-aihubmix-test',
          baseUrl: AihubMixService.anthropicBaseUrl,
          modelId: 'claude-opus-4-6',
          providerId: 'aihubmix',
          httpClient: MockClient((request) async {
            requests.add(jsonDecode(request.body) as Map<String, dynamic>);
            calls++;
            if (calls == 1) {
              return http.Response(
                '{"error":{"message":"This request may violate the Claude model safety policy and has been terminated early."}}',
                statusCode,
              );
            }
            return http.Response(
              'data: {"type":"message_start","message":{"usage":{"input_tokens":5000,"output_tokens":1}}}\n\n'
              'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"OK"}}\n\n',
              200,
            );
          }),
        );
        var usage = const ApiUsage();

        final chunks = await service
            .sendMessageStream(
              messages: const <Map<String, String>>[
                <String, String>{'role': 'user', 'content': 'hello'},
              ],
              model: 'claude-opus-4-6',
              structuredPrompt: StructuredPrompt(
                staticPart: 'stable',
                liveStatePart: 'same request-only state',
              ),
              onUsage: (value) => usage = value,
            )
            .toList();

        expect(chunks.join(), 'OK');
        expect(requests, hasLength(2));
        expect(_containsKey(requests.first, 'cache_control'), isTrue);
        expect(_containsKey(requests.last, 'cache_control'), isFalse);
        expect(_text(requests.first['system']), _text(requests.last['system']));
        expect(requests.first['messages'], requests.last['messages']);
        expect(usage.diagnostics['cache_bypassed_for_retry'], isTrue);
        expect(usage.diagnostics['cache_marker_sent'], isFalse);
      },
    );
  }
}

bool _containsKey(Object? value, String key) {
  if (value is Map) {
    if (value.containsKey(key)) return true;
    return value.values.any((child) => _containsKey(child, key));
  }
  if (value is Iterable) {
    return value.any((child) => _containsKey(child, key));
  }
  return false;
}

String _text(Object? content) {
  if (content is String) return content;
  if (content is List) {
    return content
        .whereType<Map>()
        .map((block) => '${block['text'] ?? ''}')
        .join();
  }
  return '';
}
