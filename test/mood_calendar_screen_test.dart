import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/screens/mood_calendar_screen.dart';
import 'package:project_yanci/services/anniversary_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/mood_calendar_service.dart';
import 'package:project_yanci/services/settings_manager.dart';
import 'package:project_yanci/services/solar_term.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/mood_stamp.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late bool previousStarEnabled;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    previousStarEnabled = YanciTheme.starEnabled;
    YanciTheme.starEnabled = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);

    final now = DateTime.now();
    final isoNow = now.toUtc().toIso8601String();
    await db.insert('characters', <String, Object?>{
      'id': 'char-holt',
      'name': '沈星回',
      'created_at': isoNow,
      'updated_at': isoNow,
    });
    await db.insert('conversations', <String, Object?>{
      'id': 'conv-main',
      'character_id': 'char-holt',
      'context_mode': 'daily',
      'continuity_id': 'main',
      'created_at': isoNow,
      'updated_at': isoNow,
    });
    await UserSettings.saveActiveCharacterId('char-holt');
  });

  tearDown(() async {
    YanciTheme.starEnabled = previousStarEnabled;
    DatabaseHelper.useDatabaseInitializerForTesting(null);
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  testWidgets('all 6 built-in vector stamp presets paint cleanly', (
    tester,
  ) async {
    expect(MoodCalendarService.presets.length, 6);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Wrap(
            children: [
              for (final preset in MoodCalendarService.presets)
                MoodStamp(
                  key: ValueKey('stamp-${preset.id}'),
                  color: const Color(0xFFE58C9A),
                  stampId: preset.id,
                  size: 44,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final preset in MoodCalendarService.presets) {
      expect(find.byKey(ValueKey('stamp-${preset.id}')), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'redesigned stamp picker displays 6 vector stamps and updates stamp id',
    (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(() async {
        await tester.pumpWidget(const MaterialApp(home: MoodCalendarScreen()));
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mood-calendar-stamp')));
      await tester.pumpAndSettle();

      for (final preset in MoodCalendarService.presets) {
        expect(
          find.byKey(ValueKey('mood-stamp-option-${preset.id}')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey('mood-stamp-option-custom')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('mood-stamp-option-paw')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(await MoodCalendarService.getStampId(), 'paw');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('marks the days when a solar term starts', (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 640 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: MoodCalendarScreen()));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();

    final now = DateTime.now();
    var marked = 0;
    for (var day = 1; day <= 28; day++) {
      final term = SolarTerm.startingOn(DateTime(now.year, now.month, day));
      if (term == null) continue;
      marked++;
      expect(
        find.descendant(
          of: find.byKey(ValueKey('mood-calendar-day-$day')),
          matching: find.text(term.label),
        ),
        findsOneWidget,
      );
    }
    expect(marked, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only characters in Daily mode can be picked', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final isoNow = DateTime.now().toUtc().toIso8601String();
    await tester.runAsync(() async {
      for (final (id, name, mode) in const [
        ('char-b', '許清川', 'daily'),
        ('char-c', '顧遠', 'rp'),
      ]) {
        await db.insert('characters', <String, Object?>{
          'id': id,
          'name': name,
          'preferred_context_mode': mode,
          'created_at': isoNow,
          'updated_at': isoNow,
        });
      }
      await tester.pumpWidget(const MaterialApp(home: MoodCalendarScreen()));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('mood-calendar-switch')));
    await tester.pumpAndSettle();

    expect(find.text('許清川'), findsOneWidget);
    expect(find.text('顧遠'), findsNothing);
  });

  testWidgets(
    'renders rich month summary, day diary preview sheet, and manual ink stamping without overflow',
    (tester) async {
      // Compact SE-sized viewport to verify zero layout overflow
      tester.view.physicalSize = const Size(360 * 2, 640 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      final dayOne = DateTime(now.year, now.month, 1, 14, 0);
      final dayTwo = DateTime(now.year, now.month, 2, 20, 30);
      final dayTwoKey = MoodCalendarService.dayKey(dayTwo);

      await tester.runAsync(() async {
        // Day 1: chat messages + anniversary, but no mood stamp yet
        await db.insert('messages', <String, Object?>{
          'conversation_id': 'conv-main',
          'character_id': 'char-holt',
          'text': '早安，今天天氣很好',
          'is_user': 1,
          'created_at': dayOne.toUtc().toIso8601String(),
        });
        await AnniversaryService.create(
          userPersonaId: 'persona-1',
          characterId: 'char-holt',
          title: '初遇日',
          startDate: DateTime(now.year, now.month, 1),
        );

        // Day 2: mood stamp + character secret diary
        await MoodCalendarService.record(
          'char-holt',
          const Color(0xFF8C96D6),
          at: dayTwo,
        );
        await db.insert('character_diaries', <String, Object?>{
          'character_id': 'char-holt',
          'diary_date': dayTwoKey,
          'title': '晚風與熱茶',
          'body': '今天和她聊了很久，把泡好的桂花烏龍放在窗邊。',
          'source_conversation_id': 'conv-main',
          'created_at': dayTwo.toUtc().toIso8601String(),
          'updated_at': dayTwo.toUtc().toIso8601String(),
        });

        await tester.pumpWidget(const MaterialApp(home: MoodCalendarScreen()));
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('本月相伴'), findsOneWidget);

      // Tap Day 2 -> Day Memory Card shows diary preview -> tap to read full diary
      await tester.tap(find.byKey(const ValueKey('mood-calendar-day-2')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mood-calendar-diary-preview')),
        findsOneWidget,
      );
      expect(find.textContaining('晚風與熱茶'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('mood-calendar-diary-preview')),
      );
      await tester.pumpAndSettle();
      expect(find.text('今天和她聊了很久，把泡好的桂花烏龍放在窗邊。'), findsOneWidget);

      // Dismiss diary sheet
      Navigator.of(tester.element(find.byType(MoodCalendarScreen))).pop();
      await tester.pumpAndSettle();

      // Tap unstamped Day 1 -> shows milestone + "Stamp Day" button -> stamp ink
      await tester.tap(find.byKey(const ValueKey('mood-calendar-day-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('初遇日'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mood-calendar-stamp-day')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('mood-calendar-stamp-day')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mood-ink-color-3')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('mood-ink-save-only')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      final savedMonth = await MoodCalendarService.loadMonth(
        'char-holt',
        now.year,
        now.month,
      );
      expect(savedMonth.containsKey(1), isTrue);
      expect(
        find.byKey(const ValueKey('mood-calendar-open-journal')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
