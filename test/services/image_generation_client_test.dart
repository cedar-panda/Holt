import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:project_yanci/services/image_generation/image_generation_client.dart';
import 'package:project_yanci/services/image_generation/image_generation_provider.dart';

void main() {
  final png = <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  final pngBase64 = base64Encode(png);

  test(
    'OpenRouter uses the dedicated Images API and parses b64_json',
    () async {
      late Map<String, dynamic> body;
      final client = ImageGenerationClient(
        client: MockClient((request) async {
          expect(request.url.toString(), 'https://openrouter.ai/api/v1/images');
          expect(request.headers['Authorization'], 'Bearer or-key');
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, String>{'b64_json': pngBase64},
              ],
            }),
            200,
          );
        }),
      );

      final image = await client.generate(
        config: const ImageGenerationConfig(
          provider: ImageGenerationProvider.openRouter,
          model: 'vendor/image-model',
          apiKey: 'or-key',
        ),
        prompt: 'portrait',
      );

      expect(body, containsPair('model', 'vendor/image-model'));
      expect(body, containsPair('prompt', 'portrait'));
      expect(image.bytes, png);
      expect(image.mimeType, 'image/png');
    },
  );

  test('AIHubMix Gemini image models parse multi_mod_content', () async {
    late Map<String, dynamic> body;
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer sk-aihubmix-test');
        expect(
          request.url.toString(),
          'https://aihubmix.com/v1/chat/completions',
        );
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(<String, Object>{
            'choices': <Object>[
              <String, Object>{
                'message': <String, Object>{
                  'role': 'assistant',
                  'content': '',
                  'multi_mod_content': <Object>[
                    <String, Object>{
                      'inline_data': <String, String>{
                        'mime_type': 'image/png',
                        'data': pngBase64,
                      },
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    final image = await client.generate(
      config: const ImageGenerationConfig(
        provider: ImageGenerationProvider.aihubMix,
        model: 'gemini-3.1-flash-image',
        apiKey: 'sk-aihubmix-test',
      ),
      prompt: 'aurora over a quiet lake',
    );

    expect(body['model'], 'gemini-3.1-flash-image');
    expect(body['modalities'], <String>['image', 'text']);
    expect(
      (body['messages'] as List).single['content'],
      'aurora over a quiet lake',
    );
    expect(body['stream'], isFalse);
    expect(image.bytes, png);
  });

  test('AIHubMix non-Gemini image models use Images API', () async {
    var calls = 0;
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        calls++;
        if (calls == 1) {
          expect(
            request.url.toString(),
            'https://aihubmix.com/v1/images/generations',
          );
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, String>{
                  'url': 'https://cdn.aihubmix.com/generated/result.png',
                },
              ],
            }),
            200,
          );
        }
        expect(request.headers['Authorization'], 'Bearer sk-aihubmix-test');
        return http.Response.bytes(
          png,
          200,
          headers: <String, String>{'content-type': 'image/png'},
        );
      }),
    );

    final image = await client.generate(
      config: const ImageGenerationConfig(
        provider: ImageGenerationProvider.aihubMix,
        model: 'gpt-image-2',
        apiKey: 'sk-aihubmix-test',
      ),
      prompt: 'poster',
    );

    expect(image.bytes, png);
    expect(calls, 2);
  });

  test(
    'AIHubMix routes GPT Image 2.6 through the current image endpoint',
    () async {
      var calls = 0;
      final client = ImageGenerationClient(
        client: MockClient((request) async {
          calls++;
          if (calls == 1) {
            expect(
              request.url.toString(),
              'https://aihubmix.com/ai/v1/images/generations',
            );
            return http.Response(
              jsonEncode(<String, Object>{
                'data': <Object>[
                  <String, String>{
                    'url': 'https://cdn.aihubmix.com/generated/result.png',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response.bytes(
            png,
            200,
            headers: <String, String>{'content-type': 'image/png'},
          );
        }),
      );

      final image = await client.generate(
        config: const ImageGenerationConfig(
          provider: ImageGenerationProvider.aihubMix,
          model: 'gpt-image-2.6-flare',
          apiKey: 'sk-aihubmix-test',
        ),
        prompt: 'poster',
      );

      expect(image.bytes, png);
    },
  );

  test(
    'AIHubMix image picker excludes chat models but keeps ChatGPT image models',
    () async {
      final client = ImageGenerationClient(
        client: MockClient((request) async {
          expect(request.url.toString(), 'https://aihubmix.com/v1/models');
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, String>{
                  'id': 'claude-opus-4-6',
                  'name': 'Claude Opus 4.6',
                },
                <String, String>{
                  'id': 'chatgpt-image-latest',
                  'name': 'ChatGPT Image',
                },
                <String, String>{'id': 'gpt-chat-latest', 'name': 'GPT Chat'},
              ],
            }),
            200,
          );
        }),
      );

      final models = await client.fetchModels(
        const ImageGenerationConfig(
          provider: ImageGenerationProvider.aihubMix,
          model: 'gemini-3.1-flash-image',
          apiKey: 'sk-aihubmix-test',
        ),
      );

      expect(models.map((model) => model.id), contains('chatgpt-image-latest'));
      expect(
        models.map((model) => model.id),
        isNot(contains('claude-opus-4-6')),
      );
      expect(
        models.map((model) => model.id),
        isNot(contains('gpt-chat-latest')),
      );
    },
  );

  test('AIHubMix preserves synchronous gateway failure details', () async {
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        expect(
          request.url.toString(),
          'https://aihubmix.com/v1/chat/completions',
        );
        return http.Response(
          jsonEncode(<String, Object>{
            'error': <String, String>{
              'code': 'no_compatible_channel',
              'message': 'No compatible upstream is available',
            },
          }),
          503,
        );
      }),
    );

    await expectLater(
      client.generate(
        config: const ImageGenerationConfig(
          provider: ImageGenerationProvider.aihubMix,
          model: 'gemini-3.1-flash-image',
          apiKey: 'sk-aihubmix-test',
        ),
        prompt: 'aurora',
      ),
      throwsA(
        predicate<Object>(
          (error) => '$error'.contains('No compatible upstream is available'),
        ),
      ),
    );
  });

  test('Gemini requests IMAGE modality and parses inlineData', () async {
    late Map<String, dynamic> body;
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        expect(
          request.url.toString(),
          'https://generativelanguage.googleapis.com/v1/models/'
          'gemini-3.1-flash-image:generateContent',
        );
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(<String, Object>{
            'candidates': <Object>[
              <String, Object>{
                'content': <String, Object>{
                  'parts': <Object>[
                    <String, Object>{
                      'inlineData': <String, String>{
                        'mimeType': 'image/png',
                        'data': pngBase64,
                      },
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    final image = await client.generate(
      config: const ImageGenerationConfig(
        provider: ImageGenerationProvider.gemini,
        model: 'gemini-3.1-flash-image',
        apiKey: 'gemini-key',
      ),
      prompt: 'landscape',
    );

    expect((body['generationConfig'] as Map)['responseModalities'], <String>[
      'IMAGE',
    ]);
    expect(image.bytes, png);
  });

  test('Gemini normalizes Nano Banana aliases and models prefixes', () async {
    final requestedModels = <String>[];
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        requestedModels.add(request.url.pathSegments[2]);
        return http.Response(
          jsonEncode(<String, Object>{
            'candidates': <Object>[
              <String, Object>{
                'content': <String, Object>{
                  'parts': <Object>[
                    <String, Object>{
                      'inlineData': <String, String>{
                        'mimeType': 'image/png',
                        'data': pngBase64,
                      },
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    for (final model in const <String>[
      'Nano Banana 2',
      'models/gemini-3.1-flash-image',
    ]) {
      await client.generate(
        config: ImageGenerationConfig(
          provider: ImageGenerationProvider.gemini,
          model: model,
          apiKey: 'gemini-key',
        ),
        prompt: 'landscape',
      );
    }

    expect(requestedModels, <String>[
      'gemini-3.1-flash-image:generateContent',
      'gemini-3.1-flash-image:generateContent',
    ]);
    expect(
      ImageGenerationClient.looksLikeImageModel('gemini-nano-banana-2.1'),
      isTrue,
    );
  });

  test('Gemini preserves quota errors from the provider', () async {
    final client = ImageGenerationClient(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode(<String, Object>{
            'error': <String, Object>{
              'code': 429,
              'status': 'RESOURCE_EXHAUSTED',
              'message': 'free_tier quota limit is 0; billing is required',
            },
          }),
          429,
        ),
      ),
    );

    await expectLater(
      client.generate(
        config: const ImageGenerationConfig(
          provider: ImageGenerationProvider.gemini,
          model: 'gemini-3.1-flash-image',
          apiKey: 'gemini-key',
        ),
        prompt: 'landscape',
      ),
      throwsA(
        predicate<Object>(
          (error) =>
              '$error'.contains('429') &&
              '$error'.contains('billing is required'),
        ),
      ),
    );
  });

  test(
    'Gemini reports safety finish reason when no image is returned',
    () async {
      final client = ImageGenerationClient(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode(<String, Object>{
              'candidates': <Object>[
                <String, String>{'finishReason': 'SAFETY'},
              ],
            }),
            200,
          ),
        ),
      );

      await expectLater(
        client.generate(
          config: const ImageGenerationConfig(
            provider: ImageGenerationProvider.gemini,
            model: 'gemini-3.1-flash-image',
            apiKey: 'gemini-key',
          ),
          prompt: 'landscape',
        ),
        throwsA(predicate<Object>((error) => '$error'.contains('SAFETY'))),
      );
    },
  );

  test('xAI parses a signed HTTPS URL and downloads the image', () async {
    var calls = 0;
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        calls++;
        if (calls == 1) {
          expect(request.url.path, '/v1/images/generations');
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, String>{
                  'url': 'https://imgen.x.ai/generated/result.jpeg',
                  'mime_type': 'image/jpeg',
                },
              ],
            }),
            200,
          );
        }
        expect(request.url.host, 'imgen.x.ai');
        return http.Response.bytes(
          png,
          200,
          headers: {'content-type': 'image/png'},
        );
      }),
    );

    final image = await client.generate(
      config: const ImageGenerationConfig(
        provider: ImageGenerationProvider.xai,
        model: 'grok-imagine-image-2.0',
        apiKey: 'xai-key',
      ),
      prompt: 'street art',
    );

    expect(calls, 2);
    expect(image.mimeType, 'image/png');
  });

  test('Qwen parses the multimodal generation response URL', () async {
    var calls = 0;
    final client = ImageGenerationClient(
      client: MockClient((request) async {
        calls++;
        if (calls == 1) {
          expect(
            request.url.path,
            '/api/v1/services/aigc/multimodal-generation/generation',
          );
          return http.Response(
            jsonEncode(<String, Object>{
              'output': <String, Object>{
                'choices': <Object>[
                  <String, Object>{
                    'message': <String, Object>{
                      'content': <Object>[
                        <String, String>{
                          'image':
                              'https://dashscope-result.oss-cn.example/a.png',
                        },
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response.bytes(
          png,
          200,
          headers: {'content-type': 'image/png'},
        );
      }),
    );

    final image = await client.generate(
      config: const ImageGenerationConfig(
        provider: ImageGenerationProvider.qwen,
        model: 'qwen-image-3.0-pro',
        apiKey: 'qwen-key',
      ),
      prompt: 'poster',
    );

    expect(calls, 2);
    expect(image.bytes, png);
  });

  test(
    'compatible relay normalizes endpoint and surfaces 403 reason',
    () async {
      final client = ImageGenerationClient(
        client: MockClient((request) async {
          expect(
            request.url.toString(),
            'https://relay.example/v1/images/generations',
          );
          return http.Response(
            jsonEncode(<String, Object>{
              'error': <String, String>{'message': 'image channel is disabled'},
            }),
            403,
          );
        }),
      );

      await expectLater(
        client.generate(
          config: const ImageGenerationConfig(
            provider: ImageGenerationProvider.openAICompatible,
            model: 'gpt-image-1',
            apiKey: 'relay-key',
            baseUrl: 'https://relay.example/v1/chat/completions',
          ),
          prompt: 'portrait',
        ),
        throwsA(
          predicate<Object>(
            (error) =>
                '$error'.contains('403') &&
                '$error'.contains('image channel is disabled'),
          ),
        ),
      );
    },
  );

  test('compatible endpoint resolver accepts base and full endpoint forms', () {
    expect(
      ImageGenerationClient.imagesUriForBase('https://relay.example'),
      Uri.parse('https://relay.example/v1/images/generations'),
    );
    expect(
      ImageGenerationClient.imagesUriForBase(
        'https://relay.example/v1/images/generations',
      ),
      Uri.parse('https://relay.example/v1/images/generations'),
    );
  });
}
