import 'dart:math';
import 'database.dart';
import 'retriever.dart';
import '../services/memory_actions.dart';
import '../services/memory_guard_service.dart';

class SpiderWebCore {
  static final Map<String, String> _pendingForceRecallByWindow = {};

  /// 記憶半衰期（角色活躍日），預設 7 天
  static const double _halfLifeDays = 7.0;

  /// 自我揭露類別的超長半衰期（角色活躍日）
  static const double _selfDisclosureHalfLifeDays = 90.0;

  /// 恩典期基礎天數
  static const int _graceBaseDays = 30;

  /// 恩典期上限天數
  static const int _graceCapDays = 90;

  /// 情緒重量對半衰期的倍率：0 普通 ×1、1 重 ×3、2 刻骨銘心 ×6。
  static const List<double> _emotionWeightHalfLifeFactors = <double>[
    1.0,
    3.0,
    6.0,
  ];

  /// 清晰度低於此值即視為「記憶深處」：不再被動帶入，只靠觸發詞、
  /// force_recall 或深處閃回浮上來。記憶本身仍是 active，不會被封存。
  static const double deepMemoryClarity = 0.85;

  static Iterable<String>? _sortedActiveSource;
  static int _sortedActiveSourceLength = -1;
  static List<String> _sortedActiveKeys = const <String>[];

  /// 計算當前記憶的衰減後清晰度 (Ebbinghaus Forgetting Curve)
  /// clarity = 1.0 * (0.5) ^ (active_days / half_life)
  /// 自我揭露類別使用 90 個活躍日半衰期，其他用 7 個活躍日；
  /// 情緒重量再把半衰期拉長（重 ×3、刻骨銘心 ×6），取兩者較長者。
  static double calculateClarity(
    String? lastAccessedStr, {
    String category = '',
    int emotionWeight = 0,
    required Iterable<String> activeDateKeys,
  }) {
    final activeDays = countActiveDaysSince(
      lastAccessedStr,
      activeDateKeys: activeDateKeys,
    );
    if (activeDays <= 0) return 1.0;

    final weightIndex = emotionWeight.clamp(
      0,
      _emotionWeightHalfLifeFactors.length - 1,
    );
    final weightedHalfLife =
        _halfLifeDays * _emotionWeightHalfLifeFactors[weightIndex];
    final halfLife = category == '自我揭露'
        ? max(_selfDisclosureHalfLifeDays, weightedHalfLife)
        : weightedHalfLife;
    return pow(0.5, activeDays / halfLife).toDouble();
  }

  /// Counts distinct active dates strictly after the last activation date.
  /// The day on which a memory was created/mentioned is not counted against
  /// that memory, even if more messages are sent later on the same day.
  static int countActiveDaysSince(
    String? lastAccessedStr, {
    required Iterable<String> activeDateKeys,
  }) {
    final parsed = DateTime.tryParse(lastAccessedStr ?? '');
    if (parsed == null) return 0;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    final referenceKey =
        '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    // 不再封存後活躍記憶只增不減：同一批 activeDateKeys 只排序一次，
    // 之後每條記憶用二分查找，避免 N 條記憶 × D 天的逐一比較。
    final sourceLength = activeDateKeys.length;
    if (!identical(_sortedActiveSource, activeDateKeys) ||
        _sortedActiveSourceLength != sourceLength) {
      _sortedActiveKeys = activeDateKeys.toSet().toList()..sort();
      _sortedActiveSource = activeDateKeys;
      _sortedActiveSourceLength = sourceLength;
    }
    final keys = _sortedActiveKeys;
    var low = 0;
    var high = keys.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (keys[mid].compareTo(referenceKey) > 0) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return keys.length - low;
  }

  /// 計算兩條記憶的情緒共鳴距離 (Euclidean distance)
  /// 距離越小共鳴越強。0 為完全一致。最大距離為 200 * sqrt(2) ≈ 282.8
  static double calculateEmotionalResonance(
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    return sqrt(pow(x2 - x1, 2) + pow(y2 - y1, 2));
  }

  /// 計算孤島恩典天數 = base + floor(log2(mentionCount + 1)) × 7，上限 cap
  static int calculateGraceDays(int mentionCount) {
    final bonus = (log(mentionCount + 1) / ln2).floor() * 7;
    return min(_graceCapDays, _graceBaseDays + bonus);
  }

