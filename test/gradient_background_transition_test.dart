import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/background_preset.dart';
import 'package:project_yanci/services/background_foreground_service.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/gradient_background.dart';
import 'package:project_yanci/widgets/page_ink.dart';

void main() {
  test('daytime keeps the theme colors untinted from 06:00 through 18:00', () {
    for (final time in <DateTime>[
      DateTime(2026, 12, 20, 6),
      DateTime(2026, 12, 20, 12),
      DateTime(2026, 12, 20, 17, 59),
      DateTime(2026, 12, 20, 18),
    ]) {
      expect(timeOfDayTint(time), const Color(0x00FFFFFF));
    }

    expect(timeOfDayTint(DateTime(2026, 12, 20, 5)).a, greaterThan(0));
    expect(timeOfDayTint(DateTime(2026, 12, 20, 19)).a, greaterThan(0));
  });

  testWidgets('bound home backgrounds use a feathered directional handoff', (
    tester,
  ) async {
    const first = BackgroundPreset(
      slot: 1,
      homePath: 'assets/images/holt_logo.png',
    );
    const second = BackgroundPreset(
      slot: 2,
      homePath: 'assets/images/holt_logo.png',
      homeOffsetX: .1,
    );
    var preset = first;
    var revision = 0;
    late StateSetter update;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return GradientBackground(
              scope: YanciBackgroundScope.home,
              presetOverride: preset,
              transitionDirection: BackgroundTransitionDirection.rightToLeft,
              transitionRevision: revision,
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    );

    update(() {
      preset = second;
      revision++;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(ShaderMask), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('carousel progress directly drives the two-sided feather', (
    tester,
  ) async {
    const first = BackgroundPreset(
      slot: 1,
      homePath: 'assets/images/holt_logo.png',
    );
    const second = BackgroundPreset(
      slot: 2,
      homePath: 'assets/images/holt_logo.png',
      homeOffsetX: .1,
    );
    final transition = ValueNotifier<BackgroundSwipeTransition>(
      const BackgroundSwipeTransition(
        leftPreset: first,
        rightPreset: second,
        onlineReady: true,
      ),
    );
    addTearDown(transition.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: GradientBackground(
          scope: YanciBackgroundScope.home,
          presetOverride: first,
          swipeTransition: transition,
          child: const SizedBox.expand(),
        ),
      ),
    );

    expect(find.byType(ImageFiltered), findsNothing);
    transition.value = const BackgroundSwipeTransition(
      leftPreset: first,
      rightPreset: second,
      progress: .42,
      onlineReady: false,
    );
    await tester.pump();

    final crossfadeOpacityFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Opacity &&
          widget.key != const ValueKey('custom-background-visibility'),
    );
    expect(crossfadeOpacityFinder, findsNWidgets(2));
    expect(find.byType(ImageFiltered), findsOneWidget);
    final crossfadeLayers = tester
        .widgetList<Opacity>(crossfadeOpacityFinder)
        .toList();
    expect(crossfadeLayers.first.opacity, 1);
    expect(crossfadeLayers.last.opacity, greaterThan(0));
    expect(crossfadeLayers.last.opacity, lessThan(1));
    expect(tester.takeException(), isNull);

    // A character without a bound photo should still fade to the theme.
    transition.value = const BackgroundSwipeTransition(
      leftPreset: first,
      progress: .42,
      onlineReady: false,
    );
    await tester.pump();
    final themeHandoffLayers = tester
        .widgetList<Opacity>(crossfadeOpacityFinder)
        .toList();
    expect(themeHandoffLayers.first.opacity, lessThan(1));

    transition.value = const BackgroundSwipeTransition(
      leftPreset: second,
      rightPreset: second,
      onlineReady: true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('the home background is veiled, never swapped for bare theme', (
    tester,
  ) async {
    var veiled = false;
    late StateSetter setHostState;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return GradientBackground(
              scope: YanciBackgroundScope.home,
              presetOverride: const BackgroundPreset(
                slot: 1,
                homePath: 'assets/images/holt_logo.png',
              ),
              customBackgroundVeiled: veiled,
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    );
    double shown() => tester
        .widget<FadeTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('custom-background-veil')),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;
    expect(shown(), 0);
    setHostState(() => veiled = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    expect(shown(), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(shown(), 1);
    // 原圖還在底下，沒有整張拿掉。
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('page ink follows the image and falls back to the theme', (
    tester,
  ) async {
    final palette = BackgroundForegroundService.forColor(
      const Color(0xFF101820),
    );
    late PageInkColors ink;
    Future<void> pump(BackgroundForegroundPalette? value) => tester.pumpWidget(
      PageInk(
        palette: value,
        child: Builder(
          builder: (context) {
            ink = PageInk.of(context);
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await pump(palette);
    expect(ink.accent, palette.primary);
    expect(ink.faint(ink.secondary, 0.35).a, closeTo(0.8, 0.01));
    await pump(null);
    expect(ink.accent, YanciTheme.accent);
    expect(ink.faint(ink.secondary, 0.35).a, closeTo(0.35, 0.01));
  });

  testWidgets('an untinted veil keeps the image colours', (tester) async {
    Future<int> tintLayers({required bool tinted}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GradientBackground(
            scope: YanciBackgroundScope.home,
            presetOverride: const BackgroundPreset(
              slot: 1,
              homePath: 'assets/images/holt_logo.png',
            ),
            customBackgroundVeiled: true,
            customBackgroundVeilTinted: tinted,
            child: const SizedBox.expand(),
          ),
        ),
      );
      return tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byKey(const ValueKey('custom-background-veil')),
              matching: find.byType(CustomPaint),
            ),
          )
          .where((paint) => paint.foregroundPainter != null)
          .length;
    }

    expect(await tintLayers(tinted: true), 1);
    expect(await tintLayers(tinted: false), 0);
  });

  testWidgets('card region blur uses a baked image without live blur filters', (
    tester,
  ) async {
    final file = File('assets/images/holt_logo.png');
    expect(file.existsSync(), isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 180,
              height: 108,
              child: BakedCardRegionBlur(
                file: file,
                scale: 1,
                offsetX: 0,
                offsetY: 0,
                blur: 12,
                viewportSize: const Size(390, 844),
                regionOffset: const Offset(24, 120),
                devicePixelRatio: 1,
                overlayColor: Colors.black.withValues(alpha: .12),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
