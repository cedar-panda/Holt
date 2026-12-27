import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/memory_settings.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_behavior_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'enable_prompt_caching': true,
      'context_limit_enabled': false,
    });
  });

  testWidgets('context strategy shows only the selected detail group', (
    tester,
  ) async {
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
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('sidebar-context-strategy')),
      findsOneWidget,
    );
    expect(find.text('Automatic renewal').hitTestable(), findsOneWidget);
    expect(find.text('Messages sent').hitTestable(), findsNothing);
    expect(find.text('Cache hit').hitTestable(), findsNothing);
    expect(find.text('Context send limit').hitTestable(), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('sidebar-context-strategy-limit')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Automatic renewal').hitTestable(), findsNothing);
    expect(find.text('Messages sent').hitTestable(), findsOneWidget);
    expect(find.text('Cache hit').hitTestable(), findsNothing);
    expect(find.text('Context send limit').hitTestable(), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('enable_prompt_caching'), isFalse);
    expect(prefs.getBool('context_limit_enabled'), isTrue);
  });

  testWidgets('iOS hides automatic renewal and keeps it off', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await MemorySettings.saveEnablePromptCaching(true);
      await MemorySettings.saveKeepAliveEnabled(true);
      expect(await MemorySettings.getKeepAliveEnabled(), isFalse);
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
      await tester.pumpAndSettle();
      expect(find.text('Prefer cache'), findsOneWidget);
      expect(find.text('Automatic renewal'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('summary trigger follows the current context strategy', (
    tester,
  ) async {
    await MemorySettings.saveCacheSummaryTriggerMessages(31);
    await MemorySettings.saveCacheWindowSummaryEnabled(true);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarBehaviorSettings(
              section: SidebarBehaviorSection.summary,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Prefer cache'), findsOneWidget);

    expect(find.text('Dedicated summary').hitTestable(), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '31'), findsOneWidget);
    expect(find.text('Custom summary preferences'), findsOneWidget);
  });

  testWidgets('RP worldbook uses the standard interval row', (tester) async {
    await L.setLocale('zh_TW');
    await MemorySettings.saveRpWorldbookAutoWriteEnabled(true);
    await MemorySettings.saveRpWorldbookSummaryInterval(6);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SidebarBehaviorSettings(
            section: SidebarBehaviorSection.worldbook,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('世界書自動整理'), findsOneWidget);
    expect(find.text('整理間隔'), findsOneWidget);
    final field = find.byType(TextFormField);
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    final decorator = tester.widget<InputDecorator>(
      find.descendant(of: field, matching: find.byType(InputDecorator)),
    );
    expect(editable.style.fontSize, 12);
    expect(decorator.decoration.suffixText, ' 個 RP 摘要');
    expect(tester.takeException(), isNull);
  });
}