  /// 觸發記憶（神經傳導）
  /// 當某條記憶被提取時，呼叫此函數更新其 access 時間，並向周圍神經網路廣播提升 clarity。
  /// 同時累加 mention_count，讓恩典期計算有據可依。
  static Future<void> triggerMemory(
    int memoryId, {
    String characterId = 'default',
  }) async {
    final db = await DatabaseHelper.database;
    final nowStr = DateTime.now().toIso8601String();

    // 1. 更新本體觸發時間 + 累加 mention_count
    await db.rawUpdate(
      'UPDATE memories SET last_accessed = ?, mention_count = mention_count + 1 WHERE id = ? AND character_id = ?',
      [nowStr, memoryId, characterId],
    );

    // 2. 獲取相連的記憶 (神經傳導)
    final links = await db.query(
      'spider_web_links',
      where:
          'character_id = ? AND status = ? '
          'AND (memory_id_1 = ? OR memory_id_2 = ?)',
      whereArgs: [characterId, 'confirmed', memoryId, memoryId],
    );

    // 3. 找出相鄰節點的 ID，並更新它們的 last_accessed
    final neighborIds = <int>{};
    for (final link in links) {
      final s = link['memory_id_1'] as int;
      final t = link['memory_id_2'] as int;
      if (s != memoryId) neighborIds.add(s);
      if (t != memoryId) neighborIds.add(t);
    }

    if (neighborIds.isNotEmpty) {
      final placeholders = List.filled(neighborIds.length, '?').join(',');
      // 只傳導給 active 鄰居——已刪（status='deleted'）的殭屍節點不沾光
      await db.rawUpdate(
        "UPDATE memories SET last_accessed = ? WHERE id IN ($placeholders) AND character_id = ? AND status = 'active'",
        [nowStr, ...neighborIds, characterId],
      );
    }
  }

  /// 封存引擎：清理孤島記憶（v87 起不再自動調用）
  /// 遺忘改為「記憶深處」：孤島只是記不太清，不再被封存。
  /// 保留函式供舊測試與手動工具使用。
  /// 孤島 = 沒有蛛網連線的記憶
  /// 恩典期 = f(mention_count)，被激活越多次的記憶恩典期越長
  /// 自我揭露類別永遠豁免封存
  static Future<int> runArchiveEngine({String characterId = 'default'}) async {
    final db = await DatabaseHelper.database;
    // Only daily user-chat dates consume daily spider-memory grace. RP days
    // belong to a separate memory lane and must not age daily memories.
    final activeDateKeys = await DatabaseHelper.getCharacterActiveDateKeys(
      characterId,
    );
    if (activeDateKeys.isEmpty) return 0;

    // 找出所有孤立且活躍的非永久記憶（排除自我揭露）。
    // 孤島判定只計「對端仍 active」的連線：手動刪除是軟刪
    // （status='deleted'，連線保留以便恢復時原地復活），若不過濾，
    // 死節點的殭屍連線會讓活記憶永遠不算孤島、封存引擎整個失效。
    final candidates = await db.rawQuery(
      '''
      SELECT m.id, m.content, m.mode, m.created_at, m.status,
             m.is_permanent, m.category, m.character_id,
             m.last_accessed, m.mention_count
      FROM memories m
      LEFT JOIN spider_web_links l
        ON l.status = 'confirmed' AND ((l.memory_id_1 = m.id AND EXISTS (
              SELECT 1 FROM memories mo
              WHERE mo.id = l.memory_id_2 AND mo.status = 'active'))
        OR (l.memory_id_2 = m.id AND EXISTS (
              SELECT 1 FROM memories mo
              WHERE mo.id = l.memory_id_1 AND mo.status = 'active')))
      WHERE m.character_id = ?
        AND m.status = 'active'
        AND m.is_permanent = 0
        AND m.category != '自我揭露'
        AND l.id IS NULL
    ''',
      [characterId],
    );

    int archivedCount = 0;
    for (final row in candidates) {
      // 用 last_accessed 判定（若為空則用 created_at）。只有角色實際聊天
      // 的日期會累積；離線日期完全凍結。
      final lastAccessedStr = (row['last_accessed'] as String?);
      final referenceTime =
          (lastAccessedStr != null && lastAccessedStr.isNotEmpty)
          ? lastAccessedStr
          : row['created_at']?.toString();

      final mentionCount = row['mention_count'] as int? ?? 0;
      final graceDays = calculateGraceDays(mentionCount);
      final inactiveActiveDays = countActiveDaysSince(
        referenceTime,
        activeDateKeys: activeDateKeys,
      );

      if (inactiveActiveDays >= graceDays) {
        final memId = row['id'] as int;
        // 走正規封存入口
        await DatabaseHelper.archiveMemory(
          memId,
          'spider_web_decay',
          characterId: characterId,
        );
        archivedCount++;
      }
    }

    return archivedCount;
  }

