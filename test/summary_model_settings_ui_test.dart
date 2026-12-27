import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/screens/api_settings_screen.dart';
import 'package:project_yanci/screens/cost_context_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/widgets/api_advanced_settings.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureStorageTestMock secureStorage;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secureStorage = SecureStorageTestMock()..install();
  });

  tearDown(() => secureStorage.uninstall());

  testWidgets('API settings only holds the chat model and its provider', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: ApiSettingsScreen()));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('api_settings_advanced_button')), findsNothing);

    expect(
      find.byKey(const Key('api_settings_functional_models_button')),
      findsNothing,
    );
    expect(find.text('Summary model'), findsNothing);

    expect(
      find.byKey(const Key('api_settings_model_search_field')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('each functional model sits with the thing it serves', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await L.setLocale('zh_TW');

    Future<void> openPage(CostContextSection section) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CostContextScreen(key: ValueKey(section), section: section),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await openPage(CostContextSection.memory);
    expect(
      find.descendant(
        of: find.byKey(
          const ValueKey('sidebar-section-header-embedding_model'),
        ),
        matching: find.text('關閉 · 僅使用 trigram'),
      ),
      findsOneWidget,
    );
    await openPage(CostContextSection.summary);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar-section-header-summary_model')),
        matching: find.text('gemini-3-flash · Gemini'),
      ),
      findsOneWidget,
    );
    expect(tester.widget<Text>(find.text('摘要模型')).style?.fontSize, 14);

    await openPage(CostContextSection.interactions);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar-section-header-sticker_model')),
        matching: find.textContaining('跟隨聊天 · '),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar-section-header-search_model')),
        matching: find.text('自動（依來源預設）'),
      ),
      findsOneWidget,
    );
    await openPage(CostContextSection.voice);
    final ttsKey = tester.widget<TextField>(
      find.byKey(const ValueKey('functional_tts_key_openai')),
    );
    expect(ttsKey.obscureText, isTrue);
    expect(ttsKey.decoration?.border, isA<OutlineInputBorder>());
    expect(ttsKey.decoration?.suffixIcon, isA<IconButton>());
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite models can be viewed and removed', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const favorite = StarredModelEntry(
      provider: 'openrouter',
      modelId: 'anthropic/claude-sonnet-4',
    );
    await ApiSettings.saveStarredModelEntryOrder(<StarredModelEntry>[favorite]);

    await tester.pumpWidget(const MaterialApp(home: ApiSettingsScreen()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('api_settings_favorite_models_button')),
      420,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(
      find.byKey(const Key('api_settings_favorite_models_button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('api_settings_favorite_models_dialog')),
      findsOneWidget,
    );
    expect(find.text('anthropic/claude-sonnet-4'), findsOneWidget);
    await tester.tap(
      find.byKey(
        ValueKey<String>('delete_favorite_model_${favorite.identity}'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('anthropic/claude-sonnet-4'), findsNothing);
    expect(await ApiSettings.getStarredModelEntries(), isEmpty);
  });

  testWidgets('cache summary exposes shared Daily and RP custom rules', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'enable_prompt_caching': true,
      'cache_window_summary_enabled': true,
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ApiAdvancedSettings(cacheOnly: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('custom_summary_rules_entry_cache')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('custom_summary_rules_dialog_cache')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('custom_summary_rules_daily_field')),
      findsOneWidget,
    );
    expect(find.text('RP'), findsWidgets);
  });
}
