import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/ios_eventkit_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 26, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  test('lists what this window wrote and drops what is long past', () async {
    await IosEventKitService.logForWindow(
      'a',
      isEvent: true,
      title: '看牙醫',
      at: DateTime(2026, 12, 28, 15),
    );
    await IosEventKitService.logForWindow('a', isEvent: false, title: '買貓砂');
    await IosEventKitService.logForWindow(
      'a',
      isEvent: true,
      title: '上週的事',
      at: DateTime(2026, 12, 18, 9),
    );
    await IosEventKitService.logForWindow('b', isEvent: true, title: '別的窗口');

    final prompt = await IosEventKitService.windowPrompt('a', now: now);
    expect(prompt, contains('行事曆 2026/12/28 15:00 看牙醫'));
    expect(prompt, contains('提醒事項 買貓砂'));
    expect(prompt, isNot(contains('上週的事')));
    expect(prompt, isNot(contains('別的窗口')));
  });

  test('stays silent when nothing was written', () async {
    expect(await IosEventKitService.windowPrompt('a', now: now), isEmpty);
  });
}
