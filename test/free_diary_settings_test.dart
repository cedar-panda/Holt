import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/settings_manager.dart';
import 'package:project_yanci/services/tool_prompts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('free diary defaults off and persists independently', () async {
    expect(await MemorySettings.getFreeDiaryEnabled(), isFalse);

    await MemorySettings.saveFreeDiaryEnabled(true);

    expect(await MemorySettings.getFreeDiaryEnabled(), isTrue);
    expect(ToolPrompts.freeDiary(), contains('"type":"diary.write"'));
  });
}
