import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/continue_here_loading_overlay.dart';

void main() {
  testWidgets(
    'continue-here loading stays visible and blocks background taps',
    (tester) async {
      var backgroundTapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => backgroundTapCount++,
                  child: const SizedBox.expand(),
                ),
                const ContinueHereLoadingOverlay(
                  title: '正在整理前情…',
                  detail: '完成後會自動從這裡接續。',
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('正在整理前情…'), findsOneWidget);
      expect(find.text('完成後會自動從這裡接續。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('continue-here-loading-barrier')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('continue-here-loading-card')),
        findsOneWidget,
      );

      await tester.tapAt(const Offset(12, 12));
      await tester.pump();
      expect(backgroundTapCount, 0);
    },
  );
}
