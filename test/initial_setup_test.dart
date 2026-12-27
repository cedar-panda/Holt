import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/screens/initial_setup_screen.dart';
import 'package:project_yanci/services/feature_hint_service.dart';
import 'package:project_yanci/services/initial_setup_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/character_signature_settings.dart';
import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/services/settings/context_mode_settings.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/services/settings/theme_settings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:project_yanci/services/tool_feature_settings.dart';
import 'package:project_yanci/services/user_persona_service.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/theme/theme_presets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late SecureStorageTestMock secureStorage;

  setUp(() async {
    secureStorage = SecureStorageTestMock()..install();
    SharedPreferences.setMockInitialValues({
      'app_locale': 'zh_TW',
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
    });
    await L.load();
    YanciTheme.setPreset('dawn');
  });

  tearDown(() => secureStorage.uninstall());

  test('minimal TA draft persists into the real character stores', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createSchemaForTesting(db);
    DatabaseHelper.useDatabaseForTesting(db);

    try {
      await UserSettings.saveUserName('小禾');
      final id = await InitialSetupService.createCharacter(
        const InitialCharacterDraft(
          name: '小星',
          gender: '女',
          relationship: '關係待定',
          description: '安靜但有主見的同行者',
        ),
      );

      expect(await UserSettings.getUserName(), '小禾');
      expect(await UserSettings.getCharacterName(), '小星');
      expect(await UserSettings.getActiveCharacterId(), id);

      final characters = await DatabaseHelper.getCharacters();
      expect(characters, hasLength(1));
      expect(characters.single['name'], '小星');
      expect(characters.single['gender'], '女');
      expect(characters.single['relationship'], '關係待定');
      expect(characters.single['description'], '安靜但有主見的同行者');
    } finally {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    }
  });

  test(
    'theme pair can save both slots while activating the day theme',
    () async {
      await ThemeSettings.saveThemePair(
        lightPresetId: 'dawn',
        darkPresetId: 'mist',
        activePresetId: 'dawn',
      );

      expect(await ThemeSettings.getLastLightPreset(), 'dawn');
      expect(await ThemeSettings.getLastDarkPreset(), 'mist');
      expect(await ThemeSettings.getThemePreset(), 'dawn');
      expect(await ThemeSettings.getDarkMode(), isFalse);
    },
  );

  test('setup identity sync updates an existing default persona', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createSchemaForTesting(db);
    DatabaseHelper.useDatabaseForTesting(db);
    try {
      await UserSettings.saveUserName('舊名字');
      await UserPersonaService.ensureDefaultPersona();
      await UserPersonaService.syncDefaultPersonaIdentity(
        displayName: '新名字',
        bio: '睡前聊聊天',
      );
      final persona = await UserPersonaService.getPersona(
        UserPersonaService.defaultPersonaId,
      );
      expect(persona?.displayName, '新名字');
      expect(persona?.bio, '睡前聊聊天');
    } finally {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    }
  });

  test('weak guidance can be dismissed per surface', () async {
    expect(await FeatureHintService.shouldShow('api_settings'), isTrue);
    expect(await FeatureHintService.shouldShow('new_window'), isTrue);

    await FeatureHintService.markSeen('api_settings');

    expect(await FeatureHintService.shouldShow('api_settings'), isFalse);
    expect(await FeatureHintService.shouldShow('new_window'), isTrue);
  });

  test('first reply milestone ignores guide-only messages', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createSchemaForTesting(db);
    DatabaseHelper.useDatabaseForTesting(db);

    try {
      await DatabaseHelper.createConversation(
        Conversation(
          id: 'holt-guide-main',
          characterId: '__holt_guide__',
          createdAt: DateTime.utc(2026, 11, 14),
          updatedAt: DateTime.utc(2026, 11, 14),
        ),
      );
      await DatabaseHelper.insertMessage(
        Message(
          conversationId: 'holt-guide-main',
          characterId: '__holt_guide__',
          text: 'guide reply',
          isUser: false,
        ),
      );
      expect(await DatabaseHelper.hasAnyAssistantMessage(), isFalse);

      await DatabaseHelper.createConversation(
        Conversation(
          id: 'first-chat',
          characterId: 'char-a',
          createdAt: DateTime.utc(2026, 11, 14),
          updatedAt: DateTime.utc(2026, 11, 14),
        ),
      );
      await DatabaseHelper.insertMessage(
        Message(
          conversationId: 'first-chat',
          characterId: 'char-a',
          text: 'hello',
          isUser: false,
        ),
      );
      expect(await DatabaseHelper.hasAnyAssistantMessage(), isTrue);

      expect(await UserSettings.hasFirstChatReplyReceived(), isFalse);
      await UserSettings.markFirstChatReplyReceived();
      expect(await UserSettings.hasFirstChatReplyReceived(), isTrue);
    } finally {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    }
  });

  testWidgets('name step saves the name and shows only the minimal TA card', (
    tester,
  ) async {
    final db = await _openWidgetTestDatabase(tester);
    addTearDown(() async {
      DatabaseHelper.useDatabaseForTesting(null);
      await tester.runAsync(db.close);
    });
    await _pumpSetup(tester);
    await _continueFromModeStep(tester);

    expect(find.text('怎麼稱呼你～'), findsOneWidget);
    expect(find.text('無需引導'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.byKey(const ValueKey('initial-user-name')),
      '小禾',
    );
    await tester.tap(find.byKey(const ValueKey('initial-name-continue')));
    await _pumpUntilFound(
      tester,
      find.byKey(const ValueKey('initial-character-step')),
    );

    expect(await UserSettings.getUserName(), '小禾');
    expect(find.textContaining('與你相伴的那個'), findsWidgets);
    expect(find.text('跳過'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('initial-character-name')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('initial-character-gender')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('initial-character-relationship')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('initial-character-description')),
      findsOneWidget,
    );
    expect(find.text('畫畫錨點'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('initial-skip-step')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('initial-connection-step')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('initial-skip-step')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('initial-theme-step')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('initial-skip-step')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('home-ready'), findsOneWidget);
    expect(await UserSettings.isWeakGuidanceEnabled(), isTrue);
  });

  testWidgets(
    'replaying relationship setup with an existing character reaches connection page',
    (tester) async {
      final db = await _openWidgetTestDatabase(tester);
      addTearDown(() async {
        DatabaseHelper.useDatabaseForTesting(null);
        await tester.runAsync(db.close);
      });
      await tester.runAsync(
        () => InitialSetupService.createCharacter(
          const InitialCharacterDraft(name: '顧遠'),
        ),
      );
      await UserSettings.completeInitialSetup();
      await UserSettings.prepareInitialSetupReplay();

      await _pumpSetup(tester);
      expect(find.byKey(const ValueKey('initial-mode-step')), findsOneWidget);
      await _pumpUntilButtonEnabled(
        tester,
        find.byKey(const ValueKey('initial-mode-continue')),
      );
      await tester.tap(find.byKey(const ValueKey('initial-mode-continue')));
      await _pumpUntilFound(
        tester,
        find.byKey(const ValueKey('initial-connection-step')),
      );

      expect(await UserSettings.getInitialSetupMode(), 'daily');
      expect(await UserSettings.getInitialSetupStep(), 3);
      expect(
        find.byKey(const ValueKey('initial-connection-step')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('initial-character-step')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'relationship replay can continue while API configuration probing is pending',
    (tester) async {
      final db = await _openWidgetTestDatabase(tester);
      final apiProbe = Completer<bool>();
      addTearDown(() async {
        if (!apiProbe.isCompleted) apiProbe.complete(false);
        DatabaseHelper.useDatabaseForTesting(null);
        await tester.runAsync(db.close);
      });
      await tester.runAsync(
        () => InitialSetupService.createCharacter(
          const InitialCharacterDraft(name: '小星'),
        ),
      );
      await UserSettings.completeInitialSetup();
      await UserSettings.prepareInitialSetupReplay();

      await _pumpSetup(tester, apiConfigurationProbe: (_) => apiProbe.future);
      final continueButton = find.byKey(
        const ValueKey('initial-mode-continue'),
      );
      await _pumpUntilButtonEnabled(tester, continueButton);
      await tester.tap(continueButton);
      await _pumpUntilFound(
        tester,
        find.byKey(const ValueKey('initial-connection-step')),
      );

      expect(await UserSettings.getInitialSetupStep(), 3);
      expect(
        find.byKey(const ValueKey('initial-connection-step')),
        findsOneWidget,
      );
      expect(await UserSettings.getInitialSetupMode(), 'daily');
    },
  );

  testWidgets(
    'backup restore shortcut offers restore modes without completing setup',
    (tester) async {
      await _pumpSetup(tester);

      expect(find.byKey(const ValueKey('initial-skip-step')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('initial-restore-backup')));
      await tester.pumpAndSettle();

      expect(find.text('從本地檔案還原'), findsOneWidget);
      expect(find.text('面對面 Wi-Fi 同步'), findsOneWidget);
      expect(await UserSettings.shouldShowInitialSetup(), isTrue);
      expect(await UserSettings.isWeakGuidanceEnabled(), isTrue);
    },
  );

  testWidgets('inline custom API setup binds and stars the summary model', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'app_locale': 'zh_TW',
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
      'initial_setup_step': 3,
      'initial_setup_mode': 'daily',
    });
    await L.load();
    await _pumpSetup(tester);

    await tester.tap(find.text('自訂中轉站'));
    await _pumpUntilFound(
      tester,
      find.byKey(const ValueKey('initial-api-base-url')),
    );
    await _pumpUntilTextFieldEnabled(
      tester,
      find.byKey(const ValueKey('initial-api-base-url')),
    );
    expect(await ApiSettings.getApiProvider(), 'openai_compatible');
    await tester.enterText(
      find.byKey(const ValueKey('initial-api-base-url')),
      'https://fictional.example/v1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('initial-api-key-field')),
      'fakekey',
    );
    await tester.enterText(
      find.byKey(const ValueKey('initial-model-dropdown')),
      'fictional-chat-model',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await _dragUntilVisible(
      tester,
      find.byKey(const ValueKey('initial-connection-continue')),
    );
    await tester.tap(find.byKey(const ValueKey('initial-connection-continue')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('initial-theme-step')), findsOneWidget);
    expect(await ApiSettings.getApiProvider(), 'openai_compatible');
    expect(
      await ApiSettings.getOaiCompatBaseUrl(),
      'https://fictional.example/v1',
    );
    expect(await ApiSettings.getOaiCompatApiKey(), 'fakekey');
    expect(await ApiSettings.getOaiCompatModel(), 'fictional-chat-model');
    expect(await MemorySettings.getSummaryProvider(), 'openai_compatible');
    expect(await MemorySettings.getSummaryModel(), 'fictional-chat-model');
    expect(
      await ApiSettings.getStarredModelEntries(),
      contains(
        isA<StarredModelEntry>()
            .having((entry) => entry.provider, 'provider', 'openai_compatible')
            .having(
              (entry) => entry.modelId,
              'modelId',
              'fictional-chat-model',
            ),
      ),
    );
  });

  testWidgets('full-settings provider remains active when continuing setup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'app_locale': 'zh_TW',
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
      'initial_setup_step': 3,
      'initial_setup_mode': 'daily',
      'api_provider': 'bedrock',
    });
    await L.load();
    await ApiSettings.saveAwsAccessKeyId('AKIAFICTIONAL');
    await ApiSettings.saveAwsSecretAccessKey('fictional-secret');
    await ApiSettings.saveApiKeyForProvider('gemini', 'fakekey');
    await ApiSettings.saveModelForProvider('gemini', 'fictional-gemini');
    await ApiSettings.saveApiProvider('bedrock');
    await _pumpSetup(tester);

    await _dragUntilVisible(
      tester,
      find.byKey(const ValueKey('initial-connection-continue')),
    );
    await tester.tap(find.byKey(const ValueKey('initial-connection-continue')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('initial-theme-step')), findsOneWidget);
    expect(await ApiSettings.getApiProvider(), 'bedrock');
  });

  testWidgets(
    'top skip advances one step while bottom action opts out of all hints',
    (tester) async {
      await _pumpSetup(tester);
      await _continueFromModeStep(tester);

      await tester.tap(find.byKey(const ValueKey('initial-skip-step')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('initial-character-title')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('initial-skip-all')),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -48));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('initial-skip-all')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('home-ready'), findsOneWidget);
      expect(await UserSettings.shouldShowInitialSetup(), isFalse);
      expect(await UserSettings.isWeakGuidanceEnabled(), isFalse);
    },
  );

  testWidgets('RP preset disables emotion and bio clock', (tester) async {
    await _pumpSetup(tester);

    expect(find.text('RP 故事'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('RP 故事'));
    await tester.pump();
    await tester.tap(find.text('繼續'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(await MemorySettings.isAbilityEnabled('emotion'), isFalse);
    expect(await MemorySettings.isAbilityEnabled('bioclock'), isFalse);
    expect(await MemorySettings.getTimelineEnabled(), isTrue);
    expect(await MemorySettings.getTimelinePromptMode(), 'plot');
    expect(await MemorySettings.getSelfNotesEnabled(), isFalse);
    expect(await MemorySettings.getRpWorldbookAutoWriteEnabled(), isTrue);
    expect(await ContextModeSettings.getGlobalRpEnabled(), isTrue);
    expect(await CharacterSignatureSettings.isEnabled(), isFalse);
    final toolFeatures = await ToolFeatureSettings.load();
    expect(toolFeatures.memoryEnabled, isTrue);
    expect(toolFeatures.imageGenerationEnabled, isTrue);
    expect(toolFeatures.diaryEnabled, isTrue);
    expect(toolFeatures.rpDailyLifeToolsEnabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'minimal chat preset clears prior feature state deterministically',
    (tester) async {
      await ContextModeSettings.setGlobalRpEnabled(true);
      await MemorySettings.saveRpWorldbookAutoWriteEnabled(true);
      await CharacterSignatureSettings.setEnabled(true);
      await ToolFeatureSettings.setShellEconomyEnabled(true);
      await ToolFeatureSettings.setDiaryEnabled(true);
      await ToolFeatureSettings.setModelGreetingEnabled(true);
      await ToolFeatureSettings.setImageGenerationEnabled(true);
      await ToolFeatureSettings.setEmailDraftEnabled(true);

      await _pumpSetup(tester);
      await tester.tap(find.text('極簡純聊'));
      await tester.pump();
      await tester.tap(find.text('繼續'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(await ContextModeSettings.getGlobalRpEnabled(), isFalse);
      expect(await MemorySettings.isAbilityEnabled('emotion'), isFalse);
      expect(await MemorySettings.isAbilityEnabled('bioclock'), isFalse);
      expect(await MemorySettings.getTimelineEnabled(), isFalse);
      expect(await MemorySettings.getSelfNotesEnabled(), isFalse);
      expect(await MemorySettings.getRpWorldbookAutoWriteEnabled(), isFalse);
      expect(await CharacterSignatureSettings.isEnabled(), isFalse);
      final toolFeatures = await ToolFeatureSettings.load();
      expect(toolFeatures.memoryEnabled, isFalse);
      expect(toolFeatures.shellEconomyEnabled, isFalse);
      expect(toolFeatures.diaryEnabled, isFalse);
      expect(toolFeatures.modelGreetingEnabled, isFalse);
      expect(toolFeatures.imageGenerationEnabled, isFalse);
      expect(toolFeatures.emailDraftEnabled, isFalse);
    },
  );

  testWidgets('advanced preset restores features after a minimal setup', (
    tester,
  ) async {
    await ContextModeSettings.setGlobalRpEnabled(true);
    await MemorySettings.saveRpWorldbookAutoWriteEnabled(true);
    await CharacterSignatureSettings.setEnabled(false);
    await ToolFeatureSettings.saveState(const ToolFeatureState().withAll(false));
    await ToolFeatureSettings.setShellEconomyEnabled(false);
    await ToolFeatureSettings.setDiaryEnabled(false);
    await ToolFeatureSettings.setModelGreetingEnabled(false);
    await ToolFeatureSettings.setImageGenerationEnabled(false);
    await ToolFeatureSettings.setEmailDraftEnabled(false);

    await _pumpSetup(tester);
    await tester.tap(find.text('繼續'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(await ContextModeSettings.getGlobalRpEnabled(), isFalse);
    expect(await MemorySettings.isAbilityEnabled('emotion'), isTrue);
    expect(await MemorySettings.isAbilityEnabled('bioclock'), isTrue);
    expect(await MemorySettings.getTimelineEnabled(), isTrue);
    expect(await MemorySettings.getSelfNotesEnabled(), isTrue);
    expect(await MemorySettings.getRpWorldbookAutoWriteEnabled(), isFalse);
    expect(await CharacterSignatureSettings.isEnabled(), isTrue);
    final toolFeatures = await ToolFeatureSettings.load();
    expect(toolFeatures.memoryEnabled, isTrue);
    expect(toolFeatures.shellEconomyEnabled, isTrue);
    expect(toolFeatures.diaryEnabled, isTrue);
    expect(toolFeatures.modelGreetingEnabled, isTrue);
    expect(toolFeatures.imageGenerationEnabled, isTrue);
    expect(toolFeatures.emailDraftEnabled, isTrue);
  });

  testWidgets(
    'theme setup saves day and night slots only after the final choice',
    (tester) async {
      await _startAtThemeStep();
      expect(await UserSettings.getInitialSetupStep(), 4);
      await _pumpSetup(tester);

      expect(find.text('主題'), findsOneWidget);
      final finish = tester.widget<FilledButton>(
        find.descendant(
          of: find.byKey(const ValueKey('initial-theme-apply')),
          matching: find.byType(FilledButton),
        ),
      );
      expect(
        finish.style?.backgroundColor?.resolve(const <WidgetState>{}),
        presets.firstWhere((preset) => preset.id == 'ivory').accent,
      );
      expect(find.text('日間'), findsOneWidget);
      expect(find.text('夜間'), findsOneWidget);
      expect(find.text('象牙白'), findsOneWidget);
      final lightWheel = tester.widget<PageView>(
        find.byKey(const ValueKey('initial-theme-carousel-light')),
      );
      expect(
        lightWheel.childrenDelegate.estimatedChildCount,
        presets.where((preset) => !preset.isDark).length,
      );

      await tester.drag(
        find.byKey(const ValueKey('initial-theme-carousel-light')),
        const Offset(-110, 0),
      );
      await tester.pumpAndSettle();

      expect(find.text('初雪'), findsOneWidget);
      expect(YanciTheme.presetId, 'ivory');
      expect(await ThemeSettings.getThemePreset(), 'ivory');

      await tester.tap(find.byKey(const ValueKey('initial-theme-mode-dark')));
      await tester.pump();
      final darkWheel = tester.widget<PageView>(
        find.byKey(const ValueKey('initial-theme-carousel-dark')),
      );
      expect(
        darkWheel.childrenDelegate.estimatedChildCount,
        presets.where((preset) => preset.isDark).length,
      );
      await tester.drag(
        find.byKey(const ValueKey('initial-theme-carousel-dark')),
        const Offset(-110, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('未洗硯'), findsOneWidget);
      expect(YanciTheme.presetId, 'ivory');
      expect(await ThemeSettings.getThemePreset(), 'ivory');

      await tester.tap(find.byKey(const ValueKey('initial-theme-apply')));
      await tester.pumpAndSettle();
      expect(find.text('home-ready'), findsOneWidget);
      expect(YanciTheme.presetId, 'yanci');
      expect(await ThemeSettings.getThemePreset(), 'yanci');
      expect(await ThemeSettings.getLastLightPreset(), 'snow');
      expect(await ThemeSettings.getLastDarkPreset(), 'yanci');
      expect(await UserSettings.shouldShowInitialSetup(), isFalse);
      expect(await UserSettings.getInitialSetupStep(), 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('skipping after preview keeps the default theme', (tester) async {
    await _startAtThemeStep();
    await _pumpSetup(tester);

    await tester.drag(
      find.byKey(const ValueKey('initial-theme-carousel-light')),
      const Offset(-110, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('初雪'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('initial-skip-step')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('home-ready'), findsOneWidget);
    expect(YanciTheme.presetId, 'ivory');
    expect(await ThemeSettings.getThemePreset(), 'ivory');
    expect(await ThemeSettings.getLastLightPreset(), 'ivory');
    expect(await ThemeSettings.getLastDarkPreset(), 'nightlamp');
  });

  testWidgets(
    'onboarding soul animations: star track, greeting, birth heartbeat, ready badge, and sky backdrop',
    (tester) async {
      final db = await _openWidgetTestDatabase(tester);
      addTearDown(() async {
        DatabaseHelper.useDatabaseForTesting(null);
        await tester.runAsync(db.close);
      });
      await _pumpSetup(tester, disableAnimations: false);

      // 1. Star track progress on Step 1
      for (var i = 1; i <= 5; i++) {
        expect(find.byKey(ValueKey('initial-star-node-$i')), findsOneWidget);
      }
      expect(find.bySemanticsLabel('第 1 步，共 5 步'), findsOneWidget);

      // Advance to Step 2 and enter fictional user name
      await _continueFromModeStep(tester);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(find.bySemanticsLabel('第 2 步，共 5 步'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('initial-user-name')),
        '小禾',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('initial-name-continue')));
      await _pumpUntilFound(
        tester,
        find.byKey(const ValueKey('initial-character-step')),
      );

      // 2. Step 3 shows personalized greeting and plays birth heartbeat on save
      expect(
        find.byKey(const ValueKey('initial-character-user-greeting')),
        findsOneWidget,
      );
      expect(find.textContaining('你好，小禾。現在來喚醒與你相伴的那個 TA 吧'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('initial-character-name')),
        '小星',
      );
      await tester.enterText(
        find.byKey(const ValueKey('initial-character-description')),
        '溫和沉靜，擅長傾聽',
      );
      await tester.pump();

      await _dragUntilVisible(
        tester,
        find.byKey(const ValueKey('initial-character-save')),
      );
      await tester.tap(find.byKey(const ValueKey('initial-character-save')));
      await _pumpUntilFound(
        tester,
        find.byKey(const ValueKey('initial-character-birth-heartbeat')),
      );

      await _pumpFor(tester, const Duration(milliseconds: 900));

      // 3. Step 4 pops in the connection ready badge once key + model are filled
      expect(
        find.byKey(const ValueKey('initial-connection-ready-badge')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('initial-api-key-field')),
        'sk-test-demo-key',
      );
      await tester.enterText(
        find.byKey(const ValueKey('initial-model-dropdown')),
        'gemini-2.5-flash',
      );
      await _pumpFor(tester, const Duration(milliseconds: 700));
      expect(
        find.byKey(const ValueKey('initial-connection-ready-badge')),
        findsOneWidget,
      );

      await _dragUntilVisible(
        tester,
        find.byKey(const ValueKey('initial-connection-continue')),
      );
      await tester.tap(
        find.byKey(const ValueKey('initial-connection-continue')),
      );
      await _pumpFor(tester, const Duration(milliseconds: 700));

      // 4. Step 5 full-screen sky backdrop updates with day/night preview
      final dayBackdrop = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('initial-setup-sky-backdrop')),
      );
      final dayGradient =
          (dayBackdrop.decoration as BoxDecoration?)?.gradient
              as LinearGradient?;
      expect(dayGradient?.colors, findPreset('dawn').gradient);

      await tester.tap(find.byKey(const ValueKey('initial-theme-mode-dark')));
      await _pumpFor(tester, const Duration(milliseconds: 500));

      final nightBackdrop = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('initial-setup-sky-backdrop')),
      );
      final nightGradient =
          (nightBackdrop.decoration as BoxDecoration?)?.gradient
              as LinearGradient?;
      expect(nightGradient?.colors, findPreset('nightlamp').gradient);
    },
  );
}

Future<void> _startAtThemeStep() async {
  SharedPreferences.setMockInitialValues({
    'app_locale': 'zh_TW',
    'first_launch_language_version':
        UserSettings.currentFirstLaunchLanguageVersion,
    'initial_setup_step': 4,
    'initial_setup_mode': 'daily',
  });
  await L.load();
  YanciTheme.setPreset('ivory');
}

Future<void> _continueFromModeStep(WidgetTester tester) async {
  expect(find.byKey(const ValueKey('initial-mode-step')), findsOneWidget);
  final continueButton = find.byKey(const ValueKey('initial-mode-continue'));
  await _pumpUntilButtonEnabled(tester, continueButton);
  await tester.tap(continueButton);
  await _pumpUntilFound(
    tester,
    find.byKey(const ValueKey('initial-name-step')),
  );
}

Future<void> _pumpSetup(
  WidgetTester tester, {
  bool disableAnimations = true,
  Future<bool> Function(String provider)? apiConfigurationProbe,
}) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: disableAnimations);
  addTearDown(
    tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: YanciTheme.themeData,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 720),
          textScaler: const TextScaler.linear(1.3),
          disableAnimations: disableAnimations,
        ),
        child: InitialSetupScreen(apiConfigurationProbe: apiConfigurationProbe),
      ),
      routes: {
        '/home': (_) => const Text('home-ready'),
        '/settings': (_) => const Text('settings-ready'),
      },
    ),
  );
  await tester.pump();
  await _pumpFor(tester, const Duration(milliseconds: 500));
}

Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  const frame = Duration(milliseconds: 50);
  for (var elapsed = Duration.zero; elapsed < duration; elapsed += frame) {
    await tester.pump(frame);
  }
}

Future<Database> _openWidgetTestDatabase(WidgetTester tester) async {
  late Database db;
  await tester.runAsync(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createSchemaForTesting(db);
    DatabaseHelper.useDatabaseForTesting(db);
  });
  return db;
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  const frame = Duration(milliseconds: 50);
  for (var elapsed = Duration.zero; elapsed < timeout; elapsed += frame) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(frame);
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for $finder.');
}

Future<void> _dragUntilVisible(WidgetTester tester, Finder finder) async {
  await tester.dragUntilVisible(
    finder,
    find.byType(CustomScrollView).first,
    const Offset(0, -240),
  );
  await tester.pump();
}

Future<void> _pumpUntilTextFieldEnabled(
  WidgetTester tester,
  Finder finder,
) async {
  for (var i = 0; i < 100; i++) {
    final textField = find.descendant(
      of: finder,
      matching: find.byType(TextField),
    );
    if (textField.evaluate().isNotEmpty &&
        tester.widget<TextField>(textField).enabled != false) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Text field never became enabled: $finder.');
}

Future<void> _pumpUntilButtonEnabled(
  WidgetTester tester,
  Finder parent, {
  int attempts = 100,
}) async {
  for (var i = 0; i < attempts; i++) {
    final button = find.descendant(
      of: parent,
      matching: find.byType(FilledButton),
    );
    if (button.evaluate().isNotEmpty &&
        tester.widget<FilledButton>(button).onPressed != null) {
      return;
    }
    // SQLite FFI completes on the real event loop rather than FakeAsync's
    // clock. Give the restore query a short real-time turn, then render it.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Initial setup mode button never became enabled.');
}
