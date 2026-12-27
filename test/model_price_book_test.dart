import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:project_yanci/services/model_price_book.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  http.Client catalogues() => MockClient((request) async {
    final rows = request.url.host == 'aihubmix.com'
        ? <Object?>[
            <String, Object?>{
              'model_id': 'claude-test-4-6',
              'pricing': <String, Object?>{
                'input': 5,
                'output': 25,
                'cache_read': 0.5,
                'cache_write': 6.25,
              },
            },
          ]
        : <Object?>[
            <String, Object?>{
              'id': 'anthropic/claude-test-4.6',
              'pricing': <String, Object?>{
                'prompt': '0.000009',
                'completion': '0.000009',
              },
            },
            <String, Object?>{
              'id': 'google/gemini-test:free',
              'pricing': <String, Object?>{'prompt': '0', 'completion': '0'},
            },
            <String, Object?>{
              'id': 'google/gemini-test',
              'pricing': <String, Object?>{
                'prompt': '0.0000005',
                'completion': '0.000003',
                'input_cache_read': '0.00000005',
              },
            },
            <String, Object?>{
              'id': 'deepseek/seek-test-1214',
              'pricing': <String, Object?>{
                'prompt': '0.00000015',
                'completion': '0.0000006',
              },
            },
          ];
    return http.Response(jsonEncode(<String, Object?>{'data': rows}), 200);
  });

  test('fills list prices per provider and tolerates naming styles', () async {
    final prices = await ModelPriceBook.refresh(const [
      (provider: 'aihubmix', model: 'claude-test-4-6-think'),
      (provider: 'gemini', model: 'gemini-test'),
      (provider: 'deepinfra', model: 'deepseek-ai/Seek-Test'),
      (provider: 'gemini', model: 'unknown-test'),
    ], client: catalogues());

    final claude = prices['aihubmix|claude-test-4-6-think']!;
    expect(claude.source, ModelPriceSource.aihubmix);
    expect(claude.input, 5);
    final gemini = prices['gemini|gemini-test']!;
    expect(gemini.source, ModelPriceSource.openrouter);
    expect(gemini.input, closeTo(0.5, 1e-9));
    expect(gemini.cacheRead, closeTo(0.05, 1e-9));
    expect(
      prices['deepinfra|deepseek-ai/Seek-Test']!.input,
      closeTo(0.15, 1e-9),
    );
    expect(prices, hasLength(3));
  });

  test('a price the user typed survives a refresh', () async {
    await ModelPriceBook.setManual(
      'gemini',
      'gemini-test',
      const ModelPrice(
        input: 1,
        output: 2,
        cacheRead: 1,
        cacheWrite: 1,
        source: ModelPriceSource.manual,
      ),
    );
    const model = (provider: 'gemini', model: 'gemini-test');
    final kept = await ModelPriceBook.refresh(const [
      model,
    ], client: catalogues());
    expect(kept.values.single.input, 1);

    await ModelPriceBook.setManual('gemini', 'gemini-test', null);
    final list = await ModelPriceBook.refresh(const [
      model,
    ], client: catalogues());
    expect(list.values.single.source, ModelPriceSource.openrouter);
  });

  test('prices every token bucket once', () {
    const price = ModelPrice(
      input: 5,
      output: 25,
      cacheRead: 0.5,
      cacheWrite: 6.25,
      source: ModelPriceSource.aihubmix,
    );
    expect(
      price.costOf(
        promptTokens: 1000000,
        completionTokens: 1000000,
        cacheReadTokens: 1000000,
        cacheWriteTokens: 2000000,
        cacheWrite1hTokens: 1000000,
      ),
      closeTo(5 + 25 + 0.5 + 6.25 + 10, 1e-9),
    );
  });
}
