import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_feature_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('mounted sidebar sections refresh when app language changes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('en');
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
    expect(find.text('Reply notifications'), findsOneWidget);

    await L.setLocale('zh_TW');
    await tester.pump();

    expect(find.text('回覆通知'), findsOneWidget);
    expect(find.text('Reply notifications'), findsNothing);
  });
}
