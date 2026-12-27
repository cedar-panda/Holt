import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/chat_composer_draft_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'conversation and group drafts stay isolated and empty clears',
    () async {
      await ChatComposerDraftStore.save(
        ChatComposerDraftScope.conversation,
        'same-id',
        '單聊草稿',
      );
      await ChatComposerDraftStore.save(
        ChatComposerDraftScope.groupConversation,
        'same-id',
        '群聊草稿',
      );

      expect(
        await ChatComposerDraftStore.load(
          ChatComposerDraftScope.conversation,
          'same-id',
        ),
        '單聊草稿',
      );
      expect(
        await ChatComposerDraftStore.load(
          ChatComposerDraftScope.groupConversation,
          'same-id',
        ),
        '群聊草稿',
      );

      await ChatComposerDraftStore.save(
        ChatComposerDraftScope.conversation,
        'same-id',
        '',
      );
      expect(
        await ChatComposerDraftStore.has(
          ChatComposerDraftScope.conversation,
          'same-id',
        ),
        isFalse,
      );
    },
  );

  test('binding restores at the caret end and persists later edits', () async {
    await ChatComposerDraftStore.save(
      ChatComposerDraftScope.conversation,
      'conv-a',
      '打到一半',
    );
    final controller = TextEditingController();
    final binding = ChatComposerDraftBinding(
      scope: ChatComposerDraftScope.conversation,
      conversationId: 'conv-a',
      controller: controller,
    );

    await binding.restore();
    expect(controller.text, '打到一半');
    expect(controller.selection, const TextSelection.collapsed(offset: 4));

    controller.text = '打到一半，繼續';
    await Future<void>.delayed(Duration.zero);
    expect(
      await ChatComposerDraftStore.load(
        ChatComposerDraftScope.conversation,
        'conv-a',
      ),
      '打到一半，繼續',
    );

    binding.dispose();
    controller.dispose();
  });

  test('rapid writes keep the newest draft in memory and on disk', () async {
    final first = ChatComposerDraftStore.save(
      ChatComposerDraftScope.conversation,
      'conv-fast',
      '第一版',
    );
    final second = ChatComposerDraftStore.save(
      ChatComposerDraftScope.conversation,
      'conv-fast',
      '第二版',
    );

    expect(
      await ChatComposerDraftStore.load(
        ChatComposerDraftScope.conversation,
        'conv-fast',
      ),
      '第二版',
    );
    await Future.wait(<Future<void>>[first, second]);
    expect(
      await ChatComposerDraftStore.load(
        ChatComposerDraftScope.conversation,
        'conv-fast',
      ),
      '第二版',
    );
  });

  test('late restore never overwrites text typed after opening', () async {
    await ChatComposerDraftStore.save(
      ChatComposerDraftScope.conversation,
      'conv-b',
      '舊草稿',
    );
    final controller = TextEditingController();
    final binding = ChatComposerDraftBinding(
      scope: ChatComposerDraftScope.conversation,
      conversationId: 'conv-b',
      controller: controller,
    );

    controller.text = '剛剛新打的';
    await binding.restore();
    expect(controller.text, '剛剛新打的');

    binding.dispose();
    controller.dispose();
  });
}
