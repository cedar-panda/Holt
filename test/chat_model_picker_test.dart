import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/chat_model_picker.dart';
import 'package:project_yanci/services/reasoning_effort.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  testWidgets('thinking display is chosen separately from strength', (
    tester,
  ) async {
    final displayChanges = <ThinkingDisplay>[];
    var promptTaps = 0;
    String? selectedEffort;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 380,
            child: ChatModelPickerPanel(
              entries: const [],
              currentModelId: '',
              currentProvider: 'openrouter',
              initialReasoningEffort: 'high',
              initialThinkingDisplay: ThinkingDisplay.model,
              accentColor: const Color(0xFF906CB4),
              onThinkingDisplayChanged: (display) async =>
                  displayChanges.add(display),
              onEditHandwrittenPrompt: () => promptTaps++,
              onReasoningEffortChanged: (value) async {
                selectedEffort = value;
              },
              onModelSelected: (_) async {},
              onUnavailableProviderSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    const promptEntry = ValueKey('chat-model-handwritten-prompt');
    expect(find.text('思考鏈'), findsOneWidget);
    expect(find.byKey(promptEntry), findsNothing);

    await tester.tap(find.text('手寫'));
    // 非「自動」強度的命運線會持續呼吸，不能等到完全 settle。
    await tester.pump(const Duration(milliseconds: 250));
    expect(displayChanges, <ThinkingDisplay>[ThinkingDisplay.handwritten]);
    // 換顯示方式不動強度。
    expect(find.text('高'), findsWidgets);
    expect(selectedEffort, isNull);

    await tester.tap(find.byKey(promptEntry));
    await tester.pump();
    expect(promptTaps, 1);

    await tester.tap(find.text('低').last);
    await tester.pump();
    expect(selectedEffort, 'low');
  });

  testWidgets(
    'model picker uses a theme capsule, active light and local section',
    (tester) async {
      const customAccent = Color(0xFF2A8C7D);
      String? reasoningEffort;
      String? selectedModel;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 390,
                child: ChatModelPickerPanel(
                  entries: const [
                    ChatModelPickerEntry(
                      id: 'cloud-popular',
                      label: 'Popular Cloud',
                      provider: 'openrouter',
                      providerLabel: 'OpenRouter',
                      isLocal: false,
                      isProviderConfigured: true,
                    ),
                    ChatModelPickerEntry(
                      id: 'cloud-other',
                      label: 'Other Cloud',
                      provider: 'gemini',
                      providerLabel: 'Gemini',
                      isLocal: false,
                      isProviderConfigured: true,
                    ),
                    ChatModelPickerEntry(
                      id: 'local:qwen',
                      label: 'Qwen Local',
                      provider: 'local',
                      providerLabel: '裝置本地',
                      isLocal: true,
                      isProviderConfigured: true,
                    ),
                  ],
                  currentModelId: 'cloud-popular',
                  currentProvider: 'openrouter',
                  initialReasoningEffort: 'off',
                  accentColor: customAccent,
                  onReasoningEffortChanged: (value) async {
                    reasoningEffort = value;
                  },
                  onModelSelected: (entry) async {
                    selectedModel = entry.id;
                  },
                  onUnavailableProviderSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('思考強度'), findsOneWidget);
      expect(find.text('本地'), findsOneWidget);
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(find.text('Gemini'), findsOneWidget);
      expect(find.text('裝置本地'), findsOneWidget);
      expect(find.textContaining('來源'), findsNothing);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-model-active-dot')),
        findsOneWidget,
      );
      final dotDecorations = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(const ValueKey('chat-model-active-dot')),
              matching: find.byType(Container),
            ),
          )
          .map((container) => container.decoration)
          .whereType<BoxDecoration>();
      expect(
        dotDecorations.any((decoration) => decoration.color == customAccent),
        isTrue,
      );

      final cloudTop = tester.getTopLeft(
        find.byKey(const ValueKey('chat-model-row-openrouter-cloud-popular')),
      );
      final localHeaderTop = tester.getTopLeft(
        find.byKey(const ValueKey('chat-model-local-header')),
      );
      final localTop = tester.getTopLeft(
        find.byKey(const ValueKey('chat-model-row-local-local:qwen')),
      );
      expect(cloudTop.dy, lessThan(localHeaderTop.dy));
      expect(localHeaderTop.dy, lessThan(localTop.dy));

      final selectedContainer = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(
            const ValueKey('chat-model-row-openrouter-cloud-popular'),
          ),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final selectedDecoration = selectedContainer.decoration! as BoxDecoration;
      expect(selectedDecoration.border, isNull);
      expect(selectedDecoration.color, isNot(Colors.transparent));
      expect(selectedDecoration.borderRadius, BorderRadius.circular(999));

      await tester.tap(find.byKey(const ValueKey('chat-model-reasoning-low')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(reasoningEffort, 'low');

      await tester.tap(
        find.byKey(const ValueKey('chat-model-row-gemini-cloud-other')),
      );
      await tester.pump();
      expect(selectedModel, 'cloud-other');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reduced motion keeps both active indicators static', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: SizedBox(
              width: 300,
              height: 280,
              child: ChatModelPickerPanel(
                entries: const [
                  ChatModelPickerEntry(
                    id: 'cloud',
                    label: 'Cloud',
                    provider: 'gemini',
                    providerLabel: 'Gemini',
                    isLocal: false,
                    isProviderConfigured: true,
                  ),
                ],
                currentModelId: 'cloud',
                currentProvider: 'gemini',
                initialReasoningEffort: 'high',
                accentColor: const Color(0xFF906CB4),
                onReasoningEffortChanged: (_) async {},
                onModelSelected: (_) async {},
                onUnavailableProviderSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-model-active-dot')), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unconfigured source remains visible and does not select', (
    tester,
  ) async {
    ChatModelPickerEntry? unavailableEntry;
    ChatModelPickerEntry? selectedEntry;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 420,
            child: ChatModelPickerPanel(
              entries: const [
                ChatModelPickerEntry(
                  id: 'grok-unconfigured',
                  label: 'Grok Unconfigured',
                  provider: 'xai',
                  providerLabel: 'xAI',
                  isLocal: false,
                  isProviderConfigured: false,
                ),
              ],
              currentModelId: 'another-model',
              currentProvider: 'openrouter',
              initialReasoningEffort: 'off',
              accentColor: const Color(0xFF906CB4),
              onReasoningEffortChanged: (_) async {},
              onModelSelected: (entry) async => selectedEntry = entry,
              onUnavailableProviderSelected: (entry) {
                unavailableEntry = entry;
              },
            ),
          ),
        ),
      ),
    );

    expect(find.text('xAI'), findsOneWidget);
    expect(find.textContaining('來源'), findsNothing);
    expect(find.text('尚未設定'), findsOneWidget);
    expect(find.byIcon(Icons.key_off_outlined), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('chat-model-row-xai-grok-unconfigured')),
    );
    await tester.pump();

    expect(unavailableEntry?.provider, 'xai');
    expect(selectedEntry, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'same model id from two providers stays independently selectable',
    (tester) async {
      ChatModelPickerEntry? selectedEntry;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 450,
              child: ChatModelPickerPanel(
                entries: const [
                  ChatModelPickerEntry(
                    id: 'shared/model',
                    label: 'Shared Model',
                    provider: 'openrouter',
                    providerLabel: 'OpenRouter',
                    isLocal: false,
                    isProviderConfigured: true,
                  ),
                  ChatModelPickerEntry(
                    id: 'shared/model',
                    label: 'Shared Model',
                    provider: 'openai_compatible',
                    providerLabel: '自訂中轉站',
                    isLocal: false,
                    isProviderConfigured: true,
                  ),
                ],
                currentModelId: 'shared/model',
                currentProvider: 'openrouter',
                initialReasoningEffort: 'off',
                accentColor: const Color(0xFF906CB4),
                onReasoningEffortChanged: (_) async {},
                onModelSelected: (entry) async => selectedEntry = entry,
                onUnavailableProviderSelected: (_) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Shared Model'), findsNWidgets(2));
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(find.text('自訂中轉站'), findsOneWidget);
      expect(find.textContaining('來源'), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-model-active-dot')),
        findsOneWidget,
      );

      final alternateRow = find.byKey(
        const ValueKey('chat-model-row-openai_compatible-shared/model'),
      );
      await tester.ensureVisible(alternateRow);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(alternateRow);
      await tester.pump();

      expect(selectedEntry?.provider, 'openai_compatible');
      expect(selectedEntry?.id, 'shared/model');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('route transition unfolds once without overshoot or fading', (
    tester,
  ) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 220),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ChatModelPickerRouteTransition(
              animation: controller,
              reduceMotion: false,
              child: const SizedBox(
                key: ValueKey('transition-probe'),
                width: 280,
                height: 200,
              ),
            ),
          ),
        ),
      ),
    );

    final clip = find.byKey(
      const ValueKey('chat-model-picker-transition-clip'),
    );
    final pickerFade = find.descendant(
      of: find.byType(ChatModelPickerRouteTransition),
      matching: find.byType(FadeTransition),
    );
    expect(tester.getSize(clip).height, 0);
    expect(pickerFade, findsNothing);

    controller.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final openingHeight = tester.getSize(clip).height;
    expect(openingHeight, greaterThan(0));
    expect(openingHeight, lessThan(200));

    controller.value = 0.75;
    await tester.pump();
    final transforms = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byType(ChatModelPickerRouteTransition),
            matching: find.byType(Transform),
          ),
        )
        .toList(growable: false);
    expect(transforms, hasLength(3));
    expect(transforms.first.transform.storage[13], lessThanOrEqualTo(0));
    expect(transforms.last.transform.storage[0], lessThanOrEqualTo(1));

    controller.forward();
    await tester.pumpAndSettle();
    expect(tester.getSize(clip).height, 200);

    controller.reverse();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 135));
    expect(tester.getSize(clip).height, lessThan(1));
    expect(pickerFade, findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion shows the picker at full size immediately', (
    tester,
  ) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 220),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatModelPickerRouteTransition(
            animation: controller,
            reduceMotion: true,
            child: const SizedBox(
              key: ValueKey('reduced-motion-probe'),
              width: 280,
              height: 200,
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const ValueKey('reduced-motion-probe'))),
      const Size(280, 200),
    );
    expect(
      find.descendant(
        of: find.byType(ChatModelPickerRouteTransition),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
