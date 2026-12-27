import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/widgets/chat_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  testWidgets('assistant reply details show its saved provider and model', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ChatBubble(
              text: '這是一則回覆',
              isUser: false,
              timestamp: DateTime(2026, 11, 22, 12),
              cacheHit: true,
              replyProvider: 'aihubmix',
              replyModel: 'claude-sonnet-5-5',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('bubble-cache-hit')), findsOneWidget);
    expect(find.byKey(const ValueKey('bubble-reply-info')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bubble-reply-info')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('reply-info-sheet')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reply-info-popover-barrier')),
      findsOneWidget,
    );
    expect(find.text('AIHubMix'), findsOneWidget);
    expect(find.text('claude-sonnet-5-5'), findsOneWidget);
    expect(find.text('回覆資訊'), findsNothing);
    expect(find.textContaining('切換模型'), findsNothing);

    // The barrier fills the viewport but sits behind the anchored reply card.
    // Tapping the finder's centre can therefore hit the card on compact test
    // screens. Use a known outside point to exercise dismiss-on-outside-tap.
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reply-info-sheet')), findsNothing);
  });

  testWidgets('long reply model wraps inside equal panel padding', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    const longModel =
        'provider-namespace/particularly-long-thinking-model-name-with-version';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatBubble(
            text: 'Long model reply',
            isUser: false,
            timestamp: DateTime(2026, 11, 27),
            replyProvider: 'openrouter',
            replyModel: longModel,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bubble-reply-info')));
    await tester.pumpAndSettle();

    final panelRect = tester.getRect(
      find.byKey(const ValueKey('reply-info-sheet')),
    );
    final panel = tester.widget<Container>(
      find.byKey(const ValueKey('reply-info-sheet')),
    );
    final modelRect = tester.getRect(
      find.byKey(const ValueKey('reply-info-model')),
    );
    expect(
      panel.padding,
      const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    );
    expect(panelRect.left + 20, lessThan(modelRect.left));
    expect(panelRect.right - modelRect.right, inInclusiveRange(20, 21));
    expect(modelRect.height, greaterThan(24));
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy Inkling metadata cannot display as DeepInfra', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatBubble(
            text: 'Inkling reply',
            isUser: false,
            timestamp: DateTime(2026, 11, 27),
            replyProvider: 'deepinfra',
            replyModel: 'tinker/inkling-high',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bubble-reply-info')));
    await tester.pumpAndSettle();

    expect(find.text('Thinking Machines'), findsOneWidget);
    expect(find.text('DeepInfra'), findsNothing);
    expect(find.text('tinker/inkling-high'), findsOneWidget);
  });

  testWidgets('reply info popover stays inside short landscape viewport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 280);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: ChatBubble(
              text: '橫屏底部回覆',
              isUser: false,
              timestamp: DateTime(2026, 11, 27),
              replyProvider: 'openrouter',
              replyModel: 'anthropic/claude-sonnet-4-5-20250929',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bubble-reply-info')));
    await tester.pumpAndSettle();

    final panelRect = tester.getRect(
      find.byKey(const ValueKey('reply-info-sheet')),
    );
    expect(panelRect.top, greaterThanOrEqualTo(12));
    expect(panelRect.bottom, lessThanOrEqualTo(268));
    expect(tester.takeException(), isNull);
  });
}
