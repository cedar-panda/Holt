import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/screens/splash_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/welcome_splash.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await L.setLocale('en');
    SharedPreferences.setMockInitialValues({});
    YanciTheme.setPreset('dawn');
  });

  test('fresh installs require a language choice', () async {
    expect(await UserSettings.shouldShowFirstLaunchLanguage(), isTrue);
    expect(await UserSettings.getFirstLaunchLanguageVersion(), 0);

    await UserSettings.completeFirstLaunchLanguage();

    expect(await UserSettings.shouldShowFirstLaunchLanguage(), isFalse);
    expect(
      await UserSettings.getFirstLaunchLanguageVersion(),
      UserSettings.currentFirstLaunchLanguageVersion,
    );
    expect(await UserSettings.getNamePromptCompleted(), isTrue);
    expect(await UserSettings.shouldShowInitialSetup(), isTrue);
  });

  test(
    'existing users are migrated without seeing the language gate',
    () async {
      SharedPreferences.setMockInitialValues({'name_prompt_completed': true});

      expect(await UserSettings.shouldShowFirstLaunchLanguage(), isFalse);
      expect(
        await UserSettings.getFirstLaunchLanguageVersion(),
        UserSettings.currentFirstLaunchLanguageVersion,
      );
      expect(await UserSettings.shouldShowInitialSetup(), isFalse);
      expect(await UserSettings.isWeakGuidanceEnabled(), isFalse);
    },
  );

  testWidgets('first launch chooses language directly under the otter logo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YanciTheme.themeData,
        routes: {
          '/': (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: const SplashScreen(),
          ),
          '/initial_setup': (_) => const Text('setup-ready'),
          '/home': (_) => const Text('home-ready'),
        },
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.bySemanticsLabel('Holt'), findsOneWidget);
    expect(find.byType(ColorFiltered), findsOneWidget);
    expect(
      find.byKey(const ValueKey('splash-star-feather-mask')),
      findsOneWidget,
    );
    expect(find.text('繁體中文'), findsOneWidget);
    expect(find.text('简体中文'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('first-language-zh_TW')));
    await tester.pump();
    await tester.pump();

    expect(find.text('setup-ready'), findsOneWidget);
    expect(L.locale, 'zh_TW');
    expect(await UserSettings.shouldShowFirstLaunchLanguage(), isFalse);
  });

  testWidgets('the otter keeps blowing while the language is being picked', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: YanciTheme.themeData,
        home: const SplashScreen(showLanguagePicker: true),
        routes: {'/initial_setup': (_) => const Text('setup-ready')},
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
    expect(find.byType(WelcomeOtter), findsOneWidget);
    expect(find.bySemanticsLabel('Holt'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('first-language-en')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('setup-ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the choices wait for the first blow and never push the otter', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: YanciTheme.themeData,
        home: const SplashScreen(),
        routes: {'/initial_setup': (_) => const Text('setup-ready')},
      ),
    );
    Future<void> advance(int tenths) async {
      for (var i = 0; i < tenths; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    double shown() => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('first-language-en')),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;

    await advance(20);
    final resting = tester.getCenter(find.byType(WelcomeOtter));
    expect(shown(), 0);
    await tester.tap(
      find.byKey(const ValueKey('first-language-en')),
      warnIfMissed: false,
    );
    expect(await UserSettings.shouldShowFirstLaunchLanguage(), isTrue);

    await advance(25);
    expect(shown(), 1);
    expect(tester.getCenter(find.byType(WelcomeOtter)), resting);
    expect(tester.takeException(), isNull);
  });

  test('the blower snaps straight, holds, then curls back', () {
    expect(WelcomeBlowerPainter.reachAt(0), 0);
    expect(WelcomeBlowerPainter.reachAt(0.5), 1);
    expect(WelcomeBlowerPainter.reachAt(1.2), 1);
    expect(WelcomeBlowerPainter.reachAt(1.5), inExclusiveRange(0, 1));
    expect(WelcomeBlowerPainter.reachAt(3), 0);
  });

  test('each blow kicks the otter back and lets him drift home', () {
    expect(WelcomeOtter.recoilAt(0), 0);
    expect(WelcomeOtter.recoilAt(0.42), closeTo(1, 0.001));
    expect(WelcomeOtter.recoilAt(1), lessThan(0));
    expect(WelcomeOtter.recoilAt(4.9).abs(), lessThan(0.01));
  });

  test(
    'skip-all preference only changes when the full setup is completed',
    () async {
      SharedPreferences.setMockInitialValues({
        'first_launch_language_version':
            UserSettings.currentFirstLaunchLanguageVersion,
      });

      expect(await UserSettings.shouldShowInitialSetup(), isTrue);
      expect(await UserSettings.isWeakGuidanceEnabled(), isTrue);

      await UserSettings.completeInitialSetup(skipAllGuidance: true);

      expect(await UserSettings.shouldShowInitialSetup(), isFalse);
      expect(await UserSettings.isWeakGuidanceEnabled(), isFalse);
      expect(
        await UserSettings.getInitialSetupVersion(),
        UserSettings.currentInitialSetupVersion,
      );
    },
  );
}
