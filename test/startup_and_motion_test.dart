import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/main.dart' as app;
import 'package:project_yanci/screens/splash_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/theme_settings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:project_yanci/services/lunar_festival.dart';
import 'package:project_yanci/services/solar_term.dart';
import 'package:project_yanci/widgets/christmas_splash.dart';
import 'package:project_yanci/widgets/code_splash.dart';
import 'package:project_yanci/widgets/new_year_splash.dart';
import 'package:project_yanci/widgets/solar_term_splash.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:project_yanci/widgets/splash_style_card.dart';
import 'package:project_yanci/widgets/context_mode_pill.dart';

void main() {
  test('startup step gives control back after its deadline', () async {
    final never = Completer<void>();
    final stopwatch = Stopwatch()..start();

    await app.startupStepForTesting(
      'never',
      () => never.future,
      timeout: const Duration(milliseconds: 20),
    );

    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  testWidgets('reduced motion opens home for an eligible user', (tester) async {
    SharedPreferences.setMockInitialValues({
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
      'initial_setup_version': UserSettings.currentInitialSetupVersion,
    });
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: const SplashScreen(),
        routes: {'/home': (_) => const Text('home-ready')},
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('home-ready'), findsOneWidget);
  });

  for (final (day, style, follows, tree, greeting)
      in <(int, String?, bool?, bool, bool)>[
        (23, null, null, false, false),
        (24, null, null, true, true),
        (25, null, null, true, true),
        // 常駐別的畫面，節日當天照樣換；開關關掉才不換。
        (25, 'classic', null, true, true),
        (25, 'classic', false, false, false),
        (25, 'solarTerm', false, false, false),
        (23, 'christmas', null, true, false),
      ]) {
    testWidgets('splash on Dec $day: $style, follows $follows', (tester) async {
      SharedPreferences.setMockInitialValues({
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
        'initial_setup_version': UserSettings.currentInitialSetupVersion,
        'splash_style': ?style,
        'splash_follows_festivals': ?follows,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(today: DateTime(2026, 12, day)),
          routes: {'/home': (_) => const Text('home-ready')},
        ),
      );
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final painted = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is ChristmasTreePainter,
      );
      expect(painted, tree ? findsOneWidget : findsNothing);
      expect(
        find.text(L.pick(en: 'Merry Christmas', zhTW: '聖誕快樂', zhCN: '圣诞快乐')),
        greeting ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('home-ready'), findsOneWidget);
    });
  }

  for (final (date, digits) in <(DateTime, String)>[
    (DateTime(2026, 12, 31), 'eve'),
    (DateTime(2027), 'flip'),
    // 換十年時一次翻兩位。
    (DateTime(2030), 'decade'),
  ]) {
    testWidgets('New Year splash paints cleanly: $digits', (tester) async {
      SharedPreferences.setMockInitialValues({
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
        'initial_setup_version': UserSettings.currentInitialSetupVersion,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(today: date),
          routes: {'/home': (_) => const Text('home-ready')},
        ),
      );
      for (var i = 0; i < 70; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        if (i == 25) {
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint && widget.painter is NewYearPainter,
            ),
            findsOneWidget,
          );
        }
      }
      expect(find.text('home-ready'), findsOneWidget);
    });
  }

  test('solar terms start on their calendar days', () {
    for (final (date, term) in <(DateTime, SolarTerm)>[
      (DateTime(2027, 1, 5), SolarTerm.minorCold),
      (DateTime(2027, 2, 4), SolarTerm.startOfSpring),
      (DateTime(2026, 12, 22), SolarTerm.winterSolstice),
      // 23:52 才交節，差一點就算到隔天。
      (DateTime(2026, 2, 18), SolarTerm.rainWater),
      // 23:58 交節。
      (DateTime(2051, 3, 20), SolarTerm.springEquinox),
    ]) {
      final next = DateTime(date.year, date.month, date.day + 1);
      expect(SolarTerm.startingOn(date), term);
      expect(SolarTerm.startingOn(next), isNull);
      expect(SolarTerm.current(next), term);
    }
    for (var year = 2026; year <= 2060; year++) {
      final started = <SolarTerm>[
        for (var day = 1; day <= 366; day++)
          if (DateTime(year, 1, day).year == year)
            ?SolarTerm.startingOn(DateTime(year, 1, day)),
      ];
      expect(started.toSet(), SolarTerm.values.toSet(), reason: '$year');
      expect(started, hasLength(24), reason: '$year');
    }
  });

  for (final term in SolarTerm.values) {
    testWidgets('solar term splash paints cleanly: ${term.name}', (
      tester,
    ) async {
      final today = <DateTime>[
        for (var day = 1; day <= 365; day++) DateTime(2027, 1, day),
      ].firstWhere((date) => SolarTerm.startingOn(date) == term);
      SharedPreferences.setMockInitialValues({
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
        'initial_setup_version': UserSettings.currentInitialSetupVersion,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(today: today),
          routes: {'/home': (_) => const Text('home-ready')},
        ),
      );
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        if (i == 25) expect(find.text(term.label), findsOneWidget);
      }
      expect(find.text('home-ready'), findsOneWidget);
    });
  }

  testWidgets('a solar term kept every day shows no name between terms', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
      'initial_setup_version': UserSettings.currentInitialSetupVersion,
      'splash_style': 'solarTerm',
    });
    await tester.pumpWidget(
      MaterialApp(
        // 小寒的字由霧來畫，沒有字的時候也要能畫完。
        home: SplashScreen(today: DateTime(2027, 1, 6)),
        routes: {'/home': (_) => const Text('home-ready')},
      ),
    );
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.text(SolarTerm.minorCold.label), findsNothing);
      if (i == 25) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.painter is SolarTermPainter,
          ),
          findsOneWidget,
        );
      }
    }
    expect(find.text('home-ready'), findsOneWidget);
  });

  testWidgets('previewing the splash returns to where it was opened', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const SplashScreen(previewStyle: SplashStyle.christmas),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('previewing a solar term plays it as on its own day', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          today: DateTime(2026, 12, 24),
          previewStyle: SplashStyle.solarTerm,
          previewTerm: SolarTerm.grainInEar,
        ),
      ),
    );
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(SolarTerm.grainInEar.label), findsOneWidget);
    // 頁面拆掉後，等著的計時器走完就停。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  test('lunar festivals follow the first day of the lunar year', () {
    expect(LunarFestival.on(DateTime(2027, 2, 5)), LunarFestival.eve);
    expect(LunarFestival.on(DateTime(2027, 2, 6)), LunarFestival.newYear);
    expect(LunarFestival.on(DateTime(2027, 2, 20)), LunarFestival.lantern);
    expect(LunarFestival.on(DateTime(2027, 2, 7)), isNull);
    // 初一在一月，元宵跨到二月。
    expect(LunarFestival.on(DateTime(2028, 2, 9)), LunarFestival.lantern);
    expect(LunarFestival.on(DateTime(2060, 2, 2)), LunarFestival.newYear);
    expect(LunarFestival.on(DateTime(2061, 1, 21)), isNull);
  });

  for (final festival in LunarFestival.values) {
    testWidgets('lunar splash paints cleanly: ${festival.name}', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
        'initial_setup_version': UserSettings.currentInitialSetupVersion,
      });
      final today = <DateTime>[
        for (var day = 1; day <= 60; day++) DateTime(2027, 1, day),
      ].firstWhere((date) => LunarFestival.on(date) == festival);
      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(today: today),
          routes: {'/home': (_) => const Text('home-ready')},
        ),
      );
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        if (i == 25) expect(find.text(festival.greeting), findsOneWidget);
      }
      expect(find.text('home-ready'), findsOneWidget);
    });
  }

  testWidgets('code splash paints at every stage', (tester) async {
    final logo = await tester.runAsync(loadCodeSplashLogo);
    addTearDown(logo!.dispose);
    for (final seconds in const <double>[0, 0.7, 1.5, 2.2, 3.4]) {
      await tester.pumpWidget(
        MaterialApp(
          home: CodeSplash(
            logo: logo,
            seconds: seconds,
            accent: Colors.teal,
            light: false,
            titleStyle: const TextStyle(fontSize: 28),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a chosen splash is used only after pressing use', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: SplashStyleCard())),
      ),
    );
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();

    tester
        .widget<SegmentedPill<SplashStyle>>(
          find.byKey(const ValueKey('splash-style-pill')),
        )
        .onChanged!(SplashStyle.lunar);
    await tester.pumpAndSettle();
    expect(prefs.getString('splash_style'), isNull);

    await tester.tap(find.byKey(const ValueKey('splash-style-use')));
    await tester.pumpAndSettle();
    expect(prefs.getString('splash_style'), 'lunar');
    expect(prefs.getString('splash_style_detail'), 'newYear');
  });

  testWidgets('the blower stands where the plain otter does, then leaves', (
    tester,
  ) async {
    Future<Offset> otterAt(String style) async {
      SharedPreferences.setMockInitialValues({
        UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
        UserSettings.legalConsentPreferenceKey:
            UserSettings.currentLegalConsentVersion,
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
        'initial_setup_version': UserSettings.currentInitialSetupVersion,
        'splash_style': style,
        'splash_follows_festivals': false,
      });
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(style),
          home: SplashScreen(today: DateTime(2027, 7, 1)),
          routes: {'/home': (_) => const Text('home-ready')},
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final at = tester.getCenter(find.bySemanticsLabel('Holt'));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('home-ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
      return at;
    }

    final plain = await otterAt('classic');
    final blower = await otterAt('blower');
    // 吹的時候會往後晃，但不到 10px；站的位置是同一個。
    expect((blower - plain).distance, lessThan(10));
  });

  testWidgets('a pinned solar term plays instead of the current one', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      UserSettings.ageEligibilityPreferenceKey: AgeEligibility.adult.name,
      UserSettings.legalConsentPreferenceKey:
          UserSettings.currentLegalConsentVersion,
      'first_launch_language_version':
          UserSettings.currentFirstLaunchLanguageVersion,
      'initial_setup_version': UserSettings.currentInitialSetupVersion,
      'splash_style': 'solarTerm',
      'splash_style_detail': SolarTerm.majorSnow.name,
      'splash_follows_festivals': false,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(today: DateTime(2027, 7, 1)),
        routes: {'/home': (_) => const Text('home-ready')},
      ),
    );
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (i == 25) {
        expect(find.text(SolarTerm.majorSnow.label), findsOneWidget);
      }
    }
    expect(find.text('home-ready'), findsOneWidget);
  });
}
