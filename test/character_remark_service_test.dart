import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/character_remark_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  test(
    'remark edit remains pending until a successful turn commits it',
    () async {
      await CharacterRemarkService.recordChange(
        characterId: 'char-a',
        previousRemark: '舊稱呼',
        nextRemark: '新稱呼',
      );

      final first = await CharacterRemarkService.buildPendingPrompt(
        characterId: 'char-a',
        characterName: '原名',
      );
      expect(first.text, contains('舊稱呼'));
      expect(first.text, contains('新稱呼'));
      expect(first.text, contains('不是身分變更'));

      final retry = await CharacterRemarkService.buildPendingPrompt(
        characterId: 'char-a',
        characterName: '原名',
      );
      expect(retry.isNotEmpty, isTrue);

      await first.commit();
      final consumed = await CharacterRemarkService.buildPendingPrompt(
        characterId: 'char-a',
        characterName: '原名',
      );
      expect(consumed.isNotEmpty, isFalse);
    },
  );

  test(
    'an older successful request cannot consume a newer remark edit',
    () async {
      await CharacterRemarkService.recordChange(
        characterId: 'char-a',
        previousRemark: 'A',
        nextRemark: 'B',
      );
      final older = await CharacterRemarkService.buildPendingPrompt(
        characterId: 'char-a',
        characterName: '原名',
      );
      await CharacterRemarkService.recordChange(
        characterId: 'char-a',
        previousRemark: 'B',
        nextRemark: 'C',
      );

      await older.commit();
      final newer = await CharacterRemarkService.buildPendingPrompt(
        characterId: 'char-a',
        characterName: '原名',
      );
      expect(newer.text, contains('B'));
      expect(newer.text, contains('C'));
    },
  );
}
