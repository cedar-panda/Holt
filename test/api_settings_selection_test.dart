import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/aihubmix_service.dart';
import 'package:project_yanci/services/xai_service.dart';
import 'package:project_yanci/services/deepinfra_service.dart';
import 'package:project_yanci/services/provider_model_catalog.dart';
import 'package:project_yanci/services/reasoning_effort.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureStorageTestMock secureStorage;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
    });
    secureStorage = SecureStorageTestMock()..install();
  });

  tearDown(() => secureStorage.uninstall());

  test('Vertex AI provider label has no model-family suffix', () {
    expect(ProviderModelCatalog.label('vertex_ai'), 'Vertex AI');
  });

  test('each character keeps its own model snapshot', () async {
    expect(await ApiSettings.getCharacterModelSnapshot('char-a'), isNull);
    await ApiSettings.saveCharacterModelSnapshot(
      'char-a',
      provider: 'openrouter',
      model: 'anthropic/claude-opus-5',
    );
    await ApiSettings.saveCharacterModelSnapshot(
      'char-b',
      provider: 'zenmux',
      model: 'openai/gpt-5',
    );
    final a = await ApiSettings.getCharacterModelSnapshot('char-a');
    final b = await ApiSettings.getCharacterModelSnapshot('char-b');
    expect(a?.provider, 'openrouter');
    expect(a?.modelId, 'anthropic/claude-opus-5');
    expect(b?.provider, 'zenmux');
    expect(await ApiSettings.getCharacterModelSnapshot('char-c'), isNull);
  });

  test(
    'thinking display and strength follow each character\'s last choice',
    () async {
      // 三態上線前的開關：開＝顯示模型思考。
      await ApiSettings.saveThinkingChain(true);
      expect(await ApiSettings.getThinkingDisplay(), ThinkingDisplay.model);

      await ApiSettings.setThinkingDisplay(
        ThinkingDisplay.handwritten,
        characterId: 'char-a',
      );
      await ApiSettings.setReasoningEffort('high', characterId: 'char-a');
      expect(
        await ApiSettings.getThinkingDisplay(characterId: 'char-a'),
        ThinkingDisplay.handwritten,
      );
      expect(
        await ApiSettings.getReasoningEffort(characterId: 'char-a'),
        'high',
      );
      // 沒選過的角色跟著全域最後選的。
      expect(
        await ApiSettings.getThinkingDisplay(characterId: 'char-b'),
        ThinkingDisplay.handwritten,
      );
      // 全域設定套用到所有角色，並清除角色覆寫。
      await ApiSettings.setThinkingDisplay(ThinkingDisplay.off);
      expect(
        await ApiSettings.getThinkingDisplay(characterId: 'char-a'),
        ThinkingDisplay.off,
      );
      expect(
        await ApiSettings.getThinkingDisplay(characterId: 'char-b'),
        ThinkingDisplay.off,
      );
    },
  );

  test(
    'handwritten prompt binds to a character until it matches shared',
    () async {
      await ApiSettings.setHandwrittenThinkingPrompt('通用心聲');
      expect(
        await ApiSettings.getHandwrittenThinkingPrompt(characterId: 'char-a'),
        '通用心聲',
      );
      await ApiSettings.setHandwrittenThinkingPrompt(
        '阿寧專用',
        characterId: 'char-a',
      );
      await ApiSettings.setHandwrittenThinkingPrompt('通用改了');
      expect(
        await ApiSettings.getHandwrittenThinkingPrompt(characterId: 'char-a'),
        '阿寧專用',
      );
      expect(
        await ApiSettings.getHandwrittenThinkingPrompt(characterId: 'char-b'),
        '通用改了',
      );
      // 改成跟通用一樣＝解綁，之後通用再改也跟著走。
      await ApiSettings.setHandwrittenThinkingPrompt(
        '通用改了',
        characterId: 'char-a',
      );
      expect(
        await ApiSettings.hasCharacterHandwrittenThinkingPrompt('char-a'),
        isFalse,
      );
    },
  );

  test('a fresh install leaves Thinking off and strength automatic', () async {
    expect(await ApiSettings.getThinkingChain(), isFalse);
    expect(await ApiSettings.getReasoningEffort(), 'auto');
    await ApiSettings.setReasoningEffort('high');
    expect(await ApiSettings.getThinkingChain(), isFalse);
  });

  test('reasoning effort migrates and supports window overrides', () async {
    await ApiSettings.saveThinkingChain(true);
    expect(await ApiSettings.getReasoningEffort(), 'auto');
    await ApiSettings.setReasoningEffort('medium');

    await ApiSettings.setReasoningEffort('high', conversationId: 'window-a');
    await ApiSettings.setReasoningEffort('auto', conversationId: 'window-b');

    expect(
      await ApiSettings.getReasoningEffort(conversationId: 'window-a'),
      'high',
    );
    expect(
      await ApiSettings.getReasoningEffort(conversationId: 'window-b'),
      'auto',
    );
    expect(await ApiSettings.getReasoningEffort(), 'medium');
    expect(await ApiSettings.getThinkingMachinesEffort(), 'high');
  });

  test('thinking switch is independent of selected strength', () async {
    await ApiSettings.setThinkingChain(true, conversationId: 'window-a');
    await ApiSettings.setReasoningEffort('high', conversationId: 'window-a');
    await ApiSettings.setThinkingChain(false, conversationId: 'window-a');
    expect(
      await ApiSettings.getThinkingChain(conversationId: 'window-a'),
      isFalse,
    );
    expect(
      await ApiSettings.getReasoningEffort(conversationId: 'window-a'),
      'high',
    );
    await ApiSettings.setReasoningEffort('low', conversationId: 'window-a');
    expect(
      await ApiSettings.getThinkingChain(conversationId: 'window-a'),
      isFalse,
    );
    await ApiSettings.setThinkingChain(true, conversationId: 'window-a');
    expect(
      await ApiSettings.getReasoningEffort(conversationId: 'window-a'),
      'low',
    );
  });

  test(
    'Thinking Machines card follows shared effort without overriding auto',
    () async {
      await ApiSettings.setReasoningEffort('auto');
      await ApiSettings.saveThinkingMachinesEffort('xhigh');
      expect(await ApiSettings.getReasoningEffort(), 'auto');
      expect(await ApiSettings.getThinkingMachinesEffort(), 'xhigh');

      await ApiSettings.setReasoningEffort('medium');
      await ApiSettings.saveThinkingMachinesEffort('low');
      expect(await ApiSettings.getReasoningEffort(), 'low');
      expect(await ApiSettings.getThinkingMachinesEffort(), 'low');
    },
  );

  test(
    'provider readiness follows each adapter minimum configuration',
    () async {
      expect(
        await ApiSettings.hasUsableProviderConfiguration('openrouter'),
        isFalse,
      );
      await ApiSettings.saveOpenRouterApiKey('sk-or-test');
      expect(
        await ApiSettings.hasUsableProviderConfiguration('openrouter'),
        isTrue,
      );

      await ApiSettings.saveLocalApiBaseUrl('http://127.0.0.1:1234/v1');
      expect(
        await ApiSettings.hasUsableProviderConfiguration('local_api'),
        isTrue,
      );

      await ApiSettings.saveOaiCompatBaseUrl('https://api.example.com/v1');
      expect(
        await ApiSettings.hasUsableProviderConfiguration('openai_compatible'),
        isFalse,
      );
      await ApiSettings.saveOaiCompatApiKey('custom-test-key');
      expect(
        await ApiSettings.hasUsableProviderConfiguration('openai_compatible'),
        isTrue,
      );

      expect(
        await ApiSettings.hasUsableProviderConfiguration('aihubmix'),
        isFalse,
      );
      await ApiSettings.saveAihubMixApiKey('sk-aihubmix-test');
      expect(
        await ApiSettings.hasUsableProviderConfiguration('aihubmix'),
        isTrue,
      );

      expect(await ApiSettings.hasUsableProviderConfiguration('local'), isTrue);
      expect(
        await ApiSettings.hasUsableProviderConfiguration('unknown_gateway'),
        isFalse,
      );
    },
  );

  for (final provider in <String>[
    'openrouter',
    'xai',
    'bedrock',
    'gemini',
    'deepseek',
    'deepinfra',
    'qwen',
    'sakana',
    'zenmux',
    'aihubmix',
    'thinking_machines',
    'openai_compatible',
    'local_api',
    'local',
  ]) {
    test(
      '$provider reports missing configuration as ApiConfigException',
      () async {
        await expectLater(
          ApiSettings.buildAdapter(
            overrideProvider: provider,
            overrideModel: 'model-x',
          ),
          throwsA(isA<ApiConfigException>()),
        );
      },
    );
  }

  test('xAI key and model build the native Grok adapter', () async {
    await ApiSettings.saveXaiApiKey('xai-test-key');
    await ApiSettings.saveProviderModelSelection('xai', 'grok-4.5');

    expect(await ApiSettings.getXaiApiKey(), 'xai-test-key');
    expect(await ApiSettings.getModelForProvider('xai'), 'grok-4.5');
    expect(await ApiSettings.buildAdapter(), isA<XaiService>());
  });

  test('DeepInfra key and model build the direct adapter', () async {
    await ApiSettings.saveDeepInfraApiKey('deepinfra-test-key');
    await ApiSettings.saveProviderModelSelection(
      'deepinfra',
      'Qwen/Qwen3.8-Flash',
    );

    expect(await ApiSettings.getDeepInfraApiKey(), 'deepinfra-test-key');
    expect(
      await ApiSettings.getModelForProvider('deepinfra'),
      'Qwen/Qwen3.8-Flash',
    );
    expect(await ApiSettings.buildAdapter(), isA<DeepInfraService>());
  });

  test('AIHubMix keeps its key and model separate from other relays', () async {
    await ApiSettings.saveAihubMixApiKey('sk-aihubmix-test');
    await ApiSettings.saveOaiCompatApiKey('sk-custom-relay-test');
    await ApiSettings.saveProviderModelSelection(
      'aihubmix',
      'claude-sonnet-4-6',
    );

    expect(await ApiSettings.getAihubMixApiKey(), 'sk-aihubmix-test');
    expect(await ApiSettings.getOaiCompatApiKey(), 'sk-custom-relay-test');
    expect(
      await ApiSettings.getModelForProvider('aihubmix'),
      'claude-sonnet-4-6',
    );
    expect(await ApiSettings.buildAdapter(), isA<AihubMixService>());
  });

  test(
    'legacy AIHubMax settings migrate to the corrected AIHubMix channel',
    () async {
      secureStorage.uninstall();
      secureStorage = SecureStorageTestMock(
        initialValues: const <String, String>{
          'aihubmax_api_key': 'sk-legacy-mix-test',
        },
      )..install();
      SharedPreferences.setMockInitialValues(<String, Object>{
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'api_provider': 'aihubmax',
        'aihubmax_model': 'gemini-3-flash-preview-free',
        'image_gen_provider': 'aihubmax',
        'image_gen_models_v1': '{"aihubmax":"gemini-3.1-flash-image"}',
      });

      expect(await ApiSettings.getApiProvider(), 'aihubmix');
      expect(await ApiSettings.getImageGenProvider(), 'aihubmix');
      expect(await ApiSettings.getAihubMixApiKey(), 'sk-legacy-mix-test');
      expect(
        await ApiSettings.getModelForProvider('aihubmix'),
        'gemini-3-flash-preview-free',
      );
      expect(
        await ApiSettings.getImageGenModel(provider: 'aihubmix'),
        'gemini-3.1-flash-image',
      );
      expect(await ApiSettings.buildAdapter(), isA<AihubMixService>());
    },
  );

  test('OpenAI-compatible source distinguishes a missing API key', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'oai_compat_base_url': 'https://api.example.com/v1',
    });

    await expectLater(
      ApiSettings.buildAdapter(
        overrideProvider: 'openai_compatible',
        overrideModel: 'model-x',
      ),
      throwsA(
        isA<ApiConfigException>().having(
          (error) => error.message,
          'message',
          contains('API Key'),
        ),
      ),
    );
  });

  test('starred model remembers its API provider', () async {
    await ApiSettings.toggleStarModel(
      '[A2-量]claude-opus-4-6-thinking',
      provider: 'openai_compatible',
    );

    expect(
      await ApiSettings.getStarredModelProvider(
        '[A2-量]claude-opus-4-6-thinking',
      ),
      'openai_compatible',
    );
  });

  test(
    'window summary defaults to Gemini 3 Flash as a provider pair',
    () async {
      expect(
        await MemorySettings.getSummaryModel(),
        MemorySettings.defaultSummaryModel,
      );
      expect(
        await MemorySettings.getSummaryProvider(),
        MemorySettings.defaultSummaryProvider,
      );
      expect(
        await ApiSettings.resolveSummaryModelProvider(
          await MemorySettings.getSummaryModel(),
        ),
        'gemini',
      );
    },
  );

  test('explicit follow-main summary selection stays empty', () async {
    await MemorySettings.saveSummarySelection(provider: '', model: '');

    expect(await MemorySettings.getSummaryModel(), isEmpty);
    expect(await MemorySettings.getSummaryProvider(), isEmpty);
  });

  test('legacy summary model keeps its starred API provider', () async {
    const model = '[A-按次]gemini-3-flash';
    await ApiSettings.toggleStarModel(model, provider: 'openai_compatible');
    await MemorySettings.saveSummaryModel(model);

    expect(await MemorySettings.getSummaryModel(), model);
    expect(await MemorySettings.getSummaryProvider(), isEmpty);
    expect(
      await ApiSettings.resolveSummaryModelProvider(model),
      'openai_compatible',
    );
  });

  test('summary provider and model are saved and restored together', () async {
    await MemorySettings.saveSummarySelection(
      provider: 'openrouter',
      model: 'google/gemini-3-flash',
    );

    expect(await MemorySettings.getSummaryProvider(), 'openrouter');
    expect(await MemorySettings.getSummaryModel(), 'google/gemini-3-flash');
  });

  test('removing a star also removes its provider association', () async {
    const model = '[A-按次]gemini-3-flash';
    await ApiSettings.toggleStarModel(model, provider: 'openai_compatible');
    await ApiSettings.toggleStarModel(model, provider: 'openai_compatible');

    expect(await ApiSettings.getStarredModels(), isNot(contains(model)));
    expect(await ApiSettings.getStarredModelProvider(model), isNull);
  });

  test('same model id stays independent across every provider', () async {
    const model = 'shared-model-id';
    await ApiSettings.toggleStarModel(model, provider: 'gemini');
    await ApiSettings.toggleStarModel(model, provider: 'xai');
    await ApiSettings.toggleStarModel(model, provider: 'aihubmix');

    final entries = await ApiSettings.getStarredModelEntries();
    expect(
      entries
          .where((entry) => entry.modelId == model)
          .map((entry) => entry.provider),
      containsAll(<String>['gemini', 'xai', 'aihubmix']),
    );
    expect(await ApiSettings.getStarredModels(), <String>[model]);
    expect(await ApiSettings.isStarredModel(model, 'gemini'), isTrue);
    expect(await ApiSettings.isStarredModel(model, 'xai'), isTrue);
    expect(await ApiSettings.isStarredModel(model, 'aihubmix'), isTrue);

    await ApiSettings.toggleStarModel(model, provider: 'xai');
    expect(await ApiSettings.isStarredModel(model, 'gemini'), isTrue);
    expect(await ApiSettings.isStarredModel(model, 'xai'), isFalse);
    expect(await ApiSettings.isStarredModel(model, 'aihubmix'), isTrue);
  });

  test(
    'starred model usage ranks cloud first and resumes after re-starring',
    () async {
      const cloudA = 'anthropic/claude-sonnet-4';
      const cloudB = 'google/gemini-3-flash';
      const local = 'local:qwen3-4b';
      await ApiSettings.saveStarredModels([cloudA, local, cloudB]);

      await ApiSettings.recordStarredModelUsage(cloudA);
      await ApiSettings.recordStarredModelUsage(cloudB);
      await ApiSettings.recordStarredModelUsage(cloudB);
      for (var i = 0; i < 5; i++) {
        await ApiSettings.recordStarredModelUsage(local);
      }

      expect(await ApiSettings.getRankedStarredModels(), [
        cloudB,
        cloudA,
        local,
      ]);

      await ApiSettings.saveStarredModels([cloudA, local]);
      await ApiSettings.recordStarredModelUsage(cloudB);
      expect(await ApiSettings.getRankedStarredModels(), [cloudA, local]);

      await ApiSettings.saveStarredModels([cloudA, local, cloudB]);
      expect(await ApiSettings.getRankedStarredModels(), [
        cloudB,
        cloudA,
        local,
      ]);
      final cloudBIdentity = StarredModelEntry(
        provider: 'openrouter',
        modelId: cloudB,
      ).identity;
      expect(
        (await ApiSettings.getStarredModelUsageCounts())[cloudBIdentity],
        2,
      );
    },
  );

  test('manual favorite order overrides usage ranking', () async {
    const first = 'google/gemini-3-flash';
    const second = 'anthropic/claude-sonnet-4';
    await ApiSettings.saveStarredModels(<String>[first, second]);
    await ApiSettings.recordStarredModelUsage(second);
    await ApiSettings.recordStarredModelUsage(second);
    expect(await ApiSettings.getRankedStarredModels(), <String>[second, first]);

    await ApiSettings.saveStarredModelOrder(<String>[first, second]);

    expect(await ApiSettings.getRankedStarredModels(), <String>[first, second]);
  });

  test('provider and model selection are saved together', () async {
    const model = '[A2-量]claude-opus-4-6-thinking';
    await ApiSettings.saveProviderModelSelection('openai_compatible', model);

    expect(await ApiSettings.getApiProvider(), 'openai_compatible');
    expect(await ApiSettings.getModel(), model);
    expect(await ApiSettings.getModelForProvider('openai_compatible'), model);
  });

  test(
    'Thinking request state changes only when a sent value is recorded',
    () async {
      expect(
        await ApiSettings.getLastSentThinkingState(
          conversationId: 'window-a',
          provider: 'openrouter',
          model: 'anthropic/claude-sonnet-4',
          cacheChannel: 'text',
        ),
        isNull,
      );

      await ApiSettings.saveThinkingChain(true);
      expect(
        await ApiSettings.getLastSentThinkingState(
          conversationId: 'window-a',
          provider: 'openrouter',
          model: 'anthropic/claude-sonnet-4',
          cacheChannel: 'text',
        ),
        isNull,
        reason: 'UI selection alone must not establish a cache baseline',
      );

      await ApiSettings.recordSentThinkingState(
        conversationId: 'window-a',
        provider: 'openrouter',
        model: 'anthropic/claude-sonnet-4',
        cacheChannel: 'text',
        enabled: true,
      );
      expect(
        await ApiSettings.getLastSentThinkingState(
          conversationId: 'window-a',
          provider: 'openrouter',
          model: 'anthropic/claude-sonnet-4',
          cacheChannel: 'text',
        ),
        isTrue,
      );
      expect(
        await ApiSettings.getLastSentThinkingState(
          conversationId: 'window-a',
          provider: 'openrouter',
          model: 'different-model',
          cacheChannel: 'text',
        ),
        isNull,
        reason: 'provider/model cache identities must stay independent',
      );

      await ApiSettings.recordSentThinkingState(
        conversationId: 'window-a',
        provider: 'openrouter',
        model: 'anthropic/claude-sonnet-4',
        cacheChannel: 'text',
        enabled: false,
      );
      expect(
        await ApiSettings.getLastSentThinkingState(
          conversationId: 'window-a',
          provider: 'openrouter',
          model: 'anthropic/claude-sonnet-4',
          cacheChannel: 'text',
        ),
        isFalse,
      );
    },
  );

  test('legacy stars gain provider when loaded from that source', () async {
    const model = '[A-zy-按量]claude-sonnet-4-6';
    SharedPreferences.setMockInitialValues(<String, Object>{
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'starred_models': <String>[model],
    });

    await ApiSettings.rememberStarredModelProviders([
      model,
    ], 'openai_compatible');

    expect(
      await ApiSettings.getStarredModelProvider(model),
      'openai_compatible',
    );
  });

  test('model discovery never rebinds an existing provider pair', () async {
    const model = 'gemini-shared-model';
    await ApiSettings.toggleStarModel(model, provider: 'gemini');

    await ApiSettings.rememberStarredModelProviders([model], 'aihubmix');

    final entries = await ApiSettings.getStarredModelEntries();
    expect(entries, hasLength(1));
    expect(entries.single.provider, 'gemini');
    expect(entries.single.modelId, model);
  });

  test('legacy custom model is inferred from configured gateway', () async {
    const model = '[A2-量]claude-opus-4-6-thinking';
    SharedPreferences.setMockInitialValues(<String, Object>{
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'starred_models': <String>[model],
      'oai_compat_base_url': 'https://api.example.com/v1',
    });

    expect(
      await ApiSettings.resolveStarredModelProvider(model),
      'openai_compatible',
    );
    expect(
      await ApiSettings.getStarredModelProvider(model),
      'openai_compatible',
    );
  });

  test('legacy OpenRouter-style model keeps OpenRouter source', () async {
    const model = 'anthropic/claude-sonnet-4';
    SharedPreferences.setMockInitialValues(<String, Object>{
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'starred_models': <String>[model],
      'oai_compat_base_url': 'https://api.example.com/v1',
    });

    expect(await ApiSettings.resolveStarredModelProvider(model), 'openrouter');
  });

  test(
    'plain legacy star stays on the current provider when ambiguous',
    () async {
      const model = 'gpt-5.5';
      SharedPreferences.setMockInitialValues(<String, Object>{
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'starred_models': <String>[model],
        'api_provider': 'gemini',
        'gemini_model': 'gemini-3-flash',
      });

      expect(await ApiSettings.resolveStarredModelProvider(model), 'gemini');
    },
  );

  test('unknown provider never falls back to OpenRouter', () async {
    expect(
      () => ApiSettings.saveModelForProvider('unknown_gateway', 'model-x'),
      throwsUnsupportedError,
    );
    expect(
      () => ApiSettings.buildAdapter(overrideProvider: 'unknown_gateway'),
      throwsUnsupportedError,
    );
  });

  test('local model selection no longer uses OpenRouter as carrier', () async {
    await ApiSettings.saveProviderModelSelection('local', 'local:test-model');

    expect(await ApiSettings.getApiProvider(), 'local');
    expect(await ApiSettings.getModel(), 'local:test-model');
  });
}
