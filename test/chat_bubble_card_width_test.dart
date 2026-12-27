import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/scratch_service.dart';
import 'package:project_yanci/services/transfer_service.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/chat_avatar.dart';
import 'package:project_yanci/widgets/chat_bubble.dart';
import 'package:project_yanci/widgets/scratch_card.dart';
import 'package:project_yanci/widgets/transfer_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
  });

  Future<void> pumpBubble(
    WidgetTester tester, {
    required bool isUser,
    String messageId = 'message-id',
    String? toolbarMessageId,
    TransferData? transferData,
    ScratchData? scratchData,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ChatBubble(
              text: '短',
              isUser: isUser,
              messageId: messageId,
              toolbarMessageId: toolbarMessageId,
              characterId: 'character-id',
              transferData: transferData,
              scratchData: scratchData,
              captureMode: true,
              showToolbar: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('transfer card does not stretch user or character text bubble', (
    tester,
  ) async {
    for (final isUser in <bool>[true, false]) {
      await pumpBubble(
        tester,
        isUser: isUser,
        transferData: TransferData(
          amount: 20,
          direction: isUser ? 'toChar' : 'toUser',
          status: 'accepted',
        ),
      );

      final bubbleWidth = tester
          .getSize(find.byKey(const ValueKey('chat-bubble-surface')))
          .width;
      final cardWidth = tester.getSize(find.byType(TransferMiniCard)).width;
      expect(bubbleWidth, lessThan(cardWidth));
    }
  });

  testWidgets('transfer card only renders on the side that initiated it', (
    tester,
  ) async {
    final toCharacter = TransferData(
      amount: 20,
      direction: 'toChar',
      status: 'pending',
    );
    await pumpBubble(tester, isUser: true, transferData: toCharacter);
    expect(find.byType(TransferMiniCard), findsOneWidget);
    await pumpBubble(tester, isUser: false, transferData: toCharacter);
    expect(find.byType(TransferMiniCard), findsNothing);

    final toUser = TransferData(
      amount: 20,
      direction: 'toUser',
      status: 'pending',
    );
    await pumpBubble(tester, isUser: false, transferData: toUser);
    expect(find.byType(TransferMiniCard), findsOneWidget);
    await pumpBubble(tester, isUser: true, transferData: toUser);
    expect(find.byType(TransferMiniCard), findsNothing);
  });

  testWidgets('model transfer visibly offers collection to the user', (
    tester,
  ) async {
    await pumpBubble(
      tester,
      isUser: false,
      transferData: const TransferData(
        amount: 20,
        direction: 'toUser',
        userPersonaId: 'persona-a',
      ),
    );

    expect(find.text('轉帳給你'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('transfer-accept-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('transfer-decline-button')),
      findsOneWidget,
    );
  });

  testWidgets('split reply collects transfer by its original message id', (
    tester,
  ) async {
    const transfer = TransferData(
      amount: 20,
      direction: 'toUser',
      userPersonaId: 'persona-a',
    );
    await ScratchService.setCoins('character-id', 100);
    await TransferService.saveData('original-message-id', transfer);

    await pumpBubble(
      tester,
      isUser: false,
      messageId: 'split-message-id',
      toolbarMessageId: 'original-message-id',
      transferData: transfer,
    );
    await tester.tap(find.byKey(const ValueKey('transfer-accept-button')));
    await tester.pumpAndSettle();

    expect(
      (await TransferService.getData('original-message-id'))?.status,
      'accepted',
    );
    expect(await ScratchService.getCoins('character-id'), 80);
    expect(await ScratchService.getUserCoins('persona-a'), 1020);
  });

  testWidgets('scratch card does not stretch user or character text bubble', (
    tester,
  ) async {
    for (final isUser in <bool>[true, false]) {
      await pumpBubble(
        tester,
        isUser: isUser,
        scratchData: ScratchData(
          cost: 20,
          who: isUser ? 'user' : 'char',
          prizes: const [ScratchResult(label: '20 貝', coins: 20)],
          scratched: true,
        ),
      );

      final bubbleWidth = tester
          .getSize(find.byKey(const ValueKey('chat-bubble-surface')))
          .width;
      final cardWidth = tester.getSize(find.byType(ScratchMiniCard)).width;
      expect(bubbleWidth, lessThan(cardWidth));
    }
  });

  testWidgets('AI flat text starts below its avatar at the left edge', (
    tester,
  ) async {
    final previousFlatMode = YanciTheme.aiBubbleFlat;
    YanciTheme.aiBubbleFlat = true;
    addTearDown(() => YanciTheme.aiBubbleFlat = previousFlatMode);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ChatBubble(
            text: '這是一段有頭像的平鋪文字，應從頭像下方靠左開始。',
            isUser: false,
            showAvatar: true,
            captureMode: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final avatar = tester.getRect(find.byType(ChatAvatar));
    final surface = tester.getRect(
      find.byKey(const ValueKey('chat-bubble-surface')),
    );
    expect(surface.top, greaterThan(avatar.bottom));
    expect((surface.left - avatar.left).abs(), lessThanOrEqualTo(3));
    expect(tester.takeException(), isNull);
  });
}
