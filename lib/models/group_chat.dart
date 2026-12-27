import 'dart:convert';

import 'context_mode.dart';

/// 群聊內單一成員對「1v1 單聊記憶」的調用權限（由用戶在群內逐一調控）：
/// - [isolated]：選項 1 — 完全隔離，群聊內不調用任何 1v1 記憶；
/// - [discreet]：選項 2 — 默契保密（預設），僅本人腦內小額知情、看場合不亂爆料；
/// - [full]：選項 3 — 完全調用，可在群聊中自然提起或主動 cue 1v1 記憶。
enum SoloMemoryAccessMode {
  isolated('isolated'),
  discreet('discreet'),
  full('full');

  const SoloMemoryAccessMode(this.storageValue);

  final String storageValue;

  static SoloMemoryAccessMode fromStorage(Object? raw) {
    return switch (raw?.toString().trim().toLowerCase()) {
      'isolated' => SoloMemoryAccessMode.isolated,
      'full' => SoloMemoryAccessMode.full,
      _ => SoloMemoryAccessMode.discreet,
    };
  }
}

/// 群聊成員的健談度（只影響群聊）：
/// - 沒人被 @ 時，要不要主動插話（[autoJoinChance]）；
/// - 只被提到名字、沒被 @ 時，要不要接（[mentionJoinChance]）。
/// 明確 `@名字` 一律會接，不看健談度。
enum GroupTalkativeness {
  quiet('quiet', autoJoinChance: 0.15, mentionJoinChance: 0.4),
  normal('normal', autoJoinChance: 0.5, mentionJoinChance: 0.75),
  chatty('chatty', autoJoinChance: 0.85, mentionJoinChance: 1);

  const GroupTalkativeness(
    this.storageValue, {
    required this.autoJoinChance,
    required this.mentionJoinChance,
  });

  final String storageValue;
  final double autoJoinChance;
  final double mentionJoinChance;

  static GroupTalkativeness fromStorage(Object? raw) {
    return switch (raw?.toString().trim().toLowerCase()) {
      'quiet' => GroupTalkativeness.quiet,
      'chatty' => GroupTalkativeness.chatty,
      _ => GroupTalkativeness.normal,
    };
  }
}

/// 群聊成員送歷史的方式：
/// - [auto]：模型支援 prompt cache 就走 [cache]，否則走 [window]；
/// - [cache]：保留長歷史、按固定段落截斷，讓前綴穩定命中；
/// - [window]：只送最近一段（滑動），給沒有 cache 的模型省 token。
enum GroupContextMode {
  auto('auto'),
  cache('cache'),
  window('window');

  const GroupContextMode(this.storageValue);

  final String storageValue;

  static GroupContextMode fromStorage(Object? raw) {
    return switch (raw?.toString().trim().toLowerCase()) {
      'cache' => GroupContextMode.cache,
      'window' => GroupContextMode.window,
      _ => GroupContextMode.auto,
    };
  }
}

/// 群聊成員配置（每名角色可獨立綁定模型來源、模型 ID、群內專屬名字與 1v1 記憶權限）。
class GroupChatMember {
  const GroupChatMember({
    required this.groupId,
    required this.characterId,
    this.provider = '',
    this.model = '',
    this.groupNickname = '',
    this.soloMemoryMode = SoloMemoryAccessMode.discreet,
    this.talkativeness = GroupTalkativeness.normal,
    this.contextMode = GroupContextMode.auto,
    this.useGroupWorldbook = false,
    this.sortOrder = 0,
  });

  final String groupId;
  final String characterId;
  final String provider;
  final String model;
  final String groupNickname;
  final SoloMemoryAccessMode soloMemoryMode;
  final GroupTalkativeness talkativeness;
  final GroupContextMode contextMode;

  /// RP 群聊裡這位成員不跟窗口共用的那本，改讀群世界書（原本那本保留）。
  final bool useGroupWorldbook;
  final int sortOrder;

