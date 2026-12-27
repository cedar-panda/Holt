import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/feature_hint_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/first_visit_hint.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_locale': 'zh_TW',
    });
    await L.load();
  });

  testWidgets('dismiss marks the hint seen and removes its height', (
    tester,
  ) async {
    await _pumpHint(tester);

    expect(find.byKey(const ValueKey('legacy-hint-card')), findsOneWidget);

    final dismiss = find.byKey(
      const ValueKey('first-visit-hint-dismiss-usage'),
    );
    expect(tester.getSize(dismiss).height, greaterThanOrEqualTo(44));

    await tester.tap(dismiss);
    await tester.pumpAndSettle();

    expect(await FeatureHintService.shouldShow('usage'), isFalse);
    expect(tester.getSize(find.byType(FirstVisitHint)).height, 0);
  });

  testWidgets('ask Guide marks seen and forwards the initial question', (
    tester,
  ) async {
    await _pumpHint(tester);

    final ask = find.byKey(const ValueKey('first-visit-hint-guide-usage'));
    expect(tester.getSize(ask).height, greaterThanOrEqualTo(44));

    await tester.tap(ask);
    await tester.pumpAndSettle();

    expect(find.text('用量怎麼看？'), findsOneWidget);
    expect(await FeatureHintService.shouldShow('usage'), isFalse);
  });

  testWidgets('reduced motion leaves no transition callbacks', (tester) async {
    await _pumpHint(tester, reduceMotion: true);
    await tester.tap(
      find.byKey(const ValueKey('first-visit-hint-dismiss-usage')),
    );
    await tester.pump();

    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('hint card uses a solid opaque themed background', (
    tester,
  ) async {
    await _pumpHint(tester);
    final container = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('legacy-hint-card')),
        matching: find.byType(Container),
      ),
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, isNotNull);
    expect(decoration.color!.a, 1.0);
  });
}

Future<void> _pumpHint(WidgetTester tester, {bool reduceMotion = true}) async {
  await tester.pumpWidget(
    MaterialApp(
      routes: <String, WidgetBuilder>{
        '/guide': (context) => Scaffold(
          body: Text(
            ModalRoute.settingsOf(context)?.arguments as String? ?? '',
          ),
        ),
      },
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: const Scaffold(
          body: FirstVisitHint(
            id: 'usage',
            visibleKey: ValueKey('legacy-hint-card'),
            body: '這裡是各來源回報的實際用量，不是估算。',
            guideQuestion: '用量怎麼看？',
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
