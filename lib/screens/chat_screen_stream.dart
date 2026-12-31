// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

extension _ChatStreamMethods on _ChatScreenState {
  void _markFreshAssistantContext(int messageId) {
    _freshAssistantContextTimer?.cancel();
    _freshAssistantContextMessageId = messageId;
    _freshAssistantContextTimer = Timer(const Duration(milliseconds: 360), () {
      if (!mounted || _freshAssistantContextMessageId != messageId) return;
      _refreshChatState(() => _freshAssistantContextMessageId = null);
    });
  }

  void _setGenerating(bool v) {
    if (v && !mounted) return;
    if (_isGenerating == v) return;
    _isGenerating = v;
    if (v) {
      _generationStartedAt = DateTime.now();
      unawaited(IosReplyBackgroundTask.prepare(widget.conversationId));
      _visibleReplyComplete = false;
      _streamRevealDelayTimer?.cancel();
      _streamRevealTimer?.cancel();
      _streamRevealDelayTimer = null;
      _streamRevealTimer = null;
      _streamFirstChunkAt = null;
      _streamSurfaceDelayTimer?.cancel();
      _streamSurfaceVisible = false;
      // Let the sent user bubble settle before revealing the assistant
      // avatar/bubble. The stream queue keeps incoming chunks meanwhile.
      // Give the outgoing user bubble a little more breathing room before
      // the character/avatar surface appears.
      final delay = 360 + _streamSurfaceRandom.nextInt(260);
      _streamSurfaceDelayTimer = Timer(Duration(milliseconds: delay), () {
        if (!mounted || !_isGenerating) return;
        _streamSurfaceVisible = true;
        _refreshChatState(() {});
        _scrollToBottom();
        _scheduleStreamDrain();
      });
      _generationForegroundEndTimer?.cancel();
      _generationForegroundStartTimer?.cancel();
      // Starting the Android foreground isolate is expensive. Let the IME and
      // outgoing-bubble transition finish before doing that work.
      _generationForegroundStartTimer = Timer(
        const Duration(milliseconds: 600),
        () {
          if (!mounted || !_isGenerating) return;
          unawaited(GenerationForegroundGuard.begin());
        },
      );
    } else {
      unawaited(IosReplyBackgroundTask.releasePrepared(widget.conversationId));
      _streamSurfaceDelayTimer?.cancel();
      _streamSurfaceVisible = false;
      _generationForegroundStartTimer?.cancel();
      _generationForegroundEndTimer?.cancel();
      if (!mounted) {
        unawaited(GenerationForegroundGuard.end());
        return;
      }
      // Likewise, do not tear down the service in the same frame that inserts
      // the completed assistant bubble.
      _generationForegroundEndTimer = Timer(
        const Duration(milliseconds: 220),
        () => unawaited(GenerationForegroundGuard.end()),
      );
    }
  }

  void _onStreamChunk(String chunk) {
    if (!mounted || chunk.isEmpty) return;
    final visibleChunk = _modelStreamDecoder.add(
      chunk,
      onOrphanThinkingClosed: _discardOrphanThinkingPrefix,
    );
    if (visibleChunk.isEmpty) return;
    _streamFirstChunkAt ??= DateTime.now();
    _streamCharQueue.addAll(visibleChunk.characters);
    _scheduleStreamDrain();
  }

  void _closeModelStreamInput() {
    final visibleTail = _modelStreamDecoder.close(
      onOrphanThinkingClosed: _discardOrphanThinkingPrefix,
    );
    if (visibleTail.isNotEmpty) {
      _streamCharQueue.addAll(visibleTail.characters);
      _scheduleStreamDrain();
    }
  }

  void _discardOrphanThinkingPrefix() {
    _streamRevealDelayTimer?.cancel();
    _streamRevealTimer?.cancel();
    _streamRevealDelayTimer = null;
    _streamRevealTimer = null;
    _streamFirstChunkAt = null;
    _streamCharQueue.clear();
    if (_streamingText.isEmpty) return;
    _streamingText = '';
    _streamRevision.value++;
  }

  void _scheduleStreamDrain() {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
      // Receive/persist in background without character animation or scrolling.
      _streamingText += _streamCharQueue.join();
      _streamCharQueue.clear();
      return;
    }
    if (!_streamSurfaceVisible) return;
    if (_streamCharQueue.isEmpty || _streamRevealTimer != null) return;

