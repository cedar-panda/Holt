import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/services/scratch_service.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/tool_feature_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'tool feature switches default on and shell economy persists as one switch',
    () async {
      final defaults = await ToolFeatureSettings.load();
      expect(defaults.imageGenerationEnabled, isTrue);
      expect(defaults.shopEnabled, isTrue);
      expect(defaults.scratchEnabled, isTrue);
      expect(defaults.transferEnabled, isTrue);
      expect(defaults.coinSnapshotEnabled, isTrue);
      expect(defaults.diaryEnabled, isTrue);
      expect(defaults, const ToolFeatureState());
      expect(defaults.modelGreetingEnabled, isTrue);
      expect(defaults.emailDraftEnabled, isTrue);

      await ToolFeatureSettings.setShellEconomyEnabled(false);
      await ToolFeatureSettings.setDiaryEnabled(false);
      await ToolFeatureSettings.setModelGreetingEnabled(false);
      await ToolFeatureSettings.setEmailDraftEnabled(false);

      final reloaded = await ToolFeatureSettings.load();
      expect(reloaded.scratchEnabled, isFalse);
      expect(reloaded.modelGreetingEnabled, isFalse);
      expect(reloaded.shopEnabled, isFalse);
      expect(reloaded.transferEnabled, isFalse);
      expect(reloaded.coinSnapshotEnabled, isFalse);
      expect(reloaded.diaryEnabled, isFalse);
      expect(reloaded.emailDraftEnabled, isFalse);
    },
  );

  test('shell economy aliases follow the merged capability switch', () {
    expect(const ToolFeatureState().shellEconomyEnabled, isTrue);
    expect(
      const ToolFeatureState(shellEconomyEnabled: false).shellEconomyEnabled,
      isFalse,
    );
  });

  test('a retired master switch becomes unchecked items', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ability_tool_prompts_enabled': false,
      'ability_emotion_enabled': true,
    });

    final loaded = await ToolFeatureSettings.load();
    expect(
      loaded,
      const ToolFeatureState().withAll(false).copyWith(modelGreetingEnabled: true),
    );
    expect(await MemorySettings.isAbilityEnabled('emotion'), isFalse);

    // 換算只做一次：之後單獨打開的不會再被關回去。
    await ToolFeatureSettings.saveState(loaded.copyWith(memoryEnabled: true));
    expect((await ToolFeatureSettings.load()).memoryEnabled, isTrue);
  });

  test('memory only turns the rest off and restores it afterwards', () async {
    final before = await ToolFeatureSettings.saveState(
      const ToolFeatureState(diaryEnabled: false),
    );

    final applied = await ToolFeatureSettings.activatePreset(
      FeatureModulePreset.memoryOnly,
    );
    expect(applied.memoryEnabled, isTrue);
    expect(applied.emotionEnabled, isTrue);
    expect(applied.webSearchEnabled, isFalse);
    expect(applied.modelGreetingEnabled, isFalse);
    expect(
      await ToolFeatureSettings.getActivePresetId(),
      FeatureModulePreset.memoryOnly.id,
    );

    expect(await ToolFeatureSettings.activatePreset(null), before);
    expect(await ToolFeatureSettings.getActivePresetId(), isEmpty);
  });

  test('a hand-changed preset no longer counts as applied', () async {
    final applied = await ToolFeatureSettings.activatePreset(
      FeatureModulePreset.memoryOnly,
    );
    await ToolFeatureSettings.saveState(
      applied.copyWith(modelGreetingEnabled: true),
    );
    expect(await ToolFeatureSettings.getActivePresetId(), isEmpty);
  });

  test('old six-item presets leave the newer items alone', () {
    final preset = FeatureModulePreset.fromJson(<String, dynamic>{
      'id': 'old',
      'name': 'Old',
      'image_generation': false,
      'tool_prompts': true,
    });
    final state = preset.stateOver(
      const ToolFeatureState(webSearchEnabled: false),
    );
    expect(state.imageGenerationEnabled, isFalse);
    expect(state.webSearchEnabled, isFalse);
    expect(state.memoryEnabled, isTrue);
  });

  test(
    'one named preset can become the default RP capability bundle',
    () async {
      final first = FeatureModulePreset(
        id: 'rp-first',
        name: 'RP first',
        applyToRp: true,
        state: const ToolFeatureState(
          imageGenerationEnabled: false,
          diaryEnabled: false,
          webSearchEnabled: false,
        ),
      );
      final second = FeatureModulePreset(
        id: 'rp-second',
        name: 'RP second',
        applyToRp: true,
        state: const ToolFeatureState(
          imageGenerationEnabled: true,
          diaryEnabled: true,
          webSearchEnabled: true,
          rpDailyLifeToolsEnabled: true,
        ),
      );

      await ToolFeatureSettings.savePreset(first);
      await ToolFeatureSettings.savePreset(second);

      final presets = await ToolFeatureSettings.loadPresets();
      expect(presets.where((preset) => preset.applyToRp), hasLength(1));
      expect(presets.last.id, 'rp-second');

      final rp = await ToolFeatureSettings.loadForContext(ContextMode.rp);
      expect(rp.imageGenerationEnabled, isTrue);
      expect(rp.diaryEnabled, isTrue);
      expect(rp.webSearchEnabled, isTrue);
      // 生物鐘在 RP 不跑，預設裡勾了也一樣。
      expect(rp.bioclockEnabled, isFalse);
      expect(rp.rpDailyLifeToolsEnabled, isTrue);
    },
  );

  test(
    'daily shell grant is frozen while every economy module is off',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ability_scratch_card_enabled': false,
        'ability_transfer_enabled': false,
        'shop_enabled': false,
        'ability_coin_snapshot_enabled': false,
        'scratch_coins__user': 125,
        'scratch_coins_char-a': 230,
      });
      await ToolFeatureSettings.load();

      await ScratchService.checkDailyGrant(
        characterIds: const <String>['char-a'],
      );

      expect(await ScratchService.getUserCoins(), 125);
      expect(await ScratchService.getCoins('char-a'), 230);
    },
  );

  test('turning everything off keeps the no-nagging constraint', () async {
    expect(const ToolFeatureState().withAll(false).unhurriedEnabled, isTrue);
    final applied = await ToolFeatureSettings.activatePreset(
      FeatureModulePreset.memoryOnly,
    );
    expect(applied.unhurriedEnabled, isTrue);

    await ToolFeatureSettings.saveState(
      applied.copyWith(unhurriedEnabled: false),
    );
    expect(await ToolFeatureSettings.isUnhurriedFor('c1'), isFalse);
    await ToolFeatureSettings.setUnhurriedFor('c1', true);
    expect(await ToolFeatureSettings.isUnhurriedFor('c1'), isTrue);
    expect(await ToolFeatureSettings.isUnhurriedFor('c2'), isFalse);
  });
}
