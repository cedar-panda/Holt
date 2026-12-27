import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/scratch_service.dart';
import 'package:project_yanci/services/transfer_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'scratch_coins__user': 123,
    });
  });

  test(
    'legacy balance migrates once and persona wallets stay isolated',
    () async {
      expect(await ScratchService.getUserCoins('persona-a'), 123);
      expect(await ScratchService.getUserCoins('persona-b'), 1000);

      await ScratchService.earnUser(7, 'persona-b');

      expect(await ScratchService.getUserCoins('persona-a'), 123);
      expect(await ScratchService.getUserCoins('persona-b'), 1007);
    },
  );

  test('model transfer credits the persona recorded on the message', () async {
    await ScratchService.getUserCoins('persona-a');
    await ScratchService.getUserCoins('persona-b');
    await ScratchService.setCoins('char-a', 100);
    await TransferService.saveData(
      'msg-1',
      const TransferData(
        amount: 20,
        direction: 'toUser',
        userPersonaId: 'persona-b',
      ),
    );

    expect(await TransferService.acceptTransfer('msg-1', 'char-a'), isTrue);
    expect(await ScratchService.getUserCoins('persona-a'), 123);
    expect(await ScratchService.getUserCoins('persona-b'), 1020);
    expect(await ScratchService.getCoins('char-a'), 80);
    expect((await TransferService.getData('msg-1'))?.status, 'accepted');
  });

  test('existing persona balance is not reset to the new default', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'scratch_coins__user': 123,
      'scratch_coins__user_persona:persona-existing': 77,
    });

    expect(await ScratchService.getUserCoins('persona-existing'), 77);
  });

  test(
    'new persona starts at 1000 without changing character default',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});

      expect(await ScratchService.getUserCoins('persona-new'), 1000);
      expect(await ScratchService.getCoins('char-new'), 800);
    },
  );

  test(
    'legacy scratch card credits the persona attached to its message',
    () async {
      await ScratchService.getUserCoins('persona-a');
      await ScratchService.getUserCoins('persona-b');
      await ScratchService.saveData(
        'scratch-legacy',
        const ScratchData(
          cost: 30,
          who: 'user',
          prizes: <ScratchResult>[ScratchResult(label: '小確幸', coins: 10)],
          scratched: false,
        ),
      );

      await ScratchService.claimScratch(
        'scratch-legacy',
        characterId: 'char-a',
        fallbackUserPersonaId: 'persona-b',
      );

      expect(await ScratchService.getUserCoins('persona-a'), 123);
      expect(await ScratchService.getUserCoins('persona-b'), 1010);
    },
  );
}