    // Native providers use half of the relay reading buffer. Both still reveal
    // from a character queue, preventing provider-sized chunks from appearing
    // as visible paragraphs.
    final firstChunkAt = _streamFirstChunkAt ?? DateTime.now();
    final remainingDelay =
        StreamPresentationPolicy.initialDelay(_streamPresentationMode) -
        DateTime.now().difference(firstChunkAt);
    if (remainingDelay > Duration.zero) {
      if (_streamRevealDelayTimer == null ||
          !_streamRevealDelayTimer!.isActive) {
        _streamRevealDelayTimer = Timer(remainingDelay, () {
          _streamRevealDelayTimer = null;
          _scheduleStreamDrain();
        });
      }
      return;
    }
    _streamRevealTimer = Timer.periodic(
      StreamPresentationPolicy.characterInterval(_streamPresentationMode),
      (_) => _revealOneStreamCharacter(),
    );
  }

  void _revealOneStreamCharacter() {
    if (!mounted || !_isGenerating || !_streamSurfaceVisible) {
      _streamRevealTimer?.cancel();
      _streamRevealTimer = null;
      return;
    }
    if (_streamCharQueue.isEmpty) {
      _streamRevealTimer?.cancel();
      _streamRevealTimer = null;
      return;
    }

    _streamingText += _streamCharQueue.removeFirst();
    // Keep the same avatar + Thinking surface between search completion and
    // the first streamed response. Remove it with the first visible character
    // so the generic atom loader never flashes over the reply.
    if (_webSearchActivity?.status == WebSearchActivityStatus.completed ||
        _webSearchActivity?.status == WebSearchActivityStatus.failed) {
      _webSearchActivity = null;
    }
    _streamRevision.value++;
    _scheduleStreamScrollFollow();
    if (_streamCharQueue.isEmpty) {
      _streamRevealTimer?.cancel();
      _streamRevealTimer = null;
    }
  }

  void _clearStreamQueue() {
    _streamRevealDelayTimer?.cancel();
    _streamRevealTimer?.cancel();
    _streamRevealDelayTimer = null;
    _streamRevealTimer = null;
    _streamFirstChunkAt = null;
    _streamCharQueue.clear();
    _modelStreamDecoder.reset();
    _streamingText = '';
    _visibleReplyComplete = false;
  }

  Future<void> _finishStreamPresentation() async {
    if (_streamCharQueue.isEmpty) return;
    _scheduleStreamDrain();
    while (mounted &&
        _isGenerating &&
        !_stopGenerationRequested &&
        _streamCharQueue.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 32));
      _scheduleStreamDrain();
    }
  }

  Future<void> _markVisibleReplyComplete() async {
    _closeModelStreamInput();
    await _finishStreamPresentation();
    if (!mounted || _visibleReplyComplete) return;
    _visibleReplyComplete = true;
    _streamRevision.value++;
  }

  void _configureStreamPresentation(String provider) {
    _streamPresentationMode = StreamPresentationPolicy.forProvider(provider);
  }

  /// 進行中的請求用送出當下的思考鏈設定，中途切換不影響這一則。
  ThinkingDisplay get _streamThinkingDisplay =>
      _activeRequestThinkingDisplay ?? _generationThinkingDisplay;

  String _computeDisplayStreamingText() {
    return VisibleModelOutput.streaming(
      _streamingText,
      thinkingEnabled: _streamThinkingDisplay.keepsVisibleThinking,
      handwritten: _streamThinkingDisplay == ThinkingDisplay.handwritten,
    );
  }

  int _beginGeneration() {
    _stopGenerationRequested = false;
    _webSearchActivity = null;
    _pendingWebSearchResult = null;
    _pendingWebSearchFailureContext = '';
    return ++_generationSerial;
  }

  void _releaseSubmissionLockAfterAcceptance() {
    if (!_sendSubmissionInProgress) return;
    if (mounted) {
      _refreshChatState(() => _sendSubmissionInProgress = false);
    } else {
      _sendSubmissionInProgress = false;
    }
  }

  bool _isCurrentGeneration(int serial) => serial == _generationSerial;

  Future<void> _stopKeepAliveBeforeFirstMessage() async {
    try {
      await KeepAliveService.instance.stop().timeout(
        const Duration(seconds: 5),
      );
    } on TimeoutException {
      // stop() clears the in-memory lease before its first await. Platform
      // cleanup may finish in the background, but it must not leave the send
      // button disabled indefinitely.
      debugPrint('Keep-alive cleanup timed out; continuing first send.');
    }
  }

  void _stopActiveGeneration() {
    if (_stopGenerationRequested) return;
    _stopGenerationRequested = true;
    unawaited(_browserAutomationService.close());
    _dismissWebSearchConfirmation();
    // Provider cancellation can take time to unwind. End the visible busy
    // state now so one tap always restores the composer immediately.
    _finishFailedGeneration();
  }

  Future<({ApiAdapter adapter, String provider, String model})?>
  _prepareAdapterForGeneration({
    required int generationSerial,
    required int sourceMessageId,
  }) async {
    try {
      // Snapshot the exact provider/model pair once. Reading the provider,
      // building an adapter and then reading the model again leaves a race
      // where a settings change can persist mismatched reply metadata (for
      // example an Inkling model recorded as DeepInfra).
      final provider = await ApiSettings.getApiProvider();
      final model = await ApiSettings.getModelForProvider(provider);
      final adapter = await ApiSettings.buildAdapter(
        overrideProvider: provider,
        overrideModel: model,
        conversationId: widget.conversationId,
        characterId: _activeCharacterId,
      );
      return (adapter: adapter, provider: provider, model: model);
    } on ApiConfigException catch (error) {
      if (!_isCurrentGeneration(generationSerial)) return null;
      _finishFailedGeneration();
      await _persistApiFailure(error, sourceMessageId: sourceMessageId);
      return null;
    } catch (error) {
      if (!_isCurrentGeneration(generationSerial)) return null;
      _finishFailedGeneration();
      await _persistApiFailure(error, sourceMessageId: sourceMessageId);
      return null;
    }
  }

  void _invalidateGenerationState() {
    _dismissActiveBodyReadNotice();
    final adapter = _activeGenerationAdapter;
    _activeGenerationAdapter = null;
    adapter?.cancelActive();
    _dismissWebSearchConfirmation();
    _toolRunner.cancelActive(reason: 'Generation invalidated.');
    unawaited(_browserAutomationService.close());
    MemoryActions.clearSearchQuery(widget.conversationId);
    _clearStreamQueue();
    _stopGenerationRequested = false;
    _generationSerial++;
    _streamingText = '';
    _setGenerating(false);
    _chatSearching = false;
    _chatSearchQuery = '';
    _chatSearchResults = [];
    _webSearchActivity = null;
    _pendingWebSearchResult = null;
    _pendingWebSearchFailureContext = '';
  }

  /// 回覆的可見文字是空的（模型只回了思考或隱藏標籤）：不帶任何對話內容，
  /// 只記錄長度、輸出 token 與出現過的標籤名，方便定位「回覆不顯示」。
  void _reportEmptyVisibleReply({
    required String rawReply,
    required String provider,
    required String model,
    required ApiUsage usage,
  }) {
    final tags =
        RegExp(r'</?([A-Za-z_]{2,32})')
            .allMatches(rawReply)
            .map((match) => match.group(1)!.toLowerCase())
            .toSet()
            .toList()
          ..sort();
    final brackets =
        RegExp(r'\[([a-z_]{2,32})[:\]]')
            .allMatches(rawReply)
            .map((match) => match.group(1)!)
            .toSet()
            .toList()
          ..sort();
    unawaited(
      AppErrorLogService.record(
        error: StateError('empty_visible_reply'),
        trigger:
            'empty_visible_reply raw_len=${rawReply.length} '
            'out_tokens=${usage.completionTokens} '
            'tags=${tags.join(',')} brackets=${brackets.join(',')}',
        source: 'chat',
        provider: provider,
        model: model,
      ),
    );
    _showChatNotice(
      L.pick(
        en: 'The model replied with hidden content only. Please try again.',
        zhTW: '模型這次只回了隱藏內容，沒有可顯示的文字，請再試一次。',
        zhCN: '模型这次只回了隐藏内容，没有可显示的文字，请再试一次。',
      ),
      tone: ThemedNoticeTone.error,
      duration: const Duration(seconds: 3),
    );
  }
}
