import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/image_generation/image_generation_provider.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_model_settings.dart';
import 'package:project_yanci/widgets/option_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/secure_storage_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SecureStorageTestMock secureStorage;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'image_gen_provider': 'qwen',
    });
    secureStorage = SecureStorageTestMock()..install();
  });

  tearDown(() => secureStorage.uninstall());

  testWidgets('image settings expose independent multi-provider selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SidebarModelSettings(part: SidebarModelPart.image),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final imageSection = find.byKey(
      const ValueKey('sidebar-section-header-image_model'),
    );
    expect(imageSection, findsOneWidget);
    expect(find.text('Qwen / DashScope'), findsOneWidget);
    expect(find.text('qwen-image-3.0-pro'), findsWidgets);

    final picker = tester.widget<OptionPickerField<ImageGenerationProvider>>(
      find.byType(OptionPickerField<ImageGenerationProvider>),
    );
    expect(picker.onChanged, isNotNull);
    expect(
      picker.options.map((option) => option.label).toList(),
      const <String>[
        'OpenRouter',
        'Gemini',
        'xAI',
        'Qwen / DashScope',
        'AIHubMix',
        'API 中轉站',
        '本地 API',
      ],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'functional page shows the current image source while collapsed',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await L.setLocale('zh_TW');

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SidebarModelSettings(part: SidebarModelPart.image),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('畫圖模型'), findsOneWidget);
      expect(
        find.text('Qwen / DashScope · qwen-image-3.0-pro'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
