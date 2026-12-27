import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/glass_surface.dart';
import 'package:project_yanci/widgets/yanci_bottom_nav_bar.dart';

void main() {
  testWidgets('bottom navigation does not paint a top highlight', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(bottomNavigationBar: YanciBottomNavBar(activeIndex: 1)),
      ),
    );

    final surface = tester.widget<GlassSurface>(find.byType(GlassSurface));
    expect(surface.highlightColor, Colors.transparent);
  });

  testWidgets('dragging across bottom nav follows finger and snaps to tab', (
    tester,
  ) async {
    var active = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            bottomNavigationBar: YanciBottomNavBar(
              activeIndex: active,
              onTap: (next) => setState(() => active = next),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final dragSurface = find.byKey(const ValueKey('yanci-nav-drag-surface'));
    expect(dragSurface, findsOneWidget);
    expect(find.byKey(const ValueKey('yanci-nav-active-lens')), findsOneWidget);

    final rect = tester.getRect(dragSurface);
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.16, rect.center.dy),
    );
    await tester.pump();
    // Drag across to the rightmost tab ("Me" = index 2)
    await gesture.moveTo(Offset(rect.left + rect.width * 0.84, rect.center.dy));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));

    expect(active, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping tab switches active index smoothly', (tester) async {
    var active = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            bottomNavigationBar: YanciBottomNavBar(
              activeIndex: active,
              onTap: (next) => setState(() => active = next),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final dragSurface = find.byKey(const ValueKey('yanci-nav-drag-surface'));
    final rect = tester.getRect(dragSurface);
    await tester.tapAt(Offset(rect.left + rect.width * 0.16, rect.center.dy));
    await tester.pump(const Duration(milliseconds: 500));

    expect(active, 0);
    expect(tester.takeException(), isNull);
  });
}
