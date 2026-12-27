import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/guide_entry.dart';

void main() {
  testWidgets('guide entry remains a 48px accessible target', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: GuideEntry(
              showIntro: false,
              reduceMotion: true,
              color: Colors.blue,
              onTap: () => tapped = true,
              onIntroCompleted: () {},
            ),
          ),
        ),
      ),
    );

    final guideButton = find.byKey(const Key('guide_entry_button'));
    expect(guideButton, findsOneWidget);
    expect(tester.getSize(guideButton), const Size(48, 48));
    expect(
      tester.getTopLeft(guideButton).dx,
      tester.getTopLeft(find.byType(GuideEntry)).dx,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.person_outline_rounded)).color,
      Colors.blue,
    );
    await tester.tap(guideButton);
    expect(tapped, isTrue);
  });

  testWidgets('reduced motion intro uses no repeating animation', (
    tester,
  ) async {
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: GuideEntry(
          showIntro: true,
          reduceMotion: true,
          color: Colors.black,
          onTap: () {},
          onIntroCompleted: () => completed = true,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 9));
    expect(completed, isTrue);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('closing the drawer stops an in-progress intro timer', (
    tester,
  ) async {
    var completed = false;
    Widget entry(bool visible) => GuideEntry(
      key: const ValueKey('guide-entry-test'),
      showIntro: visible,
      reduceMotion: false,
      color: Colors.black,
      onTap: () {},
      onIntroCompleted: () => completed = true,
    );

    Widget host(bool visible) => MaterialApp(home: entry(visible));

    await tester.pumpWidget(host(false));
    completed = false;
    await tester.pumpWidget(host(true));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(host(false));
    await tester.pump(const Duration(seconds: 9));

    expect(completed, isFalse);
  });
}
