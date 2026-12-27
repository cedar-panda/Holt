import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/character_timeline_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('latest timeline badge is explicit and accessible', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: TimelineLatestBadge())),
      ),
    );

    expect(find.text('最新'), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-latest-badge')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('最新時間線項目')), findsOneWidget);
    semantics.dispose();
  });
}
