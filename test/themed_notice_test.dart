import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:project_yanci/widgets/orbit_loading_indicator.dart';
import 'package:project_yanci/widgets/themed_notice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('passive themed notice lets taps reach content behind it', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Stack(
              children: [
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 18,
                  height: 64,
                  child: GestureDetector(
                    key: const ValueKey('content-behind-notice'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps += 1,
                  ),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: TextButton(
                    onPressed: () => showThemedPillNotice(
                      context,
                      'Saved',
                      duration: const Duration(milliseconds: 500),
                    ),
                    child: const Text('Show'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 200));
    final notice = find.byKey(const ValueKey('themed-pill-notice'));
    expect(notice, findsOneWidget);
    final noticeBox = tester.widget<Container>(
      find.descendant(of: notice, matching: find.byType(Container)),
    );
    expect((noticeBox.decoration! as BoxDecoration).color!.a, 1.0);
    expect(
      tester
          .getRect(notice)
          .overlaps(
            tester.getRect(find.byKey(const ValueKey('content-behind-notice'))),
          ),
      isTrue,
    );

    await tester.tapAt(tester.getCenter(notice));
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 700));
  });

  testWidgets('anchored notice stays above the composer edge', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final link = LayerLink();

    await tester.pumpWidget(
      MaterialApp(
        home: ThemedNoticeAnchorScope(
          link: link,
          child: Scaffold(
            body: Builder(
              builder: (context) => Stack(
                children: [
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 24,
                    height: 72,
                    child: CompositedTransformTarget(
                      link: link,
                      child: const ColoredBox(
                        key: ValueKey('composer-edge'),
                        color: Colors.blue,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: TextButton(
                      onPressed: () => showThemedPillNotice(
                        context,
                        'Identity ready',
                        duration: const Duration(milliseconds: 500),
                      ),
                      child: const Text('Show'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final noticeRect = tester.getRect(
      find.byKey(const ValueKey('themed-pill-notice')),
    );
    final composerRect = tester.getRect(
      find.byKey(const ValueKey('composer-edge')),
    );
    expect(noticeRect.bottom, closeTo(composerRect.top - 13, 0.02));
    expect(noticeRect.width, lessThan(400));
    expect(noticeRect.height, lessThan(64));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.byKey(const ValueKey('themed-pill-notice')), findsNothing);
  });

  testWidgets('caller can dismiss a transient notice without pending timers', (
    tester,
  ) async {
    late VoidCallback dismissNotice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                dismissNotice = showThemedPillNotice(
                  context,
                  'Pulse read',
                  duration: const Duration(seconds: 30),
                );
              },
              child: const Text('Show'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('themed-pill-notice')), findsOneWidget);

    dismissNotice();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('themed-pill-notice')), findsNothing);
  });

  testWidgets('a notice dismissed before its first frame never shows up', (
    tester,
  ) async {
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    // App 在後台時不畫幀：插入和退場都發生在第一次繪製之前。
    showThemedPillNotice(
      pageContext,
      'Pulse read',
      duration: const Duration(seconds: 30),
    )();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('themed-pill-notice')), findsNothing);
  });

  testWidgets('emphasized names keep the whole sentence readable', (
    tester,
  ) async {
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    showThemedPillNotice(
      pageContext,
      '當前為 小禾 在與 顧遠 交流中',
      emphasized: const <String>['小禾', '顧遠'],
      duration: const Duration(milliseconds: 500),
    );
    await tester.pump();
    expect(find.text('當前為 小禾 在與 顧遠 交流中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('an old dismiss callback cannot remove a newer notice', (
    tester,
  ) async {
    late VoidCallback dismissOld;
    late VoidCallback dismissNew;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => dismissOld = showThemedPillNotice(
                    context,
                    'Pulse read',
                    duration: const Duration(seconds: 30),
                  ),
                  child: const Text('Show old'),
                ),
                TextButton(
                  onPressed: () =>
                      dismissNew = showThemedPillNotice(context, 'New error'),
                  child: const Text('Show new'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show old'));
    await tester.pump();
    await tester.tap(find.text('Show new'));
    await tester.pump();
    dismissOld();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('New error'), findsOneWidget);
    dismissNew();
    await tester.pump(const Duration(milliseconds: 1000));
  });

  testWidgets('action notice keeps only its action interactive', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var actionCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showThemedPillNotice(
                  context,
                  'Request failed',
                  duration: const Duration(seconds: 2),
                  tone: ThemedNoticeTone.error,
                  action: ThemedNoticeAction(
                    label: 'Retry',
                    onPressed: () => actionCount += 1,
                  ),
                ),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(actionCount, 1);
    expect(find.byKey(const ValueKey('themed-pill-notice')), findsNothing);
  });

  testWidgets('notice follows the colors of a custom chat background', (
    tester,
  ) async {
    const colors = (surface: Color(0xB3203040), text: Color(0xFFF2E8D8));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showThemedPillNotice(
                context,
                'Saved',
                duration: const Duration(milliseconds: 500),
                colors: colors,
              ),
              child: const Text('Show'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 300));

    // 底要不透明，不然會透出後面的訊息。
    final opaque = colors.surface.withValues(alpha: 1);
    expect(
      find.byWidgetPredicate((widget) {
        final decoration = switch (widget) {
          Container(:final decoration) => decoration,
          DecoratedBox(:final decoration) => decoration,
          _ => null,
        };
        return decoration is BoxDecoration && decoration.color == opaque;
      }),
      findsWidgets,
    );
    expect(tester.widget<Text>(find.text('Saved')).style?.color, colors.text);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 1000));
  });

  testWidgets('busy notice spins until the caller dismisses it', (
    tester,
  ) async {
    late VoidCallback dismiss;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => dismiss = showThemedPillNotice(
              context,
              'Working',
              busy: true,
              duration: const Duration(minutes: 30),
            ),
            child: const Text('Start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('Working'), findsOneWidget);
    expect(find.byType(OrbitLoadingIndicator), findsOneWidget);

    dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('Working'), findsNothing);
  });
}
