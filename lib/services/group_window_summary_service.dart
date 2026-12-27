import 'dart:async';
import 'dart:math';

import '../memory/database.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import 'context_compressor.dart';
import 'group_chat_engine.dart';
import 'locale_strings.dart';
import 'rp_worldbook_service.dart';
import 'settings/memory_settings.dart';

/// 群聊窗口自動摘要：
/// - 每聊滿 N 條寫一段（N 跟側邊欄的「摘要觸發上限」，群摘要面板可改成這個群自己的）；
/// - 截歷史的那一輪補寫還沒蓋到的（緩存每 40 條截一次、上下文只留最近 40 條），整群共用一份；
/// - 手動摘要（選幾條）、「從這裡接續」也寫進同一張表；
/// - 注入時放在歷史最前面，取代被截掉的那段。截歷史那一下快取本來就要重建，
///   摘要同時換上，不多打一次快取；
/// - 開關跟單聊共用：關掉只是不寫新的，已寫的照樣注入；
/// - RP 窗口寫完接群世界書整理（擁有者 `group:<群ID>`），成員世界書不碰。
abstract final class GroupWindowSummaryService {
  /// 一段摘要蓋住的訊息數，跟緩存截斷步長一致，兩邊的段落才對得齊。
  static const int chunkSize = GroupChatEngine.cacheHistoryTrimStep;

