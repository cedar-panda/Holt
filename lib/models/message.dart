import 'dart:convert';

import 'email_draft.dart';
import 'context_mode.dart';
import 'guide_persona_draft.dart';
import 'message_extras.dart';
import 'web_search_trace.dart';
import '../services/conversation_time_context.dart';
import '../services/locale_strings.dart';

/// 訊息資料模型（帶角色綁定）
class Message {
  static const String rpChapterContinuationPrefix =
      '[holt:continue_rp_chapter]';
  static const String _rpChapterContinuationSourcePrefix =
      '[holt:continue_rp_source:';
  static const String _rpChapterContinuationAnchorPrefix =
      '[holt:continue_rp_anchor:';
  static const String _continuationStartModePrefix =
      '[holt:continuation_start:';

  /// 「繼續在這聊」：同一窗口內翻開新的一輪。這則隱藏標記是上下文錨點，
  /// 畫面上顯示為分隔線，送進 prompt 時是空字串（前情走重新釘住的靜態摘要
  /// 與錨點前最後兩個完整回合）。
  static const String windowContinueMarker = '[holt:continue_here]';

  final int? id;
  final String conversationId;
  final String characterId;
  final String? userPersonaId;
  final String userPersonaSnapshot;
  final String text;
  final bool isUser;
  final String? imagePath;

  /// All images attached to this message. [imagePath] remains the first-image
  /// compatibility field for older callers and database rows.
  final List<String> imagePaths;

  /// Stable, index-aligned visual descriptions used after image bytes leave
  /// the live request. Empty entries mean that no description was available.
  final List<String> imageDescriptions;

  /// Once a message has entered provider history, its serialized image
  /// context must never change or rolling prompt-cache prefixes would shift.
  final bool imageDescriptionLocked;
  final bool splitMode;
  final bool cacheHit;
  final String replyProvider;
  final String replyModel;
  final String status;
  final int revision;

  static const String statusComplete = '';
  static const String statusIncomplete = 'incomplete';

  bool get isIncomplete => status == statusIncomplete;
  bool get isRpChapterContinuation =>
      isUser && text.trimLeft().startsWith(rpChapterContinuationPrefix);

  /// Persists which window an RP continuation came from without adding a
  /// schema column. The marker lives only in the hidden continuation action
  /// and is removed before provider history is assembled.
  static String rpChapterContinuationSourceMarker(String conversationId) =>
      '$_rpChapterContinuationSourcePrefix'
      '${Uri.encodeComponent(conversationId)}]';

  static String rpChapterContinuationAnchorMarker(int messageId) =>
      '$_rpChapterContinuationAnchorPrefix$messageId]';

  static String continuationStartModeMarker(String mode) =>
      '$_continuationStartModePrefix${Uri.encodeComponent(mode)}]';

