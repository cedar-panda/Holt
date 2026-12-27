import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/weather_sense_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'app_locale': 'zh_TW'});
    await L.setLocale('zh_TW');
  });

  test('sensory weather forbids location inference', () {
    final section = WeatherSenseService.buildSectionFromPayload(
      'clear|24|25|68|12',
    );

    expect(section, contains('晴朗、24°C（體感 25°C）'));
    expect(section, contains('不得由這份天氣推測、猜測或聲稱對方所在地'));
    expect(section, contains('只有對方在對話中主動告知時才可使用地名'));
    expect(section, isNot(contains('城市')));
    expect(section, isNot(contains('座標')));
  });

  test('malformed native weather payload is discarded', () {
    expect(WeatherSenseService.buildSectionFromPayload('clear|24'), isEmpty);
  });
}
