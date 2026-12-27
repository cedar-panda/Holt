import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/qwen_service.dart';

void main() {
  test('Qwen streaming explicitly requests usage counters', () {
    final body = QwenService(apiKey: 'test-key').debugBuildBodyForTesting(
      messages: <Map<String, String>>[
        <String, String>{'role': 'user', 'content': 'hello'},
      ],
      model: 'qwen-plus',
      stream: true,
    );

    expect(body['stream_options'], <String, bool>{'include_usage': true});
  });
}
