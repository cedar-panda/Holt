import 'context_mode.dart';
import 'message.dart';

/// Immutable identity for one chat window.
///
/// A chat window belongs to the character stored on its conversation. Global
/// UI selection is deliberately not accepted here, because it can change while
/// an older conversation is being opened.
class ChatSessionIdentity {
  final String conversationId;
  final String characterId;
  final ContextMode contextMode;
  final String continuityId;
  final String? userPersonaId;
  final String? worldbookSetId;

  const ChatSessionIdentity._({
    required this.conversationId,
    required this.characterId,
    required this.contextMode,
    required this.continuityId,
    required this.userPersonaId,
    required this.worldbookSetId,
  });

  ChatSessionIdentity withUserPersonaId(String? personaId) =>
      ChatSessionIdentity._(
        conversationId: conversationId,
        characterId: characterId,
        contextMode: contextMode,
        continuityId: continuityId,
        userPersonaId: personaId?.trim().isEmpty == true
            ? null
            : personaId?.trim(),
        worldbookSetId: worldbookSetId,
      );

  /// 為多模型群聊中的單一角色建立獨立的 Prompt Cache 軌道身分。
  factory ChatSessionIdentity.forGroupMemberLane({
    required String conversationId,
    required String groupId,
    required String characterId,
    String? userPersonaId,
  }) {
    final normalizedConv = conversationId.trim();
    final normalizedGroup = groupId.trim();
    final normalizedChar = characterId.trim();
    return ChatSessionIdentity._(
      conversationId: '$normalizedConv::lane::$normalizedChar',
      characterId: normalizedChar,
      contextMode: ContextMode.daily,
      continuityId: 'group:$normalizedGroup',
      userPersonaId: userPersonaId?.trim().isEmpty == true
          ? null
          : userPersonaId?.trim(),
      worldbookSetId: null,
    );
  }

  factory ChatSessionIdentity.fromConversation({
    required String expectedConversationId,
    required Conversation? conversation,
  }) {
    if (conversation == null) {
      throw StateError('Conversation $expectedConversationId does not exist');
    }
    if (conversation.id != expectedConversationId) {
      throw StateError(
        'Loaded conversation ${conversation.id} does not match '
        '$expectedConversationId',
      );
    }
    if (conversation.characterId.trim().isEmpty) {
      throw StateError(
        'Conversation $expectedConversationId has no character binding',
      );
    }
    if (conversation.continuityId.trim().isEmpty) {
      throw StateError(
        'Conversation $expectedConversationId has no continuity binding',
      );
    }

    return ChatSessionIdentity._(
      conversationId: conversation.id,
      characterId: conversation.characterId,
      contextMode: conversation.contextMode,
      continuityId: conversation.continuityId,
      userPersonaId: conversation.userPersonaId,
      worldbookSetId: conversation.worldbookSetId,
    );
  }

  /// Metadata persisted beside a cached prompt. Empty optional ids are
  /// canonicalized so null and an empty legacy preference cannot diverge.
  Map<String, String> get cacheMetadata => <String, String>{
    'conversation_id': conversationId,
    'character_id': characterId,
    'context_mode': contextMode.storageValue,
    'continuity_id': continuityId,
    'user_persona_id': userPersonaId ?? '',
    'worldbook_set_id': worldbookSetId ?? '',
  };

  bool matchesCacheMetadata(Map<String, String?> metadata) {
    final expected = cacheMetadata;
    return expected.entries.every(
      (entry) => (metadata[entry.key] ?? '') == entry.value,
    );
  }

  String get cacheNamespace => <String>[
    conversationId,
    characterId,
    contextMode.storageValue,
    continuityId,
    userPersonaId ?? '',
    worldbookSetId ?? '',
  ].join('\u0000');
}
