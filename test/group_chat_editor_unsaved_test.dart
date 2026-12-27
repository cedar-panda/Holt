import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/group_chat_editor_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  Future<void> openEditor(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showGroupChatEditorSheet(
                context,
                characters: const <Map<String, dynamic>>[],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final title = find.text('新建多模型群聊');
  final discard = find.byKey(const ValueKey('group-editor-discard'));

  testWidgets('untouched editor closes without asking', (tester) async {
    await openEditor(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(discard, findsNothing);
    expect(title, findsNothing);
  });

  testWidgets('edited editor asks on tap outside and on drag', (tester) async {
    await openEditor(tester);
    await tester.enterText(find.byType(TextField).first, '測試群');

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(discard, findsOneWidget);

    // 點旁邊：留下來繼續編輯。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(discard, findsNothing);
    expect(title, findsOneWidget);

    await tester.fling(title, const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    expect(discard, findsOneWidget);

    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(title, findsNothing);
  });
}
