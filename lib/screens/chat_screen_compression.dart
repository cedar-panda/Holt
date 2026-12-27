// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

extension _ChatCompressionMethods on _ChatScreenState {
  Future<int> _triggerContextCompression({
    String? conversationId,
    String? characterId,
    int? triggerTokenLimit,
    int? triggerMessageLimit,
  }) async {
    final running = _compressionInFlight;
    if (running != null) return running;

    final future = _performContextCompression(
      conversationId: conversationId,
      characterId: characterId,
      triggerTokenLimit: triggerTokenLimit,
      triggerMessageLimit: triggerMessageLimit,
    );
    _compressionInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_compressionInFlight, future)) {
        _compressionInFlight = null;
      }
    }
  }

  Future<int> _performContextCompression({
    String? conversationId,
    String? characterId,
    int? triggerTokenLimit,
    int? triggerMessageLimit,
  }) async {
    final convId = conversationId ?? widget.conversationId;
    final charId = characterId ?? _activeCharacterId;
    final cursor = await DatabaseHelper.getConversationSummaryCursor(convId);
    final messages =
        await ContextCompressor.summaryEligibleMessagesForConversation(
          convId,
          await DatabaseHelper.getMessagesAfterId(convId, cursor),
        );
    if (messages.isEmpty) return 0;

    final recentMsgs = triggerMessageLimit != null
        ? ContextCompressor.selectWholeMessageBatch(
            messages,
            triggerMessageLimit,
          )
        : ContextCompressor.selectWholeBubbleBatch(
            messages,
            triggerTokenLimit ?? ContextCompressor.triggerTokens,
          );

    if (recentMsgs.isEmpty) return 0;

    final result = await ContextCompressor.compress(
      messages: recentMsgs,
      characterId: charId,
      conversationId: convId,
      contextMode: _requiredSessionIdentity.contextMode,
      continuityId: _requiredSessionIdentity.continuityId,
      minimumSourceTokens: ContextCompressor.minimumSourceTokensForTrigger(
        triggerMessageLimit: triggerMessageLimit,
      ),
    );
    if (result > 0) {
      await _refreshWindowSummaryStateAfterCompression(convId);
      debugPrint('窗口摘要完成：$result tokens');
      if (mounted && convId == widget.conversationId) {
        final summaryAnchors = await DatabaseHelper.getSummaryRecordedAnchors(
          convId,
        );
        if (!mounted || convId != widget.conversationId) return result;
        _refreshChatState(() {
          _summaryRecordedSummaryIds
            ..clear()
            ..addAll(summaryAnchors);
        });
        _scrollToBottom();
      }
    }
    return result;
  }

  Future<void> _refreshWindowSummaryStateAfterCompression(String convId) async {
    // 壓縮後只更新動態路徑用的 window id（excludeWindowId）。
    // 靜態摘要 pin 綁對話 ID、已凍死，絕不在此失效——否則又炸緩存。
    _windowSummaryId = await DatabaseHelper.getConversationWindowSummaryId(
      convId,
    );
  }

  Future<String> _currentWindowSummaryId() async {
    final existing = _windowSummaryId;
    if (existing != null && existing.isNotEmpty) return existing;
    final id = await DatabaseHelper.ensureConversationWindowSummaryId(
      widget.conversationId,
    );
    _windowSummaryId = id;
    return id;
  }

  /// 手動續接的摘要在選定（或重開窗口還原）那一刻就固定，整個窗口不換，
  /// 所以放穩定前綴吃緩存，不要每輪塞進動態區。長度只能用固定上限：
  /// 跟著當輪其他內容伸縮的話，前綴一變緩存就重建。
  String _continuationSummarySection() {
    final isRp = _requiredSessionIdentity.contextMode == ContextMode.rp;
    final summary = ContextCompressor.fitRpSummaryToCharacterBudget(
      _rpContinuationSummaryPrompt,
      ContextCompressor.rpLiveContinuityMaxChars -
          ContextCompressor.rpContinuationRecallReserveChars -
          (isRp ? ContextCompressor.rpStoryReferenceReserveChars : 0),
      preferLatest: true,
    );
    if (summary.isEmpty) return '';
    return SystemContextMarkdown.section(
      enTitle: isRp ? 'Selected Chapter Summary' : 'Selected Window Summaries',
      zhTWTitle: isRp ? '所選篇章摘要' : '所選窗口摘要',
      zhCNTitle: isRp ? '所选篇章摘要' : '所选窗口摘要',
      content:
          '${L.pick(en: 'Taken when this window opened; later events in the chat take precedence.', zhTW: '開窗時的快照，之後的發展以正文為準。', zhCN: '开窗时的快照，之后的发展以正文为准。')}\n$summary',
    );
  }

  Future<String> _buildStaticWindowSummaryPrompt(String characterId) async {
    _syncPromptLocaleCaches();
    final continuation = _continuationSummarySection();
    if (continuation.isEmpty) {
      return _buildPinnedWindowSummaryPrompt(characterId);
    }
    // RP 續接只認使用者選的那一章，不再疊最近窗口的摘要。
    if (_requiredSessionIdentity.contextMode == ContextMode.rp) {
      return continuation;
    }
    final pinned = await _buildPinnedWindowSummaryPrompt(characterId);
    return pinned.isEmpty ? continuation : '$continuation\n\n$pinned';
  }

  Future<String> _buildPinnedWindowSummaryPrompt(String characterId) async {
    final costStrategy = await ModelCostPolicy.resolveCurrentStrategy();
    if (!costStrategy.promptCacheEnabled || !costStrategy.cacheSummaryEnabled) {
      _cacheWindowSummaryStaticSnapshot = null;
      return '';
    }

    // 記憶體快照優先：本窗生命週期內只查一次庫。
    if (_cacheWindowSummaryStaticSnapshot != null) {
      return _cacheWindowSummaryStaticSnapshot!;
    }

    final convId = widget.conversationId;
    String? pinned = await DatabaseHelper.getConversationPinnedSummary(convId);

    if (pinned == null) {
      // 首建＝出生：抓「最新一塊」滾動摘要原文釘死（排除本對話自己的窗口）。
      // 可能為空（出生前無前情）——空也釘，之後永不再變。
      final windowId = await _currentWindowSummaryId();
      final rows = await DatabaseHelper.getLatestContextSummaries(
        characterId,
        excludeWindowId: windowId,
        limit: 1,
        contextMode: _requiredSessionIdentity.contextMode,
        continuityId: _requiredSessionIdentity.continuityId,
      );
      final text = rows.isNotEmpty
          ? (rows.first['content'] as String? ?? '')
          : '';
      pinned = await DatabaseHelper.setConversationPinnedSummaryIfAbsent(
        convId,
        text,
      );
    }

    final compactPinned = _requiredSessionIdentity.contextMode == ContextMode.rp
        ? ContextCompressor.fitRpSummaryToCharacterBudget(
            pinned,
            await MemorySettings.getRpDynamicSummaryMaxChars(),
          )
        : pinned;
    final prompt = compactPinned.trim().isEmpty
        ? ''
        : _formatWindowSummaryPrompt(
            summary: compactPinned,
            keywordSummary: '',
            pinned: true,
          );
    _cacheWindowSummaryStaticSnapshot = prompt;
    return prompt;
  }

  Future<String> _buildDynamicWindowSummaryPrompt(
    String characterId, {
    String currentMessage = '',
  }) async {
    final costStrategy = await ModelCostPolicy.resolveCurrentStrategy();
    final useCacheKeywordRecall =
        costStrategy.promptCacheEnabled && costStrategy.cacheSummaryEnabled;
    final useContextDynamic =
        costStrategy.contextLimitEnabled && costStrategy.contextSummaryEnabled;
    if (!useCacheKeywordRecall && !useContextDynamic) return '';

    final windowId = await _currentWindowSummaryId();
    final isRp = _requiredSessionIdentity.contextMode == ContextMode.rp;
    final hasContinuation =
        isRp && _rpContinuationSummaryPrompt.trim().isNotEmpty;
    final includeKeyword = useCacheKeywordRecall || useContextDynamic;
    if (!isRp) {
      final pack = await ContextCompressor.loadSummaryPack(
        characterId,
        currentMessage: currentMessage,
        excludeWindowId: windowId,
        includeLatestSummaries: useContextDynamic,
        includeKeywordRecall: includeKeyword,
        contextMode: _requiredSessionIdentity.contextMode,
        continuityId: _requiredSessionIdentity.continuityId,
      );
      return _formatWindowSummaryPrompt(
        summary: (pack['summary'] ?? '').trim(),
        keywordSummary: (pack['keywordSummaries'] ?? '').trim(),
      );
    }

    var includeLatest = false;
    if (useContextDynamic && !hasContinuation) {
      final previous = await _previousWindowTurnsFuture;
      final limit = await MemorySettings.getContextMessageLimit();
      includeLatest = previous.length + _messages.length + 1 > limit;
    }
    final pinned = hasContinuation
        ? ''
        : await _buildStaticWindowSummaryPrompt(characterId);
    var latest = '';
    if (includeLatest) {
      final pack = await ContextCompressor.loadSummaryPack(
        characterId,
        excludeWindowId: windowId,
        includeLatestSummaries: true,
        latestLimit: 1,
        includeKeywordRecall: false,
        contextMode: ContextMode.rp,
        continuityId: _requiredSessionIdentity.continuityId,
      );
      latest = ContextCompressor.fitRpSummaryToCharacterBudget(
        (pack['summary'] ?? '').trim(),
        1200,
      );
    }

    var keyword = '';
    if (includeKeyword) {
      const rpTotalChars = 2000;
      final budget = hasContinuation
          ? ContextCompressor.rpContinuationRecallReserveChars
          : max(400, rpTotalChars - pinned.length - latest.length);
      final pack = await ContextCompressor.loadSummaryPack(
        characterId,
        currentMessage: currentMessage,
        excludeWindowId: windowId,
        includeLatestSummaries: false,
        includeKeywordRecall: true,
        contextMode: ContextMode.rp,
        continuityId: _requiredSessionIdentity.continuityId,
        rpKeywordMaxChars: budget,
        alreadyInjected: hasContinuation
            ? _rpContinuationSummaryPrompt
            : '$pinned\n$latest',
      );
      keyword = (pack['keywordSummaries'] ?? '').trim();
    }
    return _formatWindowSummaryPrompt(summary: latest, keywordSummary: keyword);
  }

  String _formatWindowSummaryPrompt({
    required String summary,
    required String keywordSummary,
    bool pinned = false,
  }) {
    final trimmedSummary = summary.trim();
    final trimmedKeyword = keywordSummary.trim();
    if (trimmedSummary.isEmpty && trimmedKeyword.isEmpty) return '';
    final isRp = _requiredSessionIdentity.contextMode == ContextMode.rp;
    final characterName = _characterName.trim().isEmpty
        ? L.pick(en: 'the character', zhTW: '角色', zhCN: '角色')
        : _characterName.trim();
    final userName = _userPersonaName.trim().isEmpty
        ? L.pick(en: 'the other person', zhTW: '對方', zhCN: '对方')
        : _userPersonaName.trim();

    if (L.locale == 'en') {
      final parts = <String>[];
      if (!isRp) {
        parts.add(
          'Identity anchor: "$characterName" in these notes is you; reply as “I”. '
          '"$userName" is the person in front of you; address them naturally as “you”. '
          'Do not imitate the notes’ third-person narration in conversation.',
        );
      }
      if (trimmedSummary.isNotEmpty) {
        final summaryLabel = isRp && pinned
            ? 'Story so far (snapshot taken when this window opened; later events in the chat take precedence)'
            : (isRp ? 'Recent RP summaries' : 'Recent summaries');
        parts.add('$summaryLabel:\n$trimmedSummary');
      }
      if (trimmedKeyword.isNotEmpty) {
        parts.add(
          '${isRp ? 'Keyword-matched old RP summary' : 'Keyword-matched old summary'}:\n$trimmedKeyword',
        );
      }
      return '${isRp ? '【RP Window Summary】' : '【Window Summary】'}\n${parts.join('\n\n')}';
    }

    final parts = <String>[];
    if (!isRp) {
      parts.add(
        L.pick(
          en: '',
          zhTW:
              '手記中記錄的「$characterName」就是你自己（回覆時請用第一人稱「我」）；記錄的「$userName」就是眼前的對方（回覆時請自然稱呼對方或用「你／妳」）。請勿在對話中模仿手記的第三人稱旁白語氣。',
          zhCN:
              '手记中记录的“$characterName”就是你自己（回复时请用第一人称“我”）；记录的“$userName”就是眼前的对方（回复时请自然称呼对方或用“你”）。请勿在对话中模仿手记的第三人称旁白语气。',
        ),
      );
    }
    if (trimmedSummary.isNotEmpty) {
      final summaryLabel = isRp && pinned
          ? L.pick(
              en: '',
              zhTW: '開窗前情（開窗時的快照，之後的發展以正文為準）：',
              zhCN: '开窗前情（开窗时的快照，之后的发展以正文为准）：',
            )
          : L.pick(
              en: '',
              zhTW: isRp ? '最近 RP 窗口摘要：' : '最近窗口摘要：',
              zhCN: isRp ? '最近 RP 窗口摘要：' : '最近窗口摘要：',
            );
      parts.add('$summaryLabel\n$trimmedSummary');
    }
    if (trimmedKeyword.isNotEmpty) {
      parts.add(
        '${L.pick(en: '', zhTW: isRp ? '命中關鍵詞召回的舊 RP 摘要：' : '命中關鍵詞召回的舊摘要：', zhCN: isRp ? '命中关键词召回的旧 RP 摘要：' : '命中关键词召回的旧摘要：')}\n$trimmedKeyword',
      );
    }
    return '${L.pick(en: '', zhTW: isRp ? '【RP 窗口摘要】' : '【窗口摘要】', zhCN: isRp ? '【RP 窗口摘要】' : '【窗口摘要】')}\n${parts.join('\n\n')}';
  }

  Future<int?> _windowSummaryTriggerMessageLimit() async {
    final costStrategy = await ModelCostPolicy.resolveCurrentStrategy();
    if (costStrategy.promptCacheEnabled && costStrategy.cacheSummaryEnabled) {
      return MemorySettings.getCacheSummaryTriggerMessages();
    }
    if (costStrategy.contextLimitEnabled &&
        costStrategy.contextSummaryEnabled) {
      return MemorySettings.getContextSummaryTriggerMessages();
    }
    return null;
  }

  Future<void> _recordCompletedRound({
    required String conversationId,
    required String userText,
    required String assistantText,
    required List<Map<String, String>> heartbeatHistory,
    required StructuredPrompt structuredPrompt,
    required ApiAdapter adapter,
    required String model,
    required String provider,
  }) async {
    try {
      await ApiSettings.recordStarredModelUsage(model, provider: provider);
    } catch (_) {
      // 常用度只影響排序，不能讓偏好寫入失敗打斷已完成的聊天。
    }
    _tokensSinceSummary +=
        TokenEstimator.estimate(userText) +
        TokenEstimator.estimate(assistantText);
    await _saveTokensSinceSummary();
    final keepAliveMessages = heartbeatHistory
        .where((m) => (m['content'] ?? '').trim().isNotEmpty)
        .map(
          (m) => <String, String>{
            'role': m['role'] ?? 'user',
            'content': m['content'] ?? '',
          },
        )
        .toList();
    if (assistantText.trim().isNotEmpty) {
      keepAliveMessages.add({
        'role': 'assistant',
        'content': assistantText.trim(),
      });
    }
    _lastKeepAliveMessages = keepAliveMessages;
    _lastKeepAliveStructuredPrompt = structuredPrompt;
    _lastKeepAliveAdapter = adapter;
    _lastKeepAliveModel = model;
    _lastKeepAliveProvider = provider;
    await KeepAliveService.instance.rememberActiveWindow(
      sessionIdentity: _requiredSessionIdentity,
      messages: keepAliveMessages,
      structuredPrompt: structuredPrompt,
      adapter: adapter,
      model: model,
      provider: provider,
    );

    // 明確的生理週期語句不必等窗口摘要模型；本地游標只掃新增消息。
    try {
      await _scanExplicitMenstrualTimeline();
    } catch (error) {
      debugPrint('即時生理期時間線記錄失敗：$error');
    }

    // 摘要、人物與關係整理是回覆完成後的背景維護。它不能繼續佔用
    // 發送／重試生命週期，否則畫面看似已完成，編輯重發卻會被靜默擋掉。
    unawaited(
      _maybeRunTokenTriggeredMaintenance(
        conversationId: conversationId,
        characterId: _activeCharacterId,
      ).catchError((Object error, StackTrace stackTrace) {
        debugPrint('背景摘要維護失敗：$error');
      }),
    );

    // ═══ 做夢整理：只整理目前日常/RP、故事線與記憶模式（不阻塞）═══
    unawaited(
      DreamCurationService.maybeTrigger(
        characterId: _activeCharacterId,
        contextMode: _requiredSessionIdentity.contextMode,
        continuityId: _requiredSessionIdentity.continuityId,
        memoryMode: await _memoryBucket(),
      ),
    );

    // 每個窗口只允許一條 opening 簽名；服務會先查本地窗口記錄，
    // 因此後續回合不會再建立額外 provider 請求。
    final signatureCharacterId = _activeCharacterId;
    unawaited(
      CharacterSignatureService.generateForWindow(
        characterId: signatureCharacterId,
        conversationId: widget.conversationId,
        phase: CharacterSignatureService.openingPhase,
        contextMode: _requiredSessionIdentity.contextMode,
        continuityId: _requiredSessionIdentity.continuityId,
        latestUserMessage: userText,
        latestAssistantReply: assistantText,
        model: model,
        provider: provider,
      ).catchError((Object error) {
        debugPrint('個性簽名生成失敗：$error');
        return null;
      }),
    );
  }

  Future<void> _maybeRunTokenTriggeredMaintenance({
    String? conversationId,
    String? characterId,
  }) async {
    final triggerMessageLimit = await _windowSummaryTriggerMessageLimit();
    if (triggerMessageLimit == null) return;
    final convId = conversationId ?? widget.conversationId;
    final pendingMessages = await ContextCompressor.pendingMessageCount(convId);
    if (pendingMessages < triggerMessageLimit) return;
    final failedAt = _lastFailedCompressionPendingMessages;
    if (failedAt != null && pendingMessages < failedAt + 4) {
      // A provider/schema failure must not trigger another paid summary call
      // on every single chat turn. Four new messages supply meaningful new
      // evidence before the automatic path tries again; manual summary remains
      // available immediately.
      return;
    }

    final compressedTokens = await _triggerContextCompression(
      conversationId: conversationId,
      characterId: characterId,
      triggerMessageLimit: triggerMessageLimit,
    );
    if (compressedTokens > 0) {
      _lastFailedCompressionPendingMessages = null;
      _tokensSinceSummary = await ContextCompressor.pendingTokenCount(
        conversationId ?? widget.conversationId,
      );
      await _saveTokensSinceSummary();
    } else {
      _lastFailedCompressionPendingMessages = pendingMessages;
    }
  }

  // ═══ 繼續在這聊：同一窗口內翻開新的一輪緩存 ═══

  /// 只在日常窗口提供；RP 已有「續章」。
  bool get _canContinueHere =>
      _isChatReady &&
      _requiredSessionIdentity.contextMode == ContextMode.daily &&
      _messages.any((message) => !message.isWindowContinueMarker);

  Future<void> _confirmAndContinueHere() async {
    if (!_canContinueHere) return;
    // 兩顆按鈕同樣低調：不引導任何一邊。
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: AdaptiveSheetColors(_noticeColors),
      preset: _boundBackgroundPreset,
      message: L.pick(
        en: 'This will break the earlier cache~',
        zhTW: '會打斷之前的緩存喔～',
        zhCN: '会打断之前的缓存哦～',
      ),
      cancelLabel: L.pick(en: 'Not yet', zhTW: '再等等', zhCN: '再等等'),
      confirmLabel: L.pick(en: 'Got it', zhTW: '知道了', zhCN: '知道了'),
      cancelKey: const ValueKey('continue-here-wait'),
      confirmKey: const ValueKey('continue-here-ok'),
    );
    if (!confirmed || !mounted) return;
    await _continueHere();
  }

  /// 1) 把錨點前還沒摘要的對話摘要掉；2) 插一則隱藏標記當新錨點；
  /// 3) 清掉出生時釘住的靜態摘要／自我註記與各種窗口快照，下一次請求像
  ///    新窗口一樣重新拍；4) 銜接改成標記前最後兩個完整回合。
  Future<void> _continueHere() async {
    if (_isGenerating || _sendSubmissionInProgress || _continueHereRunning) {
      return;
    }
    _refreshChatState(() => _continueHereRunning = true);
    try {
      final convId = widget.conversationId;
      // 每批約 6000 tokens；剩不到最小批量時停，尾巴由銜接回合帶過去。
      for (
        var pass = 0;
        pass < _ChatScreenState._continueHereMaxSummaryPasses;
        pass++
      ) {
        final produced = await _triggerContextCompression();
        if (produced <= 0 || !mounted) break;
      }
      if (!mounted) return;

      final marker = Message(
        conversationId: convId,
        characterId: _activeCharacterId,
        text: Message.windowContinueMarker,
        isUser: true,
      );
      final markerId = await DatabaseHelper.insertMessage(marker);
      await _persistContextAnchor(markerId);
      await DatabaseHelper.clearConversationStaticPins(convId);
      if (KeepAliveService.instance.activeConversationId == convId) {
        await KeepAliveService.instance.stop();
      }
      // 同一個 conversation 長出新的 cache 階段：保留 immutable identity
      // 與既有前綴組裝，只清掉上一階段的本地命中計量。下一句仍走標準的
      // 「新窗口第一句」路徑，由重拍後的快照／歷史根建立 provider cache。
      CacheSession.beginFreshGeneration(_requiredSessionIdentity);

      _cacheWindowSummaryStaticSnapshot = null;
      _selfNotesSnapshot = null;
      _selfNotesSnapshotLines = null;
      _pinnedCharacterProfileSnapshot = null;
      _habitSnapshotIds = null;
      _habitListSnapshot = null;
      _stickerPromptSnapshot = null;
      _windowCollectedStickers.clear();
      _weatherWindowSnapshot = null;
      _packQtySnapshot = null;
      _contextKeepFrom = 0;
      _previousWindowTurnsFuture = DatabaseHelper.getTurnsBeforeMessage(
        convId,
        markerId,
      );
      _windowSummaryId = await DatabaseHelper.getConversationWindowSummaryId(
        convId,
      );
      if (!mounted) return;
      _refreshChatState(() {
        // 舊訊息改成錨點前的純顯示段：看得到、不再進上下文。
        _olderMessages.addAll(_messages);
        _messages
          ..clear()
          ..add(
            Message(
              id: markerId,
              conversationId: convId,
              characterId: _activeCharacterId,
              text: Message.windowContinueMarker,
              isUser: true,
              createdAt: marker.createdAt,
            ),
          );
      });
      _scrollToBottom(force: true);
      _showChatNotice(
        L.pick(en: 'Picking up from here~', zhTW: '從這裡接著聊～', zhCN: '从这里接着聊～'),
        duration: const Duration(milliseconds: 1600),
      );
    } catch (error) {
      debugPrint('繼續在這聊失敗: $error');
      if (mounted) {
        _showChatNotice(
          L.pick(
            en: 'Could not continue here: $error',
            zhTW: '沒能在這裡接續：$error',
            zhCN: '没能在这里接续：$error',
          ),
          tone: ThemedNoticeTone.neutral,
        );
      }
    } finally {
      if (mounted) {
        _refreshChatState(() => _continueHereRunning = false);
      } else {
        _continueHereRunning = false;
      }
    }
  }
}
