import '../memory/database.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../models/memory.dart';
import '../utils/character_display_name.dart';
import 'locale_strings.dart';

/// 群聊記憶與三段式 1v1 記憶調用服務：
/// 1. 解析／清理 `<group_memo>...</group_memo>` 群共享記憶；
/// 2. 在群聊內依每個成員的 `SoloMemoryAccessMode`（隔離／默契／全開）注入本群記憶與 1v1 記憶；
/// 3. 在 1v1 單聊內，只在聊到群或同群過的人時，召回這位角色自己記得的群記憶。
class GroupMemoryService {
  static final RegExp _groupMemoTagRe = RegExp(
    r'<group_(?:memo|memory)\b[^>]*>([\s\S]*?)</group_(?:memo|memory)\s*>',
    caseSensitive: false,
  );
  static final RegExp _trailingIncompleteMemoTagRe = RegExp(
    r'<(?:/?group_(?:memo|memory)[a-z_]*\b[\s\S]*|/?group_m[a-z_]*)$',
    caseSensitive: false,
  );

  /// 提取角色在群聊中記錄的 `<group_memo>` 內容。
  static List<String> extractGroupMemories(String raw) {
    final items = <String>[];
    final seen = <String>{};
    for (final match in _groupMemoTagRe.allMatches(raw)) {
      final cleaned = (match.group(1) ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleaned.length < 4) continue;
      final capped = cleaned.length > 220 ? cleaned.substring(0, 220) : cleaned;
      if (seen.add(capped.toLowerCase())) {
        items.add(capped);
      }
    }
    return items;
  }

  /// 剝除已完成與串流半截的 `<group_memo>` 標籤，確保不外露在聊天氣泡裡。
  static String stripGroupMemoryTags(String raw) {
    return raw
        .replaceAll(_groupMemoTagRe, '')
        .replaceAll(_trailingIncompleteMemoTagRe, '');
  }