  String? get rpChapterContinuationSourceId {
    if (!isRpChapterContinuation) return null;
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith(_rpChapterContinuationSourcePrefix) ||
          !line.endsWith(']')) {
        continue;
      }
      final encoded = line.substring(
        _rpChapterContinuationSourcePrefix.length,
        line.length - 1,
      );
      if (encoded.isEmpty) return null;
      try {
        final decoded = Uri.decodeComponent(encoded).trim();
        return decoded.isEmpty ? null : decoded;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  int? get rpChapterContinuationAnchorMessageId {
    if (!isRpChapterContinuation) return null;
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith(_rpChapterContinuationAnchorPrefix) ||
          !line.endsWith(']')) {
        continue;
      }
      return int.tryParse(
        line.substring(
          _rpChapterContinuationAnchorPrefix.length,
          line.length - 1,
        ),
      );
    }
    return null;
  }

  String? get continuationStartMode {
    if (!isRpChapterContinuation) return null;
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith(_continuationStartModePrefix) ||
          !line.endsWith(']')) {
        continue;
      }
      final encoded = line.substring(
        _continuationStartModePrefix.length,
        line.length - 1,
      );
      if (encoded.isEmpty) return null;
      try {
        final decoded = Uri.decodeComponent(encoded).trim();
        return decoded.isEmpty ? null : decoded;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// 使用者貼了角色的氣泡：給模型看的隱藏訊息。
  bool get isStampEvent =>
      isUser && text.startsWith(MessageStamp.userEventPrefix);

  bool get isUserFirstContinuation => continuationStartMode == 'user';

  bool get isWindowContinueMarker =>
      isUser && text.trim() == windowContinueMarker;

  String get promptVisibleText {
    if (isWindowContinueMarker) return '';
    if (!isRpChapterContinuation) return '${quote?.promptPrefix ?? ''}$text';
    return text
        .split('\n')
        .where(
          (rawLine) =>
              !rawLine.trim().startsWith(_rpChapterContinuationSourcePrefix) &&
              !rawLine.trim().startsWith(_rpChapterContinuationAnchorPrefix) &&
              !rawLine.trim().startsWith(_continuationStartModePrefix),
        )
        .join('\n')
        .trim();
  }

  /// Immutable provider-facing replacement for historical image bytes.
  ///
  /// This format is deliberately locale-independent. Changing it when the UI
  /// language changes would mutate an existing provider cache prefix.
  String get promptTextWithImageContext => composePromptTextWithImageContext(
    visibleText: promptVisibleText,
    imagePaths: imagePaths,
    imageDescriptions: imageDescriptions,
  );

  static String composePromptTextWithImageContext({
    required String visibleText,
    required List<String> imagePaths,
    required List<String> imageDescriptions,
  }) {
    if (imagePaths.isEmpty) return visibleText;
    final count = imagePaths.length;
    final described = <String>[];
    for (var index = 0; index < imageDescriptions.length; index++) {
      final description = imageDescriptions[index].trim();
      if (description.isEmpty) continue;
      described.add(
        L.pick(
          en: 'Image ${index + 1}: $description',
          zhTW: '圖${index + 1}：$description',
          zhCN: '图${index + 1}：$description',
        ),
      );
    }
    final header = L.pick(
      en: '$count ${count == 1 ? 'image was' : 'images were'} sent here',
      zhTW: '這裡曾發送$count張圖片',
      zhCN: '这里曾发送$count张图片',
    );
    if (described.isEmpty) {
      return '（$header${visibleText.isNotEmpty ? '：$visibleText' : ''}）';
    }
    final parts = <String>[header, ...described];
    if (visibleText.isNotEmpty) {
      parts.add(
        L.pick(
          en: 'Caption: $visibleText',
          zhTW: '附文：$visibleText',
          zhCN: '附文：$visibleText',
        ),
      );
    }
    return '（${parts.join('｜')}）';
  }

  /// Provider-facing history is intentionally limited to role and visible
  /// message text. UI metadata such as web-search traces never enters prompts.
  ///
  /// [withSentTime]：user 的訊息前面加發送時間，模型才知道「我去洗澡」是多久
  /// 以前說的。只加 user 的，角色自己的不加，免得它學著在回覆裡寫時間。
  /// 時間取自 [createdAt]，同一則每輪送出去都一樣，不會動到快取前綴。
  Map<String, String> toPromptHistoryEntry({
    bool includeUserPersonaIdentity = false,
    bool includeImageContext = true,
    bool withSentTime = false,
  }) {
    var content = includeImageContext
        ? promptTextWithImageContext
        : promptVisibleText;
    if (includeUserPersonaIdentity && isUser) {
      content = _personaLabeledContent(content);
    }
    if (withSentTime && isUser && content.isNotEmpty) {
      content =
          '[${ConversationTimeContext.sentTimeLabel(createdAt)}] $content';
    }
    return <String, String>{
      'role': isUser ? 'user' : 'assistant',
      'content': content,
    };
  }

  String _personaLabeledContent(String content) {
    final id = userPersonaId?.trim() ?? '';
    if (id.isEmpty) return content;
    var name = '';
    if (userPersonaSnapshot.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(userPersonaSnapshot);
        if (decoded is Map) {
          name = decoded['display_name']?.toString().trim() ?? '';
        }
      } catch (_) {}
    }
    final label = name.isEmpty ? id : name;
    return '【User Persona：$label】\n$content';
  }

  /// 記憶過程日誌（本輪注入/寫入/刪除/合併的可視記錄）
  final String memoryLog;
  final WebSearchDisplayTrace? webSearchTrace;
  final EmailDraft? emailDraft;
  final PersonaCardState? personaCard;
  final MessageQuote? quote;
  final List<MessageStamp> stamps;
  final DateTime createdAt;

  Message({
    this.id,
    required this.conversationId,
    this.characterId = 'default',
    this.userPersonaId,
    this.userPersonaSnapshot = '',
    required this.text,
    required this.isUser,
    String? imagePath,
    List<String>? imagePaths,
    List<String>? imageDescriptions,
    this.imageDescriptionLocked = false,
    this.splitMode = false,
    this.cacheHit = false,
    this.replyProvider = '',
    this.replyModel = '',
    this.status = statusComplete,
    this.revision = 1,
    this.memoryLog = '',
    this.webSearchTrace,
    this.emailDraft,
    this.personaCard,
    this.quote,
    this.stamps = const <MessageStamp>[],
    DateTime? createdAt,
  }) : imagePath = _firstImagePath(imagePaths, imagePath),
       imagePaths = _normalizeImagePaths(imagePaths, imagePath),
       imageDescriptions = _normalizeImageDescriptions(
         imageDescriptions,
         _normalizeImagePaths(imagePaths, imagePath).length,
       ),
       createdAt = createdAt ?? DateTime.now();

  static String? _firstImagePath(List<String>? paths, String? legacyPath) {
    final normalized = _normalizeImagePaths(paths, legacyPath);
    return normalized.isEmpty ? null : normalized.first;
  }

  static List<String> _normalizeImagePaths(
    List<String>? paths,
    String? legacyPath,
  ) {
    final values = <String>[];
    for (final path in paths ?? const <String>[]) {
      final trimmed = path.trim();
      if (trimmed.isNotEmpty && !values.contains(trimmed)) values.add(trimmed);
    }
    if (values.isEmpty && legacyPath != null && legacyPath.trim().isNotEmpty) {
      values.add(legacyPath.trim());
    }
    return List<String>.unmodifiable(values);
  }

  static List<String> _normalizeImageDescriptions(
    List<String>? descriptions,
    int imageCount,
  ) {
    if (imageCount <= 0) return const <String>[];
    final values = List<String>.filled(imageCount, '');
    final source = descriptions ?? const <String>[];
    for (var index = 0; index < imageCount && index < source.length; index++) {
      values[index] = source[index].trim();
    }
    return List<String>.unmodifiable(values);
  }

  Message withStamps(List<MessageStamp> stamps) =>
      Message.fromMap(<String, dynamic>{
        ...toMap(),
        'stamps_json': MessageStamp.encodeAll(stamps),
      });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'conversation_id': conversationId,
      'character_id': characterId,
      'user_persona_id': userPersonaId,
      'user_persona_snapshot': userPersonaSnapshot,
      'text': text,
      'is_user': isUser ? 1 : 0,
      'image_path': imagePath,
      'image_paths_json': jsonEncode(imagePaths),
      'image_descriptions_json': jsonEncode(imageDescriptions),
      'image_description_locked': imageDescriptionLocked ? 1 : 0,
      'split_mode': splitMode ? 1 : 0,
      'cache_hit': cacheHit ? 1 : 0,
      'reply_provider': replyProvider,
      'reply_model': replyModel,
      'status': status,
      'revision': revision,
      'memory_log': memoryLog,
      'web_search_trace_json': webSearchTrace?.encode() ?? '',
      'email_draft_json': emailDraft?.encode() ?? '',
      'persona_card_json': personaCard?.encode() ?? '',
      'quote_json': quote?.encode() ?? '',
      'stamps_json': MessageStamp.encodeAll(stamps),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory Message.fromMap(Map<String, dynamic> map) {
    final rawPaths = map['image_paths_json'];
    final decodedPaths = <String>[];
    if (rawPaths is String && rawPaths.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPaths);
        if (decoded is List) {
          decodedPaths.addAll(
            decoded.whereType<String>().where((path) => path.trim().isNotEmpty),
          );
        }
      } catch (_) {
        // A legacy or damaged row still falls back to image_path below.
      }
    }
    final decodedDescriptions = <String>[];
    final rawDescriptions = map['image_descriptions_json'];
    if (rawDescriptions is String && rawDescriptions.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawDescriptions);
        if (decoded is List) {
          decodedDescriptions.addAll(
            decoded.map((value) => value is String ? value : ''),
          );
        }
      } catch (_) {
        // Damaged optional metadata falls back to stable image placeholders.
      }
    }
    return Message(
      id: map['id'] as int?,
      conversationId: map['conversation_id'] as String,
      characterId: map['character_id'] as String? ?? 'default',
      userPersonaId: _nullableId(map['user_persona_id']),
      userPersonaSnapshot: map['user_persona_snapshot'] as String? ?? '',
      text: map['text'] as String,
      isUser: (map['is_user'] as int) == 1,
      imagePath: map['image_path'] as String?,
      imagePaths: decodedPaths,
      imageDescriptions: decodedDescriptions,
      imageDescriptionLocked:
          (map['image_description_locked'] as int? ?? 0) == 1,
      splitMode: (map['split_mode'] as int? ?? 0) == 1,
      cacheHit: (map['cache_hit'] as int? ?? 0) == 1,
      replyProvider: map['reply_provider'] as String? ?? '',
      replyModel: map['reply_model'] as String? ?? '',
      status: map['status'] as String? ?? statusComplete,
      revision: map['revision'] as int? ?? 1,
      memoryLog: map['memory_log'] as String? ?? '',
      webSearchTrace: WebSearchDisplayTrace.decode(
        map['web_search_trace_json'] as String?,
      ),
      emailDraft: EmailDraft.decode(map['email_draft_json'] as String?),
      personaCard: PersonaCardState.decode(map['persona_card_json'] as String?),
      quote: MessageQuote.decode(map['quote_json'] as String?),
      stamps: MessageStamp.decodeAll(map['stamps_json'] as String?),
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }

  static String? _nullableId(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    return value.isEmpty ? null : value;
  }
}

