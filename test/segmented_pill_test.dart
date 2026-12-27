import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/settings_manager.dart';
import 'package:project_yanci/widgets/context_mode_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<List<String>> pumpPill(
    WidgetTester tester, {
    bool locked = false,
  }) async {
    final picked = <String>[];
    var selected = 'a';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: StatefulBuilder(
                builder: (context, setState) => SegmentedPill<String>(
                  values: const ['a', 'b'],
                  selected: selected,
                  labelOf: (value) => value,
                  onChanged: locked
                      ? null
                      : (value) {
                          picked.add(value);
                          setState(() => selected = value);
                        },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return picked;
  }

  testWidgets('dragging past the middle switches, a small drag snaps back', (
    tester,
  ) async {
    final picked = await pumpPill(tester);
    final pill = find.byType(SegmentedPill<String>);
    await tester.timedDrag(
      pill,
      const Offset(40, 0),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    await tester.timedDrag(
      pill,
      const Offset(130, 0),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(picked, <String>['b']);
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();
    expect(picked, <String>['b', 'a']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a locked pill ignores taps and drags', (tester) async {
    final picked = await pumpPill(tester, locked: true);
    await tester.tap(find.text('b'));
    await tester.drag(find.byType(SegmentedPill<String>), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
  });

  group('memory injection budget', () {
    test('a fresh install starts at 500', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(await MemorySettings.getMemBudgetTotal(), 500);
    });

    test('an existing value is left alone', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mem_budget_total': 2500,
        'mem_budget_v2_migrated': true,
      });
      expect(await MemorySettings.getMemBudgetTotal(), 2500);
    });

    test('the four old budgets are still summed', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mem_budget_permanent': 200,
      });
      expect(await MemorySettings.getMemBudgetTotal(), 1700);
    });
  });
}
