import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/profile_guide_preset_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('presets can be added, renamed, matched and removed', () async {
    expect(await ProfileGuidePresetService.list(), isEmpty);
    final soft = await ProfileGuidePresetService.add(
      name: '  溫柔黏人  ',
      content: '多撒嬌，少說教。',
    );
    final blunt = await ProfileGuidePresetService.add(
      name: '直來直往',
      content: '有話直說。',
    );
    expect(soft?.name, '溫柔黏人');
    expect(
      await ProfileGuidePresetService.add(name: '   ', content: 'x'),
      isNull,
    );

    final presets = await ProfileGuidePresetService.list();
    expect(presets.map((p) => p.name), <String>['溫柔黏人', '直來直往']);
    expect(
      ProfileGuidePresetService.matchingPresetId(presets, ' 有話直說。\n'),
      blunt!.id,
    );
    expect(ProfileGuidePresetService.matchingPresetId(presets, '別的'), isNull);

    await ProfileGuidePresetService.update(soft!.copyWith(name: '黏人'));
    await ProfileGuidePresetService.remove(blunt.id);
    final after = await ProfileGuidePresetService.list();
    expect(after.single.name, '黏人');
    expect(after.single.content, '多撒嬌，少說教。');
  });
}
