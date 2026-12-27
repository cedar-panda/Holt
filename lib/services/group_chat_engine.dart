import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../memory/database.dart';
import '../models/chat_session_identity.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../utils/character_display_name.dart';
import 'conversation_time_context.dart';
import 'api_adapter.dart';
import 'group_memory_service.dart';
import 'group_window_summary_service.dart';
import 'group_worldbook.dart';
import 'image_service.dart';
import 'locale_strings.dart';
import 'prompt_cache_channels.dart';
import 'settings_manager.dart';
import 'sticker_service.dart';
import 'token_estimator.dart';
import 'token_tracker.dart';
import 'tool_feature_settings.dart';
import 'tool_prompts.dart';
import 'tts_synthesizer.dart';
import 'user_persona_service.dart';

/// 解析後的單一成員模型路由。
class ResolvedMemberRoute {
  const ResolvedMemberRoute({
    required this.provider,
    required this.model,
    required this.usesGlobalDefault,
  });

  final String provider;
  final String model;
  final bool usesGlobalDefault;
}

/// 成員在單次群聊回覆中觸發的自主群動作（改群名、改自己／user 的群內名字、
/// 寫入群聊共同記憶、撤回自己的一顆氣泡）。
class ParsedMemberGroupActions {
  const ParsedMemberGroupActions({
    this.newGroupName,
    this.newGroupNickname,
    this.newUserNickname,
    this.groupMemories = const <String>[],
    this.unsendSnippets = const <String>[],
  });

  final String? newGroupName;
  final String? newGroupNickname;
  final String? newUserNickname;
  final List<String> groupMemories;

  /// `<group_unsend>` 裡寫的那顆氣泡開頭幾個字；由群聊頁對回自己說過的話。
  final List<String> unsendSnippets;
}

/// 多模型群聊引擎：
/// 1. 每個角色擁有獨立凍結的 System Prompt 與 Cache Lane（`convId::lane::charId`）；
///    群設定開「共用快取」時，同來源同模型的成員合用 `convId::lane::shared~來源~模型`。
/// 2. 嚴格以自己為 `assistant`、其他成員／群聊改名事件／用戶採 XML 隔離封裝
///    （`<group_context><peer>`、`<room_event>` 與 `<user_turn>`），
///    確保前綴 append-only 命中各自 Prompt Cache，同時杜絕張冠李戴與搶台詞幻覺。
/// 3. 支援角色主動改群名（`<group_rename>`）與改自己的群內名字（`<group_nick>`），
///    並透過 append-only `<room_event>` 同步給群內所有角色知曉。
class GroupChatEngine {
  /// 你說一句之後，角色之間互相 @／提到最多再接幾棒。避免兩個話癆聊不停。
  static const int maxChainedRepliesPerTurn = 4;

  /// 緩存模式：歷史超過上限才截，而且按固定段落跳著截，
  /// 截斷點只在跨段時移動一次，其餘每輪前綴都不變。
  static const int cacheHistoryMax = 160;
  static const int cacheHistoryTrimStep = 40;

  /// 上下文模式：只送最近這麼多條（滑動）；本來就沒有 cache 可破。
  static const int windowHistoryCount = 40;

  /// 沒有 @、只寫名字時，名字至少要這麼長才算「提到」，避免單字誤觸。
  static const int _minPlainMentionLength = 2;

  static final Random _random = Random();
  static const String _groupThinkingOverridePrefix =
      'group_thinking_override_v1_';

