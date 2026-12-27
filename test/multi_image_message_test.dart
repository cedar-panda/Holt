import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/aws_bedrock_service.dart';
import 'package:project_yanci/services/qwen_service.dart';
import 'package:project_yanci/services/zenmux_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'enable_prompt_caching': false,
    });
  });

  test('message round-trip keeps a deduplicated multi-image list', () {
    final message = Message(
      conversationId: 'conversation',
      text: '看這幾張',
      isUser: true,
      imagePaths: const <String>['/tmp/a.png', '/tmp/a.png', '/tmp/b.png'],
    );

    final restored = Message.fromMap(
      Map<String, dynamic>.from(message.toMap()),
    );

    expect(restored.imagePaths, <String>['/tmp/a.png', '/tmp/b.png']);
    expect(restored.imagePath, '/tmp/a.png');
  });

  test(
    'adapter media metadata reads multiple data URLs and legacy fallback',
    () {
      const first = 'data:image/png;base64,AAA';
      const second = 'data:image/jpeg;base64,BBB';
      expect(
        ApiMessageMedia.imageDataUrls(<String, String>{
          'image_data_urls': jsonEncode(<String>[first, second]),
          'image_data_url': first,
        }),
        <String>[first, second],
      );
      expect(
        ApiMessageMedia.imageDataUrls(<String, String>{
          'image_data_url': first,
        }),
        <String>[first],
      );
    },
  );

  test('Bedrock emits Anthropic base64 image blocks', () async {
    const first = 'data:image/png;base64,QUFB';
    final service = BedrockService(
      accessKeyId: 'test',
      secretAccessKey: 'test',
    );
    final body = await service.debugBuildBodyForTesting(
      messages: <Map<String, String>>[
        <String, String>{
          'role': 'user',
          'content': '看圖',
          'image_data_url': first,
        },
      ],
    );
    final messages = body['messages'] as List;
    final blocks = (messages.single as Map)['content'] as List;
    expect((blocks.first as Map)['type'], 'image');
    expect(((blocks.first as Map)['source'] as Map)['media_type'], 'image/png');
    expect(((blocks.first as Map)['source'] as Map)['data'], 'QUFB');
  });

  test('Qwen vision models emit image_url while text models do not', () {
    const image = 'data:image/png;base64,QUFB';
    final service = QwenService(apiKey: 'test');
    final messages = <Map<String, String>>[
      <String, String>{
        'role': 'user',
        'content': '看圖',
        'image_data_url': image,
      },
    ];
    final vision = service.debugBuildBodyForTesting(
      messages: messages,
      model: 'qwen-vl-max',
    );
    final text = service.debugBuildBodyForTesting(
      messages: messages,
      model: 'qwen-plus',
    );

    expect(
      ((vision['messages'] as List).single as Map)['content'],
      isA<List>(),
    );
    expect(((text['messages'] as List).single as Map)['content'], '看圖');
  });

  test('ZenMux emits image_url for non-text-only routes', () {
    final service = ZenMuxService(apiKey: 'test');
    final body = service.debugBuildBodyForTesting(
      messages: <Map<String, String>>[
        <String, String>{
          'role': 'user',
          'content': '看圖',
          'image_data_url': 'data:image/jpeg;base64,QUFB',
        },
      ],
      model: 'openai/gpt-4o',
    );
    expect(((body['messages'] as List).single as Map)['content'], isA<List>());
  });
}
