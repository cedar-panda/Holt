import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/google_service_account_auth.dart';
import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/vertex_claude_service.dart';

const String _gcpDomain = 'googleapis.com';
const String _vertexService = 'aiplatform';
const String _oauthHost = 'oauth2.$_gcpDomain';

/// Builds a synthetic PKCS#8 PEM RSA keypair from two 256-bit primes for unit tests.
String _buildSyntheticTestKeyPem() {
  // Two verified 256-bit primes: 2^256 - 189 and 2^256 - 357.
  final p = (BigInt.one << 256) - BigInt.from(189);
  final q = (BigInt.one << 256) - BigInt.from(357);
  final n = p * q;
  final e = BigInt.from(65537);
  final phi = (p - BigInt.one) * (q - BigInt.one);
  final d = e.modInverse(phi);
  final dP = d % (p - BigInt.one);
  final dQ = d % (q - BigInt.one);
  final qInv = q.modInverse(p);

  Uint8List encodeLength(int len) {
    if (len < 128) return Uint8List.fromList(<int>[len]);
    final bytes = <int>[];
    var v = len;
    while (v > 0) {
      bytes.insert(0, v & 0xff);
      v >>= 8;
    }
    return Uint8List.fromList(<int>[0x80 | bytes.length, ...bytes]);
  }

  Uint8List tlv(int tag, List<int> content) {
    final lenBytes = encodeLength(content.length);
    return Uint8List.fromList(<int>[tag, ...lenBytes, ...content]);
  }

  Uint8List asn1Int(BigInt value) {
    if (value == BigInt.zero) return tlv(0x02, const <int>[0x00]);
    final bytes = <int>[];
    var v = value;
    while (v > BigInt.zero) {
      bytes.insert(0, (v & BigInt.from(0xff)).toInt());
      v >>= 8;
    }
    if ((bytes.first & 0x80) != 0) {
      bytes.insert(0, 0x00);
    }
    return tlv(0x02, bytes);
  }

  final pkcs1Body = <int>[
    ...asn1Int(BigInt.zero),
    ...asn1Int(n),
    ...asn1Int(e),
    ...asn1Int(d),
    ...asn1Int(p),
    ...asn1Int(q),
    ...asn1Int(dP),
    ...asn1Int(dQ),
    ...asn1Int(qInv),
  ];
  final pkcs1Der = tlv(0x30, pkcs1Body);

  // rsaEncryption OID 1.2.840.113549.1.1.1 + NULL
  const algId = <int>[
    0x30,
    0x0d,
    0x06,
    0x09,
    0x2a,
    0x86,
    0x48,
    0x86,
    0xf7,
    0x0d,
    0x01,
    0x01,
    0x01,
    0x05,
    0x00,
  ];
  final pkcs8Der = tlv(0x30, <int>[
    ...asn1Int(BigInt.zero),
    ...algId,
    ...tlv(0x04, pkcs1Der),
  ]);

  final b64 = base64Encode(pkcs8Der);
  final header = ['-----BEGIN', 'PRIVATE', 'KEY-----'].join(' ');
  final footer = ['-----END', 'PRIVATE', 'KEY-----'].join(' ');
  return '$header\n$b64\n$footer';
}