/// 對話資料模型（帶角色綁定）
class Conversation {
  final String id;
  final String characterId;
  final ContextMode contextMode;
  final String continuityId;
  final String? userPersonaId;
  final String userPersonaSnapshot;
  final String? worldbookSetId;
  final String windowSummaryId;
  final String? title;
  final bool isStarred;
  final DateTime createdAt;
  final DateTime updatedAt;

  Conversation({
    required this.id,
    this.characterId = 'default',
    this.contextMode = ContextMode.daily,
    this.continuityId = 'main',
    this.userPersonaId,
    this.userPersonaSnapshot = '',
    this.worldbookSetId,
    this.windowSummaryId = '',
    this.title,
    this.isStarred = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'character_id': characterId,
      'context_mode': contextMode.storageValue,
      'continuity_id': continuityId,
      'user_persona_id': userPersonaId,
      'user_persona_snapshot': userPersonaSnapshot,
      'worldbook_set_id': worldbookSetId,
      'window_summary_id': windowSummaryId,
      'title': title,
      'is_starred': isStarred ? 1 : 0,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory Conversation.fromMap(Map<String, dynamic> map) {
    return Conversation(
      id: map['id'] as String,
      characterId: map['character_id'] as String? ?? 'default',
      contextMode: ContextMode.fromStorage(map['context_mode']),
      continuityId: map['continuity_id'] as String,
      userPersonaId: _nullableId(map['user_persona_id']),
      userPersonaSnapshot: map['user_persona_snapshot'] as String? ?? '',
      worldbookSetId: _nullableId(map['worldbook_set_id']),
      windowSummaryId: map['window_summary_id'] as String? ?? '',
      title: map['title'] as String?,
      isStarred: (map['is_starred'] as int? ?? 0) == 1,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
    );
  }

  static String? _nullableId(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    return value.isEmpty ? null : value;
  }
}

class RpChapterContinuationSource {
  const RpChapterContinuationSource({
    required this.conversation,
    required this.lastMessageAt,
    required this.messages,
    required this.summaries,
  });

  final Conversation conversation;
  final DateTime lastMessageAt;
  final List<Message> messages;
  final List<String> summaries;
}