  /// 處理神經網路專屬標籤：`<memo_link>` 和 `<force_recall>`
  static Future<String> processReply(
    String text, {
    String characterId = 'default',
    required String windowId,
  }) async {
    var processed = text;
    final db = await DatabaseHelper.database;

    // 1. 處理 <memo_link>id1,id2</memo_link>
    final linkRegex = RegExp(r'<memo_link>([^<]+)</memo_link>');
    final linkMatches = linkRegex.allMatches(processed).toList();
    for (final match in linkMatches) {
      final content = match.group(1)?.trim() ?? '';
      if (content.isNotEmpty) {
        // 短號 → 真 id（亂編丟棄）+ 去重（[5,5] 自環 → 永不孤島）
        final rawIds = content
            .split(',')
            .map((e) => int.tryParse(e.trim()))
            .whereType<int>()
            .map((shortNo) => Retriever.realIdFor(shortNo, windowId: windowId))
            .whereType<int>()
            .toSet()
            .toList();
        // 只接受「本角色、未刪除」的記憶 id——擋懸空邊與跨角色污染
        final ids = <int>[];
        var mode = 'romance';
        if (rawIds.length >= 2) {
          final ph = List.filled(rawIds.length, '?').join(',');
          final valid = await db.rawQuery(
            "SELECT id, mode FROM memories WHERE id IN ($ph) AND character_id = ? AND status = 'active'",
            [...rawIds, characterId],
          );
          ids.addAll(valid.map((r) => r['id'] as int));
          if (valid.isNotEmpty) mode = valid.first['mode']?.toString() ?? mode;
        }
        if (ids.length >= 2) {
          final proposalId = await MemoryGuardService.proposeLink(
            characterId: characterId,
            mode: mode,
            sourceConversationId: windowId,
            targetIds: ids,
          );
          if (proposalId != null) {
            MemoryActions.registerProposal(
              windowId,
              proposalId: proposalId,
              log: '◌ 提出連線 ${ids.length} 條記憶建議',
            );
          }
        }
      }
    }
    processed = processed.replaceAll(linkRegex, '').trim();

    // 2. 處理 <force_recall>keyword</force_recall>
    final recallRegex = RegExp(r'<force_recall>([^<]+)</force_recall>');
    final recallMatches = recallRegex.allMatches(processed).toList();
    if (recallMatches.isNotEmpty) {
      final keyword = recallMatches.last.group(1)?.trim() ?? '';
      if (keyword.isNotEmpty) {
        _pendingForceRecallByWindow[windowId] = keyword;
      }
    }
    processed = processed.replaceAll(recallRegex, '').trim();

    return processed;
  }

  /// 取出並消耗指定窗口的強行回想關鍵字。
  static String? takePendingForceRecall(String windowId) =>
      _pendingForceRecallByWindow.remove(windowId);

  /// 只讀查看；組 prompt 時不得先消費，否則請求失敗會永久丟失回想。
  static String? peekPendingForceRecall(String windowId) =>
      _pendingForceRecallByWindow[windowId];

  /// 僅在實際送達模型後消費，且避免清掉期間被新值覆蓋的回想。
  static void consumePendingForceRecall(
    String windowId,
    String expectedKeyword,
  ) {
    if (_pendingForceRecallByWindow[windowId] == expectedKeyword) {
      _pendingForceRecallByWindow.remove(windowId);
    }
  }

  static void releaseWindow(String windowId) {
    _pendingForceRecallByWindow.remove(windowId);
  }

  /// memo_merge 連線遷移：舊條們的邊全部重指到合併後的新條。
  /// 不遷移的話每次合併都在剪網——整理越勤網越碎。
  /// 舊邊清除（舊條已被合併取代，不會恢復）；oldIds 彼此間的內部邊
  /// 與會形成自環的邊直接丟棄。
  static Future<void> remapLinksAfterMerge(
    List<int> oldIds,
    int newId, {
    String characterId = 'default',
  }) async {
    if (oldIds.isEmpty) return;
    final db = await DatabaseHelper.database;
    final ph = List.filled(oldIds.length, '?').join(',');
    final edges = await db.rawQuery(
      'SELECT * FROM spider_web_links '
      'WHERE character_id = ? AND '
      '(memory_id_1 IN ($ph) OR memory_id_2 IN ($ph))',
      [characterId, ...oldIds, ...oldIds],
    );
    final oldSet = oldIds.toSet();
    final batch = db.batch();
    for (final e in edges) {
      final status = switch (e['status']?.toString()) {
        'rejected' => 'rejected',
        'suggested' => 'suggested',
        _ => 'confirmed',
      };
      final a = e['memory_id_1'] as int;
      final b = e['memory_id_2'] as int;
      // 另一端：不在舊集合裡的那個；兩端都是舊條 = 內部邊，丟
      final other = oldSet.contains(a) ? b : a;
      if (oldSet.contains(other) || other == newId) continue;
      batch.rawInsert(
        'INSERT OR IGNORE INTO spider_web_links '
        '(character_id, memory_id_1, memory_id_2, created_at, relation_type, '
        'strength, status, source, reason, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          characterId,
          min(newId, other),
          max(newId, other),
          DateTime.now().toIso8601String(),
          e['relation_type']?.toString() ?? 'related',
          (e['strength'] as num?)?.toDouble() ?? 1.0,
          status,
          'merge_remap',
          e['reason']?.toString() ?? '',
          DateTime.now().toIso8601String(),
        ],
      );
    }
    batch.rawDelete(
      'DELETE FROM spider_web_links WHERE character_id = ? AND '
      '(memory_id_1 IN ($ph) OR memory_id_2 IN ($ph))',
      [characterId, ...oldIds, ...oldIds],
    );
    await batch.commit(noResult: true);
  }
}
