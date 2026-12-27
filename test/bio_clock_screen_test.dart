import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/screens/bio_clock_screen.dart';
import 'package:project_yanci/services/bio_clock_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/gradient_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await L.setLocale('en');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    final now = DateTime.now().toIso8601String();
    for (final id in ['char-a', 'char-b']) {
      await db.insert('characters', {
        'id': id,
        'name': id,
        'created_at': now,
        'updated_at': now,
      });
    }
    await BioClockService.addHabit(
      'char-a',
      hour: 8,
      minute: 0,
      content: 'Morning tea',
      keywords: ['tea'],
      source: 'manual',
    );
    await BioClockService.addHabit(
      'char-b',
      hour: 9,
      minute: 0,
      content: 'Morning walk',
      keywords: ['walk'],
      source: 'manual',
    );
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  testWidgets('rhythm uses full-screen theme and the selected character', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        const MaterialApp(home: BioClockScreen(characterId: 'char-a')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();

    final background = tester.getRect(find.byType(GradientBackground));
    final appBar = tester.getRect(find.byType(AppBar));
    final list = tester.getRect(find.byType(ListView));
    expect(background.top, 0);
    expect(background.overlaps(appBar), isTrue);
    expect(list.top, greaterThanOrEqualTo(appBar.bottom));
    expect(find.text('Morning tea'), findsOneWidget);
    expect(find.text('Morning walk'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
