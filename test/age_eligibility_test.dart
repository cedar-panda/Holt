import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/age_eligibility_screen.dart';
import 'package:project_yanci/screens/splash_screen.dart';
import 'package:project_yanci/services/backup_service.dart';
import 'package:project_yanci/services/legal_document.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/api_settings.dart';
import 'package:project_yanci/services/settings/user_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await L.setLocale('en');
  });

  test('underage eligibility remains locked and stores no exact age', () async {
    expect(await UserSettings.getAgeEligibility(), AgeEligibility.unconfirmed);
    expect(await UserSettings.confirmAge(17), AgeEligibility.underage);
    expect(await UserSettings.confirmAge(18), AgeEligibility.underage);
    expect(await UserSettings.isAdultEligible(reload: true), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(UserSettings.ageEligibilityPreferenceKey),
      'underage',
    );
    expect(prefs.getKeys().where((key) => key.contains('age')), [
      UserSettings.ageEligibilityPreferenceKey,
    ]);
    expect(
      BackupService.exportablePreferencesForTesting(prefs),
      isNot(contains(UserSettings.ageEligibilityPreferenceKey)),
    );
  });

  test('18 is eligible and later answers cannot overwrite it', () async {
    await expectLater(UserSettings.confirmAge(-1), throwsArgumentError);
    await expectLater(UserSettings.confirmAge(121), throwsArgumentError);
    expect(await UserSettings.confirmAge(18), AgeEligibility.adult);
    expect(await UserSettings.confirmAge(17), AgeEligibility.adult);
    expect(await UserSettings.isAdultEligible(), isTrue);
  });

  test('concurrent confirmations retain one consistent result', () async {
    final answers = await Future.wait([
      UserSettings.confirmAge(17),
      UserSettings.confirmAge(18),
    ]);
    expect(answers, [AgeEligibility.underage, AgeEligibility.underage]);
    expect(
      await UserSettings.getAgeEligibility(reload: true),
      AgeEligibility.underage,
    );
  });

  test('unconfirmed and underage users cannot build a model adapter', () async {
    await expectLater(
      ApiSettings.buildAdapter(),
      throwsA(isA<ApiConfigException>()),
    );
    await UserSettings.confirmAge(17);
    await expectLater(
      ApiSettings.buildAdapter(),
      throwsA(isA<ApiConfigException>()),
    );
  });

  test(
    'adult eligibility and legal consent are independent and device-local',
    () async {
      await expectLater(
        UserSettings.setLegalConsent(accepted: true),
        throwsStateError,
      );
      await UserSettings.confirmAge(18);
      expect(await UserSettings.canUseHolt(), isFalse);
      await expectLater(
        ApiSettings.buildAdapter(),
        throwsA(isA<ApiConfigException>()),
      );
      await UserSettings.setLegalConsent(accepted: false);
      expect(await UserSettings.getLegalConsent(), LegalConsent.declined);
      expect(await UserSettings.canUseHolt(reload: true), isFalse);
      await UserSettings.setLegalConsent(accepted: true);
      expect(await UserSettings.getLegalConsent(), LegalConsent.accepted);
      expect(await UserSettings.canUseHolt(reload: true), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(
        BackupService.exportablePreferencesForTesting(prefs),
        isNot(contains(UserSettings.legalConsentPreferenceKey)),
      );
      await prefs.setInt(UserSettings.legalConsentPreferenceKey, 0);
      expect(await UserSettings.getLegalConsent(), LegalConsent.unconfirmed);
      expect(await UserSettings.canUseHolt(), isFalse);
      expect(await UserSettings.isAdultEligible(), isTrue);
    },
  );

  test('both full documents are bundled in all three languages', () async {
    for (final locale in ['en', 'zh_TW', 'zh_CN']) {
      await L.setLocale(locale);
      for (final document in LegalDocument.values) {
        expect(await document.load(), isNotEmpty);
      }
    }
  });

  testWidgets('privacy notes can be read before accepting', (tester) async {
    await UserSettings.confirmAge(18);
    await tester.runAsync(() async {
      await rootBundle.loadString(PrivacyNotes.asset);
      await Future.wait(LegalDocument.values.map((doc) => doc.load()));
    });
    await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final link = find.byKey(const ValueKey('privacy-notes-link'));
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.textContaining('Holt privacy notes'), findsOneWidget);
    expect(find.textContaining('# Holt privacy notes'), findsNothing);
    expect(await UserSettings.canUseHolt(), isFalse);
  });

  testWidgets('existing installs require age confirmation before home', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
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
        routes: {
          '/age_eligibility': (_) => const Text('age-ready'),
          '/home': (_) => const Text('home-ready'),
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('age-ready'), findsOneWidget);
    expect(find.text('home-ready'), findsNothing);
  });

  testWidgets(
    'underage screen offers export and system uninstall',
    (tester) async {
      await UserSettings.confirmAge(17);
      const channel = MethodChannel('com.yanci.holt/age_eligibility');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Export local data'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      await tester.tap(find.text('Uninstall Holt'));
      await tester.pumpAndSettle();
      expect(calls.map((call) => call.method), ['requestUninstall']);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('an adult can select their age and enter initial setup', (
    tester,
  ) async {
    await UserSettings.completeFirstLaunchLanguage();
    await tester.runAsync(() async {
      await Future.wait(LegalDocument.values.map((doc) => doc.load()));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: const AgeEligibilityScreen(),
        routes: {'/initial_setup': (_) => const Text('setup-ready')},
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final terms = find.byKey(const ValueKey('legal-terms-checkbox'));
    final disclaimer = find.byKey(const ValueKey('legal-disclaimer-checkbox'));
    expect(tester.widget<CheckboxListTile>(terms).onChanged, isNull);
    expect(tester.widget<CheckboxListTile>(disclaimer).onChanged, isNull);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
    final wheel = find.byKey(const ValueKey('eligibility-age-wheel'));
    expect(
      tester.widget<CupertinoPicker>(wheel).scrollController!.selectedItem,
      0,
    );
    tester.widget<CupertinoPicker>(wheel).scrollController!.jumpToItem(19);
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(terms).onChanged, isNull);
    expect(tester.widget<CheckboxListTile>(disclaimer).onChanged, isNull);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(terms).onChanged, isNotNull);
    expect(tester.widget<CheckboxListTile>(disclaimer).onChanged, isNotNull);
    await tester.tap(terms);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
    await tester.tap(disclaimer);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('setup-ready'), findsOneWidget);
    expect(await UserSettings.isAdultEligible(), isTrue);
    expect(await UserSettings.canUseHolt(), isTrue);
  });

  testWidgets('declining is available before scrolling and blocks use', (
    tester,
  ) async {
    await UserSettings.confirmAge(18);
    await tester.runAsync(() async {
      await Future.wait(LegalDocument.values.map((doc) => doc.load()));
    });
    await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Do not agree'));
    await tester.pumpAndSettle();
    expect(await UserSettings.getLegalConsent(), LegalConsent.declined);
    expect(await UserSettings.canUseHolt(), isFalse);
    expect(find.text('Export local data'), findsOneWidget);
    expect(find.text('Uninstall Holt'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Terms not accepted'), findsOneWidget);
    await tester.tap(find.text('Review terms again'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Age eligibility confirmed.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('underage applicant is blocked without accepting terms', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await Future.wait(LegalDocument.values.map((doc) => doc.load()));
    });
    await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final wheel = find.byKey(const ValueKey('eligibility-age-wheel'));
    final initialTop = tester.getTopLeft(wheel);
    tester.widget<CupertinoPicker>(wheel).scrollController!.jumpToItem(18);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(wheel), initialTop);
    expect(find.text('17 years'), findsWidgets);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(await UserSettings.getAgeEligibility(), AgeEligibility.underage);
    expect(await UserSettings.getLegalConsent(), LegalConsent.unconfirmed);
    expect(await UserSettings.canUseHolt(), isFalse);
    expect(find.text('Export local data'), findsOneWidget);
  });

  testWidgets(
    'iOS displays manual deletion instructions',
    (tester) async {
      await UserSettings.confirmAge(17);
      await tester.pumpWidget(const MaterialApp(home: AgeEligibilityScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uninstall Holt'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove App and Delete App'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
