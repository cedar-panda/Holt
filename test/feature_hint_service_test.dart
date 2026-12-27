import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/backup_service.dart';
import 'package:project_yanci/services/feature_hint_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a hint displays once and reset clears only hint keys', () async {
    expect(await FeatureHintService.shouldShow('usage'), isTrue);

    await FeatureHintService.markSeen('usage');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('unrelated_preference', true);

    expect(await FeatureHintService.shouldShow('usage'), isFalse);
    await FeatureHintService.resetAll();

    expect(await FeatureHintService.shouldShow('usage'), isTrue);
    expect(prefs.getBool('unrelated_preference'), isTrue);
  });

  test('legacy weak guidance state migrates without replaying', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'weak_guidance_seen_api_settings_v1': true,
    });

    expect(await FeatureHintService.shouldShow('api_settings'), isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('hint_seen_api_settings_v1'), isTrue);
    expect(prefs.containsKey('weak_guidance_seen_api_settings_v1'), isFalse);
  });

  test('hint state is included in portable preferences', () async {
    await FeatureHintService.markSeen('storage');
    final prefs = await SharedPreferences.getInstance();
    final exported = BackupService.exportablePreferencesForTesting(prefs);

    expect(exported['hint_seen_storage_v1'], isTrue);
  });
}
