import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/chat_session_identity.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/api_adapter.dart';

void main() {
  test('StructuredPrompt carries its own immutable cache session identity', () {
    final rp = _identity(ContextMode.rp);
    CacheSession.conversationId = 'unrelated-global-session';

    final prompt = StructuredPrompt(sessionIdentity: rp, staticPart: 'static');

    expect(prompt.cacheSessionId, 'same-conversation');
    expect(prompt.cacheContextMode, 'rp');
    expect(prompt.copyWith(liveStatePart: 'live').sessionIdentity, same(rp));
  });

  test('cache-hit state cannot cross a mismatched context namespace', () {
    final rp = _identity(ContextMode.rp);
    final daily = _identity(ContextMode.daily);

    CacheSession.bind(rp);
    CacheSession.markCacheHit(rp.conversationId);
    expect(CacheSession.hasCacheHitForCurrentConversation, isTrue);

    CacheSession.bind(daily);
    expect(CacheSession.hasCacheHitForCurrentConversation, isFalse);
  });

  test('fresh generation resets hit accounting without changing identity', () {
    final daily = _identity(ContextMode.daily);
    CacheSession.bind(daily);
    CacheSession.markCacheHit(daily.conversationId);
    final namespaceBefore = CacheSession.namespace;

    CacheSession.beginFreshGeneration(daily);

    expect(CacheSession.namespace, namespaceBefore);
    expect(CacheSession.conversationId, daily.conversationId);
    expect(CacheSession.contextMode, daily.contextMode.storageValue);
    expect(CacheSession.hasCacheHitForCurrentConversation, isFalse);
  });

  test('switching user persona creates a distinct cache namespace', () {
    final base = _identity(ContextMode.daily);
    final personaA = base.withUserPersonaId('persona-a');
    final personaB = base.withUserPersonaId('persona-b');

    expect(personaA.cacheNamespace, isNot(personaB.cacheNamespace));
    expect(personaA.conversationId, personaB.conversationId);
  });

  test('mixed-persona history identifies each user speaker', () {
    final message = Message(
      conversationId: 'conversation-a',
      characterId: 'character-a',
      text: '今晚吃什麼？',
      isUser: true,
      userPersonaId: 'persona-a',
      userPersonaSnapshot: '{"id":"persona-a","display_name":"小禾"}',
    );

    expect(
      message.toPromptHistoryEntry(includeUserPersonaIdentity: true)['content'],
      '【User Persona：小禾】\n今晚吃什麼？',
    );
    expect(
      message.toPromptHistoryEntry()['content'],
      '今晚吃什麼？',
      reason: 'single-persona windows keep the existing prompt shape',
    );
  });
}

ChatSessionIdentity _identity(ContextMode mode) {
  final conversation = Conversation(
    id: 'same-conversation',
    characterId: 'character-a',
    contextMode: mode,
  );
  return ChatSessionIdentity.fromConversation(
    expectedConversationId: conversation.id,
    conversation: conversation,
  );
}
