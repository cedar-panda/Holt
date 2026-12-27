import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/first_load_indicator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  final retryLabel = L.pick(en: 'Try again', zhTW: '再試一次', zhCN: '再试一次');

  Future<void> show(
    WidgetTester tester, {
    Object? error,
    VoidCallback? onRetry,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FirstLoadIndicator(error: error, onRetry: onRetry ?? () {}),
      ),
    ),
  );

  testWidgets('a failed load shows the reason and can be retried', (
    tester,
  ) async {
    var retries = 0;
    await show(
      tester,
      error: StateError('cannot open'),
      onRetry: () => retries++,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('cannot open'), findsOneWidget);
    await tester.tap(find.text(retryLabel));
    expect(retries, 1);
  });

  testWidgets('a stalled load stops spinning', (tester) async {
    await show(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(FirstLoadIndicator.slowAfter);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(retryLabel), findsOneWidget);
  });

  test('catchFirstLoad hands the error back', () async {
    expect(await catchFirstLoad(() async {}, trigger: 'test'), isNull);
    expect(
      await catchFirstLoad(
        () async => throw StateError('broken'),
        trigger: 'test',
      ),
      isStateError,
    );
  });
}