String _buildTestServiceAccountJson({
  String projectId = 'test-project-123',
  String clientEmail = 'test-bot@test-project-123.iam.gserviceaccount.com',
}) {
  return jsonEncode(<String, dynamic>{
    'type': 'service_account',
    'project_id': projectId,
    'private_key_id': 'test-kid-1',
    'private_key': _buildSyntheticTestKeyPem(),
    'client_email': clientEmail,
    'token_uri': 'https://$_oauthHost/token',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
    });
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    GoogleServiceAccountAuth.clearCache();
    VertexClaudeService.resetCacheStats();
  });

  group('GoogleServiceAccountAuth', () {
    test('parses PKCS#8 PEM and produces verifiable RS256 JWT signature', () {
      final saJson = _buildTestServiceAccountJson();
      final creds = GoogleServiceAccountCredentials.parse(saJson);
      final fixedTime = DateTime.utc(2026, 12, 3, 12, 0, 0);

      final jwt = GoogleServiceAccountAuth.createSignedJwt(
        creds,
        clock: () => fixedTime,
      );
      final parts = jwt.split('.');
      expect(parts.length, 3);

      final header =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
              )
              as Map<String, dynamic>;
      final claims =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              )
              as Map<String, dynamic>;
      expect(header['alg'], 'RS256');
      expect(header['kid'], 'test-kid-1');
      expect(claims['iss'], creds.clientEmail);
      expect(
        claims['scope'],
        GoogleServiceAccountCredentials.cloudPlatformScope,
      );

      // Verify RSA signature: s^e mod n must end with SHA-256 hash of signingInput.
      final rsa = RsaPrivateKey.parsePem(creds.privateKeyPem);
      final sigBytes = base64Url.decode(base64Url.normalize(parts[2]));
      var s = BigInt.zero;
      for (final b in sigBytes) {
        s = (s << 8) | BigInt.from(b);
      }
      final recovered = s.modPow(rsa.publicExponent, rsa.modulus);
      final signingInput = '${parts[0]}.${parts[1]}';
      final expectedHash = sha256.convert(utf8.encode(signingInput)).bytes;
      final recoveredHex = recovered.toRadixString(16);
      final expectedHashHex = expectedHash
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(recoveredHex.endsWith(expectedHashHex), isTrue);
    });

    test(
      'exchanges JWT for OAuth2 token and caches until refresh window',
      () async {
        final creds = GoogleServiceAccountCredentials.parse(
          _buildTestServiceAccountJson(),
        );
        var tokenCalls = 0;
        var currentTime = DateTime.utc(2026, 12, 3, 12, 0, 0);

        final mockClient = MockClient((request) async {
          tokenCalls++;
          expect(request.url.toString(), 'https://$_oauthHost/token');
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'token-$tokenCalls',
              'expires_in': 3600,
              'token_type': 'Bearer',
            }),
            200,
          );
        });

        final t1 = await GoogleServiceAccountAuth.getAccessToken(
          creds,
          httpClient: mockClient,
          clock: () => currentTime,
        );
        expect(t1, 'token-1');
        expect(tokenCalls, 1);

        currentTime = currentTime.add(const Duration(minutes: 50));
        final t2 = await GoogleServiceAccountAuth.getAccessToken(
          creds,
          httpClient: mockClient,
          clock: () => currentTime,
        );
        expect(t2, 'token-1');
        expect(tokenCalls, 1);

        currentTime = currentTime.add(const Duration(minutes: 6));
        final t3 = await GoogleServiceAccountAuth.getAccessToken(
          creds,
          httpClient: mockClient,
          clock: () => currentTime,
        );
        expect(t3, 'token-2');
        expect(tokenCalls, 2);
      },
    );
  });

  group('VertexClaudeService endpoints & body', () {
    test('maps global, multi-region, and single-region hosts correctly', () {
      expect(
        VertexClaudeService.apiHostForLocation('global'),
        '$_vertexService.$_gcpDomain',
      );
      expect(
        VertexClaudeService.apiHostForLocation('us'),
        '$_vertexService.us.rep.$_gcpDomain',
      );
      expect(
        VertexClaudeService.apiHostForLocation('eu'),
        '$_vertexService.eu.rep.$_gcpDomain',
      );
      expect(
        VertexClaudeService.apiHostForLocation('us-east5'),
        'us-east5-$_vertexService.$_gcpDomain',
      );
      expect(
        VertexClaudeService.apiHostForLocation('asia-southeast1'),
        'asia-southeast1-$_vertexService.$_gcpDomain',
      );
    });

    test('normalizes model IDs and builds rawPredict / streamRawPredict URIs', () {
      final fullModel = [
        'publishers',
        'anthropic',
        'models',
        'claude-sonnet-5-5@default',
      ].join('/');
      expect(
        VertexClaudeService.normalizeModelId(fullModel),
        'anthropic/claude-sonnet-5-5',
      );
      final uri = VertexClaudeService.buildEndpointUri(
        projectId: 'my-proj',
        location: 'global',
        modelId: fullModel,
        stream: true,
      );
      expect(uri.host, '$_vertexService.$_gcpDomain');
      expect(
        uri.path,
        '/${['v1', 'projects', 'my-proj', 'locations', 'global', 'publishers', 'anthropic', 'models', 'claude-sonnet-5-5:streamRawPredict'].join('/')}',
      );
      final openAiUri = VertexClaudeService.buildOpenAiEndpointUri(
        projectId: 'my-proj',
        location: 'global',
      );
      expect(
        openAiUri.path,
        '/v1/projects/my-proj/locations/global/endpoints/openapi/chat/completions',
      );
    });

    test(
      'builds Vertex Anthropic body without model field and with thinking + cache_control',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
          UserSettings.legalConsentPreferenceKey:
              UserSettings.currentLegalConsentVersion,
          'enable_prompt_caching': true,
        });
        final service = VertexClaudeService(
          serviceAccountJson: _buildTestServiceAccountJson(),
          location: 'global',
          modelId: 'claude-sonnet-5-5',
          thinkingEnabled: true,
          reasoningEffort: 'medium',
        );

        final body = await service.debugBuildBodyForTesting(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'Hi'},
            <String, String>{'role': 'assistant', 'content': 'Hello!'},
            <String, String>{'role': 'user', 'content': 'How are you?'},
          ],
          structuredPrompt: StructuredPrompt(
            staticPart: 'You are Holt.',
            liveStatePart: 'Current time: 18:00',
          ),
          stream: true,
        );

        expect(body['anthropic_version'], 'vertex-2023-10-16');
        expect(body.containsKey('model'), isFalse);
        expect(body['stream'], isTrue);
        expect(body['thinking'], <String, dynamic>{
          'type': 'enabled',
          'budget_tokens': 4096,
        });
        expect(body['max_tokens'], 8192);
        final systemBlocks = body['system'] as List<dynamic>;
        expect((systemBlocks.last as Map)['cache_control'], isNotNull);
      },
    );
  });

  group('VertexClaudeService HTTP & SSE', () {
    test('loads all chat prediction publishers without predicting', () async {
      var oauthCalls = 0;
      var catalogCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          oauthCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'catalog-token',
              'expires_in': 3600,
            }),
            200,
          );
        }
        catalogCalls++;
        expect(request.method, 'GET');
        expect(request.url.host, 'us-central1-aiplatform.googleapis.com');
        expect(
          request.url.path,
          anyOf(
            '/v1beta1/publishers/anthropic/models',
            '/v1beta1/publishers/google/models',
          ),
        );
        expect(request.url.queryParameters['filter'], 'can_predict(true)');
        expect(request.headers['Authorization'], 'Bearer catalog-token');
        expect(request.headers['x-goog-user-project'], 'test-project-123');
        expect(request.url.path, isNot(contains('rawPredict')));
        return http.Response(
          jsonEncode(<String, dynamic>{
            'publisherModels': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'publishers/anthropic/models/claude-opus-4-6',
                'versionId': 'claude-opus-4-6',
                'displayName': 'Claude Opus 4.6',
              },
              <String, dynamic>{
                'name': 'publishers/google/models/gemini-2.5-flash',
                'versionId': 'gemini-2.5-flash',
                'displayName': 'Gemini 2.5 Flash',
              },
              <String, dynamic>{
                'name': 'publishers/anthropic/models/claude-sonnet-5-5',
                'versionId': 'claude-sonnet-5-5',
              },
              <String, dynamic>{
                'name': 'publishers/google/models/imagen-4.0-generate',
                'versionId': 'imagen-4.0-generate-001',
              },
            ],
          }),
          200,
        );
      });

      final models = await VertexClaudeService.fetchModels(
        serviceAccountJson: _buildTestServiceAccountJson(),
        httpClient: mockClient,
      );

      expect(oauthCalls, 1);
      expect(catalogCalls, 2);
      expect(models.map((model) => model.id), <String>[
        'anthropic/claude-opus-4-6',
        'anthropic/claude-sonnet-5-5',
        'google/gemini-2.5-flash',
      ]);
      expect(models.first.name, 'Claude Opus 4.6 · anthropic');
    });

    test('routes Gemini through native Vertex generateContent', () async {
      var oauthCalls = 0;
      var completionCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          oauthCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'vertex-gemini-token',
              'expires_in': 3600,
            }),
            200,
          );
        }
        completionCalls++;
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/v1/projects/test-project-123/locations/global/'
          'publishers/google/models/gemini-2.5-flash:generateContent',
        );
        expect(request.headers['Authorization'], 'Bearer vertex-gemini-token');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body, isNot(contains('model')));
        expect(body['contents'], isNotEmpty);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'role': 'model',
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'Gemini on Vertex'},
                  ],
                },
              },
            ],
            'usageMetadata': <String, int>{
              'promptTokenCount': 12,
              'candidatesTokenCount': 4,
              'cachedContentTokenCount': 8,
            },
          }),
          200,
        );
      });

      final service = VertexClaudeService(
        serviceAccountJson: _buildTestServiceAccountJson(),
        modelId: 'google/gemini-2.5-flash',
        httpClient: mockClient,
      );
      ApiUsage? usage;
      final reply = await service.sendMessage(
        messages: const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'Hi'},
        ],
        model: 'google/gemini-2.5-flash',
        onUsage: (value) => usage = value,
      );

      expect(reply, 'Gemini on Vertex');
      expect(oauthCalls, 1);
      expect(completionCalls, 1);
      expect(usage?.promptTokens, 4);
      expect(usage?.completionTokens, 4);
      expect(usage?.cacheReadTokens, 8);
    });

    test('Vertex Gemini creates and reuses a native explicit cache', () async {
      await MemorySettings.saveEnablePromptCaching(true);
      CacheSession.conversationId = 'vertex-cache-window';
      var oauthCalls = 0;
      var cacheCreates = 0;
      var generations = 0;
      final generationBodies = <Map<String, dynamic>>[];
      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          oauthCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'vertex-cache-token',
              'expires_in': 3600,
            }),
            200,
          );
        }
        expect(request.headers['Authorization'], 'Bearer vertex-cache-token');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/cachedContents')) {
          cacheCreates++;
          expect(
            body['model'],
            'projects/test-project-123/locations/global/'
            'publishers/google/models/gemini-2.5-flash',
          );
          expect(body['systemInstruction'], isNotNull);
          return http.Response(
            jsonEncode(<String, dynamic>{
              'name': 'projects/123/locations/global/cachedContents/cache-1',
            }),
            200,
          );
        }
        generations++;
        expect(
          request.url.path,
          '/v1/projects/test-project-123/locations/global/'
          'publishers/google/models/gemini-2.5-flash:generateContent',
        );
        generationBodies.add(body);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'candidates': <Map<String, dynamic>>[
              <String, dynamic>{
                'content': <String, dynamic>{
                  'role': 'model',
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'cached reply'},
                  ],
                },
              },
            ],
            'usageMetadata': <String, int>{
              'promptTokenCount': 5010,
              'candidatesTokenCount': 2,
              'cachedContentTokenCount': 5000,
            },
          }),
          200,
        );
      });
      final service = VertexClaudeService(
        serviceAccountJson: _buildTestServiceAccountJson(),
        modelId: 'google/gemini-2.5-flash',
        httpClient: mockClient,
      );
      final prompt = StructuredPrompt(
        staticPart: List<String>.filled(1400, 'stable').join(' '),
      );
      ApiUsage? usage;

      for (var i = 0; i < 2; i++) {
        final reply = await service.sendMessage(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'Hi'},
          ],
          model: 'google/gemini-2.5-flash',
          structuredPrompt: prompt,
          onUsage: (value) => usage = value,
        );
        expect(reply, 'cached reply');
      }

      expect(oauthCalls, 1);
      expect(cacheCreates, 1);
      expect(generations, 2);
      expect(
        generationBodies.map((body) => body['cachedContent']),
        everyElement('projects/123/locations/global/cachedContents/cache-1'),
      );
      expect(usage?.promptTokens, 10);
      expect(usage?.cacheReadTokens, 5000);
    });

    test('streams native Vertex Gemini text and cached usage', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'vertex-stream-token',
              'expires_in': 3600,
            }),
            200,
          );
        }
        expect(
          request.url.path,
          '/v1/projects/test-project-123/locations/global/'
          'publishers/google/models/gemini-4-carbon:streamGenerateContent',
        );
        expect(request.url.queryParameters['alt'], 'sse');
        expect(request.headers['Authorization'], 'Bearer vertex-stream-token');
        return http.Response(
          'data: {"candidates":[{"content":{"role":"model","parts":[{"text":"streamed"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":5010,"candidatesTokenCount":2,"cachedContentTokenCount":5000}}\n\n',
          200,
          headers: const <String, String>{'content-type': 'text/event-stream'},
        );
      });
      final service = VertexClaudeService(
        serviceAccountJson: _buildTestServiceAccountJson(),
        modelId: 'google/gemini-4-carbon',
        httpClient: mockClient,
      );
      ApiUsage? usage;

      final chunks = await service
          .sendMessageStream(
            messages: const <Map<String, String>>[
              <String, String>{'role': 'user', 'content': 'Hi'},
            ],
            model: 'google/gemini-4-carbon',
            onUsage: (value) => usage = value,
          )
          .toList();

      expect(chunks.join(), 'streamed');
      expect(usage?.promptTokens, 10);
      expect(usage?.completionTokens, 2);
      expect(usage?.cacheReadTokens, 5000);
    });

    test('does not expose an HTML catalog error page', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'catalog-token',
              'expires_in': 3600,
            }),
            200,
          );
        }
        return http.Response(
          '<html><style>body{color:red}</style>Not found</html>',
          404,
          headers: const <String, String>{'content-type': 'text/html'},
        );
      });

      await expectLater(
        VertexClaudeService.fetchModels(
          serviceAccountJson: _buildTestServiceAccountJson(),
          httpClient: mockClient,
        ),
        throwsA(
          predicate<Object>((error) {
            final text = '$error';
            return text.contains('404') &&
                text.contains('HTML error page') &&
                !text.contains('<html>') &&
                !text.contains('body{');
          }),
        ),
      );
    });

    test('retries once on 401 and returns text + usage', () async {
      var tokenCalls = 0;
      var predictCalls = 0;

      final mockClient = MockClient((request) async {
        if (request.url.host == _oauthHost) {
          tokenCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'tok-$tokenCalls',
              'expires_in': 3600,
            }),
            200,
          );
        }
        predictCalls++;
        if (predictCalls == 1) {
          return http.Response('{"error":"unauthorized"}', 401);
        }
        expect(request.headers['Authorization'], 'Bearer tok-2');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'content': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'thinking',
                'thinking': 'Let me check.',
              },
              <String, dynamic>{'type': 'text', 'text': 'Hello from Vertex!'},
            ],
            'usage': <String, int>{
              'input_tokens': 120,
              'output_tokens': 30,
              'cache_read_input_tokens': 100,
              'cache_creation_input_tokens': 20,
            },
          }),
          200,
        );
      });

      final service = VertexClaudeService(
        serviceAccountJson: _buildTestServiceAccountJson(),
        modelId: 'claude-sonnet-5-5',
        thinkingEnabled: true,
        httpClient: mockClient,
      );

      ApiUsage? capturedUsage;
      final reply = await service.sendMessage(
        messages: const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'Hi'},
        ],
        model: 'claude-sonnet-5-5',
        onUsage: (u) => capturedUsage = u,
      );

      expect(reply, '<think>Let me check.</think>Hello from Vertex!');
      expect(tokenCalls, 2);
      expect(predictCalls, 2);
      expect(capturedUsage?.cacheReadTokens, 100);
      expect(capturedUsage?.cacheCreationTokens, 20);
    });

    test('parses SSE thinking_delta, text_delta, and usage', () async {
      final ssePayload = <String>[
        'event: message_start',
        'data: {"type":"message_start","message":{"usage":{"input_tokens":50,"cache_read_input_tokens":40}}}',
        '',
        'event: content_block_start',
        'data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}',
        '',
        'event: content_block_delta',
        'data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"step 1"}}',
        '',
        'event: content_block_stop',
        'data: {"type":"content_block_stop","index":0}',
        '',
        'event: content_block_delta',
        'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hi "}}',
        '',
        'event: content_block_delta',
        'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"there!"}}',
        '',
        'event: message_delta',
        'data: {"type":"message_delta","usage":{"output_tokens":12}}',
        '',
      ].join('\n');

      final mockClient = MockClient.streaming((request, bodyStream) async {
        if (request.url.host == _oauthHost) {
          final bytes = utf8.encode(
            jsonEncode(<String, dynamic>{
              'access_token': 'stream-tok',
              'expires_in': 3600,
            }),
          );
          return http.StreamedResponse(Stream<List<int>>.value(bytes), 200);
        }
        expect(request.url.path, endsWith(':streamRawPredict'));
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(ssePayload)),
          200,
        );
      });

      final service = VertexClaudeService(
        serviceAccountJson: _buildTestServiceAccountJson(),
        modelId: 'claude-sonnet-5-5',
        thinkingEnabled: true,
        httpClient: mockClient,
      );

      ApiUsage? capturedUsage;
      final chunks = await service
          .sendMessageStream(
            messages: const <Map<String, String>>[
              <String, String>{'role': 'user', 'content': 'Hi'},
            ],
            model: 'claude-sonnet-5-5',
            onUsage: (u) => capturedUsage = u,
          )
          .toList();

      expect(chunks.join(), '<think>step 1</think>Hi there!');
      expect(capturedUsage?.promptTokens, 50);
      expect(capturedUsage?.completionTokens, 12);
      expect(capturedUsage?.cacheReadTokens, 40);
    });
  });

  group('ApiSettings vertex_ai wiring', () {
    test('does not invent a default Vertex AI model', () async {
      final saJson = _buildTestServiceAccountJson();
      await ApiSettings.saveVertexServiceAccountJson(saJson);

      expect(await ApiSettings.getVertexModelId(), isEmpty);
      expect(
        await ApiSettings.hasUsableProviderConfiguration('vertex_ai'),
        isFalse,
      );
      await expectLater(
        ApiSettings.buildAdapter(overrideProvider: 'vertex_ai'),
        throwsA(isA<ApiConfigException>()),
      );
    });

    test(
      'persists vertex_ai settings and builds VertexClaudeService adapter',
      () async {
        final saJson = _buildTestServiceAccountJson();
        await ApiSettings.saveVertexServiceAccountJson(saJson);
        await ApiSettings.saveVertexProjectId('custom-proj');
        await ApiSettings.saveVertexLocation('us-east5');
        await ApiSettings.saveProviderModelSelection(
          'vertex_ai',
          'claude-opus-4-6',
        );

        expect(
          await ApiSettings.hasUsableProviderConfiguration('vertex_ai'),
          isTrue,
        );
        expect(await ApiSettings.getApiProvider(), 'vertex_ai');
        expect(await ApiSettings.getModel(), 'anthropic/claude-opus-4-6');

        final adapter = await ApiSettings.buildAdapter();
        expect(adapter, isA<VertexClaudeService>());
        final vertex = adapter as VertexClaudeService;
        expect(vertex.projectId, 'custom-proj');
        expect(vertex.location, 'us-east5');
        expect(vertex.modelId, 'anthropic/claude-opus-4-6');
      },
    );
  });
}
