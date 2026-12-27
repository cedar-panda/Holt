part of 'chat_screen.dart';

extension _ChatScreenBodyRead on _ChatScreenState {
  void _showBodyReadNotice({
    required int generationSerial,
    required String characterName,
  }) {
    _dismissActiveBodyReadNotice();
    _bodyReadNoticeGeneration = generationSerial;
    _bodyReadNoticeDismiss = _showChatNotice(
      L.pick(
        en: '$characterName felt your pulse',
        zhTW: '$characterName碰了一下你的脈搏',
        zhCN: '$characterName碰了一下你的脉搏',
      ),
      duration: const Duration(milliseconds: 2200),
    );
  }

  void _dismissBodyReadNoticeForGeneration(int generationSerial) {
    if (_bodyReadNoticeGeneration != generationSerial) return;
    _dismissActiveBodyReadNotice();
  }

  void _dismissActiveBodyReadNotice() {
    final dismiss = _bodyReadNoticeDismiss;
    _bodyReadNoticeDismiss = null;
    _bodyReadNoticeGeneration = null;
    dismiss?.call();
  }

  void _reportBodyReadIssue({
    required Object error,
    required String trigger,
    required String message,
    required String provider,
    required String model,
    String source = 'chat',
    Duration duration = const Duration(milliseconds: 3600),
  }) {
    unawaited(
      AppErrorLogService.record(
        error: error,
        trigger: trigger,
        source: source,
        provider: provider,
        model: model,
      ),
    );
    if (!mounted) return;
    _showChatNotice(message, tone: ThemedNoticeTone.error, duration: duration);
  }

  /// `body.read`：讀一次手錶數據，帶著它再請模型續寫一次。
  /// 只走一輪：續寫裡再出現 body.read 不再讀，避免來回打轉。
  Future<String> _runBodyReadFollowUp({
    required String initialVisibleText,
    required List<Map<String, String>> history,
    required ApiAdapter adapter,
    required String model,
    required StructuredPrompt structuredPrompt,
    required String providerName,
    required int generationSerial,
    required String characterName,
    required String userName,
  }) async {
    final String evidence;
    try {
      evidence = await BodySenseService.readForModel(
        characterId: _activeCharacterId,
        characterName: characterName,
        userName: userName,
      );
    } catch (error) {
      _reportBodyReadIssue(
        error: error,
        trigger: 'body_read_healthkit_failed',
        source: 'body_sense',
        provider: providerName,
        model: model,
        message: L.pick(
          en: 'The latest watch data could not be read. Nothing was sent to the model.',
          zhTW: '沒有讀到最新手錶資料，這次未把身體數據送給模型。',
          zhCN: '没有读到最新手表数据，这次未把身体数据发送给模型。',
        ),
      );
      return initialVisibleText;
    }
    if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
      return initialVisibleText;
    }
    if (mounted) {
      unawaited(IosHapticsService.playPulseTap());
      _showBodyReadNotice(
        generationSerial: generationSerial,
        characterName: characterName,
      );
      _refreshChatState(() {
        _clearStreamQueue();
        _streamingText = '';
        _visibleReplyComplete = false;
      });
    }

    final followInstruction = L.pick(
      en: 'The watch reading is complete. Answer the latest user now using this data. Do not emit body.read again.',
      zhTW: '手錶讀取已完成。現在直接根據這份數據回應對方，不要再次輸出 body.read。',
      zhCN: '手表读取已完成。现在直接根据这份数据回应对方，不要再次输出 body.read。',
    );
    final buffer = StringBuffer();
    var usage = const ApiUsage();
    try {
      await for (final chunk in adapter.sendMessageStream(
        // Keep the request ending at the latest user turn. Appending the
        // action-only assistant reply turns this into provider-specific
        // assistant prefill and some gateways never produce a fresh answer.
        messages: history,
        model: model,
        structuredPrompt: structuredPrompt.copyWith(
          ephemeralEvidencePart: SystemContextMarkdown.section(
            enTitle: 'Body (just read)',
            zhTWTitle: '身體（剛剛讀到的）',
            zhCNTitle: '身体（刚刚读到的）',
            content: '$evidence\n\n$followInstruction',
          ),
        ),
        onUsage: (value) => usage = value,
      )) {
        _dismissBodyReadNoticeForGeneration(generationSerial);
        if (!_isCurrentGeneration(generationSerial) ||
            _stopGenerationRequested) {
          return initialVisibleText;
        }
        buffer.write(chunk);
        if (mounted) _onStreamChunk(chunk);
      }
      if (mounted) _closeModelStreamInput();
      await _tokenTracker.recordRealUsage(
        provider: providerName,
        model: model,
        usage: usage,
        characterId: _activeCharacterId,
        conversationId: widget.conversationId,
        requestKind: ApiRequestKind.chat,
      );
      if (usage.cacheReadTokens > 0) {
        CacheSession.markCacheHit(widget.conversationId);
      }
      _showCacheUsageWarningIfNeeded(usage);
    } catch (error) {
      _reportBodyReadIssue(
        error: error,
        trigger: 'body_read_follow_up_failed',
        provider: providerName,
        model: model,
        duration: const Duration(seconds: 5),
        message: L.pick(
          en: 'The watch data was read, but the follow-up reply failed. This turn did not use that reading.',
          zhTW: '已讀到手錶資料，但續寫請求失敗；這一輪沒有接住剛才的數據。',
          zhCN: '已读到手表数据，但续写请求失败；这一轮没有接住刚才的数据。',
        ),
      );
      return initialVisibleText;
    } finally {
      _dismissBodyReadNoticeForGeneration(generationSerial);
    }

    final raw = ThinkingModePolicy.sanitizeVisibleReply(
      ThinkingModePolicy.moveProtocolTagsOutsideThinking(buffer.toString()),
      enabled: _generationThinkingDisplay.keepsVisibleThinking,
      handwritten: _generationThinkingDisplay == ThinkingDisplay.handwritten,
    );
    final followText = ModelActionProtocol.normalizeForLegacyProcessors(raw);
    if (followText.trim().isEmpty) {
      final error = StateError('body_read_follow_up_empty');
      _reportBodyReadIssue(
        error: error,
        trigger: 'body_read_follow_up_empty',
        provider: providerName,
        model: model,
        message: L.pick(
          en: 'The watch data was read, but the model returned no visible follow-up.',
          zhTW: '已讀到手錶資料，但模型沒有傳回可見的續寫。',
          zhCN: '已读到手表数据，但模型没有返回可见的续写。',
        ),
      );
      return initialVisibleText;
    }
    final first = initialVisibleText.trim();
    return first.isEmpty ? followText : '$first\n\n$followText';
  }
}
