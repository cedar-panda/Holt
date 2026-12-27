import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/screens/api_settings_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/settings/web_search_settings.dart';
import 'package:project_yanci/services/web_search_service.dart';
import 'package:project_yanci/widgets/option_picker.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_behavior_settings.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_model_settings.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureStorageTestMock secureStorage;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    secureStorage = SecureStorageTestMock()..install();
  });

  tearDown(() => secureStorage.uninstall());

  test(
    'web search defaults are enabled in developer preview and bounded',
    () async {
      expect(await WebSearchSettings.getEnabled(), isTrue);
      expect(await WebSearchSettings.getMode(), WebSearchMode.auto);
      expect(
        await WebSearchSettings.getDailyProviderLaunchCap(),
        WebSearchSettings.defaultDailyProviderLaunchCap,
      );
      expect(
        await WebSearchSettings.getMaxResults(),
        WebSearchSettings.defaultMaxResults,
      );
    },
  );

  test('compile-time developer-preview gate controls live state', () async {
    await WebSearchSettings.saveEnabled(true);
    expect(
      await WebSearchSettings.getEnabled(),
      webSearchLiveDeveloperPreviewEnabled,
    );
  });

  test('web search mode and enabled state round-trip', () async {
    await WebSearchSettings.saveEnabled(true);
    expect(await WebSearchSettings.getEnabled(), isTrue);

    for (final mode in WebSearchMode.values.where(
      (mode) => mode != WebSearchMode.dual,
    )) {
      await WebSearchSettings.saveMode(mode);
      expect(await WebSearchSettings.getMode(), mode);
    }

    await WebSearchSettings.saveMode(WebSearchMode.dual);
    expect(await WebSearchSettings.getMode(), WebSearchMode.auto);
  });

  test('daily provider-launch cap clamps writes to 1 through 100', () async {
    await WebSearchSettings.saveDailyProviderLaunchCap(0);
    expect(await WebSearchSettings.getDailyProviderLaunchCap(), 1);

    await WebSearchSettings.saveDailyProviderLaunchCap(101);
    expect(await WebSearchSettings.getDailyProviderLaunchCap(), 100);
  });

  test(
    'web page limit defaults to 2 and clamps writes to 1 through 20',
    () async {
      expect(await WebSearchSettings.getMaxResults(), 2);
      await WebSearchSettings.saveMaxResults(0);
      expect(await WebSearchSettings.getMaxResults(), 1);
      await WebSearchSettings.saveMaxResults(21);
      expect(await WebSearchSettings.getMaxResults(), 20);
    },
  );

  test('unknown persisted mode falls back to auto', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'web_search_mode_v1': 'future-mode',
    });

    expect(await WebSearchSettings.getMode(), WebSearchMode.auto);
  });

  test(
    'retired OpenRouter default resolves in memory without rewriting it',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'web_search_openrouter_model_v1': 'google/gemini-2.0-flash-001',
      });
      await ApiSettings.saveOpenRouterApiKey('openrouter-test-key');

      final configuration =
          await const ApiSettingsWebSearchConfigurationSource().load();
      final openRouter = configuration.providers.singleWhere(
        (provider) => provider.id == WebSearchProviderId.openRouter,
      );

      expect(openRouter.model, openRouterWebSearchPreviewModel);
      expect(
        await WebSearchSettings.getOpenRouterSearchModel(),
        'google/gemini-2.0-flash-001',
        reason: 'read-time migration must not mutate existing preferences',
      );
    },
  );

  test('legacy dual source migrates to auto', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'web_search_mode_v1': 'dual',
    });

    expect(await WebSearchSettings.getMode(), WebSearchMode.auto);
  });

  test(
    'custom API source is available to native search as the relay',
    () async {
      await ApiSettings.saveOaiCompatBaseUrl('https://relay.example/v1');
      await ApiSettings.saveOaiCompatApiKey('relay-test-key');
      await ApiSettings.saveProviderModelSelection(
        'openai_compatible',
        'relay/search-capable-model',
      );

      final configuration =
          await const ApiSettingsWebSearchConfigurationSource().load();
      final relay = configuration.providers.singleWhere(
        (provider) => provider.id == WebSearchProviderId.relay,
      );

      expect(relay.apiKey, 'relay-test-key');
      expect(relay.model, 'relay/search-capable-model');
      expect(relay.endpoint, 'https://relay.example/v1/chat/completions');

      final plan = await const HybridWebSearchService().resolvePlan(
        WebSearchMode.auto,
      );
      expect(plan.providers.single.id, WebSearchProviderId.relay);
      expect(plan.providers.single.model, 'relay/search-capable-model');
    },
  );

  testWidgets('functional search settings list starred models for the source', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    await WebSearchSettings.saveEnabled(true);
    await WebSearchSettings.saveMode(WebSearchMode.gemini);
    await ApiSettings.saveGeminiApiKey('gemini-test-key');
    await ApiSettings.saveProviderModelSelection('gemini', 'gemini-2.5-flash');
    await ApiSettings.toggleStarModel('gemini-2.5-flash', provider: 'gemini');
    await ApiSettings.toggleStarModel(
      'gemini-3.1-flash-preview',
      provider: 'gemini',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarModelSettings(part: SidebarModelPart.search),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final searchHeader = find.byKey(
      const ValueKey('sidebar-section-header-search_model'),
    );
    await tester.tap(searchHeader);
    await tester.pumpAndSettle();

    final searchPicker = tester.widget<OptionPickerField<String>>(
      find.byType(OptionPickerField<String>),
    );
    expect(searchPicker.searchable, isTrue);
    expect(
      searchPicker.options.map((option) => option.label),
      containsAll(<String>['gemini-2.5-flash', 'gemini-3.1-flash-preview']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('web-search limits live beside the search switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    await WebSearchSettings.saveEnabled(true);
    await WebSearchSettings.saveMaxResults(6);
    await WebSearchSettings.saveDailyProviderLaunchCap(24);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarBehaviorSettings(
              section: SidebarBehaviorSection.webSearch,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('網路搜尋'));
    await tester.pumpAndSettle();

    expect(find.text('每次搜尋網頁數'), findsOneWidget);
    // 數值改成方框輸入：數字在輸入框裡，單位是輸入框的後綴。
    expect(find.widgetWithText(TextFormField, '6'), findsWidgets);
    expect(find.text(' 頁'), findsOneWidget);
    expect(find.text('每日供應商啟動上限'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '24'), findsWidgets);
    expect(find.text(' 次／日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keep-alive quiet hours live under cache behavior', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    await ApiSettings.saveProviderModelSelection('gemini', 'gemini-2.5-flash');
    await MemorySettings.saveEnablePromptCaching(true);
    await MemorySettings.saveKeepAliveEnabled(true);
    await MemorySettings.saveQuietStartHour(22);
    await MemorySettings.saveQuietEndHour(8);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarBehaviorSettings(
              section: SidebarBehaviorSection.cost,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // 上下文策略這一頁沒有標題列，內容固定攤開。
    expect(find.text('安靜時段（不發延續請求）'), findsOneWidget);
    expect(find.text('22:00'), findsOneWidget);
    expect(find.text('08:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search relay settings fall back and save from search model', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    await WebSearchSettings.saveMode(WebSearchMode.relay);
    await ApiSettings.saveOaiCompatBaseUrl('https://relay.example/v1');
    await ApiSettings.saveOaiCompatApiKey('main-relay-key');
    await ApiSettings.saveOaiCompatModel('relay/search-model');

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarModelSettings(part: SidebarModelPart.search),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('搜尋模型'));
    await tester.pumpAndSettle();

    final endpoint = find.byKey(const ValueKey('search-relay-endpoint-field'));
    final key = find.byKey(const ValueKey('search-relay-api-key-field'));
    expect(
      tester.widget<TextField>(endpoint).controller?.text,
      'https://relay.example/v1/chat/completions',
    );
    expect(tester.widget<TextField>(key).controller?.text, 'main-relay-key');

    await tester.enterText(
      endpoint,
      'https://search.example/v1/chat/completions',
    );
    await tester.enterText(key, 'search-only-key');
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      await WebSearchSettings.getRelayEndpoint(),
      'https://search.example/v1/chat/completions',
    );
    expect(await WebSearchSettings.getRelayApiKey(), 'search-only-key');
    expect(await WebSearchSettings.getRelayModel(), 'relay/search-model');
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider picker remains and advanced entry is removed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    await ApiSettings.saveGeminiApiKey('gemini-test-key');

    await tester.pumpWidget(const MaterialApp(home: ApiSettingsScreen()));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.tap(find.byKey(const Key('api_settings_provider_selector')));
    await tester.pump();
    expect(find.byKey(const Key('api_settings_provider_xai')), findsOneWidget);
    await tester.tap(find.byKey(const Key('api_settings_provider_xai')));
    await tester.pumpAndSettle();
    expect(find.text('xAI (Grok)'), findsOneWidget);

    expect(find.byKey(const Key('api_settings_advanced_button')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite model entry opens management dialog and can delete', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');
    const model = 'relay/model-for-dialog';
    await ApiSettings.toggleStarModel(model, provider: 'openai_compatible');

    await tester.pumpWidget(const MaterialApp(home: ApiSettingsScreen()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.tap(
      find.byKey(const Key('api_settings_favorite_models_button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('api_settings_favorite_models_dialog')),
      findsOneWidget,
    );
    expect(find.textContaining('長按條目拖動'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('api_settings_favorite_models_dialog')),
        matching: find.text('自訂中轉站'),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(
        const ValueKey<String>(
          'delete_favorite_model_openai_compatible\u0000$model',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(await ApiSettings.getStarredModels(), isNot(contains(model)));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'leaving the page before 450ms flushes pending search relay edits',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await L.setLocale('zh_TW');
      await WebSearchSettings.saveMode(WebSearchMode.relay);
      await ApiSettings.saveOaiCompatBaseUrl('https://relay.example/v1');
      await ApiSettings.saveOaiCompatApiKey('old-key');
      await ApiSettings.saveOaiCompatModel('relay/search-model');

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SidebarModelSettings(part: SidebarModelPart.search),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('搜尋模型'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('search-relay-endpoint-field')),
        'https://fast-exit.example/v1/chat/completions',
      );
      await tester.enterText(
        find.byKey(const ValueKey('search-relay-api-key-field')),
        'fast-exit-key-tail',
      );
      // Immediately unmount before the 450ms debounce timer fires.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      expect(
        await WebSearchSettings.getRelayEndpoint(),
        'https://fast-exit.example/v1/chat/completions',
      );
      expect(await WebSearchSettings.getRelayApiKey(), 'fast-exit-key-tail');
      expect(tester.takeException(), isNull);
    },
  );
}