  /// 在群聊內構建「本群共同記憶」區塊（放進 request-only liveStatePart，不破 Cache）。
  static Future<String> buildGroupRecallSection({
    required GroupChat group,
    required String recentContextText,
    int maxItems = 6,
  }) async {
    final memories = await DatabaseGroupChatsExtension.getGroupMemories(
      group.id,
      limit: 40,
    );
    if (memories.isEmpty) return '';

    final queryTokens = _extractTokens(recentContextText);
    final scored = <({GroupMemory memory, double score})>[];
    for (var i = 0; i < memories.length; i++) {
      final m = memories[i];
      final overlap = _overlapScore(queryTokens, '${m.content} ${m.keywords}');
      final recencyBonus = (memories.length - i) * 0.05;
      final importanceBonus = m.importance * 0.6;
      scored.add((
        memory: m,
        score: overlap * 3.0 + importanceBonus + recencyBonus,
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    final picked = scored.take(maxItems).map((e) => e.memory).toList();
    if (picked.isEmpty) return '';

    final header = L.pick(
      en: '[Shared Group Memories for "${group.name}"]',
      zhTW: '【本群「${group.name}」的共同記憶】',
      zhCN: '【本群「${group.name}」的共同记忆】',
    );
    return '$header\n${picked.map((m) => '- ${m.content}').join('\n')}';
  }

  /// 在群聊內依「該成員專屬的 3 選 1 開關」構建他的 1v1 單聊記憶區塊：
  /// - `isolated`（選項 1）：完全不調用，回傳空字串；
  /// - `discreet`（選項 2，預設）：僅本人腦內小額知情（最多 3 條），看場合保密不亂爆料；
  /// - `full`（選項 3）：完整調用（最多 8 條），可自由在群裡自然提起／主動 cue。
  static Future<String> buildMemberSoloMemorySection({
    required String characterId,
    required SoloMemoryAccessMode mode,
    required String recentContextText,
  }) async {
    if (mode == SoloMemoryAccessMode.isolated) return '';

    final active = await DatabaseHelper.getAllActiveMemories(
      characterId: characterId,
      contextMode: ContextMode.daily,
    );
    if (active.isEmpty) return '';

    final queryTokens = _extractTokens(recentContextText);
    final scored = <({Memory memory, double score})>[];
    for (final m in active) {
      final content = m.content.trim();
      if (content.isEmpty) continue;
      final overlap = _overlapScore(
        queryTokens,
        '${m.content} ${m.triggers} ${m.category}',
      );
      final pinBonus = m.isPinned ? 2.4 : 0.0;
      final permBonus = m.isPermanent ? 1.5 : 0.0;
      final weightBonus =
          m.emotionWeight * 0.5 + (m.mentionCount > 0 ? 0.3 : 0.0);
      scored.add((
        memory: m,
        score: overlap * 3.5 + pinBonus + permBonus + weightBonus,
      ));
    }
    if (scored.isEmpty) return '';
    scored.sort((a, b) => b.score.compareTo(a.score));

    final cap = mode == SoloMemoryAccessMode.full ? 8 : 3;
    final picked = scored.take(cap).map((e) => e.memory).toList();
    if (picked.isEmpty) return '';

    final lines = picked.map((m) => '- ${m.content.trim()}').join('\n');
    if (mode == SoloMemoryAccessMode.discreet) {
      return L.pick(
        en:
            '''[Your Private 1v1 Memories with the User (Discreet Mode — ONLY you know these; other group members do NOT)]
$lines
(Keep these private memories in mind for subtle warmth, inside understanding, or quiet care, but be discreet in front of other group members — do NOT blurt out private secrets carelessly.)''',
        zhTW:
            '''【你與用戶私下的 1v1 記憶（默契保密模式・僅你本人知情，其他群成員不知情）】
$lines
（以上是你與用戶私下相處的記憶：心裡有數、可暗戳戳體貼、護短或心領神會，但在群裡請看場合拿捏分寸，不要隨便對其他群成員爆料或說漏嘴。）''',
        zhCN:
            '''【你与用户私下的 1v1 记忆（默契保密模式・仅你本人知情，其他群成员不知情）】
$lines
（以上是你与用户私下相处的记忆：心里有数、可暗戳戳体贴、护短或心领神会，但在群里请看场合拿捏分寸，不要随便对其他群成员爆料或说漏嘴。）''',
      );
    }

    return L.pick(
      en:
          '''[Your 1v1 Memories with the User (Full Access — you may freely reference or cue these in the group)]
$lines
(You may naturally mention, continue, or playfully cue your shared 1v1 memories with the user in this group chat when relevant.)''',
      zhTW:
          '''【你與用戶的 1v1 記憶（完全調用模式・允許在群聊自然提起或主動 cue）】
$lines
（你可以在群聊中自然提起、延續或主動 cue 你們 1v1 私下聊過的事與共同經歷。）''',
      zhCN:
          '''【你与用户的 1v1 记忆（完全调用模式・允许在群聊自然提起或主动 cue）】
$lines
（你可以在群聊中自然提起、延续或主动 cue 你们 1v1 私下聊过的事与共同经历。）''',
    );
  }

  /// 叫得出這位角色的名字：本名、備註、目前與歷次群暱稱。
  /// 單字名太容易誤中（內容裡出現那個字就算），只在它是群暱稱時才認。
  static Set<String> aliasesFor({
    required Map<String, dynamic>? row,
    Iterable<String> groupNicknames = const <String>[],
    Iterable<String> spokenNames = const <String>[],
  }) {
    final baseNames = <String>{
      (row?['name']?.toString() ?? '').trim(),
      (row?['remark']?.toString() ?? '').trim(),
      if (row != null) characterCardDisplayName(row).trim(),
    };
    final nicknames = <String>{
      for (final n in groupNicknames) n.trim(),
      for (final n in spokenNames) n.trim(),
    }..removeAll(baseNames);
    return <String>{
      for (final n in baseNames)
        if (n.length >= 2) n,
      for (final n in nicknames)
        if (n.isNotEmpty) n,
    };
  }

  /// 「關於誰」：內容提到哪些成員的名字就算，不用模型另外標。
  static List<String> aboutIdsFor(
    String content,
    Map<String, Set<String>> aliasesById,
  ) {
    final lower = content.toLowerCase();
    return <String>[
      for (final entry in aliasesById.entries)
        if (entry.value.any((a) => lower.contains(a.toLowerCase()))) entry.key,
    ];
  }

  /// 群裡寫記憶時用：這個群每位成員（含已退出）叫得出的名字。
  static Future<Map<String, Set<String>>> groupAliases(GroupChat group) async {
    final departed =
        (await DatabaseGroupChatsExtension.getGroupDepartures())[group.id] ??
        const <String>{};
    final spoken = await DatabaseGroupChatsExtension.getMemberNameHistory(
      groupId: group.id,
    );
    final result = <String, Set<String>>{};
    for (final id in <String>{
      for (final m in group.members) m.characterId,
      ...departed,
    }) {
      final row = await DatabaseHelper.getCharacter(id);
      result[id] = aliasesFor(
        row: row,
        groupNicknames: <String>[?group.memberFor(id)?.groupNickname],
        spokenNames: spoken[id] ?? const <String>{},
      );
    }
    return result;
  }

  static const List<String> _groupCues = <String>[
    '群裡',
    '群里',
    '群聊',
    '上次大家',
    '大家上次',
    'group chat',
  ];
  static const List<String> _recentCues = <String>[
    '上次',
    '上回',
    '那次',
    'last time',
  ];

  /// 1v1 單聊裡的群記憶召回。
  /// - 什麼時候翻：話裡有群的線索（「群裡」、群名），或說到一個跟這位角色
  ///   同群過的人（目前在的、已退出的都算）；說到沒同群過的人不翻，因為不會有共同記憶。
  /// - 只給這位角色自己記得的；先找跟所有被提到的人都有關的，找不到退一步，
  ///   並寫明這條只有誰，免得模型把兩件事拼成一件。
  /// - 一個群一段，標題寫群名和誰在、誰已退出；都在的群排前面。說了「上次」就按時間。
  /// 只是本地搜尋，結果放每輪另外帶的那層，不影響快取。
  static Future<String> buildSoloSecondaryGroupRecallPrompt({
    required String characterId,
    required String userMessageText,
    int maxItems = 6,
  }) async {
    final query = userMessageText.trim();
    if (query.isEmpty) return '';
    final remembered =
        await DatabaseGroupChatsExtension.getGroupMemoriesRememberedBy(
          characterId,
        );
    if (remembered.isEmpty) return '';

    final groups = await DatabaseGroupChatsExtension.getGroupChats();
    final departures = await DatabaseGroupChatsExtension.getGroupDepartures();
    bool everIn(GroupChat g, String id) =>
        g.memberFor(id) != null || (departures[g.id]?.contains(id) ?? false);
    final sharedGroups = <String, GroupChat>{
      for (final g in groups)
        if (everIn(g, characterId)) g.id: g,
    };
    if (sharedGroups.isEmpty) return '';

    final allChars = await DatabaseHelper.getCharacters();
    final charById = <String, Map<String, dynamic>>{
      for (final c in allChars) (c['id']?.toString() ?? ''): c,
    };
    final spoken = await DatabaseGroupChatsExtension.getMemberNameHistory();
    final lower = query.toLowerCase();

    // 誰跟這位角色同群過；被提到的只算這些人。
    final peers = <String>{
      for (final g in sharedGroups.values) ...<String>[
        for (final m in g.members) m.characterId,
        ...?departures[g.id],
      ],
    }..remove(characterId);
    final mentioned = <String>{
      for (final id in peers)
        if (aliasesFor(
          row: charById[id],
          groupNicknames: <String>[
            for (final g in sharedGroups.values)
              ?g.memberFor(id)?.groupNickname,
          ],
          spokenNames: spoken[id] ?? const <String>{},
        ).any((a) => lower.contains(a.toLowerCase())))
          id,
    };
    final namedGroupIds = <String>{
      for (final g in sharedGroups.values)
        if (g.name.trim().length >= 2 &&
            lower.contains(g.name.trim().toLowerCase()))
          g.id,
    };
    final hasCue = _groupCues.any(lower.contains);
    if (mentioned.isEmpty && namedGroupIds.isEmpty && !hasCue) return '';

    final wantRecent = _recentCues.any(lower.contains);
    final tokens = _extractTokens(query);
    final scored =
        <({GroupMemory memory, Set<String> covered, double score})>[];
    for (var i = 0; i < remembered.length; i++) {
      final memory = remembered[i];
      if (!sharedGroups.containsKey(memory.groupId)) continue;
      if (namedGroupIds.isNotEmpty && !namedGroupIds.contains(memory.groupId)) {
        continue;
      }
      final related = <String>{...memory.aboutIds, ...memory.rememberedBy};
      final covered = mentioned.where(related.contains).toSet();
      if (mentioned.isNotEmpty && covered.isEmpty) continue;
      final full = covered.length == mentioned.length;
      final recency = wantRecent
          ? (remembered.length - i) / remembered.length * 4
          : 0.0;
      scored.add((
        memory: memory,
        covered: covered,
        score:
            (full ? 10.0 : covered.length * 2.0) +
            _overlapScore(tokens, '${memory.content} ${memory.keywords}') * 3 +
            memory.importance * 0.3 +
            recency,
      ));
    }
    if (scored.isEmpty) return '';
    scored.sort((a, b) => b.score.compareTo(a.score));
    final picked = scored.take(maxItems).toList(growable: false);

    String nameOf(String id) => id == characterId
        ? L.pick(en: 'you', zhTW: '你', zhCN: '你')
        : characterCardDisplayName(charById[id] ?? const <String, dynamic>{});
    String joinNames(List<String> ids) {
      final names = ids.map(nameOf).toList();
      if (names.length <= 1) return names.join();
      final and = L.pick(en: ' and ', zhTW: ' 和 ', zhCN: ' 和 ');
      final sep = L.pick(en: ', ', zhTW: '、', zhCN: '、');
      return '${names.sublist(0, names.length - 1).join(sep)}$and${names.last}';
    }

    final locked = <String>[characterId, ...mentioned];
    final byGroup =
        <
          String,
          List<({GroupMemory memory, Set<String> covered, double score})>
        >{};
    for (final item in picked) {
      byGroup.putIfAbsent(item.memory.groupId, () => []).add(item);
    }
    final sections = <({bool allPresent, String text})>[];
    for (final entry in byGroup.entries) {
      final group = sharedGroups[entry.key]!;
      final inGroup = locked.where((id) => everIn(group, id)).toList();
      final left = inGroup.where((id) => group.memberFor(id) == null).toList();
      final status = left.isEmpty
          ? L.pick(
              en: '${joinNames(inGroup)} ${inGroup.length > 1 ? 'are all in' : 'is in'}',
              zhTW: inGroup.length > 1 ? '${joinNames(inGroup)} 都在' : '你在',
              zhCN: inGroup.length > 1 ? '${joinNames(inGroup)} 都在' : '你在',
            )
          : L.pick(
              en: '${joinNames(left)} left',
              zhTW: '${joinNames(left)} 已退出',
              zhCN: '${joinNames(left)} 已退出',
            );
      final lines = <String>[
        for (final item in entry.value)
          if (mentioned.length > 1 && item.covered.length < mentioned.length)
            '- ${item.memory.content}${L.pick(en: ' (only ${joinNames([characterId, ...item.covered])}; not ${joinNames(mentioned.difference(item.covered).toList())})', zhTW: '（只有${joinNames([characterId, ...item.covered])}的，沒有${joinNames(mentioned.difference(item.covered).toList())}）', zhCN: '（只有${joinNames([characterId, ...item.covered])}的，没有${joinNames(mentioned.difference(item.covered).toList())}）')}'
          else
            '- ${item.memory.content}',
      ];
      sections.add((
        allPresent: left.isEmpty,
        text: L.pick(
          en: '[${group.name} | $status] related memories\n${lines.join('\n')}',
          zhTW: '【${group.name}｜$status】相關記憶\n${lines.join('\n')}',
          zhCN: '【${group.name}｜$status】相关记忆\n${lines.join('\n')}',
        ),
      ));
    }
    // 現在都在的群放前面，有人退出的放後面；同類保持分數順序。
    final ordered = <String>[
      for (final s in sections)
        if (s.allPresent) s.text,
      for (final s in sections)
        if (!s.allPresent) s.text,
    ];
    return <String>[
      L.pick(
        en: 'Only things you yourself remember from group chats. Use them when relevant; your 1v1 relationship stays the focus.',
        zhTW: '以下只有你自己記得的群聊往事。聊到了自然接上，仍以你們兩人的關係為主。',
        zhCN: '以下只有你自己记得的群聊往事。聊到了自然接上，仍以你们两人的关系为主。',
      ),
      ...ordered,
    ].join('\n\n');
  }

  static Set<String> _extractTokens(String text) {
    final normalized = text.toLowerCase().trim();
    if (normalized.isEmpty) return const <String>{};
    final tokens = <String>{};

    // Latin / numeric words (>= 3 chars)
    for (final m in RegExp(r'[a-z0-9]{3,}').allMatches(normalized)) {
      tokens.add(m.group(0)!);
    }
    // CJK bi-grams for Chinese/Japanese matching without requiring spaces
    for (final run in RegExp(r'[\u4e00-\u9fff]{2,}').allMatches(normalized)) {
      final seg = run.group(0)!;
      if (seg.length <= 4) tokens.add(seg);
      for (var i = 0; i < seg.length - 1; i++) {
        tokens.add(seg.substring(i, i + 2));
      }
    }
    return tokens;
  }

  static double _overlapScore(Set<String> queryTokens, String targetText) {
    if (queryTokens.isEmpty) return 0;
    final targetLower = targetText.toLowerCase();
    var hits = 0.0;
    for (final token in queryTokens) {
      if (targetLower.contains(token)) {
        hits += token.length >= 3 ? 1.2 : 0.6;
      }
    }
    return hits;
  }
}
