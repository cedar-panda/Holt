import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/cost_context_screen.dart';
import 'package:project_yanci/screens/settings_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/adaptive_sheet.dart';
import 'package:project_yanci/widgets/sidebar/holt_control_sidebar.dart';
import 'package:project_yanci/widgets/sidebar/holt_sidebar_shell.dart';
import 'package:project_yanci/widgets/settings_page_scaffold.dart';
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

  testWidgets('short entries unfold in place, the others open their own page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await L.setLocale('zh_TW');
    final shellKey = GlobalKey<HoltSidebarShellState>();
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          key: shellKey,
          background: const ColoredBox(color: Colors.black),
          sidebar: const HoltControlSidebar(),
          child: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    shellKey.currentState!.open();
    // 第一次 pump 只讓動畫起跑，時間要從下一次才開始走。
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // 第二欄整條對齊，不因為各組項目多少而跑位。
    final secondColumn = [
      '用量',
      '記憶',
      '摘要',
      '聲音',
      '寫給你的',
      '語言字體',
    ].map((label) => tester.getTopLeft(find.text(label)).dx).toSet();
    expect(secondColumn, hasLength(1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsSectionBody), findsOneWidget);
    expect(shellKey.currentState!.isOpen, isTrue);
    await tester.tap(find.text('寫給你的'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsSectionBody), findsNothing);
    expect(find.byType(CostContextSectionBody), findsOneWidget);

    await tester.tap(find.text('說話方式'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      tester.widget<CostContextScreen>(find.byType(CostContextScreen)).section,
      CostContextSection.talk,
    );
  });

  testWidgets('sidebar text follows the custom background colours', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await L.setLocale('zh_TW');
    final colors = AdaptiveSheetColors((
      surface: const Color(0xFF101820),
      text: Colors.white,
    ));
    final shellKey = GlobalKey<HoltSidebarShellState>();
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          key: shellKey,
          colors: colors,
          background: const ColoredBox(color: Colors.black),
          sidebar: HoltControlSidebar(palette: colors.palette),
          child: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    shellKey.currentState!.open();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<Text>(find.text('用量')).style?.color,
      colors.palette!.primary,
    );

    // 直接攤開的設定也跟著背景，不墊主題卡片。
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('回覆通知')).style?.color,
      colors.palette!.primary,
    );
    expect(
      tester.widget<Text>(find.text(L.get('settings_vibration'))).style?.color,
      colors.palette!.primary,
    );
  });

  testWidgets('a long settings page points down until its end', (tester) async {
    tester.view.physicalSize = const Size(393, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> pumpPage(double height) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPageScaffold(
            title: 'x',
            child: SizedBox(height: height),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    final arrow = find
        .byKey(const ValueKey('settings-more-below'))
        .hitTestable();
    await pumpPage(100);
    expect(arrow, findsNothing);
    await pumpPage(1500);
    expect(arrow, findsOneWidget);
    for (var i = 0; i < 4; i++) {
      if (arrow.evaluate().isEmpty) break;
      await tester.tap(arrow);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(arrow, findsNothing);
  });
}
