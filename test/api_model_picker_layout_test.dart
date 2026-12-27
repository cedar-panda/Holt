import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/api_model_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('model controls keep search and explicit load on the main page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    final controller = TextEditingController();
    var fetchCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ApiModelPicker(
            searchController: controller,
            isFetchingModels: false,
            onFilter: (_) {},
            onSelectModel: (_) {},
            onLoadModels: () => fetchCount++,
          ),
        ),
      ),
    );

    expect(
      tester.widget<TextField>(find.byType(TextField)).decoration?.hintText,
      '搜尋或輸入模型 ID',
    );
    expect(find.text('載入'), findsOneWidget);
    expect(
      find.byKey(const Key('api_settings_model_refresh_button')),
      findsOneWidget,
    );
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(TextButton), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('api_settings_model_refresh_button')),
    );
    expect(fetchCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets(
    'typing only suggests loaded models; Enter does not apply a partial id',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await L.setLocale('zh_TW');
      final controller = TextEditingController();
      final selected = <String>[];
      var listOpened = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ApiModelPicker(
              searchController: controller,
              isFetchingModels: false,
              modelIds: const <String>[
                'openai/gpt-5',
                'anthropic/claude-opus-5',
              ],
              allowManualEntry: false,
              onFilter: (_) {},
              onSelectModel: selected.add,
              onLoadModels: () => listOpened++,
            ),
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('api_settings_model_search_field')),
        'claude',
      );
      await tester.pumpAndSettle();
      expect(find.text('anthropic/claude-opus-5'), findsOneWidget);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      expect(listOpened, 1);

      // 回車會讓輸入框失焦、收起候選；重新輸入後再點選。
      await tester.enterText(
        find.byKey(const Key('api_settings_model_search_field')),
        'claude-',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('anthropic/claude-opus-5'));
      await tester.pumpAndSettle();
      expect(selected, <String>['anthropic/claude-opus-5']);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );
}