  GroupChatMember copyWith({
    String? groupId,
    String? characterId,
    String? provider,
    String? model,
    String? groupNickname,
    SoloMemoryAccessMode? soloMemoryMode,
    GroupTalkativeness? talkativeness,
    GroupContextMode? contextMode,
    bool? useGroupWorldbook,
    int? sortOrder,
  }) {
    return GroupChatMember(
      groupId: groupId ?? this.groupId,
      characterId: characterId ?? this.characterId,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      groupNickname: groupNickname ?? this.groupNickname,
      soloMemoryMode: soloMemoryMode ?? this.soloMemoryMode,
      talkativeness: talkativeness ?? this.talkativeness,
      contextMode: contextMode ?? this.contextMode,
      useGroupWorldbook: useGroupWorldbook ?? this.useGroupWorldbook,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'group_id': groupId,
    'character_id': characterId,
    'provider': provider,
    'model': model,
    'group_nickname': groupNickname,
    'solo_memory_mode': soloMemoryMode.storageValue,
    'talkativeness': talkativeness.storageValue,
    'context_mode': contextMode.storageValue,
    'use_group_worldbook': useGroupWorldbook ? 1 : 0,
    'sort_order': sortOrder,
  };

  factory GroupChatMember.fromMap(Map<String, dynamic> map) {
    return GroupChatMember(
      groupId: map['group_id']?.toString() ?? '',
      characterId: map['character_id']?.toString() ?? '',
      provider: map['provider']?.toString() ?? '',
      model: map['model']?.toString() ?? '',
      groupNickname: map['group_nickname']?.toString() ?? '',
      soloMemoryMode: SoloMemoryAccessMode.fromStorage(map['solo_memory_mode']),
      talkativeness: GroupTalkativeness.fromStorage(map['talkativeness']),
      contextMode: GroupContextMode.fromStorage(map['context_mode']),
      useGroupWorldbook: (map['use_group_worldbook'] as num?)?.toInt() == 1,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 多模型群聊實體（2～5 名 AI 角色）。
class GroupChat {
  static const int minMembers = 2;
  static const int maxMembers = 5;

  const GroupChat({
    required this.id,
    required this.name,
    this.topic = '',
    this.maxAutoResponders = 2,
    this.sharedCacheLane = false,
    this.chatMode = ContextMode.daily,
    this.showModelBadge = true,
    this.summaryInterval = 0,
    this.userNickname = '',
    this.allowCharUserNick = true,
    required this.createdAt,
    required this.updatedAt,
    this.members = const <GroupChatMember>[],
  });

  /// 群世界書借用 RP 世界書的表與頁面，用這個假角色 ID 當擁有者。
  static String worldbookOwnerIdFor(String groupId) => 'group:$groupId';
  static const String worldbookContinuityId = 'main';

  String get worldbookOwnerId => worldbookOwnerIdFor(id);

  final String id;
  final String name;
  final String topic;
  final int maxAutoResponders;

  /// 同來源、同模型且走緩存的成員合用一條快取通道（見 GroupChatEngine.sharedLaneKeyFor）。
  final bool sharedCacheLane;

  /// 新窗口用的模式；已開的窗口各自記在 [GroupConversation.chatMode]。
  final ContextMode chatMode;

  /// 發言人名字旁要不要帶模型型號；關掉畫面更乾淨。
  final bool showModelBadge;

  /// 群摘要每幾條寫一次；0 跟著側邊欄的全域設定。群摘要面板裡改了就用這個，所有窗口一起。
  final int summaryInterval;

  /// user 在這個群的群暱稱；空字串用 persona 名字。
  final String userNickname;

  /// 角色能不能用 `<group_user_nick>` 改 user 的群暱稱。
  final bool allowCharUserNick;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<GroupChatMember> members;

  GroupChatMember? memberFor(String characterId) {
    for (final m in members) {
      if (m.characterId == characterId) return m;
    }
    return null;
  }

  GroupChat copyWith({
    String? name,
    String? topic,
    int? maxAutoResponders,
    bool? sharedCacheLane,
    ContextMode? chatMode,
    bool? showModelBadge,
    int? summaryInterval,
    String? userNickname,
    bool? allowCharUserNick,
    DateTime? updatedAt,
    List<GroupChatMember>? members,
  }) {
    return GroupChat(
      id: id,
      name: name ?? this.name,
      topic: topic ?? this.topic,
      maxAutoResponders: maxAutoResponders ?? this.maxAutoResponders,
      sharedCacheLane: sharedCacheLane ?? this.sharedCacheLane,
      chatMode: chatMode ?? this.chatMode,
      showModelBadge: showModelBadge ?? this.showModelBadge,
      summaryInterval: summaryInterval ?? this.summaryInterval,
      userNickname: userNickname ?? this.userNickname,
      allowCharUserNick: allowCharUserNick ?? this.allowCharUserNick,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      members: members ?? this.members,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'name': name,
    'topic': topic,
    'max_auto_responders': maxAutoResponders,
    'shared_cache_lane': sharedCacheLane ? 1 : 0,
    'chat_mode': chatMode.storageValue,
    'show_model_badge': showModelBadge ? 1 : 0,
    'summary_interval': summaryInterval,
    'user_nickname': userNickname,
    'allow_char_user_nick': allowCharUserNick ? 1 : 0,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory GroupChat.fromMap(
    Map<String, dynamic> map, {
    List<GroupChatMember> members = const <GroupChatMember>[],
  }) {
    final created =
        DateTime.tryParse(map['created_at']?.toString() ?? '') ??
        DateTime.now();
    final updated =
        DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? created;
    return GroupChat(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      topic: map['topic']?.toString() ?? '',
      maxAutoResponders: ((map['max_auto_responders'] as num?)?.toInt() ?? 2)
          .clamp(1, maxMembers),
      sharedCacheLane: (map['shared_cache_lane'] as num?)?.toInt() == 1,
      chatMode: groupChatModeFromStorage(map['chat_mode']),
      showModelBadge: (map['show_model_badge'] as num?)?.toInt() != 0,
      summaryInterval: (map['summary_interval'] as num?)?.toInt() ?? 0,
      userNickname: map['user_nickname']?.toString() ?? '',
      allowCharUserNick: (map['allow_char_user_nick'] as num?)?.toInt() != 0,
      createdAt: created,
      updatedAt: updated,
      members: members,
    );
  }
}

/// 群聊的日常／RP 跟單人一樣兩種；舊資料或壞值一律當日常。
ContextMode groupChatModeFromStorage(Object? raw) =>
    raw?.toString().trim() == ContextMode.rp.storageValue
    ? ContextMode.rp
    : ContextMode.daily;

/// 角色 ID 清單存成 `,a,b,`：前後都有逗號，`LIKE '%,id,%'` 才不會誤中前綴。
String encodeGroupIdList(Iterable<String> ids) {
  final cleaned = <String>{
    for (final id in ids)
      if (id.trim().isNotEmpty) id.trim(),
  };
  return cleaned.isEmpty ? '' : ',${cleaned.join(',')},';
}

List<String> decodeGroupIdList(Object? raw) => <String>[
  for (final part in (raw?.toString() ?? '').split(','))
    if (part.trim().isNotEmpty) part.trim(),
];

/// 群聊對話窗口（開窗時凍結初始群名與成員設定快照以保護各模型的 Prompt Cache）。
class GroupConversation {
  const GroupConversation({
    required this.id,
    required this.groupId,
    this.title = '',
    this.userPersonaId = 'default',
    this.userPersonaSnapshot = '',
    this.pinnedGroupName = '',
    this.pinnedMemberProfilesJson = '',
    this.isStarred = false,
    this.chatMode = ContextMode.daily,
    this.worldbookOwnerId = '',
    this.anchorMessageId = 0,
    this.continuedFrom = '',
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String groupId;
  final String title;

  /// 「從這裡接續」插下的錨點（group_messages.id）：錨點前的訊息只看得到、不再進上下文，
  /// 由摘要接住。0 是沒接續過。
  final int anchorMessageId;

  /// 開窗時接續的另一個窗口 ID；那個窗口的最後兩段摘要＋最後幾條會帶進來。
  final String continuedFrom;
  final bool isStarred;

  /// 窗口開出來就定了；群改模式會另開新窗口，舊窗口照舊。
  final ContextMode chatMode;

  /// RP 窗口共用哪一本世界書：成員角色 ID、群世界書擁有者 ID，或空字串（不用）。
  final String worldbookOwnerId;
  final String userPersonaId;
  final String userPersonaSnapshot;
  final String pinnedGroupName;
  final String pinnedMemberProfilesJson;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, dynamic> decodePinnedMemberProfiles() {
    if (pinnedMemberProfilesJson.trim().isEmpty) {
      return const <String, dynamic>{};
    }
    try {
      final decoded = jsonDecode(pinnedMemberProfilesJson);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return const <String, dynamic>{};
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'group_id': groupId,
    'title': title,
    'user_persona_id': userPersonaId,
    'user_persona_snapshot': userPersonaSnapshot,
    'pinned_group_name': pinnedGroupName,
    'pinned_member_profiles_json': pinnedMemberProfilesJson,
    'is_starred': isStarred ? 1 : 0,
    'chat_mode': chatMode.storageValue,
    'worldbook_owner_id': worldbookOwnerId,
    'anchor_message_id': anchorMessageId,
    'continued_from': continuedFrom,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory GroupConversation.fromMap(Map<String, dynamic> map) {
    final created =
        DateTime.tryParse(map['created_at']?.toString() ?? '') ??
        DateTime.now();
    final updated =
        DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? created;
    return GroupConversation(
      id: map['id']?.toString() ?? '',
      groupId: map['group_id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      userPersonaId: map['user_persona_id']?.toString() ?? 'default',
      userPersonaSnapshot: map['user_persona_snapshot']?.toString() ?? '',
      pinnedGroupName: map['pinned_group_name']?.toString() ?? '',
      pinnedMemberProfilesJson:
          map['pinned_member_profiles_json']?.toString() ?? '',
      isStarred: (map['is_starred'] as num?)?.toInt() == 1,
      chatMode: groupChatModeFromStorage(map['chat_mode']),
      worldbookOwnerId: map['worldbook_owner_id']?.toString() ?? '',
      anchorMessageId: (map['anchor_message_id'] as num?)?.toInt() ?? 0,
      continuedFrom: map['continued_from']?.toString() ?? '',
      createdAt: created,
      updatedAt: updated,
    );
  }
}

/// 群聊訊息（支援一般發言與 `eventKind` 群聊事件如改群名／改群暱稱）。
class GroupMessage {
  static const String eventGroupRename = 'group_rename';
  static const String eventMemberNick = 'member_nick';
  static const String eventShellTransfer = 'shell_transfer';
  static const String eventLuckyPacket = 'lucky_packet';
  static const String eventUserNick = 'user_nick';

  /// 角色撤回一顆氣泡；[eventPayload] 存 `{"message_id":…,"index":…,"text":…}`，user 點開可恢復。
  static const String eventUnsend = 'unsend';
  static const String eventUnsendRestored = 'unsend_restored';
  static const String eventContinueHere = 'continue_here';

  const GroupMessage({
    this.id,
    required this.conversationId,
    required this.groupId,
    this.speakerCharacterId = '',
    this.speakerName = '',
    this.provider = '',
    this.model = '',
    this.eventKind = '',
    required this.text,
    this.imagePaths = const <String>[],
    this.imageDescriptions = const <String>[],
    this.operationId = '',
    this.cacheHit = false,
    this.eventPayload = '',
    required this.isUser,
    required this.createdAt,
  });

  final int? id;
  final String conversationId;
  final String groupId;
  final String speakerCharacterId;
  final String speakerName;
  final String provider;
  final String model;
  final String eventKind;
  final String text;

  /// 使用者發的圖片（本地路徑）。只有發送那一輪、且模型看得到圖時才送原圖。
  final List<String> imagePaths;

  /// 與 [imagePaths] 對應、生成後鎖定的文字描述；歷史輪次與看不到圖的成員都讀它。
  final List<String> imageDescriptions;

  /// 轉帳／紅包事件所屬的錢包操作 id；一般訊息為空。
  final String operationId;

  /// 這則回覆有沒有讀到 provider 的上下文緩存。
  final bool cacheHit;

  /// 群事件的附帶資料（目前只有撤回用）；模型看不到。
  final String eventPayload;
  final bool isUser;
  final DateTime createdAt;

  bool get isRoomEvent => eventKind.trim().isNotEmpty;

  GroupMessage copyWith({
    int? id,
    String? text,
    List<String>? imageDescriptions,
    String? eventKind,
    String? eventPayload,
  }) {
    return GroupMessage(
      id: id ?? this.id,
      conversationId: conversationId,
      groupId: groupId,
      speakerCharacterId: speakerCharacterId,
      speakerName: speakerName,
      provider: provider,
      model: model,
      eventKind: eventKind ?? this.eventKind,
      text: text ?? this.text,
      imagePaths: imagePaths,
      imageDescriptions: imageDescriptions ?? this.imageDescriptions,
      operationId: operationId,
      cacheHit: cacheHit,
      eventPayload: eventPayload ?? this.eventPayload,
      isUser: isUser,
      createdAt: createdAt,
    );
  }

  static List<String> _decodeStringList(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    if (value.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toList(growable: false);
      }
    } catch (_) {
      // 欄位壞掉時當作沒有圖片：訊息正文照常顯示。
    }
    return const <String>[];
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    if (id != null) 'id': id,
    'conversation_id': conversationId,
    'group_id': groupId,
    'speaker_character_id': speakerCharacterId,
    'speaker_name': speakerName,
    'provider': provider,
    'model': model,
    'event_kind': eventKind,
    'text': text,
    'image_paths_json': imagePaths.isEmpty ? '' : jsonEncode(imagePaths),
    'image_descriptions_json': imageDescriptions.isEmpty
        ? ''
        : jsonEncode(imageDescriptions),
    'operation_id': operationId,
    'cache_hit': cacheHit ? 1 : 0,
    'event_payload': eventPayload,
    'is_user': isUser ? 1 : 0,
    'created_at': createdAt.toIso8601String(),
  };

  factory GroupMessage.fromMap(Map<String, dynamic> map) {
    return GroupMessage(
      id: (map['id'] as num?)?.toInt(),
      conversationId: map['conversation_id']?.toString() ?? '',
      groupId: map['group_id']?.toString() ?? '',
      speakerCharacterId: map['speaker_character_id']?.toString() ?? '',
      speakerName: map['speaker_name']?.toString() ?? '',
      provider: map['provider']?.toString() ?? '',
      model: map['model']?.toString() ?? '',
      eventKind: map['event_kind']?.toString() ?? '',
      text: map['text']?.toString() ?? '',
      imagePaths: _decodeStringList(map['image_paths_json']),
      imageDescriptions: _decodeStringList(map['image_descriptions_json']),
      operationId: map['operation_id']?.toString() ?? '',
      cacheHit: (map['cache_hit'] as num?)?.toInt() == 1,
      eventPayload: map['event_payload']?.toString() ?? '',
      isUser: (map['is_user'] as num?)?.toInt() == 1,
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

/// 群聊共享記憶（掛載於群 ID 名下，供群內成員共用，並於 1v1 單聊時作為次要限額召回）。
class GroupMemory {
  const GroupMemory({
    this.id,
    required this.groupId,
    this.conversationId = '',
    this.actorCharacterId = '',
    required this.content,
    this.keywords = '',
    this.importance = 3,
    this.aboutIds = const <String>[],
    this.rememberedBy = const <String>[],
    required this.createdAt,
    required this.updatedAt,
  });

  final int? id;
  final String groupId;
  final String conversationId;
  final String actorCharacterId;

  /// 這件事牽涉到哪些成員（寫入時比對名字得出，也可手改）。
  final List<String> aboutIds;

  /// 哪些角色記得這件事：寫下的人＋之後想記同一件事而合併進來的人。
  final List<String> rememberedBy;
  final String content;
  final String keywords;
  final int importance;
  final DateTime createdAt;
  final DateTime updatedAt;

  GroupMemory copyWith({
    int? id,
    String? content,
    String? keywords,
    List<String>? aboutIds,
    List<String>? rememberedBy,
    DateTime? updatedAt,
  }) {
    return GroupMemory(
      id: id ?? this.id,
      groupId: groupId,
      conversationId: conversationId,
      actorCharacterId: actorCharacterId,
      content: content ?? this.content,
      keywords: keywords ?? this.keywords,
      importance: importance,
      aboutIds: aboutIds ?? this.aboutIds,
      rememberedBy: rememberedBy ?? this.rememberedBy,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    if (id != null) 'id': id,
    'group_id': groupId,
    'conversation_id': conversationId,
    'actor_character_id': actorCharacterId,
    'content': content,
    'keywords': keywords,
    'importance': importance.clamp(1, 5),
    'about_ids': encodeGroupIdList(aboutIds),
    'remembered_by': encodeGroupIdList(rememberedBy),
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory GroupMemory.fromMap(Map<String, dynamic> map) {
    final created =
        DateTime.tryParse(map['created_at']?.toString() ?? '') ??
        DateTime.now();
    final updated =
        DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? created;
    return GroupMemory(
      id: (map['id'] as num?)?.toInt(),
      groupId: map['group_id']?.toString() ?? '',
      conversationId: map['conversation_id']?.toString() ?? '',
      actorCharacterId: map['actor_character_id']?.toString() ?? '',
      content: map['content']?.toString() ?? '',
      keywords: map['keywords']?.toString() ?? '',
      importance: ((map['importance'] as num?)?.toInt() ?? 3).clamp(1, 5),
      aboutIds: decodeGroupIdList(map['about_ids']),
      rememberedBy: decodeGroupIdList(map['remembered_by']),
      createdAt: created,
      updatedAt: updated,
    );
  }
}

/// 群聊窗口自動摘要：一段連續訊息（[fromMessageId]～[toMessageId]）的中立紀錄。
class GroupWindowSummary {
  const GroupWindowSummary({
    this.id,
    required this.groupId,
    required this.conversationId,
    required this.fromMessageId,
    required this.toMessageId,
    required this.messageCount,
    required this.content,
    required this.createdAt,
  });

  final int? id;
  final String groupId;
  final String conversationId;
  final int fromMessageId;
  final int toMessageId;
  final int messageCount;
  final String content;
  final DateTime createdAt;

  GroupWindowSummary copyWith({int? id, String? content}) => GroupWindowSummary(
    id: id ?? this.id,
    groupId: groupId,
    conversationId: conversationId,
    fromMessageId: fromMessageId,
    toMessageId: toMessageId,
    messageCount: messageCount,
    content: content ?? this.content,
    createdAt: createdAt,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    if (id != null) 'id': id,
    'group_id': groupId,
    'conversation_id': conversationId,
    'from_message_id': fromMessageId,
    'to_message_id': toMessageId,
    'message_count': messageCount,
    'content': content,
    'created_at': createdAt.toIso8601String(),
  };

  factory GroupWindowSummary.fromMap(Map<String, dynamic> map) {
    return GroupWindowSummary(
      id: (map['id'] as num?)?.toInt(),
      groupId: map['group_id']?.toString() ?? '',
      conversationId: map['conversation_id']?.toString() ?? '',
      fromMessageId: (map['from_message_id'] as num?)?.toInt() ?? 0,
      toMessageId: (map['to_message_id'] as num?)?.toInt() ?? 0,
      messageCount: (map['message_count'] as num?)?.toInt() ?? 0,
      content: map['content']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
