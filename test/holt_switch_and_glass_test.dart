import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/widgets/context_mode_pill.dart';
import 'package:project_yanci/widgets/holt_switch.dart';

void main() {
  testWidgets('HoltSwitch looks the same on Android', (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => HoltSwitch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.byType(HoltSwitch));
    await tester.pumpAndSettle();
    expect(value, isTrue);
  });

  testWidgets('HoltSwitch renders iOS glass switch with tap and drag on iOS', (
    tester,
  ) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => HoltSwitch(
                value: value,
                onChanged: (next) => setState(() => value = next),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.byType(HoltSwitch));
    await tester.pumpAndSettle();
    expect(value, isTrue);

    // Drag left to switch back off
    await tester.drag(find.byType(HoltSwitch), const Offset(-32, 0));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ContextModePill and HistoryModePill work on iOS platform', (
    tester,
  ) async {
    var mode = ContextMode.daily;
    var history = 'all';

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ContextModePill(
                  mode: mode,
                  onChanged: (next) => setState(() => mode = next),
                ),
                const SizedBox(height: 12),
                HistoryModePill(
                  value: history,
                  onChanged: (next) => setState(() => history = next),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('RP').first);
    await tester.pumpAndSettle();
    expect(mode, ContextMode.rp);

    await tester.tap(find.text('RP').last);
    await tester.pumpAndSettle();
    expect(history, 'rp');
    expect(tester.takeException(), isNull);
  });
}
