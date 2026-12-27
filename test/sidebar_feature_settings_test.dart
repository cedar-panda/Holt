import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/cost_context_screen.dart';
import 'package:project_yanci/services/settings_manager.dart';
import 'package:project_yanci/services/tool_feature_settings.dart';
import 'package:project_yanci/widgets/feature_checklist.dart';
import 'package:project_yanci/widgets/holt_switch.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_feature_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureStorageTestMock secureStorage;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secureStorage = SecureStorageTestMock()..install();
  });
  tearDown(() => secureStorage.uninstall());
  testWidgets('mood glow scope turns chat avatars on and tells the page', (
    tester,
  ) async {
    await UserSettings.saveShowChatAvatar(false);
    var avatarEnabled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SidebarFeatureSettings(
            section: SidebarFeatureSection.moodGlow,
            onChatAvatarEnabled: () => avatarEnabled = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 先關再開：預設值是什麼都能驗到「開啟」這一步。
    await tester.tap(find.byKey(const ValueKey('mood-glow-scope-off')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mood-glow-scope-all')));
    await tester.pumpAndSettle();

    expect(avatarEnabled, isTrue);
    expect(await UserSettings.getShowChatAvatar(), isTrue);
    expect(
      tester.getSize(find.byKey(const ValueKey('mood-glow-scope-off'))).height,
      greaterThanOrEqualTo(44),
    );
  });
  testWidgets('reply notifications default on and persist inline', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SidebarFeatureSettings(
            section: SidebarFeatureSection.replyNotifications,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('reply-notification-switch'));
    expect(toggle, findsOneWidget);
    expect(tester.widget<HoltSwitch>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.getBool('reply_notifications_enabled'),
      ),
      completion(isFalse),
    );
  });
  testWidgets('module switches appear immediately with no second accordion', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CostContextScreen(section: CostContextSection.presets),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.byType(FeatureChecklist), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('feature-preset-toggle-builtin-memory-only'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('checking an item keeps what other widgets just saved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: CostContextScreen(section: CostContextSection.presets),
      ),
    );
    await tester.pumpAndSettle();
    await WebSearchSettings.saveEnabled(false);

    await tester.tap(find.byKey(const ValueKey('feature-check-draw')));
    await tester.pumpAndSettle();

    final saved = await ToolFeatureSettings.load();
    expect(saved.imageGenerationEnabled, isFalse);
    expect(saved.webSearchEnabled, isFalse);
  });

  testWidgets('RP greys out what never runs there', (tester) async {
    tester.view.physicalSize = const Size(393, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FeatureChecklist(
              state: const ToolFeatureState(),
              forRp: true,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    CheckboxListTile tile(String id) => tester.widget<CheckboxListTile>(
      find.byKey(ValueKey<String>('feature-check-$id')),
    );
    expect(tile('diary').onChanged, isNull);
    expect(tile('diary').value, isFalse);
    expect(tile('shells').onChanged, isNull);
    expect(tile('memory').onChanged, isNotNull);
    expect(tile('search').value, isTrue);
  });

  testWidgets('feature preset toggle survives an iOS press rebuild', (
    tester,
  ) async {
    final preset = FeatureModulePreset(
      id: 'quiet-rp',
      name: 'Quiet RP',
      state: const ToolFeatureState().withAll(false),
    );
    await ToolFeatureSettings.savePreset(preset);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: CostContextScreen(section: CostContextSection.presets),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(
        const ValueKey<String>('feature-preset-toggle-quiet-rp'),
      );
      expect(toggle, findsOneWidget);

      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      // 套用時關掉了記憶，提醒會停 4 秒；等它自己收掉。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
