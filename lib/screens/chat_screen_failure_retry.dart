// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

extension _ChatFailureRetryMethods on _ChatScreenState {
  void _clearComposerIfUnchanged(String submittedDraft) {
    if (_inputController.text.trim() == submittedDraft.trim()) {
      _inputController.clear();
    }
  }

  void _finishFailedGeneration() {
    _dismissActiveBodyReadNotice();
    final adapter = _activeGenerationAdapter;
    _activeGenerationAdapter = null;
    adapter?.cancelActive();
    _toolRunner.cancelActive(reason: 'Generation failed.');
    MemoryActions.clearSearchQuery(widget.conversationId);
    if (mounted) {
      _refreshChatState(() {
        _clearStreamQueue();
        _setGenerating(false);
        _chatSearching = false;
        _chatSearchQuery = '';
        _chatSearchResults = [];
        _webSearchActivity = null;
        _pendingWebSearchResult = null;
        _pendingWebSearchFailureContext = '';
      });
    } else {
      _clearStreamQueue();
      _setGenerating(false);
      _chatSearching = false;
      _chatSearchQuery = '';
      _chatSearchResults = [];
      _webSearchActivity = null;
      _pendingWebSearchResult = null;
      _pendingWebSearchFailureContext = '';
    }
  }

  String _cleanIncompleteReply(String raw) {
    return VisibleModelOutput.streaming(
      MemoryActions.stripReply(raw, windowId: widget.conversationId),
      thinkingEnabled: _streamThinkingDisplay.keepsVisibleThinking,
      handwritten: _streamThinkingDisplay == ThinkingDisplay.handwritten,
    );
  }

  Future<Message?> _persistIncompleteReply(
    String raw, {
    String replyProvider = '',
    String replyModel = '',
  }) async {
    final text = _cleanIncompleteReply(raw);
    if (text.isEmpty) return null;
    final pending = Message(
      conversationId: widget.conversationId,
      characterId: _activeCharacterId,
      text: text,
      isUser: false,
      splitMode: _splitReplyActive,
      status: Message.statusIncomplete,
      replyProvider: replyProvider,
      replyModel: replyModel,
    );
    final id = await DatabaseHelper.insertMessage(pending);
    final saved = Message(
      id: id,
      conversationId: pending.conversationId,
      characterId: pending.characterId,
      text: pending.text,
      isUser: false,
      splitMode: pending.splitMode,
      status: pending.status,
      replyProvider: pending.replyProvider,
      replyModel: pending.replyModel,
      createdAt: pending.createdAt,
    );
    if (mounted) _refreshChatState(() => _messages.add(saved));
    return saved;
  }