  /// 一輪最多補寫幾段：開關晚開、積了很多沒摘要的，只補最近這幾段，免得這輪卡太久。
  static const int maxChunksPerTurn = 3;

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};

  /// 回傳要放在這位成員歷史最前面的摘要區塊；沒有截歷史就是空字串。
  static Future<String> leadingBlockFor({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> history,
    required List<GroupMessage> scoped,
    required bool useCache,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    final handoff = await _handoffBlock(
      conversation,
      userName: userName,
      memberNamesById: memberNamesById,
    );
    final dropCount = history.length - scoped.length;
    final enabled =
        group.summaryInterval > 0 ||
        (useCache
            ? await MemorySettings.getCacheWindowSummaryEnabled()
            : await MemorySettings.getContextWindowSummaryEnabled());
    if (dropCount > 0 && enabled) {
      await _serialized(
        conversation.id,
        () => _writeMissing(
          group: group,
          conversation: conversation,
          history: history,
          dropCount: dropCount,
          userName: userName,
          memberNamesById: memberNamesById,
        ),
      );
    }
    // 只帶蓋到「看不到的那段」的：截掉的，或「從這裡接續」錨點前的。還在歷史裡的不重複帶。
    final firstVisibleId = scoped.isEmpty ? null : scoped.first.id;
    final summaries = firstVisibleId == null
        ? const <GroupWindowSummary>[]
        : await DatabaseGroupChatsExtension.getGroupWindowSummaries(
            conversation.id,
          );
    final leading = formatLeadingBlock(<String>[
      for (final s in summaries)
        if (s.fromMessageId < firstVisibleId! && s.content.trim().isNotEmpty)
          s.content.trim(),
    ]);
    return <String>[
      if (handoff.isNotEmpty) handoff,
      if (leading.isNotEmpty) leading,
    ].join('\n\n');
  }

  /// 這個群現在每幾條寫一段；0 是沒開。群自己設了就用群的，否則跟側邊欄。
  static Future<int> intervalFor(
    GroupChat group, {
    required bool useCache,
  }) async {
    if (group.summaryInterval > 0) return group.summaryInterval;
    if (useCache) {
      if (!await MemorySettings.getCacheWindowSummaryEnabled()) return 0;
      return MemorySettings.getCacheSummaryTriggerMessages();
    }
    if (!await MemorySettings.getContextWindowSummaryEnabled()) return 0;
    return MemorySettings.getContextSummaryTriggerMessages();
  }

  /// 一輪聊完後呼叫：還沒摘要的訊息滿 [interval] 條就寫一段（一次最多 [maxChunksPerTurn] 段）。
  /// 回傳寫好的摘要，給群聊頁提示用。
  static Future<List<GroupWindowSummary>> maybeWriteByInterval({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> messages,
    required int interval,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    if (interval <= 0) return const <GroupWindowSummary>[];
    final written = <GroupWindowSummary>[];
    await _serialized(conversation.id, () async {
      final existing =
          await DatabaseGroupChatsExtension.getGroupWindowSummaries(
            conversation.id,
          );
      // 只往後寫：從最後一段摘要之後算。中間被手動摘要跳過的，截歷史時由 _writeMissing 補。
      var covered = existing.fold<int>(0, (a, s) => max(a, s.toMessageId));
      var previous = existing.isEmpty ? '' : existing.last.content;
      for (var i = 0; i < maxChunksPerTurn; i++) {
        final pending = messages
            .where((m) => m.id != null && m.id! > covered && !m.isRoomEvent)
            .toList(growable: false);
        if (pending.length < interval) break;
        final chunk = messages
            .where((m) => m.id != null && m.id! > covered)
            .takeWhile((m) => m.id! <= pending[interval - 1].id!)
            .toList(growable: false);
        final saved = await _writeChunk(
          group: group,
          conversation: conversation,
          chunk: chunk,
          previous: previous,
          userName: userName,
          memberNamesById: memberNamesById,
        );
        if (saved == null) break;
        written.add(saved);
        covered = saved.toMessageId;
        previous = saved.content;
      }
    });
    if (written.isNotEmpty) _afterWrite(group, conversation);
    return written;
  }

  /// 手動摘要：把選的幾條寫成一段（不必連續，範圍取頭尾）。失敗丟例外給畫面顯示。
  static Future<GroupWindowSummary> summarizeSelected({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> selected,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    final chunk = selected.where((m) => m.id != null).toList(growable: false)
      ..sort((a, b) => a.id!.compareTo(b.id!));
    GroupWindowSummary? saved;
    await _serialized(conversation.id, () async {
      saved = await _writeChunk(
        group: group,
        conversation: conversation,
        chunk: chunk,
        previous: '',
        userName: userName,
        memberNamesById: memberNamesById,
      );
    });
    if (saved == null) {
      throw StateError(
        L.pick(
          en: 'The summary model returned nothing.',
          zhTW: '摘要模型沒有回內容。',
          zhCN: '摘要模型没有回内容。',
        ),
      );
    }
    _afterWrite(group, conversation);
    return saved!;
  }

  /// 「從這裡接續」：把錨點前還沒摘要的全部寫掉（按 [chunkSize] 一段段），失敗丟例外。
  static Future<void> summarizeAllBefore({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> messages,
    required int beforeMessageId,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    var wrote = false;
    await _serialized(conversation.id, () async {
      final existing =
          await DatabaseGroupChatsExtension.getGroupWindowSummaries(
            conversation.id,
          );
      var covered = _coveredUpTo(existing, messages);
      var previous = existing.isEmpty ? '' : existing.last.content;
      while (true) {
        final chunk = messages
            .where(
              (m) =>
                  m.id != null &&
                  m.id! > covered &&
                  m.id! < beforeMessageId &&
                  !_inAny(existing, m.id!),
            )
            .take(chunkSize)
            .toList(growable: false);
        if (chunk.isEmpty) break;
        final saved = await _writeChunk(
          group: group,
          conversation: conversation,
          chunk: chunk,
          previous: previous,
          userName: userName,
          memberNamesById: memberNamesById,
        );
        if (saved == null) {
          throw StateError(
            L.pick(
              en: 'The summary model returned nothing.',
              zhTW: '摘要模型沒有回內容。',
              zhCN: '摘要模型没有回内容。',
            ),
          );
        }
        wrote = true;
        covered = saved.toMessageId;
        previous = saved.content;
      }
    });
    if (wrote) _afterWrite(group, conversation);
  }

  /// 接續另一個窗口開的新窗：那邊最後兩段摘要＋最後幾條，放在歷史最前面。
  static const int handoffSummaryCount = 2;
  static const int handoffMessageCount = 4;

  static Future<String> _handoffBlock(
    GroupConversation conversation, {
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    final sourceId = conversation.continuedFrom.trim();
    if (sourceId.isEmpty) return '';
    final summaries = await DatabaseGroupChatsExtension.getGroupWindowSummaries(
      sourceId,
    );
    final messages = await DatabaseGroupChatsExtension.getGroupMessages(
      sourceId,
    );
    final spoken = messages.where((m) => !m.isRoomEvent).toList();
    final transcript = GroupChatEngine.summaryTranscript(
      spoken.skip(max(0, spoken.length - handoffMessageCount)).toList(),
      userName: userName,
      memberNamesById: memberNamesById,
    );
    final parts = <String>[
      for (final s in summaries.skip(
        max(0, summaries.length - handoffSummaryCount),
      ))
        if (s.content.trim().isNotEmpty) s.content.trim(),
      if (transcript.trim().isNotEmpty)
        '${L.pick(en: 'Last lines there:', zhTW: '那邊最後幾句：', zhCN: '那边最后几句：')}\n$transcript',
    ];
    if (parts.isEmpty) return '';
    final note = L.pick(
      en: 'This window continues an earlier window of this group. Below is how it ended. Never output this tag.',
      zhTW: '這個窗口接著這個群的上一個窗口聊，以下是那邊最後的摘要與最後幾句，勿輸出此標籤',
      zhCN: '这个窗口接着这个群的上一个窗口聊，以下是那边最后的摘要与最后几句，勿输出此标签',
    );
    return '<group_handoff note="$note">\n${parts.join('\n---\n')}\n</group_handoff>';
  }

  static String formatLeadingBlock(List<String> contents) {
    if (contents.isEmpty) return '';
    final note = L.pick(
      en: 'Earlier messages of this group chat were removed from the history below; this is their summary. Never output this tag.',
      zhTW: '這個群聊較早的內容已從下方歷史移除，以下是那段的摘要，勿輸出此標籤',
      zhCN: '这个群聊较早的内容已从下方历史移除，以下是那段的摘要，勿输出此标签',
    );
    return '<group_summary note="$note">\n'
        '${contents.join('\n---\n')}\n'
        '</group_summary>';
  }

  /// 同一窗口的寫入排隊：成員一個接一個回覆時，第一個寫完，後面的直接讀。
  static Future<void> _serialized(String key, Future<void> Function() job) {
    final previous = _tails[key] ?? Future<void>.value();
    late final Future<void> tracked;
    tracked = previous.catchError((_) {}).then((_) => job()).whenComplete(() {
      if (identical(_tails[key], tracked)) _tails.remove(key);
    });
    _tails[key] = tracked;
    return tracked;
  }

  static Future<void> _writeMissing({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> history,
    required int dropCount,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    final dropped = history.take(dropCount).where((m) => m.id != null);
    if (dropped.isEmpty) return;
    final lastDroppedId = dropped.last.id!;
    final existing = await DatabaseGroupChatsExtension.getGroupWindowSummaries(
      conversation.id,
    );
    var covered = _coveredUpTo(existing, history);
    if (covered >= lastDroppedId) return;

    // 積太多就只補最近幾段：從「截掉的最後一條往前 maxChunksPerTurn 段」開始。
    final backfillFloorIndex = max(0, dropCount - maxChunksPerTurn * chunkSize);
    final floorId = history
        .skip(backfillFloorIndex)
        .firstWhere((m) => m.id != null, orElse: () => dropped.last)
        .id!;
    covered = max(covered, floorId - 1);

    var previous = existing.isEmpty ? '' : existing.last.content;
    var wrote = false;
    while (covered < lastDroppedId) {
      // 已被別段（手動摘要、上次補寫）蓋住的跳過，不重寫一次。
      final chunk = history
          .where(
            (m) => m.id != null && m.id! > covered && !_inAny(existing, m.id!),
          )
          .take(chunkSize)
          .toList(growable: false);
      if (chunk.isEmpty) break;
      final saved = await _writeChunk(
        group: group,
        conversation: conversation,
        chunk: chunk,
        previous: previous,
        userName: userName,
        memberNamesById: memberNamesById,
      );
      // 失敗就停在這裡，下一輪截歷史時再補。
      if (saved == null) break;
      covered = saved.toMessageId;
      previous = saved.content;
      wrote = true;
    }
    if (wrote) _afterWrite(group, conversation);
  }

  /// 從頭數起連續被摘要蓋住的最後一條 ID。手動摘要可能只蓋中間一段，
  /// 不能拿最大的 toMessageId 當「已摘要到這裡」，不然前面那段永遠沒人寫。
  static int _coveredUpTo(
    List<GroupWindowSummary> existing,
    List<GroupMessage> messages,
  ) {
    var covered = 0;
    for (final m in messages) {
      final id = m.id;
      if (id == null) continue;
      if (!_inAny(existing, id)) break;
      covered = id;
    }
    return covered;
  }

  static bool _inAny(List<GroupWindowSummary> summaries, int id) =>
      summaries.any((s) => s.fromMessageId <= id && id <= s.toMessageId);

  static Future<GroupWindowSummary?> _writeChunk({
    required GroupChat group,
    required GroupConversation conversation,
    required List<GroupMessage> chunk,
    required String previous,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    if (chunk.isEmpty) return null;
    final content = await _summarize(
      conversation: conversation,
      chunk: chunk,
      previous: previous,
      userName: userName,
      memberNamesById: memberNamesById,
    );
    if (content.isEmpty) return null;
    final summary = GroupWindowSummary(
      groupId: group.id,
      conversationId: conversation.id,
      fromMessageId: chunk.first.id!,
      toMessageId: chunk.last.id!,
      messageCount: chunk.length,
      content: content,
      createdAt: DateTime.now(),
    );
    final id = await DatabaseGroupChatsExtension.insertGroupWindowSummary(
      summary,
    );
    return summary.copyWith(id: id);
  }

  /// RP 窗口寫完摘要接群世界書整理。
  static void _afterWrite(GroupChat group, GroupConversation conversation) {
    if (conversation.chatMode != ContextMode.rp) return;
    unawaited(
      RpWorldbookService.maybeProcessAfterSummary(
        characterId: group.worldbookOwnerId,
        continuityId: GroupChat.worldbookContinuityId,
        triggerConversationId: conversation.id,
      ),
    );
  }

  static Future<String> _summarize({
    required GroupConversation conversation,
    required List<GroupMessage> chunk,
    required String previous,
    required String userName,
    required Map<String, String> memberNamesById,
  }) async {
    final transcript = GroupChatEngine.summaryTranscript(
      chunk,
      userName: userName,
      memberNamesById: memberNamesById,
    );
    if (transcript.trim().isEmpty) return '';
    final isRp = conversation.chatMode == ContextMode.rp;
    final systemPrompt = L.pick(
      en: 'You keep the record of a group chat. Summarize the transcript below in neutral third person: who said what, what happened, and any promises or plans. Refer to everyone by name; never use "I" or "you". Only write what the transcript contains; no guesses, no commentary.${isRp ? ' This is a role-play group: record story events as the story tells them.' : ''} Stay under 400 words. Output the summary only, with no title and no tags.',
      zhTW:
          '你是群聊紀錄員。把下面這段群聊寫成中立的第三人稱摘要：誰說了什麼、發生了什麼、有什麼約定或打算。每個人都用名字稱呼，不用「你」「我」。只寫紀錄裡有的，不推測、不評論。${isRp ? '這是角色扮演群聊，劇情裡發生的事照劇情寫。' : ''}控制在 400 字內。直接輸出摘要，不要標題、不要任何標籤。',
      zhCN:
          '你是群聊记录员。把下面这段群聊写成中立的第三人称摘要：谁说了什么、发生了什么、有什么约定或打算。每个人都用名字称呼，不用「你」「我」。只写记录里有的，不推测、不评论。${isRp ? '这是角色扮演群聊，剧情里发生的事照剧情写。' : ''}控制在 400 字内。直接输出摘要，不要标题、不要任何标签。',
    );
    final previousLabel = L.pick(
      en: 'Previous summary (context only, do not repeat):',
      zhTW: '上一段摘要（只供銜接，不要重寫）：',
      zhCN: '上一段摘要（只供衔接，不要重写）：',
    );
    final transcriptLabel = L.pick(
      en: 'Transcript:',
      zhTW: '這段群聊：',
      zhCN: '这段群聊：',
    );
    final userMessage = <String>[
      if (previous.trim().isNotEmpty) '$previousLabel\n${previous.trim()}',
      '$transcriptLabel\n$transcript',
    ].join('\n\n');
    final result = await ContextCompressor.callSummaryModel(
      conversationId: conversation.id,
      systemPrompt: systemPrompt,
      userMessage: userMessage,
    );
    return result.trim();
  }
}