  /// 讀取單一群聊的思考鏈獨立覆寫：`null` = 跟隨預設、`true` = 開啟、`false` = 關閉。
  static Future<bool?> getGroupThinkingOverride(String groupId) async {
    final id = groupId.trim();
    if (id.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final key = '$_groupThinkingOverridePrefix$id';
    return prefs.containsKey(key) ? prefs.getBool(key) : null;
  }

  static Future<void> setGroupThinkingOverride(
    String groupId,
    bool? enabled,
  ) async {
    final id = groupId.trim();
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final key = '$_groupThinkingOverridePrefix$id';
    if (enabled == null) {
      await prefs.remove(key);
    } else {
      await prefs.setBool(key, enabled);
    }
  }

  static final RegExp _groupRenameTagRe = RegExp(
    r'<group_rename\b[^>]*>([\s\S]*?)</group_rename\s*>',
    caseSensitive: false,
  );
  static final RegExp _groupNickTagRe = RegExp(
    r'<group_nick\b[^>]*>([\s\S]*?)</group_nick\s*>',
    caseSensitive: false,
  );
  static final RegExp _groupUserNickTagRe = RegExp(
    r'<group_user_nick\b[^>]*>([\s\S]*?)</group_user_nick\s*>',
    caseSensitive: false,
  );
  static final RegExp _groupUnsendTagRe = RegExp(
    r'<group_unsend\b[^>]*>([\s\S]*?)</group_unsend\s*>',
    caseSensitive: false,
  );
  static final RegExp _trailingIncompleteActionTagRe = RegExp(
    r'<(?:/?group_[a-z_]*\b[\s\S]*|/?group_[a-z_]*|/?group)$',
    caseSensitive: false,
  );

  static String memberDisplayName(
    Map<String, dynamic>? characterRow, {
    String fallback = '角色',
  }) {
    if (characterRow == null) return fallback;
    final name = characterCardDisplayName(
      characterRow,
      fallbackName: fallback,
    ).trim();
    return name.isEmpty ? fallback : name;
  }

  /// 取得成員在群聊內優先顯示的名字（若有設定 `groupNickname` 則優先顯示群內名字）。
  static String memberInGroupDisplayName(
    Map<String, dynamic>? characterRow, {
    String groupNickname = '',
    String fallback = '角色',
  }) {
    final nick = groupNickname.trim();
    if (nick.isNotEmpty) return nick;
    return memberDisplayName(characterRow, fallback: fallback);
  }

  /// 解析成員輸出中的 `<group_rename>` 與 `<group_nick>` 自主動作。
  static ParsedMemberGroupActions extractMemberGroupActions(String raw) {
    String? cleanCandidate(String? input, int maxLen) {
      if (input == null) return null;
      var s = input
          .replaceAll(RegExp(r'[\r\n]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if ((s.startsWith('「') && s.endsWith('」')) ||
          (s.startsWith('『') && s.endsWith('』')) ||
          (s.startsWith('"') && s.endsWith('"'))) {
        if (s.length > 2) s = s.substring(1, s.length - 1).trim();
      }
      if (s.isEmpty) return null;
      if (s.length > maxLen) s = s.substring(0, maxLen).trim();
      return s.isEmpty ? null : s;
    }

    String? newGroupName;
    for (final m in _groupRenameTagRe.allMatches(raw)) {
      final candidate = cleanCandidate(m.group(1), 24);
      if (candidate != null) newGroupName = candidate;
    }

    String? newNick;
    for (final m in _groupNickTagRe.allMatches(raw)) {
      final candidate = cleanCandidate(m.group(1), 18);
      if (candidate != null) newNick = candidate;
    }

    String? newUserNick;
    for (final m in _groupUserNickTagRe.allMatches(raw)) {
      final candidate = cleanCandidate(m.group(1), 18);
      if (candidate != null) newUserNick = candidate;
    }

    return ParsedMemberGroupActions(
      newGroupName: newGroupName,
      newGroupNickname: newNick,
      newUserNickname: newUserNick,
      groupMemories: GroupMemoryService.extractGroupMemories(raw),
      unsendSnippets: <String>[
        for (final m in _groupUnsendTagRe.allMatches(raw))
          ?cleanCandidate(m.group(1), 60),
      ],
    );
  }

  /// 開窗時凍結所有成員的設定快照，避免窗內修改角色卡導致各模型 Prompt Cache 失效。
  static String buildPinnedMemberProfilesJson(
    List<Map<String, dynamic>> memberCharacters,
  ) {
    final snapshot = <String, Map<String, String>>{};
    for (final row in memberCharacters) {
      final id = row['id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      snapshot[id] = <String, String>{
        'name': (row['name']?.toString() ?? '').trim(),
        'remark': (row['remark']?.toString() ?? '').trim(),
        'gender': (row['gender']?.toString() ?? '').trim(),
        'relationship': (row['relationship']?.toString() ?? '').trim(),
        'description': (row['description']?.toString() ?? '').trim(),
        'race': (row['race']?.toString() ?? '').trim(),
        'skill': (row['skill']?.toString() ?? '').trim(),
        'age': (row['age']?.toString() ?? '').trim(),
        'height': (row['height']?.toString() ?? '').trim(),
      };
    }
    return jsonEncode(snapshot);
  }

  /// 開一個新的群聊窗口：凍結群名與成員設定、帶上群目前的日常／RP。
  /// [worldbookOwnerId] 只對 RP 窗口有意義（見 [GroupWorldbook]）。
  static Future<GroupConversation> createConversation(
    GroupChat group, {
    String worldbookOwnerId = '',
    String continuedFrom = '',
  }) async {
    final persona = await UserPersonaService.selectedPersona();
    final memberRows = <Map<String, dynamic>>[];
    for (final m in group.members) {
      final row = await DatabaseHelper.getCharacter(m.characterId);
      if (row != null) memberRows.add(row);
    }
    final now = DateTime.now();
    final conv = GroupConversation(
      id: const Uuid().v4(),
      groupId: group.id,
      userPersonaId: persona.id,
      userPersonaSnapshot: persona.toPromptSnapshot(),
      pinnedGroupName: group.name,
      pinnedMemberProfilesJson: buildPinnedMemberProfilesJson(memberRows),
      chatMode: group.chatMode,
      worldbookOwnerId: group.chatMode == ContextMode.rp
          ? worldbookOwnerId
          : '',
      continuedFrom: continuedFrom,
      createdAt: now,
      updatedAt: now,
    );
    await DatabaseGroupChatsExtension.createGroupConversation(conv);
    return conv;
  }

  /// 解析成員要走哪個模型來源與模型；空值則回退全局目前選擇的來源與模型。
  static Future<ResolvedMemberRoute> resolveMemberRoute(
    GroupChatMember member,
  ) async {
    final globalProvider = await ApiSettings.getApiProvider();
    final globalModel = await ApiSettings.getModel();
    final customProvider = member.provider.trim();
    final customModel = member.model.trim();
    if (customProvider.isEmpty && customModel.isEmpty) {
      // 沒指定：跟這位角色 1v1 用的模型；從沒在單聊選過（或那個來源不能用）才用全域預設。
      final solo = await ApiSettings.getCharacterModelSnapshot(
        member.characterId,
      );
      if (solo != null &&
          await ApiSettings.hasUsableProviderConfiguration(solo.provider)) {
        return ResolvedMemberRoute(
          provider: solo.provider,
          model: solo.modelId,
          usesGlobalDefault: true,
        );
      }
      return ResolvedMemberRoute(
        provider: globalProvider,
        model: globalModel,
        usesGlobalDefault: true,
      );
    }
    final resolvedProvider = customProvider.isNotEmpty
        ? customProvider
        : await ApiSettings.resolveStarredModelProvider(customModel);
    final resolvedModel = customModel.isNotEmpty
        ? customModel
        : await ApiSettings.getModelForProvider(resolvedProvider);
    return ResolvedMemberRoute(
      provider: resolvedProvider.isEmpty ? globalProvider : resolvedProvider,
      model: resolvedModel.isEmpty ? globalModel : resolvedModel,
      usesGlobalDefault: false,
    );
  }

  static String shortModelLabel(String model) {
    final trimmed = model.trim();
    if (trimmed.isEmpty) {
      return L.pick(en: 'Default', zhTW: '跟隨預設', zhCN: '跟随默认');
    }
    final withoutPrefix = trimmed.contains('/')
        ? trimmed.split('/').last
        : trimmed;
    if (withoutPrefix.length <= 22) return withoutPrefix;
    return '${withoutPrefix.substring(0, 21)}…';
  }

  /// 文字裡點到的成員，按出現順序。`@名字`（含全形＠）是明確點名；
  /// 沒有 @、只寫名字（至少兩字）算「提到」。本名、備注、群內名字都認。
  static List<({GroupChatMember member, bool explicit})> mentionedMembers({
    required String text,
    required GroupChat group,
    required Map<String, Map<String, dynamic>> charactersById,
    String excludeCharacterId = '',
  }) {
    final normalized = text.replaceAll('＠', '@').toLowerCase();
    if (normalized.trim().isEmpty) {
      return const <({GroupChatMember member, bool explicit})>[];
    }
    final hits = <({int index, GroupChatMember member, bool explicit})>[];
    for (final m in group.members) {
      if (m.characterId == excludeCharacterId) continue;
      final row = charactersById[m.characterId];
      final aliases = <String>{
        (row?['name']?.toString() ?? '').trim(),
        (row?['remark']?.toString() ?? '').trim(),
        m.groupNickname.trim(),
        if (row != null) memberDisplayName(row),
      }..removeWhere((s) => s.isEmpty);
      var explicitAt = -1;
      var plainAt = -1;
      for (final alias in aliases) {
        final lowerAlias = alias.toLowerCase();
        final at = normalized.indexOf('@$lowerAlias');
        if (at >= 0 && (explicitAt < 0 || at < explicitAt)) explicitAt = at;
        if (alias.runes.length < _minPlainMentionLength) continue;
        final plain = normalized.indexOf(lowerAlias);
        if (plain >= 0 && (plainAt < 0 || plain < plainAt)) plainAt = plain;
      }
      if (explicitAt >= 0) {
        hits.add((index: explicitAt, member: m, explicit: true));
      } else if (plainAt >= 0) {
        hits.add((index: plainAt, member: m, explicit: false));
      }
    }
    hits.sort((a, b) => a.index.compareTo(b.index));
    return [for (final h in hits) (member: h.member, explicit: h.explicit)];
  }

  /// 被點到的人裡，這次真的會開口的：明確 @ 一定接，只被提到按健談度擲。
  static List<GroupChatMember> _membersWhoAnswer(
    List<({GroupChatMember member, bool explicit})> mentions,
    Random rng,
  ) {
    return [
      for (final hit in mentions)
        if (hit.explicit ||
            rng.nextDouble() < hit.member.talkativeness.mentionJoinChance)
          hit.member,
    ];
  }

  /// 解析本輪要回覆的成員順序。
  /// 1. 你 @ 或提到的人（@ 必接、提到按健談度）；
  /// 2. 沒人被點到：從最久沒說話的開始各擲一次健談度，最多 [GroupChat.maxAutoResponders] 位；
  ///    都沒擲中就讓最久沒說話的那位開口，不會冷場。
  static List<GroupChatMember> selectRespondersForTurn({
    required GroupChat group,
    required String userText,
    required Map<String, Map<String, dynamic>> charactersById,
    required List<GroupMessage> history,
    List<String> forcedMemberIds = const <String>[],
    Random? random,
  }) {
    final members = group.members;
    if (members.isEmpty) return const <GroupChatMember>[];
    final rng = random ?? _random;

    final picked = <GroupChatMember>[];
    final seen = <String>{};
    void add(GroupChatMember m) {
      if (seen.add(m.characterId)) picked.add(m);
    }

    for (final id in forcedMemberIds) {
      final m = group.memberFor(id);
      if (m != null) add(m);
    }
    final mentions = mentionedMembers(
      text: userText,
      group: group,
      charactersById: charactersById,
    );
    _membersWhoAnswer(mentions, rng).forEach(add);
    if (picked.isNotEmpty) return picked;

    final lastSpokenIndex = <String, int>{};
    for (var i = 0; i < history.length; i++) {
      final msg = history[i];
      if (!msg.isRoomEvent &&
          !msg.isUser &&
          msg.speakerCharacterId.isNotEmpty) {
        lastSpokenIndex[msg.speakerCharacterId] = i;
      }
    }
    final ranked = List<GroupChatMember>.from(members)
      ..sort((a, b) {
        final la = lastSpokenIndex[a.characterId] ?? -1;
        final lb = lastSpokenIndex[b.characterId] ?? -1;
        if (la != lb) return la.compareTo(lb);
        return a.sortOrder.compareTo(b.sortOrder);
      });
    final limit = min(
      ranked.length,
      group.maxAutoResponders.clamp(1, GroupChat.maxMembers),
    );
    for (final m in ranked) {
      if (picked.length >= limit) break;
      if (rng.nextDouble() < m.talkativeness.autoJoinChance) add(m);
    }
    if (picked.isEmpty) add(ranked.first);
    return picked;
  }

  /// 角色這句話裡 @ 或提到的群友（不含自己）：決定誰接下一棒。
  static List<GroupChatMember> followUpsFromReply({
    required String replyText,
    required String speakerCharacterId,
    required GroupChat group,
    required Map<String, Map<String, dynamic>> charactersById,
    Random? random,
  }) {
    return _membersWhoAnswer(
      mentionedMembers(
        text: replyText,
        group: group,
        charactersById: charactersById,
        excludeCharacterId: speakerCharacterId,
      ),
      random ?? _random,
    );
  }

  /// 拼手氣紅包拆份（二倍均值法）：每份至少 1，總和等於 [total]。
  /// 呼叫前須保證 `total >= count >= 1`。
  static List<int> splitLuckyPacket(int total, int count, {Random? random}) {
    final rng = random ?? _random;
    final shares = <int>[];
    var remaining = total;
    for (var left = count; left > 1; left--) {
      // 這份最多拿到剩餘平均的兩倍，同時給後面每份留至少 1。
      final cap = min(
        max(1, (remaining * 2) ~/ left - 1),
        remaining - (left - 1),
      );
      final share = 1 + rng.nextInt(cap);
      shares.add(share);
      remaining -= share;
    }
    shares.add(remaining);
    return shares;
  }

  /// 這條路由是否確定看不到圖（看不到就只給文字描述）。
  static Future<bool> routeIsTextOnly(ResolvedMemberRoute route) async {
    final capabilities = route.provider == 'openai_compatible'
        ? await ApiSettings.getOaiCompatCapabilities()
        : null;
    return ApiSettings.isKnownTextOnlyChatTarget(
      provider: route.provider,
      model: route.model,
      capabilities: capabilities,
    );
  }

  /// 這位成員這次走緩存還是上下文（見 [GroupContextMode]）。
  static bool memberUsesCache(
    GroupChatMember member,
    ResolvedMemberRoute route,
  ) {
    return switch (member.contextMode) {
      GroupContextMode.cache => true,
      GroupContextMode.window => false,
      GroupContextMode.auto =>
        TokenEstimator.cacheThresholdInfoForModel(
              provider: route.provider.trim().toLowerCase(),
              model: route.model,
            ).kind !=
            CacheThresholdKind.unavailable,
    };
  }

  /// 共用快取通道：群設定打開後，同來源、同模型、都走緩存的成員合用一條通道。
  /// 只有這位符合時沒有可共用的對象，仍回 null 走自己的通道。
  static Future<String?> sharedLaneKeyFor(
    GroupChat group,
    GroupChatMember member,
    ResolvedMemberRoute route,
  ) async {
    if (!group.sharedCacheLane || !memberUsesCache(member, route)) return null;
    final normProvider = route.provider.trim().toLowerCase();
    final normModel = route.model.trim().toLowerCase();
    for (final other in group.members) {
      if (other.characterId == member.characterId) continue;
      final otherRoute = await resolveMemberRoute(other);
      if (otherRoute.provider.trim().toLowerCase() == normProvider &&
          otherRoute.model.trim().toLowerCase() == normModel &&
          memberUsesCache(other, otherRoute)) {
        return 'shared~$normProvider~$normModel';
      }
    }
    return null;
  }

  /// 依送法截取要投影給成員的歷史。
  static List<GroupMessage> scopeHistoryForMember(
    List<GroupMessage> history, {
    required bool useCache,
  }) {
    if (useCache) {
      if (history.length <= cacheHistoryMax) return history;
      final overflow = history.length - cacheHistoryMax;
      final steps =
          (overflow + cacheHistoryTrimStep - 1) ~/ cacheHistoryTrimStep;
      return history.sublist(steps * cacheHistoryTrimStep);
    }
    if (history.length <= windowHistoryCount) return history;
    return history.sublist(history.length - windowHistoryCount);
  }

  /// 核心：將共享群聊時間線投影為「單一角色視角」的 append-only API 訊息序列。
  ///
  /// [neutral]（共用快取通道）時沒有「自己」：所有成員的發言都是 `<peer>`，
  /// 每位成員看到的歷史逐字相同，才能共用同一份快取。
  ///
  /// [withSentTime]：user 的發言帶發送時間，成員才知道中間隔了多久。時間是存檔
  /// 當下那個，不會變，不影響快取前綴；RP 不跟現實時間走，不帶。
  ///
  /// - 只有 `speakerCharacterId` 自己的非事件發言成為 `role: "assistant"`；
  /// - 其他成員發言（`<peer>`）、群改名／改群暱稱事件（`<room_event>`）與用戶發言（`<user_turn>`）
  ///   皆按時間順序放入 `role: "user"` 增量，保證前綴永不變動、所有角色即時知曉改名事件。
  static List<Map<String, String>> projectMessagesForMember({
    required List<GroupMessage> history,
    required String speakerCharacterId,
    required String userName,
    required Map<String, String> memberNamesById,
    Map<int, String> stickerLabels = const <int, String>{},
    Map<int, List<String>> imageDataUrlsByMessageId =
        const <int, List<String>>{},
    bool neutral = false,
    bool withSentTime = false,
  }) {
    final normalizedUserName = userName.trim().isEmpty
        ? L.pick(en: 'User', zhTW: '你', zhCN: '你')
        : userName.trim();
    final projected = <Map<String, String>>[];
    final pendingExternal = <GroupMessage>[];

    void flushPendingExternal() {
      if (pendingExternal.isEmpty) return;
      final content = _formatExternalSegment(
        pendingExternal,
        userName: normalizedUserName,
        memberNamesById: memberNamesById,
        stickerLabels: stickerLabels,
        withSentTime: withSentTime,
      );
      final dataUrls = <String>[
        for (final msg in pendingExternal)
          if (msg.id != null) ...?imageDataUrlsByMessageId[msg.id],
      ];
      pendingExternal.clear();
      if (content.isEmpty) return;
      if (projected.isNotEmpty && projected.last['role'] == 'user') {
        projected.last['content'] = '${projected.last['content']}\n\n$content';
      } else {
        projected.add(<String, String>{'role': 'user', 'content': content});
      }
      if (dataUrls.isNotEmpty) {
        // 與單聊同一組欄位：adapter 會把這一則 user 訊息帶上圖片。
        projected.last['image_data_url'] = dataUrls.first;
        projected.last['image_data_urls'] = jsonEncode(dataUrls);
      }
    }

    for (final msg in history) {
      final text = msg.text.trim();
      if (text.isEmpty && msg.imagePaths.isEmpty) continue;
      final isAssistantTurn = neutral
          ? (!msg.isRoomEvent && !msg.isUser)
          : (!msg.isRoomEvent &&
                !msg.isUser &&
                msg.speakerCharacterId == speakerCharacterId);
      if (isAssistantTurn) {
        flushPendingExternal();
        if (projected.isEmpty) {
          projected.add(<String, String>{
            'role': 'user',
            'content': '<group_context note="群聊開始"></group_context>',
          });
        }
        final assistantText = neutral
            ? _formatNeutralPeerMessage(
                msg,
                text: text,
                memberNamesById: memberNamesById,
                stickerLabels: stickerLabels,
              )
            : text;
        if (projected.last['role'] == 'assistant') {
          projected.last['content'] =
              '${projected.last['content']}\n\n$assistantText';
        } else {
          projected.add(<String, String>{
            'role': 'assistant',
            'content': assistantText,
          });
        }
      } else {
        pendingExternal.add(msg);
      }
    }

    flushPendingExternal();

    if (projected.isEmpty || projected.last['role'] != 'user') {
      projected.add(<String, String>{
        'role': 'user',
        'content':
            '<group_context note="請自然接話回應目前群聊情境，勿輸出此標籤"></group_context>',
      });
    }
    return projected;
  }

  static final RegExp _stickerTagRe = RegExp(r'\[sticker:(?:ID:)?(\d+)\]');

  /// 群友發的表情，別人的表情清單裡沒有那個 ID：翻成文字描述才看得懂。
  /// 描述來自表情庫，不隨每輪變動，所以不影響前綴。
  static final RegExp _voiceTagRe = RegExp(
    r'<voice\b[^>]*>([\s\S]*?)</voice\s*>',
    caseSensitive: false,
  );

  /// 別人的表情和語音條寫成看得懂的文字；原標籤留著，成員會照抄別人的。
  static String _describePeerText(String text, Map<int, String> labels) {
    final spoken = text.replaceAllMapped(_voiceTagRe, (match) {
      final words = (match.group(1) ?? '').trim();
      return L.pick(
        en: '(voice message: $words)',
        zhTW: '（語音：$words）',
        zhCN: '（语音：$words）',
      );
    });
    return spoken.replaceAllMapped(_stickerTagRe, (match) {
      final label = labels[int.tryParse(match.group(1) ?? '')]?.trim() ?? '';
      return label.isEmpty
          ? L.pick(en: '(sticker)', zhTW: '（表情）', zhCN: '（表情）')
          : L.pick(
              en: '(sticker: $label)',
              zhTW: '（表情：$label）',
              zhCN: '（表情：$label）',
            );
    });
  }

  /// 使用者訊息裡的圖片寫成文字：有描述帶描述，還沒有就只寫佔位。
  /// 描述生成後這段文字會變一次（只影響那一則之後的前綴）。
  static String _userTextWithImages(GroupMessage msg) {
    final text = msg.text.trim();
    if (msg.imagePaths.isEmpty) return text;
    final label = L.pick(en: 'Image', zhTW: '圖片', zhCN: '图片');
    return <String>[
      if (text.isNotEmpty) text,
      for (var i = 0; i < msg.imagePaths.length; i++)
        i < msg.imageDescriptions.length &&
                msg.imageDescriptions[i].trim().isNotEmpty
            ? '[$label${i + 1}：${msg.imageDescriptions[i].trim()}]'
            : '[$label${i + 1}]',
    ].join('\n');
  }

  /// 交給摘要模型的逐字稿：一行一則，用發言當下的名字。
  static String summaryTranscript(
    List<GroupMessage> messages, {
    required String userName,
    required Map<String, String> memberNamesById,
  }) {
    final user = userName.trim().isEmpty
        ? L.pick(en: 'User', zhTW: '使用者', zhCN: '用户')
        : userName.trim();
    final lines = <String>[];
    for (final msg in messages) {
      final text = msg.text.trim();
      if (text.isEmpty && msg.imagePaths.isEmpty) continue;
      if (msg.isRoomEvent) {
        lines.add('［$text］');
      } else if (msg.isUser) {
        lines.add('$user：${_userTextWithImages(msg)}');
      } else {
        final stored = msg.speakerName.trim();
        final name = stored.isNotEmpty
            ? stored
            : (memberNamesById[msg.speakerCharacterId] ?? '').trim();
        lines.add(
          '${name.isEmpty ? '成員' : name}：'
          '${_describePeerText(text, const <int, String>{})}',
        );
      }
    }
    return lines.join('\n');
  }

  static String _formatExternalSegment(
    List<GroupMessage> segment, {
    required String userName,
    required Map<String, String> memberNamesById,
    required Map<int, String> stickerLabels,
    required bool withSentTime,
  }) {
    final blocks = <String>[];
    final contextBatch = <String>[];

    void flushContextBatch() {
      if (contextBatch.isEmpty) return;
      final header = L.pick(
        en: '<group_context note="Room events and messages from other AI group members (NOT the human user). Never confuse them with the user, and never output these XML tags.">',
        zhTW:
            '<group_context note="以下是群內系統事件與其他成員的發言紀錄（非用戶本人所言，請勿混淆身分，也絕對不要輸出這些標籤）">',
        zhCN:
            '<group_context note="以下是群内系统事件与其他成员的发言记录（非用户本人所言，请勿混淆身份，也绝对不要输出这些标签）">',
      );
      blocks.add('$header\n${contextBatch.join('\n')}\n</group_context>');
      contextBatch.clear();
    }

    for (final msg in segment) {
      final text = msg.text.trim();
      if (text.isEmpty && msg.imagePaths.isEmpty) continue;
      if (msg.isRoomEvent) {
        contextBatch.add('<room_event>$text</room_event>');
      } else if (msg.isUser) {
        flushContextBatch();
        final safeUser = _escapeXmlAttr(userName);
        final at = withSentTime
            ? ' at="${ConversationTimeContext.sentTimeLabel(msg.createdAt)}"'
            : '';
        blocks.add(
          '<user_turn speaker="$safeUser"$at>${_userTextWithImages(msg)}</user_turn>',
        );
      } else {
        contextBatch.add(
          _formatNeutralPeerMessage(
            msg,
            text: text,
            memberNamesById: memberNamesById,
            stickerLabels: stickerLabels,
          ),
        );
      }
    }
    flushContextBatch();
    return blocks.join('\n');
  }

  /// 用發言當下存的名字（不動舊紀錄，避免改暱稱破快取）格式化單條成員發言。
  static String _formatNeutralPeerMessage(
    GroupMessage msg, {
    required String text,
    required Map<String, String> memberNamesById,
    required Map<int, String> stickerLabels,
  }) {
    final storedName = msg.speakerName.trim();
    final resolvedName = storedName.isNotEmpty
        ? storedName
        : (memberNamesById[msg.speakerCharacterId] ?? '').trim();
    final safePeer = _escapeXmlAttr(resolvedName.isEmpty ? '成員' : resolvedName);
    return '<peer speaker="$safePeer">${_describePeerText(text, stickerLabels)}</peer>';
  }

  static String _escapeXmlAttr(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// 成員資料寫成條列（不含「你是誰」那一行，由呼叫端依情境加）。
  static List<String> _profileLines(
    Map<String, dynamic> profile,
    String userName,
  ) {
    String field(String key) => (profile[key]?.toString() ?? '').trim();
    final gender = field('gender');
    final age = field('age');
    final race = field('race');
    final relation = field('relationship');
    final desc = field('description');
    return <String>[
      if (gender.isNotEmpty) '性別：$gender',
      if (age.isNotEmpty) '年齡：$age',
      if (race.isNotEmpty) '種族／身分：$race',
      if (relation.isNotEmpty) '與 $userName 的關係：$relation',
      if (desc.isNotEmpty) '角色設定：\n$desc',
    ];
  }

  /// 為單一成員建立凍結的 StructuredPrompt。
  ///
  /// staticPart 開頭是全員共通的一段（群名、名單、規則），同模型成員可共用這段前綴快取；
  /// 各自的角色設定接在後面。[sharedLane] 時連角色設定也全員一致（每位成員的完整設定都在），
  /// 「這一輪輪到誰」改放 request-only 的 liveStatePart，整段歷史才能共用同一份快取。
  /// 群名與群內名字的最新值同樣只在 liveStatePart，改名不破快取。
  static StructuredPrompt buildMemberStructuredPrompt({
    required GroupChat group,
    required GroupConversation conversation,
    required String speakerCharacterId,
    required Map<String, Map<String, dynamic>> pinnedProfilesById,
    required Map<String, Map<String, dynamic>> liveCharactersById,
    required String userName,
    required bool splitReplyEnabled,
    String extraLiveMemoryContext = '',
    String stickerPrompt = '',
    String voicePrompt = '',
    String? sharedLaneKey,
    List<String> windowMemos = const <String>[],
  }) {
    Map<String, dynamic>? profileFor(String charId) =>
        pinnedProfilesById[charId] ?? liveCharactersById[charId];
    final sharedLane = sharedLaneKey != null;

    final selfProfile =
        profileFor(speakerCharacterId) ?? const <String, dynamic>{};
    final selfBaseName = memberDisplayName(selfProfile);
    final normalizedUserName = userName.trim().isEmpty
        ? L.pick(en: 'User', zhTW: '你', zhCN: '你')
        : userName.trim();

    // 靜態層的成員名單用開窗快照：窗內加人／移除成員不改 staticPart（不破快取），
    // 差異改由 liveStatePart 告知；舊對話沒有快照時退回目前成員。
    final liveMemberIds = <String>[
      for (final m in group.members) m.characterId,
    ];
    final rosterIds = pinnedProfilesById.isNotEmpty
        ? pinnedProfilesById.keys.toList(growable: false)
        : liveMemberIds;
    final rosterLines = <String>[];
    for (final memberId in rosterIds) {
      final profile = profileFor(memberId);
      final relation = (profile?['relationship']?.toString() ?? '').trim();
      final snippet = (profile?['description']?.toString() ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final shortSnippet = snippet.length > 80
          ? '${snippet.substring(0, 80)}…'
          : snippet;
      rosterLines.add(
        <String>[
          '- ${memberDisplayName(profile)}',
          if (relation.isNotEmpty) '（$relation）',
          if (shortSnippet.isNotEmpty) '：$shortSnippet',
        ].join(),
      );
    }

    final frozenGroupName = conversation.pinnedGroupName.trim().isNotEmpty
        ? conversation.pinnedGroupName.trim()
        : group.name;
    // 用戶＋AI 成員。
    final headcount = rosterIds.length + 1;
    final roster = rosterLines.join('\n');

    final commonPart = L.pick(
      en:
          '''# Group Chat Room: $frozenGroupName
This group has $headcount participants: the human user "$normalizedUserName" and these AI members:
$roster

# Strict Group Chat Rules & Actions
1. Speak ONLY as the one member whose turn it is (see "Your Character" or "This Turn"). Never write lines for "$normalizedUserName" or any other member.
2. Output pure dialogue directly. Do NOT prefix your reply with your own name.
3. `<group_context>` contains `<peer speaker="...">` (what AI members said) and `<room_event>` (group rename / nickname changes) — react naturally when someone renames the group or changes their nickname, and never confuse members with `<user_turn>`.
4. Never output `<group_context>`, `<peer>`, `<room_event>`, or `<user_turn>` tags.
5. Group memory: you are one of the people who keep this group's shared memory.
   - When something happens that everyone would want to remember later, append `<group_memo>who did/said what, one sentence</group_memo>` at the end of your reply. Worth keeping: plans and promises, firsts, something someone shared about themselves (likes, news, worries), a running joke or nickname being born, anything someone asks the group to remember, how a disagreement ended.
   - Don't count on another member to record it. If it is already under "Recorded in this window", skip it.
   - Use names, never "I" or "you". One event per tag; several tags are fine.
6. Optional group actions (use naturally, e.g. teasing, banter, or when asked):
   - To rename this group chat: append `<group_rename>New Group Name</group_rename>` at the end of your reply (<= 20 chars).
   - To change YOUR OWN in-group nickname: append `<group_nick>New Nickname</group_nick>` at the end of your reply (<= 16 chars).
   - To unsend one of YOUR OWN chat bubbles (said something wrong or embarrassing): append `<group_unsend>first few words of that bubble</group_unsend>`. Everyone sees that you unsent a message.
7. To call on a specific member to answer, write `@TheirName` in your reply. Merely mentioning a name without `@` may or may not get a response. Never `@` yourself.''',
      zhTW:
          '''# 群聊空間：$frozenGroupName
這個群連用戶在內共 $headcount 人：用戶「$normalizedUserName」，以及以下 AI 成員：
$roster

# 群聊嚴格規則與自主動作
1. 只扮演輪到你的那一位成員（見「你的角色」或「這一輪」），絕對不要代寫用戶「$normalizedUserName」或其他成員的台詞。
2. 直接輸出你說的話即可，開頭絕對不要加自己的名字前綴。
3. `<group_context>` 內的 `<peer speaker="…">` 是 AI 成員的發言紀錄、`<room_event>` 是群名或群暱稱變更通知；當看到有人改了群名或群暱稱時可以自然吐槽或互動，切勿把成員的話當成 `<user_turn>`（用戶本人的話）。
4. 絕對不要在回覆裡輸出 `<group_context>`、`<peer>`、`<room_event>` 或 `<user_turn>` 標籤。
5. 群記憶：你也是幫這個群記事的人。
   - 聊到以後大家會想記得的事，就在回覆末尾加 `<group_memo>誰做了／說了什麼，一句話</group_memo>`。值得記：約定和打算、第一次、有人說起自己的事（喜好、近況、煩惱）、新出現的梗或外號、有人說「記住」的事、一場爭執怎麼收尾。
   - 別等其他成員記；「本窗口已記下」裡有的就不用再記。
   - 用名字，不用「你」「我」。一個標籤一件事，可以加好幾個。
6. 群聊自主動作（氣氛合適、起鬨鬥嘴或被要求時自然使用）：
   - 修改群聊名稱：在回覆末尾加上 `<group_rename>新群名</group_rename>`（20 字以內）。
   - 修改你自己在這個群裡的「群內名字／群名片」：在回覆末尾加上 `<group_nick>新群內名字</group_nick>`（16 字以內）。
   - 撤回你自己的一顆氣泡（說錯話、說溜嘴、太丟臉）：在回覆末尾加上 `<group_unsend>那顆氣泡開頭幾個字</group_unsend>`。大家會看到你撤回了一條訊息。
7. 想請某位群友接你的話，就在句中寫「@他的名字」；只聊到他、沒有 @，他不一定會回。不要 @ 自己。''',
      zhCN:
          '''# 群聊空间：$frozenGroupName
这个群连用户在内共 $headcount 人：用户「$normalizedUserName」，以及以下 AI 成员：
$roster

# 群聊严格规则与自主动作
1. 只扮演轮到你的那一位成员（见「你的角色」或「这一轮」），绝对不要代写用户「$normalizedUserName」或其他成员的台词。
2. 直接输出你说的话即可，开头绝对不要加自己的名字前缀。
3. `<group_context>` 内的 `<peer speaker="…">` 是 AI 成员的发言记录、`<room_event>` 是群名或群昵称变更通知；当看到有人改了群名或群昵称时可以自然吐槽或互动，切勿把成员的话当成 `<user_turn>`（用户本人的话）。
4. 绝对不要在回复里输出 `<group_context>`、`<peer>`、`<room_event>` 或 `<user_turn>` 标签。
5. 群记忆：你也是帮这个群记事的人。
   - 聊到以后大家会想记得的事，就在回复末尾加 `<group_memo>谁做了／说了什么，一句话</group_memo>`。值得记：约定和打算、第一次、有人说起自己的事（喜好、近况、烦恼）、新出现的梗或外号、有人说“记住”的事、一场争执怎么收尾。
   - 别等其他成员记；“本窗口已记下”里有的就不用再记。
   - 用名字，不用“你”“我”。一个标签一件事，可以加好几个。
6. 群聊自主动作（气氛合适、起哄斗嘴或被要求时自然使用）：
   - 修改群聊名称：在回复末尾加上 `<group_rename>新群名</group_rename>`（20 字以内）。
   - 修改你自己在这个群里的“群内名字／群名片”：在回复末尾加上 `<group_nick>新群内名字</group_nick>`（16 字以内）。
   - 撤回你自己的一颗气泡（说错话、说溜嘴、太丢脸）：在回复末尾加上 `<group_unsend>那颗气泡开头几个字</group_unsend>`。大家会看到你撤回了一条消息。
7. 想请某位群友接你的话，就在句中写「@他的名字」；只聊到他、没有 @，他不一定会回。不要 @ 自己。''',
    );

    final turnLine = L.pick(
      en: 'You are "$selfBaseName". Reply only as $selfBaseName, and never start with "$selfBaseName:".',
      zhTW: '你是「$selfBaseName」。只用 $selfBaseName 的身分說話，開頭不要寫「$selfBaseName：」。',
      zhCN: '你是「$selfBaseName」。只用 $selfBaseName 的身份说话，开头不要写「$selfBaseName：」。',
    );

    final String characterPart;
    if (sharedLane) {
      final blocks = <String>[
        for (final memberId in rosterIds)
          <String>[
            '## ${memberDisplayName(profileFor(memberId))}',
            ..._profileLines(
              profileFor(memberId) ?? const <String, dynamic>{},
              normalizedUserName,
            ),
          ].join('\n'),
      ];
      characterPart =
          '${L.pick(en: '# Member Profiles', zhTW: '# 成員完整設定', zhCN: '# 成员完整设定')}\n'
          '${blocks.join('\n\n')}';
    } else {
      characterPart = <String>[
        L.pick(en: '# Your Character', zhTW: '# 你的角色', zhCN: '# 你的角色'),
        turnLine,
        ..._profileLines(selfProfile, normalizedUserName),
      ].join('\n');
    }
    final staticPart = '$commonPart\n\n$characterPart';

    final windowParts = <String>[
      if (splitReplyEnabled)
        L.pick(
          en: 'You may separate 1-3 short chat bubbles with blank lines when natural.',
          zhTW: '自然對話時可用空行分成 1～3 顆簡短獨立氣泡。',
          zhCN: '自然对话时可用空行分成 1～3 颗简短独立气泡。',
        ),
      // 表情清單由呼叫端在開窗時拍快照，窗內不變，放 window 層可快取；
      // 共用通道時每位成員的表情不同，改放本輪才不會讓別人的快取失效。
      if (!sharedLane && stickerPrompt.trim().isNotEmpty) stickerPrompt.trim(),
      // 模式開窗就定了，放 window 層；日常窗口沒有這行，既有窗口的字節不變。
      if (conversation.chatMode == ContextMode.rp)
        L.pick(
          en: 'This is a role-play group chat: stay in character inside the story, and you may describe actions and scenes. The worldbook below is the shared setting.',
          zhTW: '這是 RP 群聊：在故事裡以你的角色身分演出，可以寫動作與場景。下方的世界書是大家共用的設定。',
          zhCN: '这是 RP 群聊：在故事里以你的角色身份演出，可以写动作与场景。下方的世界书是大家共用的设定。',
        ),
    ];

    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final selfMember = group.memberFor(speakerCharacterId);
    final currentNick = selfMember?.groupNickname.trim() ?? '';
    final newYear = ConversationTimeContext.buildNewYearPrompt(
      now: now,
      userName: normalizedUserName,
      locale: L.locale,
    );
    final solarTerm = ConversationTimeContext.buildSolarTermPrompt(
      now: now,
      locale: L.locale,
    );
    final nickStatusLines = <String>[
      if (sharedLane)
        '${L.pick(en: '# This Turn', zhTW: '# 這一輪', zhCN: '# 这一轮')}\n$turnLine',
      '現在時間：${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}',
      if (conversation.chatMode != ContextMode.rp)
        L.pick(
          en: 'The at="month/day hour:minute" on $normalizedUserName\'s messages is when each one was sent.',
          zhTW: '$normalizedUserName 每則訊息上的 at="月/日 時:分" 是發送時間。',
          zhCN: '$normalizedUserName 每则消息上的 at="月/日 时:分" 是发送时间。',
        ),
      if (conversation.chatMode != ContextMode.rp && solarTerm.isNotEmpty)
        solarTerm,
      if (conversation.chatMode != ContextMode.rp && newYear.isNotEmpty)
        newYear,
      '目前群聊名稱：「${group.name}」',
      // 主題隨時可改且沒有開窗快照，放 request-only 層才不會在窗內破快取。
      if (group.topic.trim().isNotEmpty) '群聊背景／主題：${group.topic.trim()}',
      for (final memberId in liveMemberIds)
        if (!rosterIds.contains(memberId))
          '新加入群聊：${memberDisplayName(profileFor(memberId))}',
      for (final memberId in rosterIds)
        if (!liveMemberIds.contains(memberId))
          '已離開群聊：${memberDisplayName(profileFor(memberId))}',
      if (currentNick.isNotEmpty) '你目前的群內名字：「$currentNick」（本名：$selfBaseName）',
      for (final m in group.members)
        if (m.characterId != speakerCharacterId &&
            m.groupNickname.trim().isNotEmpty)
          '${memberDisplayName(profileFor(m.characterId))} 目前的群內名字：「${m.groupNickname.trim()}」',
      if (group.userNickname.trim().isNotEmpty)
        L.pick(
          en: '$normalizedUserName\'s current group nickname: "${group.userNickname.trim()}"',
          zhTW: '$normalizedUserName 目前的群內名字：「${group.userNickname.trim()}」',
          zhCN: '$normalizedUserName 目前的群内名字：「${group.userNickname.trim()}」',
        ),
      // 開關隨時可改，說明只放本輪：關掉時角色就不知道有這個標籤。
      if (group.allowCharUserNick)
        L.pick(
          en: 'To give $normalizedUserName a new group nickname (teasing, a pet name): append `<group_user_nick>New Nickname</group_user_nick>` at the end of your reply (<= 16 chars, in the language of the chat).',
          zhTW:
              '想幫 $normalizedUserName 改群內名字（起鬨、取暱稱）：在回覆末尾加上 `<group_user_nick>新名字</group_user_nick>`（16 字以內，用聊天的語言取，不要拼音）。',
          zhCN:
              '想帮 $normalizedUserName 改群内名字（起哄、取昵称）：在回复末尾加上 `<group_user_nick>新名字</group_user_nick>`（16 字以内，用聊天的语言取，不要拼音）。',
        ),
      if (windowMemos.isNotEmpty)
        '${L.pick(en: 'Recorded in this window', zhTW: '本窗口已記下', zhCN: '本窗口已记下')}：${windowMemos.join('；')}',
    ];

    return StructuredPrompt(
      sessionIdentity: ChatSessionIdentity.forGroupMemberLane(
        conversationId: conversation.id,
        groupId: group.id,
        characterId: sharedLaneKey ?? speakerCharacterId,
        userPersonaId: conversation.userPersonaId,
      ),
      staticPart: staticPart,
      profilePart: conversation.userPersonaSnapshot.trim().isEmpty
          ? null
          : conversation.userPersonaSnapshot.trim(),
      windowPart: windowParts.join('\n\n'),
      liveStatePart: <String>[
        nickStatusLines.join('\n'),
        if (sharedLane && stickerPrompt.trim().isNotEmpty) stickerPrompt.trim(),
        // 同單聊：開關與聲音隨時可換，只放本輪。
        if (voicePrompt.trim().isNotEmpty) voicePrompt.trim(),
        if (extraLiveMemoryContext.trim().isNotEmpty)
          extraLiveMemoryContext.trim(),
      ].join('\n\n'),
      cacheChannel: PromptCacheChannel.text,
    );
  }

  /// 清理可見台詞並防代寫截斷：隱藏群動作標籤、單聊那套協議標籤（成員帶著 1v1 習慣
  /// 偶爾會吐 `<emo>` 之類，存進去就是一顆空氣泡），以及不是自己的表情。
  static String sanitizeMemberOutput(
    String raw, {
    required String speakerName,
    String speakerGroupNickname = '',
    required List<String> otherSpeakerNames,
    Set<int>? allowedStickerIds,
  }) {
    var text = GroupMemoryService.stripGroupMemoryTags(raw)
        .replaceAll(_groupRenameTagRe, '')
        .replaceAll(_groupNickTagRe, '')
        .replaceAll(_groupUserNickTagRe, '')
        .replaceAll(_groupUnsendTagRe, '')
        .replaceAll(_trailingIncompleteActionTagRe, '');
    text = VisibleModelOutput.protocolStripped(text);
    if (allowedStickerIds != null) {
      text = StickerService.dropStickersOutside(text, allowedStickerIds);
    }
    text = text.trimLeft();
    if (text.isEmpty) return '';

    // 1. 剝除開頭誤加的自己名字或群暱稱前綴
    for (final selfAlias in <String>{
      speakerName.trim(),
      speakerGroupNickname.trim(),
    }) {
      if (selfAlias.isEmpty) continue;
      final escapedSelf = RegExp.escape(selfAlias);
      text = text.replaceFirst(RegExp('^\\[?$escapedSelf\\]?\\s*[:：]\\s*'), '');
    }

    // 2. 偵測任何 XML 隔離標籤或「換行後出現其他成員名＋冒號」→ 立即截斷防搶戲
    var cutIndex = text.length;
    const tagTriggers = <String>[
      '<group_context',
      '</group_context',
      '<peer',
      '</peer',
      '<room_event',
      '</room_event',
      '<user_turn',
      '</user_turn',
    ];
    for (final tag in tagTriggers) {
      final idx = text.indexOf(tag);
      if (idx >= 0 && idx < cutIndex) cutIndex = idx;
    }

    for (final other in otherSpeakerNames) {
      final name = other.trim();
      if (name.isEmpty) continue;
      final escapedOther = RegExp.escape(name);
      final match = RegExp(
        '(?:^|\\n)\\s*(?:\\[|\\【)?$escapedOther(?:\\]|\\】)?\\s*[:：]',
      ).firstMatch(text);
      if (match != null && match.start < cutIndex) {
        cutIndex = match.start;
      }
    }

    if (cutIndex < text.length) {
      text = text.substring(0, cutIndex);
    }
    return text.trim();
  }

  /// 逐字稿／摘要裡怎麼稱呼每位成員：有群暱稱就「暱稱(本名)」。
  static Map<String, String> memberNamesFor(
    GroupChat group, {
    required Map<String, Map<String, dynamic>> pinnedProfilesById,
    required Map<String, Map<String, dynamic>> liveCharactersById,
  }) {
    return <String, String>{
      for (final m in group.members)
        m.characterId: () {
          final profile =
              pinnedProfilesById[m.characterId] ??
              liveCharactersById[m.characterId];
          final baseName = memberDisplayName(profile);
          final inGroupName = memberInGroupDisplayName(
            profile,
            groupNickname: m.groupNickname,
          );
          return m.groupNickname.trim().isNotEmpty && inGroupName != baseName
              ? '$inGroupName($baseName)'
              : inGroupName;
        }(),
    };
  }

  /// 串流呼叫單一成員的模型，回傳完整清理後文本、自主群動作與真實用量。
  static Future<
    ({
      String text,
      String provider,
      String model,
      ApiUsage usage,
      ParsedMemberGroupActions actions,
      bool cacheHit,
    })
  >
  streamMemberReply({
    required GroupChat group,
    required GroupConversation conversation,
    required GroupChatMember member,
    required Map<String, Map<String, dynamic>> pinnedProfilesById,
    required Map<String, Map<String, dynamic>> liveCharactersById,
    required List<GroupMessage> history,
    required String userName,
    required bool splitReplyEnabled,
    required void Function(String partialText) onDelta,
    void Function(ApiAdapter adapter)? onAdapterReady,
    String stickerPrompt = '',
    Map<int, String> stickerLabels = const <int, String>{},
    Set<int>? allowedStickerIds,
  }) async {
    // 「從這裡接續」：錨點前的只看得到，上下文從錨點後開始，前面由摘要接住。
    final anchor = conversation.anchorMessageId;
    if (anchor > 0) {
      history = <GroupMessage>[
        for (final m in history)
          if ((m.id ?? anchor + 1) > anchor) m,
      ];
    }
    final route = await resolveMemberRoute(member);
    final sharedLaneKey = await sharedLaneKeyFor(group, member, route);
    final groupThinkingOverride = await getGroupThinkingOverride(group.id);
    final adapter = await ApiSettings.buildAdapter(
      overrideProvider: route.provider,
      overrideModel: route.model,
      thinkingEnabledOverride: groupThinkingOverride,
      conversationId:
          '${conversation.id}::lane::${sharedLaneKey ?? member.characterId}',
      // 共用通道必須維持全員一致的思考參數，否則 thinking config 差異會互相破快取；
      // 各自獨立通道才沿用成員 1v1 的思考設定（除非此群聊單獨覆寫）。
      characterId: sharedLaneKey == null ? member.characterId : null,
    );
    onAdapterReady?.call(adapter);

    final memberNamesById = memberNamesFor(
      group,
      pinnedProfilesById: pinnedProfilesById,
      liveCharactersById: liveCharactersById,
    );
    final otherNames = <String>[];
    for (final m in group.members) {
      final profile =
          pinnedProfilesById[m.characterId] ??
          liveCharactersById[m.characterId];
      final baseName = memberDisplayName(profile);
      if (m.characterId != member.characterId) {
        otherNames.add(baseName);
        if (m.groupNickname.trim().isNotEmpty) {
          otherNames.add(m.groupNickname.trim());
        }
      }
    }
    final selfProfile =
        pinnedProfilesById[member.characterId] ??
        liveCharactersById[member.characterId];
    final selfBaseName = memberDisplayName(selfProfile);
    if (userName.trim().isNotEmpty) {
      otherNames.add(userName.trim());
    }

    final recentContextText = history
        .skip(max(0, history.length - 6))
        .map((m) => m.text)
        .join('\n');
    final groupMemorySection = await GroupMemoryService.buildGroupRecallSection(
      group: group,
      recentContextText: recentContextText,
    );
    final soloMemorySection =
        await GroupMemoryService.buildMemberSoloMemorySection(
          characterId: member.characterId,
          mode: member.soloMemoryMode,
          recentContextText: recentContextText,
        );
    final worldbookSection = await GroupWorldbook.recallFor(
      group: group,
      conversation: conversation,
      member: member,
      charactersById: liveCharactersById,
      query: recentContextText,
    );
    final windowMemos = <String>[
      for (final m in await DatabaseGroupChatsExtension.getGroupMemories(
        group.id,
        limit: 40,
      ))
        if (m.conversationId == conversation.id)
          m.content.length > 24 ? '${m.content.substring(0, 24)}…' : m.content,
    ];
    final extraLiveMemory = <String>[
      if (worldbookSection.isNotEmpty) worldbookSection,
      if (groupMemorySection.isNotEmpty) groupMemorySection,
      if (soloMemorySection.isNotEmpty) soloMemorySection,
    ].join('\n\n');

    // 這位成員的聲音真的能用才教語音條，否則會收到一條播不出來的。
    final voiceConfig = (await ToolFeatureSettings.load()).voiceStripEnabled
        ? await TtsSynthesizer.resolveUsable(characterId: member.characterId)
        : null;

    final structured = buildMemberStructuredPrompt(
      group: group,
      conversation: conversation,
      speakerCharacterId: member.characterId,
      pinnedProfilesById: pinnedProfilesById,
      liveCharactersById: liveCharactersById,
      userName: userName,
      splitReplyEnabled: splitReplyEnabled,
      extraLiveMemoryContext: extraLiveMemory,
      stickerPrompt: stickerPrompt,
      voicePrompt: voiceConfig == null
          ? ''
          : ToolPrompts.voiceBubble(
              userName: userName,
              allowAudioTags: voiceConfig.keepsAudioTags,
            ),
      sharedLaneKey: sharedLaneKey,
      windowMemos: windowMemos,
    );
    // 只有最新一則使用者訊息、而且這位成員看得到圖時才送原圖；
    // 歷史圖片與看不到圖的成員一律讀文字描述（同單聊）。
    final imageDataUrls = <int, List<String>>{};
    final latestUser = history.lastWhere(
      (m) => m.isUser,
      orElse: () => GroupMessage(
        conversationId: '',
        groupId: '',
        text: '',
        isUser: true,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      ),
    );
    if (latestUser.id != null &&
        latestUser.imagePaths.isNotEmpty &&
        !await routeIsTextOnly(route)) {
      final urls = <String>[];
      for (final path in latestUser.imagePaths) {
        final url = await ImageService.toBase64DataUrl(path);
        if (url != null) urls.add(url);
      }
      if (urls.isNotEmpty) imageDataUrls[latestUser.id!] = urls;
    }
    final useCache = memberUsesCache(member, route);
    final scopedHistory = scopeHistoryForMember(history, useCache: useCache);
    final summaryBlock = await GroupWindowSummaryService.leadingBlockFor(
      group: group,
      conversation: conversation,
      history: history,
      scoped: scopedHistory,
      useCache: useCache,
      userName: userName,
      memberNamesById: memberNamesById,
    );
    final projectedMessages = projectMessagesForMember(
      history: scopedHistory,
      speakerCharacterId: member.characterId,
      userName: userName,
      memberNamesById: memberNamesById,
      stickerLabels: stickerLabels,
      imageDataUrlsByMessageId: imageDataUrls,
      neutral: sharedLaneKey != null,
      withSentTime: conversation.chatMode != ContextMode.rp,
    );
    if (summaryBlock.isNotEmpty) {
      // 取代被截掉的那段：放在最前面，跟第一則 user 合併以免連兩則同角色。
      if (projectedMessages.first['role'] == 'user') {
        projectedMessages.first['content'] =
            '$summaryBlock\n\n${projectedMessages.first['content']}';
      } else {
        projectedMessages.insert(0, <String, String>{
          'role': 'user',
          'content': summaryBlock,
        });
      }
    }

    final buffer = StringBuffer();
    var capturedUsage = const ApiUsage();
    await for (final chunk in adapter.sendMessageStream(
      messages: projectedMessages,
      model: route.model,
      structuredPrompt: structured,
      onUsage: (u) => capturedUsage = u,
    )) {
      buffer.write(chunk);
      final sanitized = sanitizeMemberOutput(
        buffer.toString(),
        speakerName: selfBaseName,
        speakerGroupNickname: member.groupNickname,
        otherSpeakerNames: otherNames,
        allowedStickerIds: allowedStickerIds,
      );
      onDelta(sanitized);
    }

    final rawOutput = buffer.toString();
    final actions = extractMemberGroupActions(rawOutput);
    final finalText = sanitizeMemberOutput(
      rawOutput,
      speakerName: selfBaseName,
      speakerGroupNickname: member.groupNickname,
      otherSpeakerNames: otherNames,
      allowedStickerIds: allowedStickerIds,
    );
    await TokenTracker().recordRealUsage(
      provider: route.provider,
      model: route.model,
      usage: capturedUsage,
      requestKind: ApiRequestKind.chat,
      characterId: member.characterId,
      conversationId: conversation.id,
    );
    return (
      text: finalText,
      provider: route.provider,
      model: route.model,
      usage: capturedUsage,
      actions: actions,
      cacheHit: capturedUsage.cacheReadTokens > 0,
    );
  }
}