  /// 這條半段回覆是在回哪一句。
  Message? _userMessageBefore(int messageId) {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 1) return null;
    return _messages.take(index).where((m) => m.isUser).lastOrNull;
  }

  Future<void> _retryIncompleteMessage(
    int incompleteId, {
    Future<void> Function()? beforeRetry,
  }) {
    return _runMessageRetry(() async {
      final index = _messages.indexWhere((m) => m.id == incompleteId);
      // 只重試最末一條半段回覆；若後面已有新對話，保留它作正常歷史，
      // 避免從中段抽走消息造成前綴突變。
      if (index < 1 || index != _messages.length - 1) return;
      final incomplete = _messages[index];
      if (!incomplete.isIncomplete) return;
      final userMessage = _userMessageBefore(incompleteId);
      if (userMessage == null) return;

      await beforeRetry?.call();
      await DatabaseHelper.deleteMessageById(
        incompleteId,
        reason: 'retry_incomplete',
      );
      if (!mounted) return;
      _refreshChatState(() => _messages.removeAt(index));
      _scratchDataMap.remove('msg_$incompleteId');
      _transferDataMap.remove('msg_$incompleteId');
      _webSearchResultsByMessageId.remove(incompleteId);
      await _refreshPendingMemoryActionCounts();
      // 圖片沿用 retryUserMessage.imagePaths，文字／圖片同一條路徑。
      await _sendMessageLocked(
        userMessage.text,
        composerDraft: '',
        clearComposerOnAccept: false,
        retryUserMessage: userMessage,
      );
      // 帶上來源，重試途中出錯才掛得出報錯卡，不會按了沒反應。
    }, sourceMessageId: _userMessageBefore(incompleteId)?.id);
  }

  Future<void> _persistApiFailure(
    Object error, {
    required int sourceMessageId,
    int? anchorMessageId,
    String? provider,
    String? model,
  }) async {
    if (kDebugMode) {
      debugPrint(
        '[API request failed] ${ApiErrorLocalizer.sanitizeRawLog('$error')}',
      );
    }
    final diagnosis = ApiErrorLocalizer.diagnose(error);
    final resolvedProvider = provider ?? await ApiSettings.getApiProvider();
    final resolvedModel = model ?? await ApiSettings.getModel();
    await AppErrorLogService.recordDiagnosis(
      diagnosis: diagnosis,
      trigger: 'chat_api_request',
      source: 'chat',
      provider: _chatModelProviderLabel(resolvedProvider),
      model: resolvedModel,
    );
    final saved = await DatabaseHelper.upsertChatDiagnostic(
      ChatDiagnosticEvent(
        conversationId: widget.conversationId,
        sourceMessageId: sourceMessageId,
        anchorMessageId: anchorMessageId ?? sourceMessageId,
        category: diagnosis.category,
        statusCode: diagnosis.statusCode,
        provider:
            diagnosis.provider ?? _chatModelProviderLabel(resolvedProvider),
        model: resolvedModel,
        rawLog: diagnosis.rawLog,
        createdAt: DateTime.now(),
      ),
    );
    if (saved.isSafetyBlock) {
      await DatabaseHelper.invalidateSummariesForSafetyQuarantine(
        widget.conversationId,
        <int>[saved.sourceMessageId],
      );
      // The database pin may have been cleared above, but this open window can
      // still hold the same summary in memory. Force the next turn to rebuild
      // its static snapshot from the remaining valid summary chain.
      _cacheWindowSummaryStaticSnapshot = null;
      final identity = _requiredSessionIdentity;
      unawaited(
        ContextSummaryRepairService.processScope(
          characterId: identity.characterId,
          contextMode: identity.contextMode,
          continuityId: identity.continuityId,
        ),
      );
    }
    if (!mounted) return;
    _refreshChatState(() {
      _chatDiagnostics.removeWhere(
        (event) => event.sourceMessageId == sourceMessageId,
      );
      _chatDiagnostics.add(saved);
    });
    _scrollToBottom();
  }

  /// A failed turn can leave a half-streamed assistant reply (incomplete
  /// anchor). It answered the OLD prompt text, and for a mid-stream safety
  /// termination it is usually the exact output the provider flagged. Once the
  /// prompt is edited that anchor is stale; it must be dropped before the
  /// diagnostic (its only quarantine) is cleared, or every later request in
  /// this window would carry it as ordinary assistant history.
  Future<void> _dropIncompleteAnchorsForSource(int sourceMessageId) async {
    final anchorIds = _chatDiagnostics
        .where(
          (event) =>
              event.sourceMessageId == sourceMessageId &&
              event.anchorMessageId != sourceMessageId,
        )
        .map((event) => event.anchorMessageId)
        .toSet();
    for (final anchorId in anchorIds) {
      final index = _messages.indexWhere((m) => m.id == anchorId);
      final anchor = index >= 0
          ? _messages[index]
          : await DatabaseHelper.getMessageById(anchorId);
      if (anchor == null || anchor.isUser || !anchor.isIncomplete) continue;
      await DatabaseHelper.deleteMessageById(
        anchorId,
        reason: 'edit_failed_prompt',
      );
      _scratchDataMap.remove('msg_$anchorId');
      _transferDataMap.remove('msg_$anchorId');
      _webSearchResultsByMessageId.remove(anchorId);
      if (!mounted) continue;
      _refreshChatState(
        () => _messages.removeWhere((message) => message.id == anchorId),
      );
    }
  }

  Future<void> _clearChatDiagnosticForSource(int sourceMessageId) async {
    await DatabaseHelper.deleteChatDiagnosticsForMessages(<int>[
      sourceMessageId,
    ]);
    if (!mounted) return;
    _refreshChatState(
      () => _chatDiagnostics.removeWhere(
        (event) => event.sourceMessageId == sourceMessageId,
      ),
    );
  }

  Future<void> _retryChatDiagnostic(ChatDiagnosticEvent event) async {
    final lastMessageId = _messages.isEmpty ? null : _messages.last.id;
    if (event.isSafetyBlock && event.anchorMessageId != lastMessageId) {
      if (mounted) {
        _showChatNotice(
          L.pick(
            en: 'Later messages already skip this blocked turn. Edit or copy it if you want to send it again.',
            zhTW: '後面已有新訊息，此攔截紀錄已自動跳過；如需重發請長按編輯或複製。',
            zhCN: '后面已有新消息，此拦截记录已自动跳过；如需重发请长按编辑或复制。',
          ),
        );
      }
      return;
    }

    Future<void> removeDiagnostic() async {
      final id = event.id;
      if (id != null) await DatabaseHelper.deleteChatDiagnostic(id);
      if (!mounted) return;
      _refreshChatState(
        () => _chatDiagnostics.removeWhere(
          (item) => id != null
              ? item.id == id
              : item.sourceMessageId == event.sourceMessageId,
        ),
      );
    }

    // 這句其實已經回完（舊版會在回覆存好後誤掛這張卡）：收掉卡片就好。
    final sourceIndex = _messages.indexWhere(
      (message) => message.id == event.sourceMessageId,
    );
    final reply = sourceIndex < 0
        ? null
        : _messages.elementAtOrNull(sourceIndex + 1);
    if (reply != null && !reply.isUser && !reply.isIncomplete) {
      await removeDiagnostic();
      return;
    }

    if (event.anchorMessageId != event.sourceMessageId) {
      final anchor = await DatabaseHelper.getMessageById(event.anchorMessageId);
      if (anchor?.isIncomplete == true && anchor!.id != null) {
        await _retryIncompleteMessage(
          anchor.id!,
          beforeRetry: removeDiagnostic,
        );
        return;
      }
    }

    await _runMessageRetry(() async {
      final source = await DatabaseHelper.getMessageById(event.sourceMessageId);
      if (source == null || !source.isUser) return;
      await removeDiagnostic();
      // 圖片沿用 retryUserMessage.imagePaths，文字／圖片同一條路徑。
      await _sendMessageLocked(
        source.text,
        composerDraft: '',
        clearComposerOnAccept: false,
        retryUserMessage: source,
      );
    }, sourceMessageId: event.sourceMessageId);
  }

  Future<void> _runMessageRetry(
    Future<void> Function() retry, {
    int? sourceMessageId,
  }) async {
    if (!_isChatReady ||
        _sendSubmissionInProgress ||
        _isGenerating ||
        _imageGenerationActive) {
      if (mounted) {
        _showChatNotice(
          L.pick(
            en: 'The current reply is still finishing. Please try again in a moment.',
            zhTW: '目前回覆仍在收尾，請稍候再重新發送。',
            zhCN: '当前回复仍在收尾，请稍候再重新发送。',
          ),
        );
      }
      return;
    }
    if (mounted) {
      _refreshChatState(() => _sendSubmissionInProgress = true);
    } else {
      _sendSubmissionInProgress = true;
    }
    final generationSerialBefore = _generationSerial;
    try {
      await retry();
    } catch (error) {
      await _recoverEscapedGenerationFailure(
        error,
        generationSerialBefore: generationSerialBefore,
        sourceMessageId: sourceMessageId,
      );
    } finally {
      if (mounted) {
        _refreshChatState(() => _sendSubmissionInProgress = false);
      } else {
        _sendSubmissionInProgress = false;
      }
    }
  }

  Future<void> _recoverEscapedGenerationFailure(
    Object error, {
    required int generationSerialBefore,
    int? sourceMessageId,
  }) async {
    // A send either fails before _beginGeneration or during that one new
    // generation. If the serial moved further, edit/stop/dispose already
    // invalidated this work and it must not reset a newer turn.
    final serialDelta = _generationSerial - generationSerialBefore;
    if (serialDelta < 0 || serialDelta > 1) return;
    final wasStopped = _stopGenerationRequested;
    _finishFailedGeneration();
    if (!wasStopped && sourceMessageId != null) {
      await _persistApiFailure(error, sourceMessageId: sourceMessageId);
    }
  }
}
