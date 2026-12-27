import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/settings/tts_settings.dart';
import 'package:project_yanci/services/tts_service.dart';
import 'package:project_yanci/widgets/voice_strip_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late Directory documents;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'tts_provider': 'elevenlabs',
      'tts_elevenlabs_voice_id': 'test-voice',
    });
    FlutterSecureStorage.setMockInitialValues({
      'tts_elevenlabs_key': 'fake-key',
    });
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    documents = await Directory.systemTemp.createTemp('holt-voice-tags-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => documents.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
    await documents.delete(recursive: true);
  });

  test(
    'voice strip sends audio tags only for capable models and reuses preload',
    () async {
      const input = '[inhales] 終於到了。[exhales] 好累。';
      final requests = <Map<String, dynamic>>[];
      await http.runWithClient(
        () async {
          for (final model in [
            'eleven_v3',
            'eleven_v4',
            'eleven_multilingual_v2',
          ]) {
            await TtsSettings.saveTtsElevenlabsModel(model);
            await TtsService.preloadVoiceStrip(input, stripKey: model);
            await TtsService.preloadVoiceStrip(input, stripKey: model);
          }
          await TtsSettings.saveTtsElevenlabsModel('eleven_v4');
          expect(
            await TtsService.favoriteVoiceStrip(input, stripKey: 'eleven_v4'),
            isTrue,
          );
          expect(await TtsService.isVoiceStripFavorited('eleven_v4'), isTrue);
        },
        () => MockClient((request) async {
          requests.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response.bytes([1, 2, 3], 200);
        }),
      );
      expect(requests.map((request) => request['model_id']), [
        'eleven_v3',
        'eleven_v4',
        'eleven_multilingual_v2',
      ]);
      expect(requests[0]['text'], input);
      expect(requests[1]['text'], input);
      expect(requests[2]['text'], '終於到了。好累。');
    },
  );

  test('tags stay in the strip for synthesis but never reach the reader', () {
    const raw = '[sighs] 你看<voice>[softly, almost whispering] 晚安。[laughs] 明天見</voice>';
    final kept = VoiceStripParser.stripAudioTagsOutsideVoice(raw);
    expect(
      kept,
      '你看<voice>[softly, almost whispering] 晚安。[laughs] 明天見</voice>',
    );
    expect(VoiceStripParser.readable(kept), '你看晚安。明天見');
  });

  test('audio made before the fix is reused instead of synthesized again', () async {
    var requests = 0;
    await http.runWithClient(
      () async {
        await TtsSettings.saveTtsElevenlabsModel('eleven_v3');
        await TtsService.preloadVoiceStrip('晚安。', stripKey: 'old');
        await TtsService.preloadVoiceStrip('[sighs] 晚安。', stripKey: 'old');
        expect(requests, 1);
        await TtsService.preloadVoiceStrip('[sighs] 晚安。', stripKey: 'new');
        expect(requests, 2);
      },
      () => MockClient((request) async {
        requests++;
        return http.Response.bytes([1, 2, 3], 200);
      }),
    );
  });
}
