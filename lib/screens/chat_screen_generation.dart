part of 'chat_screen.dart';

extension _ChatGenerationMethods on _ChatScreenState {
  bool _abortIfGenerationStopped(int generationSerial) {
    if (_isCurrentGeneration(generationSerial) && !_stopGenerationRequested) {
      return false;
    }
    _finishFailedGeneration();
    return true;
  }

  Future<String> _processScopedMemoryReply(
    String text, {
    required bool emotionEnabled,
    bool resetState = true,
    String provider = '',
    String modelId = '',
    int? sourceMessageId,
  }) async {
    final identity = _requiredSessionIdentity;
    final bucket = await _memoryBucket();
    if (identity.contextMode == ContextMode.rp) {
      return RpMemoryService.processReply(
        text,
        characterId: _activeCharacterId,
        mode: bucket,
        windowId: widget.conversationId,
        continuityId: identity.continuityId,
        emotionEnabled: emotionEnabled,
        resetState: resetState,
        provider: provider,
        modelId: modelId,
        sourceMessageId: sourceMessageId,
      );
    }
    return MemoryActions.processReply(
      text,
      characterId: _activeCharacterId,
      mode: bucket,
      windowId: widget.conversationId,
      emotionEnabled: emotionEnabled,
      resetState: resetState,
      contextMode: ContextMode.daily,
      continuityId: identity.continuityId,
      provider: provider,
      modelId: modelId,
      sourceMessageId: sourceMessageId,
    );
  }

  /// 生成態統一入口：熄屏/退後台會凍結流式回覆，
  /// 生成期間掛前台服務保護（GenerationForegroundGuard），結束即撤

  /// Closes only the visible reply surface. Memory, timeline, worldbook and
  /// other private actions may continue afterwards without leaving the bubble
  /// in a typing state or moving its avatar a second time.

  /// The submission lock only protects the short interval before a turn has
  /// been accepted and `_isGenerating` takes over. Keeping it for the whole
  /// request makes the send affordance look ready after visible streaming has
  /// ended while taps are still silently discarded by background post-work.

  /// 提取 `<x_post>` 內容並剝離，再走通用殘尾清理。
  /// 必須在 _stripInternalToolCalls 之前提取——_ChatScreenState._openTagRe 已含 x_post，
  /// 先 strip 會把標籤連同後文一起截掉。text/image 雙路徑共用。

  /// 發推流程：限額/連接檢查 → 確認卡（承諾過「先過目」）→ 發送。

  /// 消費本輪 `<buy>` 結果：送 user 成功 → 系統訊息落庫並即時上屏；
  /// 失敗 → SnackBar 提示（模型側回饋走 pendingBuyFailureNote 動態注入）。
  /// text / image 雙路徑共用此消費點。

  /// 每個窗口第一輪的狀態快照（背包星標、日常角色狀態）。
  /// 文字與圖片路徑共用，避免用圖片開窗時漏注入。

  /// 蛛網記憶串聯提示（本輪 runtime context，不追加到用戶原文）。

  /// 情緒座標範圍：RP 每條故事線各一份（平行時空），日常一份。
  String get _emotionScopeId {
    final identity = _sessionIdentity;
    if (identity == null) return _activeCharacterId;
    return EmotionCoordinates.scopeId(
      _activeCharacterId,
      identity.contextMode,
      identity.continuityId,
    );
  }

  /// Language changes are an explicit one-time static-prefix invalidation.
  /// Refresh only language-bearing snapshots; keep data baselines intact so
  /// deltas, summary pins, and append-only history semantics do not change.

  /// 上下文限制與側邊欄一致，以完整消息氣泡數計算。
  /// Cache 與上下文限制互斥，因此這裡不再為舊 Token 滯後邏輯保留
  /// 超額內容；始終只送出最新 N 條，讓 UI 數值與實際請求一致。

  /// 後台畫圖：不阻塞回覆顯示，完成後更新消息的圖與日誌

  /// 窗口摘要壓縮

  /// 靜態摘要 pin：綁對話 ID、出生釘一塊（最新滾動摘要原文）、存庫永凍。
  /// 之後不管壓縮 rotate、重開對話、摘要增刪，都讀這份釘死的複本——
  /// 前綴恆定，緩存不炸。詳見 cache_fix_定案清單.md。

  Future<void> _onSendMessage(
    String text, {
    bool clearComposerOnAccept = false,
  }) async {
    if (!_isChatReady ||
        _sendSubmissionInProgress ||
        _isGenerating ||
        _imageGenerationActive) {
      return;
    }

    // 這個角色還沒選過模型：先跳出選單，不送出；選好才接著送。
    if (_modelSelectionRequired) {
      _showChatNotice(
        L.pick(
          en: 'Choose a model for this character first',
          zhTW: '先幫這個角色選擇模型',
          zhCN: '先帮这个角色选择模型',
        ),
        duration: const Duration(milliseconds: 1400),
      );
      final picked = await _showModelPicker();
      if (!picked || !mounted || _modelSelectionRequired) return;
    }

    final generationSerialBefore = _generationSerial;
    final existingUserMessageIds = _messages
        .where((message) => message.isUser && message.id != null)
        .map((message) => message.id!)
        .toSet();

    if (mounted) {
      _refreshChatState(() => _sendSubmissionInProgress = true);
    } else {
      _sendSubmissionInProgress = true;
    }
    try {
      await _sendMessageLocked(
        text,
        composerDraft: text,
        clearComposerOnAccept: clearComposerOnAccept,
      );
    } catch (error) {
      Message? acceptedUserMessage;
      for (final message in _messages.reversed) {
        if (message.isUser &&
            message.id != null &&
            !existingUserMessageIds.contains(message.id)) {
          acceptedUserMessage = message;
          break;
        }
      }

      await _recoverEscapedGenerationFailure(
        error,
        generationSerialBefore: generationSerialBefore,
        sourceMessageId: acceptedUserMessage?.id,
      );
    } finally {
      if (mounted) {
        _refreshChatState(() => _sendSubmissionInProgress = false);
      } else {
        _sendSubmissionInProgress = false;
      }
    }
  }

  /// 文字與圖片共用的唯一發送路徑。[sourceImagePaths] 是本輪新選的圖
  /// （首次發送才複製進 app）；重試時沿用 [retryUserMessage] 已入庫的圖。
  Future<void> _sendMessageLocked(
    String text, {
    required String composerDraft,
    required bool clearComposerOnAccept,
    Message? retryUserMessage,
    List<String> sourceImagePaths = const <String>[],
  }) async {
    if (!_isChatReady) return;
    if (retryUserMessage == null && sourceImagePaths.isEmpty) {
      final protocolProbe = Message(
        conversationId: widget.conversationId,
        characterId: _activeCharacterId,
        text: text,
        isUser: true,
      );
      if (protocolProbe.isUserFirstContinuation) {
        await _persistUserFirstContinuationAction(text);
        return;
      }
    }
    final conversationId = widget.conversationId;
    // 新窗口（或「繼續在這聊」之後）第一句話 → 停止舊窗口保活 + 切換緩存會話
    if (_messages
        .where(
          (m) =>
              m.isUser &&
              !m.isRpChapterContinuation &&
              !m.isWindowContinueMarker,
        )
        .isEmpty) {
      await _stopKeepAliveBeforeFirstMessage();
      if (!mounted) return;
      CacheSession.bind(_requiredSessionIdentity);
    }
    // 情緒衰減 tick（冪等：未到刷新間隔的點不會被動）
    EmotionCoordinates.tickDecay(_emotionScopeId);
    if (_isGenerating) return;
    if (_imageGenerationActive) return; // 圖片生成中不允許發送
    // 本地模型還在加載中 → 提示用戶稍候
    if (_localModelLoading) {
      _showChatNotice(
        L.pick(
          en: 'Local model is loading, please wait...',
          zhTW: '本地模型加載中，請稍候……',
        ),
        duration: const Duration(milliseconds: 1200),
      );
      return;
    }
    _userScrolledUp = false; // 新消息 → 重新跟隨

    // 有待發圖片 → 圖文一起送
    if (retryUserMessage == null && _pendingImagePaths.isNotEmpty) {
      final imagePaths = List<String>.from(_pendingImagePaths);
      _refreshChatState(() => _pendingImagePaths.clear());
      return _sendMessageLocked(
        text,
        composerDraft: composerDraft,
        clearComposerOnAccept: clearComposerOnAccept,
        sourceImagePaths: imagePaths,
      );
    }

    // 有待發表情包 → 文字 + 表情包一起送
    if (retryUserMessage == null && _pendingSticker != null) {
      final sticker = _pendingSticker!;
      _refreshChatState(() => _pendingSticker = null);
      final stickerTag = '[sticker:${sticker.id}]';
      final combined = text.isNotEmpty ? '$text\n$stickerTag' : stickerTag;
      // 遞迴回 _onSendMessage，此時 _pendingSticker 已清空不會再進來
      return _sendMessageLocked(
        combined,
        composerDraft: composerDraft,
        clearComposerOnAccept: clearComposerOnAccept,
        sourceImagePaths: sourceImagePaths,
      );
    }

    // 有掛起禮物 → 入對方背包 + 消息尾附 [gift:名稱]（氣泡隱藏、模型可見）
    final giftTag = retryUserMessage == null ? await _consumePendingGift() : '';
    if (giftTag.isNotEmpty) {
      return _sendMessageLocked(
        text.isNotEmpty ? '$text$giftTag' : giftTag.trim(),
        composerDraft: composerDraft,
        clearComposerOnAccept: clearComposerOnAccept,
        sourceImagePaths: sourceImagePaths,
      );
    }

    // 有掛起結婚證 → 消息尾附邀請標記＋動態語義說明（偶發事件不進靜態；簡繁英三語）
    if (retryUserMessage == null && _pendingMarriageCert) {
      _refreshChatState(() => _pendingMarriageCert = false);
      final certTag = MarriageService.certTagNote();
      return _sendMessageLocked(
        text.isNotEmpty ? '$text$certTag' : certTag.trim(),
        composerDraft: composerDraft,
        clearComposerOnAccept: clearComposerOnAccept,
        sourceImagePaths: sourceImagePaths,
      );
    }

    final savedImagePaths = retryUserMessage != null
        ? retryUserMessage.imagePaths
        : (await Future.wait(
            sourceImagePaths.map(ImageService.copyToAppDir),
          )).where((value) => value.isNotEmpty).toList(growable: false);
    if (sourceImagePaths.isNotEmpty && savedImagePaths.isEmpty) return;
    final hasImages = savedImagePaths.isNotEmpty;
    final titleSeedText = text.trim().isEmpty && hasImages
        ? L.pick(en: 'Photo', zhTW: '圖片', zhCN: '图片')
        : text;
    final pendingTransfer = retryUserMessage == null
        ? _pendingUserTransfer
        : null;
    final pendingScratchGiftWho = retryUserMessage == null
        ? _pendingScratchGiftWho
        : null;
    final pendingScratchGift = pendingScratchGiftWho == null
        ? null
        : await _createScratchGiftData(pendingScratchGiftWho);
    if (pendingScratchGiftWho != null && pendingScratchGift == null) return;

    var outboundText =
        retryUserMessage?.text ?? _appendTransferTag(text, pendingTransfer);
    if (retryUserMessage == null) {
      outboundText = _appendScratchGiftTag(outboundText, pendingScratchGift);
    }
    if (outboundText.isEmpty && !hasImages) return;
    if (pendingTransfer != null) {
      if (mounted) {
        _refreshChatState(() => _pendingUserTransfer = null);
      } else {
        _pendingUserTransfer = null;
      }
    }
    if (pendingScratchGift != null) {
      if (mounted) {
        _refreshChatState(() => _pendingScratchGiftWho = null);
      } else {
        _pendingScratchGiftWho = null;
      }
    }

    final baseSessionIdentity = _requiredSessionIdentity;
    late final UserPersona turnPersona;
    if (retryUserMessage != null &&
        retryUserMessage.userPersonaSnapshot.trim().isNotEmpty) {
      final stored = await UserPersonaService.getPersona(
        retryUserMessage.userPersonaId ?? '',
        includeArchived: true,
      );
      turnPersona = UserPersona.fromPromptSnapshot(
        retryUserMessage.userPersonaSnapshot,
        avatarPath: stored?.avatarPath ?? '',
      );
    } else {
      turnPersona = (await UserPersonaService.resolveForNewWindow(
        characterId: _activeCharacterId,
        contextMode: baseSessionIdentity.contextMode,
        continuityId: baseSessionIdentity.continuityId,
      )).persona;
    }
    final turnSessionIdentity = baseSessionIdentity.withUserPersonaId(
      turnPersona.id,
    );
    CacheSession.bind(turnSessionIdentity);
    await UserAvatarGlowService.load(
      turnPersona.id,
      characterId: _activeCharacterId,
    );
    _userPersona = turnPersona;
    _userAvatarPath = turnPersona.avatarPath.trim().isEmpty
        ? null
        : turnPersona.avatarPath.trim();
    _userPersonasById[turnPersona.id] = turnPersona;

    late final Message userMsgWithId;
    if (retryUserMessage != null) {
      if (retryUserMessage.id == null) return;
      userMsgWithId = retryUserMessage;
    } else {
      await _insertStampEvent();
      final userMsg = Message(
        conversationId: conversationId,
        characterId: _activeCharacterId,
        userPersonaId: turnPersona.id,
        userPersonaSnapshot: turnPersona.toPromptSnapshot(),
        text: outboundText,
        isUser: true,
        imagePaths: savedImagePaths,
        quote: _pendingQuote,
      );
      final userId = await DatabaseHelper.insertMessage(userMsg);
      _pendingQuote = null;
      unawaited(MarriageService.scanMessage(userMsg.text, _activeCharacterId));
      _markMessageSentInSession();
      unawaited(ReplyNotificationService.requestPermissionOnFirstSend());
      if (clearComposerOnAccept) {
        _clearComposerIfUnchanged(composerDraft);
      }

      // 如果有 pending 轉帳，掛到這條消息上
      if (pendingTransfer != null) {
        final msgKey = 'msg_$userId';
        await TransferService.saveData(msgKey, pendingTransfer);
        _transferDataMap[msgKey] = pendingTransfer;
      }
      if (pendingScratchGift != null) {
        final msgKey = 'msg_$userId';
        await ScratchService.saveData(msgKey, pendingScratchGift);
        _scratchDataMap[msgKey] = pendingScratchGift;
      }

      userMsgWithId = Message(
        id: userId,
        conversationId: userMsg.conversationId,
        characterId: userMsg.characterId,
        userPersonaId: userMsg.userPersonaId,
        userPersonaSnapshot: userMsg.userPersonaSnapshot,
        text: userMsg.text,
        isUser: true,
        imagePaths: userMsg.imagePaths,
        quote: userMsg.quote,
        createdAt: userMsg.createdAt,
      );
    }
    final promptVisibleOutboundText = userMsgWithId.promptVisibleText;
    final startsNewCharacterWorkshop = RegExp(
      r'^/newchar(?:\s|$)',
      caseSensitive: false,
    ).hasMatch(promptVisibleOutboundText.trim());
    if (startsNewCharacterWorkshop) {
      _newCharacterWorkshopActive = true;
    }
    final isNewCharacterCommand = _newCharacterWorkshopActive;
    final quarantinedIds = ChatDiagnosticEvent.safetyQuarantinedMessageIds(
      _chatDiagnostics,
      activeRetrySourceMessageId: retryUserMessage?.id,
    );
    final usableHistory = _messages.where(
      (message) => message.id == null || !quarantinedIds.contains(message.id),
    );
    final workingMessages = retryUserMessage == null
        ? <Message>[...usableHistory, userMsgWithId]
        : <Message>[...usableHistory];
    final generationSerial = _beginGeneration();
    if (mounted) {
      _refreshChatState(() {
        if (retryUserMessage == null) _messages.add(userMsgWithId);
        _setGenerating(true);
        _streamingText = '';
      });
      _releaseSubmissionLockAfterAcceptance();
      _scrollToBottom();
    } else {
      _streamingText = '';
      _releaseSubmissionLockAfterAcceptance();
    }

    final visibleUserMessageCount = workingMessages
        .where((m) => m.isUser && !m.isRpChapterContinuation)
        .length;
    if (retryUserMessage == null &&
        (userMsgWithId.isRpChapterContinuation ||
            visibleUserMessageCount == 1)) {
      // 先用前 20 字佔位
      final titleText = _titleTextForFirstMessage(
        titleSeedText,
        pendingTransfer,
        pendingScratchGift,
      );
      final tempTitle = titleText.length > 20
          ? '${titleText.substring(0, 20)}...'
          : titleText;
      await DatabaseHelper.updateConversation(conversationId, title: tempTitle);
      _shouldAutoName = true; // 等 AI 回覆後自動命名
    }

    final preparedAdapter = await _prepareAdapterForGeneration(
      generationSerial: generationSerial,
      sourceMessageId: userMsgWithId.id!,
    );
    if (_abortIfGenerationStopped(generationSerial)) return;
    if (preparedAdapter == null) {
      if (mounted) _scrollToBottom();
      return;
    }
    final adapter = preparedAdapter.adapter;
    final providerName = preparedAdapter.provider;
    final model = preparedAdapter.model;
    _activeGenerationAdapter = adapter;

    // ═══ 並行化：一次發射所有獨立的異步調用，大幅減少等待 ═══
    final charId = _activeCharacterId;
    final sessionIdentity = turnSessionIdentity;
    final previousWindowTurnsF = _previousWindowTurnsFuture;
    final historicalImageRefreshF = previousWindowTurnsF.then((previous) async {
      final imageMessages = <Message>[
        ...previous,
        ...workingMessages.where((message) => message.id != userMsgWithId.id),
      ].where((message) => message.imagePaths.isNotEmpty).toList();
      final prepared =
          await ImageDescriptionService.lockAndRefreshHistoricalMessages(
            imageMessages,
            currentProvider: providerName,
            currentModel: model,
          );
      return <int, Message>{
        for (final message in prepared)
          if (message.id != null) message.id!: message,
      };
    });
    final previousVisibleMessageAtF =
        sessionIdentity.contextMode == ContextMode.daily &&
            retryUserMessage == null
        ? previousWindowTurnsF.then<DateTime?>((previousWindowTurns) {
            final candidates = <Message>[
              ...previousWindowTurns,
              ...workingMessages,
            ];
            for (final message in candidates.reversed) {
              if (message.id == userMsgWithId.id ||
                  message.isIncomplete ||
                  message.isRpChapterContinuation) {
                continue;
              }
              if (message.promptVisibleText.trim().isNotEmpty ||
                  message.imagePaths.isNotEmpty) {
                return message.createdAt;
              }
            }
            return null;
          })
        : Future<DateTime?>.value(null);
    // 同一天連發幾則才等到回覆的，從第一則往前找，不然中間那則會被當成
    // 「剛剛才來過」。
    var turnStartedAt = userMsgWithId.createdAt;
    for (final message in workingMessages.reversed) {
      if (message.id == userMsgWithId.id) continue;
      if (!message.isUser ||
          ConversationTimeContext.calendarDaysBetween(
                message.createdAt,
                turnStartedAt,
              ) !=
              0) {
        break;
      }
      turnStartedAt = message.createdAt;
    }
    final lastContactAtF = sessionIdentity.contextMode == ContextMode.daily
        ? DatabaseHelper.getLastUserContactBefore(charId, turnStartedAt)
        : Future<DateTime?>.value(null);
    final systemPromptF = Future<String>.value(
      _userPersona?.promptContent ?? '',
    );
    final bucketF = _memoryBucket();
    final userProfileF = _buildUserProfilePrompt();
    final selfNotesEnabledF = sessionIdentity.contextMode == ContextMode.rp
        ? Future<bool>.value(false)
        : MemorySettings.getSelfNotesEnabled();
    final selfNotesF = selfNotesEnabledF.then<String>((enabled) async {
      if (!enabled) return '';
      return DatabaseHelper.getSelfNotesForPrompt(
        charId,
        limit: await MemorySettings.getSelfNotesInjectionLimit(),
      );
    });
    final userNicknameF = Future<String>.value(_userPersonaName);
    // RP 平行時空：日常生活類工具依設定過濾；RP 自動套用的預設也只在這裡生效，
    // 所以各項開關一律從這份讀，不直接讀全域設定。
    final toolFeaturesF = ToolFeatureSettings.loadForContext(
      sessionIdentity.contextMode,
    );
    final emotionEnabledF = toolFeaturesF.then((f) => f.emotionEnabled);
    final timelineEnabledF = MemorySettings.getTimelineEnabled();
    final memoryWriteEnabledF = MemorySettings.getMemoryWriteEnabled();
    final conciseOnF = ApiSettings.getConciseMode();
    final freeformOnF = ApiSettings.getFreeformMode();
    final thinkingDisplayF = ApiSettings.getThinkingDisplay(
      characterId: charId,
      conversationId: widget.conversationId,
    );
    final enableVibrationF = UserSettings.getEnableVibration();
    final charDataF = DatabaseHelper.getCharacter(charId);
    final isSpiderWebEnabledF = charDataF.then(
      (c) =>
          sessionIdentity.contextMode == ContextMode.daily &&
          (c?['is_spider_web_enabled'] as int? ?? 0) == 1,
    );
    final staticWindowSummaryF = _buildStaticWindowSummaryPrompt(charId);
    final dynamicWindowSummaryF = _buildDynamicWindowSummaryPrompt(
      charId,
      currentMessage: promptVisibleOutboundText,
    );

    // 提取上一輪對話餘溫（最近 2 條可見訊息），供日常記憶檢索防指代斷片
    final recentTurnContextParts = <String>[];
    for (final message in workingMessages.reversed) {
      if (message.id == userMsgWithId.id ||
          message.isIncomplete ||
          message.isRpChapterContinuation ||
          message.isWindowContinueMarker) {
        continue;
      }
      final visible = message.promptVisibleText.trim();
      if (visible.isEmpty) continue;
      recentTurnContextParts.add(
        visible.length > 240 ? visible.substring(0, 240) : visible,
      );
      if (recentTurnContextParts.length >= 2) break;
    }
    final recentTurnContext = recentTurnContextParts.reversed.join('\n');

    // 記憶注入依賴 bucket，先 await bucket 再發射
    final bucket = await bucketF;
    final memoryPromptF = sessionIdentity.contextMode == ContextMode.rp
        ? Future<DeferredPrompt>.value(DeferredPrompt.empty())
        : emotionEnabledF.then(
            (emotionEnabled) => Retriever.buildMemoryPrompt(
              mode: bucket,
              currentMessage: promptVisibleOutboundText,
              recentContext: recentTurnContext,
              characterId: charId,
              windowId: widget.conversationId,
              emotionEnabled: emotionEnabled,
              contextMode: sessionIdentity.contextMode,
              continuityId: sessionIdentity.continuityId,
            ),
          );

    // 動態部分：也提前發射
    final emoStateF = emotionEnabledF.then(
      (enabled) async =>
          enabled ? await EmotionCoordinates.statePrompt(_emotionScopeId) : '',
    );
    final recallPromptF = timelineEnabledF.then<String>((enabled) async {
      if (!enabled || sessionIdentity.contextMode == ContextMode.rp) return '';
      return CharacterTimelineService.recallPrompt(
        charId,
        promptVisibleOutboundText,
      );
    });
    final rpStoryContextPartsF = sessionIdentity.contextMode == ContextMode.rp
        ? historicalImageRefreshF.then((refreshed) {
            final recentMessages = _messages
                .map(
                  (message) => message.id == null
                      ? message
                      : refreshed[message.id] ?? message,
                )
                .toList(growable: false);
            return Future.wait<String>(<Future<String>>[
              RpStoryService.recallPrompt(
                charId,
                promptVisibleOutboundText,
                continuityId: sessionIdentity.continuityId,
                recentMessages: recentMessages,
                leadNames: <String>{_characterName, _userPersonaName},
              ),
              RpStoryStateService.recallPrompt(
                charId,
                continuityId: sessionIdentity.continuityId,
                recentMessages: recentMessages,
              ),
              RpWorldbookService.recallTriggeredPrompt(
                characterId: charId,
                continuityId: sessionIdentity.continuityId,
                query: promptVisibleOutboundText,
              ),
            ]);
          })
        : Future<List<String>>.value(const <String>[]);
    // 收集結果
    final systemPrompt = await systemPromptF;
    _currentModel = model;
    var memoryPrompt = await memoryPromptF;
    final userProfile = await userProfileF;
    final selfNotes = await selfNotesF;
    final userNicknameStr = await userNicknameF;
    final isSpiderWebEnabled =
        await isSpiderWebEnabledF && (await toolFeaturesF).memoryEnabled;
    final charData = await charDataF;
    final pinnedProfile = await _resolveOrPinCharacterProfileSnapshot(
      conversationId: conversationId,
      charData: charData,
      mode: sessionIdentity.contextMode,
    );
    final charDesc = pinnedProfile.profileText;
    final charName = pinnedProfile.name;
    final toolFeatures = await toolFeaturesF;
    final emotionEnabled = toolFeatures.emotionEnabled;
    final bioclockEnabled = toolFeatures.bioclockEnabled;
    final timelineEnabled = await timelineEnabledF;
    final memoryWriteEnabled =
        await memoryWriteEnabledF && toolFeatures.memoryEnabled;
    _configureStreamPresentation(providerName);
    final conciseOn = await conciseOnF;
    final freeformOn = await freeformOnF;
    final thinkingDisplay = await thinkingDisplayF;
    // 這條路徑的 thinkingEnabled 只代表「回覆裡的 <think> 留著顯示」；
    // 要不要跟供應商拿原生思考由 buildAdapter 依同一份設定決定。
    final thinkingEnabled = thinkingDisplay.keepsVisibleThinking;
    final handwrittenThinking = thinkingDisplay == ThinkingDisplay.handwritten;
    _generationThinkingDisplay = thinkingDisplay;
    // 貼貼只是碰一下，被貼的那句裡有「搜尋」之類的字也不該真的去搜。
    final webSearchEnabled =
        toolFeatures.webSearchEnabled && !userMsgWithId.isStampEvent;
    final freeDiaryEnabled = await MemorySettings.getFreeDiaryEnabled();
    if (_abortIfGenerationStopped(generationSerial)) return;

    final staticWindowSummary = await staticWindowSummaryF;
    final staticBundle = await _buildCommonStaticParts(
      characterId: charId,
      continuityId: sessionIdentity.continuityId,
      systemPrompt: systemPrompt,
      charDesc: charDesc,
      characterName: charName,
      characterRemark: charData?['remark'] as String? ?? '',
      userProfile: userProfile,
      selfNotes: selfNotes,
      userNickname: userNicknameStr,
      isSpiderWebEnabled: isSpiderWebEnabled,
      memoryWriteEnabled: memoryWriteEnabled,
      emotionEnabled: emotionEnabled,
      bioclockEnabled: bioclockEnabled,
      imagegenEnabled: toolFeatures.imageGenerationEnabled,
      webSearchEnabled: webSearchEnabled,
      whisperModelOverrideEnabled:
          (charData?['whisper_model_override'] as int? ?? 1) == 1,
      autoProfileEditEnabled: pinnedProfile.autoEditEnabled,
      providerName: providerName,
      staticWindowSummary: staticWindowSummary,
      contextMode: sessionIdentity.contextMode,
      toolFeatures: toolFeatures,
      freeDiaryEnabled: freeDiaryEnabled,
    );

    final dynamicParts = <String>[];
    final controlParts = <String>[];
    if (isNewCharacterCommand) {
      controlParts.add(GuideService.newCharacterPrompt());
    }
    final isRpContext = sessionIdentity.contextMode == ContextMode.rp;
    final turnEffects = DeferredPromptBatch();
    if (!isRpContext) turnEffects.add(memoryPrompt);
    final remarkChangePrompt = await CharacterRemarkService.buildPendingPrompt(
      characterId: charId,
      characterName: charName,
    );
    if (remarkChangePrompt.isNotEmpty) {
      turnEffects.add(remarkChangePrompt);
    }
    final now = DateTime.now();
    final skyConstellationPrompt =
        await SkyConstellationService.dynamicPrompt();
    if (skyConstellationPrompt.isNotEmpty) {
      dynamicParts.add(skyConstellationPrompt);
    }
    final userAvatarGlowPrompt = UserAvatarGlowService.promptFor(
      turnPersona,
      characterId: _activeCharacterId,
    );
    if (userAvatarGlowPrompt.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'User Avatar Glow',
          zhTWTitle: 'User 頭像流光',
          zhCNTitle: 'User 头像流光',
          content: userAvatarGlowPrompt,
        ),
      );
    }
    if (isRpContext &&
        memoryWriteEnabled &&
        MemoryActions.isRpCorrectionIntent(promptVisibleOutboundText)) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'RP Correction',
          zhTWTitle: 'RP 修正',
          zhCNTitle: 'RP 修正',
          content: MemoryActions.rpCorrectionRuntimeInstruction(),
        ),
      );
    }
    final diaryPrompt = await CharacterDiaryService.buildNightPrompt(
      characterId: charId,
      conversationId: widget.conversationId,
      sourceMessageId: userMsgWithId.id!,
      userName: userNicknameStr,
      currentUserContent: promptVisibleOutboundText.isEmpty && hasImages
          ? '（用戶發送了一張圖片）'
          : promptVisibleOutboundText,
      contextMode: sessionIdentity.contextMode,
      enabled: toolFeatures.diaryEnabled,
      freeDiaryEnabled: freeDiaryEnabled,
      now: now,
    );
    if (diaryPrompt.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Evening Diary',
          zhTWTitle: '晚間日記',
          zhCNTitle: '晚间日记',
          content: diaryPrompt.text,
        ),
      );
      turnEffects.add(diaryPrompt);
    }
    if (!isRpContext && memoryPrompt.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Memory',
          zhTWTitle: '記憶',
          zhCNTitle: '记忆',
          content: memoryPrompt.text,
        ),
      );
    }
    // 1v1 日常對話的群記憶：只在聊到群或同群過的人時召回這位角色自己記得的，
    // 只進 request-only 動態區；窗口選了「隔離群消息」就不翻。
    if (!isRpContext &&
        promptVisibleOutboundText.trim().isNotEmpty &&
        !await MemorySettings.isGroupMemoryIsolated(widget.conversationId)) {
      final secondaryGroupMem =
          await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
            characterId: charId,
            userMessageText: promptVisibleOutboundText,
          );
      if (secondaryGroupMem.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Secondary Group Memory',
            zhTWTitle: '群聊共同回憶（次要參考）',
            zhCNTitle: '群聊共同回忆（次要参考）',
            content: secondaryGroupMem,
          ),
        );
      }
    }
    // 本窗口已記下／已提出的記憶關鍵詞：模型看不到自己之前的私有動作，
    // 沒有這段就會把同一件事反覆提出。只進 request-only 動態區。
    if (memoryWriteEnabled || isSpiderWebEnabled) {
      final recordedDigest = await WindowMemoryDigest.buildPrompt(
        widget.conversationId,
      );
      if (recordedDigest.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Already Recorded',
            zhTWTitle: '已記憶',
            zhCNTitle: '已记忆',
            content: recordedDigest,
          ),
        );
      }
    }
    if (await IosEventKitService.isEnabled()) {
      final schedule = await IosEventKitService.windowPrompt(
        widget.conversationId,
        now: now,
      );
      if (schedule.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Already Scheduled',
            zhTWTitle: '已寫入行事曆',
            zhCNTitle: '已写入日历',
            content: schedule,
          ),
        );
      }
    }
    final rawContextSummary = await dynamicWindowSummaryF;
    var recallPrompt = await recallPromptF;
    // 日常模式尾端動態連續性總水閘：優先保底直接命中的記憶與時間線近況，
    // 動態摘要用剩餘字數額度，防止尾端背景過肥稀釋注意力。
    // 所選窗口摘要已在 staticWindowSummary 裡，一併扣掉。
    final dailySummaryPoolBudget = max(
      800,
      ContextCompressor.rpLiveContinuityMaxChars -
          staticWindowSummary.length -
          memoryPrompt.text.length -
          recallPrompt.length,
    );
    final contextSummary = isRpContext
        ? rawContextSummary
        : ContextCompressor.fitRpSummaryToCharacterBudget(
            rawContextSummary,
            dailySummaryPoolBudget,
            preferLatest: true,
          );
    if (isRpContext) {
      final alreadyInjected = <String>[
        staticWindowSummary,
        contextSummary,
      ].where((part) => part.trim().isNotEmpty).toList(growable: false);
      final rpMemoryPromptF = RpMemoryService.buildPrompt(
        mode: bucket,
        currentMessage: promptVisibleOutboundText,
        characterId: charId,
        windowId: widget.conversationId,
        continuityId: sessionIdentity.continuityId,
        emotionEnabled: emotionEnabled,
        alreadyInjected: alreadyInjected,
      );
      final rpTimelinePromptF = timelineEnabled
          ? RpCharacterTimelineService.recallPrompt(
              charId,
              promptVisibleOutboundText,
              continuityId: sessionIdentity.continuityId,
              alreadyInjected: alreadyInjected,
            )
          : Future<String>.value('');
      memoryPrompt = await rpMemoryPromptF;
      recallPrompt = await rpTimelinePromptF;
      turnEffects.add(memoryPrompt);
    }
    final storyBudget = min(
      ContextCompressor.rpStoryContextMaxChars,
      max(
        0,
        ContextCompressor.rpLiveContinuityMaxChars -
            staticWindowSummary.length -
            contextSummary.length,
      ),
    );
    final rpStoryContextParts = await rpStoryContextPartsF;
    final rpStoryContext = isRpContext
        ? ContextCompressor.fitPrioritizedRpReferencePartsToCharacterBudget(
            storyState: rpStoryContextParts.length > 1
                ? rpStoryContextParts[1]
                : '',
            story: rpStoryContextParts.isNotEmpty ? rpStoryContextParts[0] : '',
            worldbook: rpStoryContextParts.length > 2
                ? rpStoryContextParts[2]
                : '',
            memory: memoryPrompt.text.isEmpty
                ? ''
                : SystemContextMarkdown.section(
                    enTitle: 'Memory',
                    zhTWTitle: '記憶',
                    zhCNTitle: '记忆',
                    content: memoryPrompt.text,
                  ),
            timeline: recallPrompt.isEmpty
                ? ''
                : SystemContextMarkdown.section(
                    enTitle: 'Timeline Recall',
                    zhTWTitle: '時間線召回',
                    zhCNTitle: '时间线召回',
                    content: recallPrompt,
                  ),
            maxCharacters: storyBudget,
          )
        : '';
    if (contextSummary.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Conversation Summary',
          zhTWTitle: '對話摘要',
          zhCNTitle: '对话摘要',
          content: contextSummary,
        ),
      );
    }
    if (rpStoryContext.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Story Reference',
          zhTWTitle: '劇情參考',
          zhCNTitle: '剧情参考',
          content: rpStoryContext,
        ),
      );
    }

    if (toolFeatures.coinSnapshotEnabled) {
      final coinDelta = await _coinDeltaPrompt(charId);
      if (coinDelta.isNotEmpty) dynamicParts.add(coinDelta);
    }
    // 背包窗內變動（「杯子+1（小禾送的）」式增減量）
    if (toolFeatures.shopEnabled && _packQtySnapshot != null) {
      final packDelta = await ShopService.buildPackDelta(
        charId,
        _packQtySnapshot!,
      );
      if (packDelta.isNotEmpty) {
        dynamicParts.add(
          '${L.pick(en: '【Backpack Changes】', zhTW: '【背包變動】')}$packDelta',
        );
      }
    }
    if (toolFeatures.scratchEnabled) {
      final scratchGiftPrompt = _scratchGiftDynamicPrompt(pendingScratchGift);
      if (scratchGiftPrompt.isNotEmpty) dynamicParts.add(scratchGiftPrompt);
    }

    // 上輪購買失敗回饋（消費即清，防止她以為禮物送出去了）
    final buyFailPrompt = toolFeatures.shopEnabled
        ? _pendingBuyFailurePrompt()
        : DeferredPrompt.empty();
    if (buyFailPrompt.isNotEmpty) {
      dynamicParts.add(buyFailPrompt.text);
      turnEffects.add(buyFailPrompt);
    }

    // 同逛商店：邀請後清單跟隨 3 輪（動態注入不入庫）
    final browsePrompt = toolFeatures.shopEnabled
        ? await _shopBrowsePrompt()
        : DeferredPrompt.empty();
    if (browsePrompt.isNotEmpty) {
      dynamicParts.add(browsePrompt.text);
      turnEffects.add(browsePrompt);
    }

    // 結婚證：解鎖後她也可主動遞（未簽＋未遞過才注入）
    final dailyLifeTools = toolFeatures.dailyLifeToolsAllowed(
      sessionIdentity.contextMode,
    );
    if (toolFeatures.characterToolsEnabled && dailyLifeTools) {
      final proposeHint = await MarriageService.proposeHintPrompt(charId);
      if (proposeHint.isNotEmpty) dynamicParts.add(proposeHint);
    }

    // X 發文動態狀態（剩餘條數每日變，不能進靜態）
    if (toolFeatures.characterToolsEnabled && dailyLifeTools) {
      final xHint = await XPostSettings.promptHint(charId);
      if (xHint.isNotEmpty) {
        dynamicParts.add(
          '${L.pick(en: '【X Posting Status】', zhTW: '【X 發文狀態】')}$xHint',
        );
      }
    }

    // 每輪動態注入，避免改動角色靜態 prompt 與既有 provider cache。
    if (toolFeatures.emailDraftEnabled) {
      dynamicParts.add(EmailDraftTool.runtimeInstruction());
    }
    final whisperState = await WhisperService.load(
      charId,
      rpStoryline: _whisperStoryline,
    );
    if (toolFeatures.characterToolsEnabled &&
        whisperState.modelOverrideEnabled) {
      dynamicParts.add(
        WhisperService.runtimeInstruction(
          whisperState,
          characterName: charName,
          userName: userNicknameStr,
        ),
      );
    }

    // 情緒狀態（已提前發射）
    final emoState = await emoStateF;
    if (emoState.isNotEmpty) {
      dynamicParts.add(emoState);
    }

    // 生物鐘單一路徑：精確習慣 > 去重 > 校準 > 低頻學習 > 粗時段。
    // 所有帶冷卻或時段消費的提示都在模型成功返回後才提交。
    if (bioclockEnabled) {
      final clockPrompt = await BioClockService.turnPrompt(charId);
      if (clockPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Bio Clock',
            zhTWTitle: '生物鐘',
            zhCNTitle: '生物钟',
            content: clockPrompt.text,
          ),
        );
        turnEffects.add(clockPrompt);
      }
    }

    // 首頁問候語動態輕提示（每窗最多一次，無問候或超過 18 小時未更新時才放入動態層，不破快取）
    if (toolFeatures.modelGreetingEnabled) {
      final homeGreetingPrompt = await HomeNoteService.turnPrompt(
        characterId: charId,
        userPersonaId: turnPersona.id,
        windowId: widget.conversationId,
      );
      if (homeGreetingPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Home Greeting',
            zhTWTitle: '首頁問候語',
            zhCNTitle: '首页问候语',
            content: homeGreetingPrompt.text,
          ),
        );
        turnEffects.add(homeGreetingPrompt);
      }
    }

    // 模型自主收藏聊天圖片進專屬表情庫（只在當輪 user 有發圖且開關開啟時才動態注入，不破快取）
    final latestUserImagePaths = userMsgWithId.imagePaths;
    final stickerCollectEnabled =
        toolFeatures.stickersEnabled &&
        latestUserImagePaths.isNotEmpty &&
        await StickerService.isModelCollectEnabled(charId);
    if (stickerCollectEnabled) {
      final collected = await StickerService.modelCollectedStickersFor(charId);
      final limit = await StickerService.getModelCollectLimit(charId);
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Sticker Collection',
          zhTWTitle: '收藏表情包',
          zhCNTitle: '收藏表情包',
          content: ToolPrompts.stickerCollect(
            used: collected.length,
            limit: limit,
            imageCount: latestUserImagePaths.length,
          ),
        ),
      );
    }
    if (_windowCollectedStickers.isNotEmpty) {
      final lines = _windowCollectedStickers
          .map((s) {
            final sceneSuffix = s.scene.isNotEmpty ? '（${s.scene}）' : '';
            return '- [sticker:${s.id}] ${s.desc}$sceneSuffix';
          })
          .join('\n');
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Added Stickers',
          zhTWTitle: '新增表情包',
          zhCNTitle: '新增表情包',
          content: lines,
        ),
      );
    }

    final voiceStripConfig = toolFeatures.voiceStripEnabled
        ? await TtsSynthesizer.resolveUsable(characterId: charId)
        : null;
    if (voiceStripConfig != null) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Voice Strip',
          zhTWTitle: '語音條',
          zhCNTitle: '语音条',
          content: ToolPrompts.voiceBubble(
            userName: userNicknameStr,
            allowAudioTags: voiceStripConfig.keepsAudioTags,
          ),
        ),
      );
    }

    // 身體感知：被動一句，觸發與冷卻見 BodySenseService.turnPrompt。
    final bodySenseActive = await BodySenseService.isActiveFor(
      sessionIdentity.contextMode,
    );
    if (bodySenseActive) {
      final bodyPrompt = await BodySenseService.turnPrompt(
        charId,
        firstRound: _isFirstRoundInWindow,
        userName: userNicknameStr,
      );
      if (bodyPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Body',
            zhTWTitle: '身體',
            content: bodyPrompt.text,
          ),
        );
        turnEffects.add(bodyPrompt);
      }
    }

    // 本窗口新記的習慣（相對開窗快照的增量，靜態快照不動保緩存）
    if (bioclockEnabled && _habitSnapshotIds != null) {
      final habitDelta = await BioClockService.habitDeltaPrompt(
        charId,
        _habitSnapshotIds!,
      );
      if (habitDelta.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Bio Clock Changes',
            zhTWTitle: '生物鐘變動',
            zhCNTitle: '生物钟变动',
            content: habitDelta,
          ),
        );
      }
    }

    // 本窗口新記的自我註記（persona_note 增量，同上原理）
    final selfNotesDelta = _selfNotesDeltaPrompt(selfNotes);
    if (selfNotesDelta.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Self Notes',
          zhTWTitle: '自我註記',
          zhCNTitle: '自我注记',
          content: selfNotesDelta,
        ),
      );
    }

    // 角色生活化（每個對話框第一條注入狀態快照；文字／圖片共用）
    dynamicParts.addAll(
      await _firstRoundSnapshotParts(
        characterId: charId,
        toolFeatures: toolFeatures,
        timelineEnabled: timelineEnabled,
        contextMode: sessionIdentity.contextMode,
      ),
    );

    // 回憶觸發（已提前發射）
    if (!isRpContext && recallPrompt.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Recall',
          zhTWTitle: '回憶觸發',
          zhCNTitle: '回忆触发',
          content: recallPrompt,
        ),
      );
    }

    // 沒取名字時也要說清楚是誰，不能只剩空白。
    final timeNoteUserName = userNicknameStr.trim().isEmpty
        ? 'user'
        : userNicknameStr;
    // 時間變動最頻繁，放在動態區塊後段。
    if (!isRpContext || toolFeatures.rpDailyLifeToolsEnabled) {
      final solarTermPrompt = ConversationTimeContext.buildSolarTermPrompt(
        now: now,
        locale: L.locale,
      );
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Current Time',
          zhTWTitle: '當前時間',
          zhCNTitle: '当前时间',
          content: [
            _timePrompt(now),
            if (solarTermPrompt.isNotEmpty) solarTermPrompt,
            if (!isRpContext)
              ConversationTimeContext.sentTimeNote(
                userName: timeNoteUserName,
                locale: L.locale,
              ),
          ].join('\n'),
        ),
      );
      final newYearPrompt = ConversationTimeContext.buildNewYearPrompt(
        now: now,
        userName: userNicknameStr,
        locale: L.locale,
      );
      if (newYearPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'New Year',
            zhTWTitle: '跨年',
            zhCNTitle: '跨年',
            content: newYearPrompt,
          ),
        );
      }
    }
    if (!isRpContext) {
      final previousMessageAt = await previousVisibleMessageAtF;
      final lastContactAt = await lastContactAtF;
      final absencePrompt = lastContactAt == null
          ? ''
          : ConversationTimeContext.buildAbsencePrompt(
              lastContactAt: lastContactAt,
              now: userMsgWithId.createdAt,
              userName: userNicknameStr,
              locale: L.locale,
            );
      if (absencePrompt.isNotEmpty) {
        // 已經講了隔幾天，就不再放「約幾小時、無需提及」那句，兩句會打架。
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Days Apart',
            zhTWTitle: '幾天沒見',
            zhCNTitle: '几天没见',
            content: absencePrompt,
          ),
        );
      } else if (previousMessageAt != null) {
        final gapPrompt = ConversationTimeContext.buildGapPrompt(
          previousMessageAt: previousMessageAt,
          currentMessageAt: userMsgWithId.createdAt,
          locale: L.locale,
        );
        if (gapPrompt.isNotEmpty) {
          dynamicParts.add(
            SystemContextMarkdown.section(
              enTitle: 'Conversation Gap',
              zhTWTitle: '對話間隔',
              zhCNTitle: '对话间隔',
              content: gapPrompt,
            ),
          );
        }
      }
      if (await ToolFeatureSettings.isUnhurriedFor(charId)) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Pace',
            zhTWTitle: '時間感',
            zhCNTitle: '时间感',
            content: ConversationTimeContext.buildPacePrompt(
              userName: timeNoteUserName,
              locale: L.locale,
            ),
          ),
        );
      }
    }

    // 手寫思考鏈的規則穩定，進可快取的 control 層（切模式／改 prompt 才重建）。
    // 關／模型兩格共用「不要自己寫 <think>」，放 request-only 動態層，互切不動緩存；
    // Thinking Machines 的原生參數本身就管住輸出，不需要這句。
    if (thinkingDisplay == ThinkingDisplay.handwritten) {
      controlParts.add(
        ThinkingModePolicy.handwrittenInstruction(
          characterName: charName,
          customPrompt: await ApiSettings.getHandwrittenThinkingPrompt(
            characterId: charId,
          ),
        ),
      );
    } else if (providerName != 'thinking_machines') {
      dynamicParts.add(
        ThinkingModePolicy.runtimeInstruction(
          enabled: false,
          characterName: charName,
        ),
      );
    }

    // 心情流光：規則進 control（只在範圍設定改變時變），冷卻狀態進動態層。
    if (await MoodGlowService.isEnabledFor(sessionIdentity.contextMode)) {
      controlParts.add(MoodGlowService.abilityPrompt());
      dynamicParts.add(
        await MoodGlowService.statusPrompt(
          widget.conversationId,
          characterId: _activeCharacterId,
        ),
      );
    }

    // 自適應多氣泡：char 每則自己決定拆不拆。規則穩定、刻意放進可快取的
    // control 層（切開關時重建一次緩存）；通話有自己的 control 層，不受影響。
    if (_splitAdaptiveActive) {
      controlParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Adaptive Bubbles',
          zhTWTitle: '自適應多氣泡',
          zhCNTitle: '自适应多气泡',
          content: L.pick(
            en: 'You decide, message by message, whether to send one chat bubble or several, the way you would when texting: one bubble when it is a single thought; split when you would naturally pause, add on, or send in pieces. If the user has asked for a format (for example "don\'t split", "say it in one go", "send it in a few messages"), follow that request and keep following it until they change it.\nHow to split: an empty line (two line breaks) starts a new bubble. A single line break stays inside the same bubble. Do not put empty lines inside one bubble.\nExample:\nfirst bubble\n\nsecond bubble, line one\nsecond bubble, line two',
            zhTW:
                '這一則要用一顆氣泡還是多顆氣泡，由你自己決定，就像在聊天軟體傳訊息：一個念頭說完就一顆；自然想停頓、追加或分幾次送的時候就拆開。若 user 要求過格式（例如「別分開」「一次講完」「分幾則傳」），就照 user 的要求，並一直沿用到 user 改口為止。\n拆法：空一行（連續兩個換行）＝下一顆氣泡；只換一行不空行＝同一顆氣泡裡換行。同一顆氣泡內不要出現空行。\n示例：\n第一顆氣泡\n\n第二顆氣泡的第一行\n第二顆氣泡的第二行',
            zhCN:
                '这一则要用一颗气泡还是多颗气泡，由你自己决定，就像在聊天软件发消息：一个念头说完就一颗；自然想停顿、追加或分几次发的时候就拆开。若 user 要求过格式（例如「别分开」「一次讲完」「分几条发」），就照 user 的要求，并一直沿用到 user 改口为止。\n拆法：空一行（连续两个换行）＝下一颗气泡；只换一行不空行＝同一颗气泡里换行。同一颗气泡内不要出现空行。\n示例：\n第一颗气泡\n\n第二颗气泡的第一行\n第二颗气泡的第二行',
          ),
        ),
      );
    }

    // 拆分回覆模式：放 request-only 動態層，不進可快取的 control 前綴，
    // 開關多氣泡不會讓緩存重建（文字、圖片兩條路徑相同）。
    if (_splitReplyActive && !_splitAdaptiveActive) {
      // 子開關「自然發言」：關掉時只交代怎麼拆，不要求模型像聊天軟體打字。
      // 拆法規則兩種模式共用，對應 split_reply_parser 的實際行為。
      final splitNatural = await MemorySettings.getSplitReplyNatural();
      final splitRule = L.pick(
        en: 'How to split: an empty line (two line breaks) starts a new bubble. A single line break stays inside the same bubble. Do not put empty lines inside one bubble.\nExample:\nfirst bubble\n\nsecond bubble, line one\nsecond bubble, line two\n\nthird bubble',
        zhTW:
            '拆法：空一行（連續兩個換行）＝下一顆氣泡；只換一行不空行＝同一顆氣泡裡換行。同一顆氣泡內不要出現空行。\n示例：\n第一顆氣泡\n\n第二顆氣泡的第一行\n第二顆氣泡的第二行\n\n第三顆氣泡',
        zhCN:
            '拆法：空一行（连续两个换行）＝下一颗气泡；只换一行不空行＝同一颗气泡里换行。同一颗气泡内不要出现空行。\n示例：\n第一颗气泡\n\n第二颗气泡的第一行\n第二颗气泡的第二行\n\n第三颗气泡',
      );
      final splitIntro = splitNatural
          ? L.pick(
              en: '【Multi-Bubble Messaging Mode】You are texting in a messaging app, and the system splits your reply by blank lines into separate chat bubbles. For the final text reply, use the conversational words you actually type and send in the input box, weaving emotion and tone naturally into your word choice, phrasing, and punctuation. Separate bubbles with blank lines and keep each bubble concise and natural.',
              zhTW:
                  '【多氣泡訊息模式】你正在用聊天軟體傳訊息，系統會將你的回覆按空行拆成多顆獨立的聊天氣泡。正式文字回覆使用你在輸入框裡實際打字送出的口語文字，把情緒與語氣自然融進用詞、斷句和標點裡。不同氣泡之間用空行隔開，每顆氣泡簡短自然。',
              zhCN:
                  '【多气泡消息模式】你正在用聊天软件发消息，系统会将你的回复按空行拆成多颗独立的聊天气泡。正式文字回复使用你在输入框里实际打字发出的口语文字，把情绪与语气自然融进用词、断句和标点里。不同气泡之间用空行隔开，每颗气泡简短自然。',
            )
          : L.pick(
              en: '【Multi-Bubble Format】The system splits your reply by blank lines into separate chat bubbles.',
              zhTW: '【多氣泡格式】系統會將你的回覆按空行拆成多顆獨立的聊天氣泡。',
              zhCN: '【多气泡格式】系统会将你的回复按空行拆成多颗独立的聊天气泡。',
            );
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Reply Format',
          zhTWTitle: '回覆格式',
          zhCNTitle: '回复格式',
          content: '$splitIntro\n$splitRule',
        ),
      );
    }

    final replyStyle = ToolPrompts.selectedReplyStyle(
      conciseOn: conciseOn,
      freeformOn: freeformOn,
      emotionEnabled: emotionEnabled,
      maxLines: freeformOn ? await ApiSettings.getFreeformMaxLines() : 0,
    );
    if (replyStyle.isNotEmpty) {
      controlParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Reply Style',
          zhTWTitle: '回覆風格',
          zhCNTitle: '回复风格',
          content: replyStyle,
        ),
      );
    }

    // 系統生成的蛛網通知屬於本輪 runtime context，不能追加到用戶原文。
    final memoLinkNotice = _memoLinkNotice(isSpiderWebEnabled);
    if (memoLinkNotice.isNotEmpty) dynamicParts.add(memoLinkNotice);

    // 檢查角色先前轉給 user 的貝殼是否仍處於「待領取」（既沒收也沒退）
    if (toolFeatures.transferEnabled) {
      final pendingToUserAmounts = <int>[];
      for (final msg in workingMessages) {
        if (msg.isUser || msg.id == null) continue;
        final td = _transferDataMap['msg_${msg.id}'];
        if (td != null && td.direction == 'toUser' && td.status == 'pending') {
          pendingToUserAmounts.add(td.amount);
        }
      }
      final pendingTransferPrompt =
          TransferService.buildPendingToUserTransferPrompt(
            pendingAmounts: pendingToUserAmounts,
          );
      if (pendingTransferPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Pending Transfer Status',
            zhTWTitle: '待領取轉帳狀態',
            zhCNTitle: '待领取转账状态',
            content: pendingTransferPrompt,
          ),
        );
      }
      final userDecisionNote = TransferService.pendingUserTransferDecisionNote;
      if (userDecisionNote != null && userDecisionNote.trim().isNotEmpty) {
        final capturedDecision = userDecisionNote;
        final deferredDecision = DeferredPrompt(
          capturedDecision,
          onCommit: () async {
            if (TransferService.pendingUserTransferDecisionNote ==
                capturedDecision) {
              TransferService.pendingUserTransferDecisionNote = null;
            }
          },
        );
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Transfer Update',
            zhTWTitle: '轉帳最新動態',
            zhCNTitle: '转账最新动态',
            content: deferredDecision.text,
          ),
        );
        turnEffects.add(deferredDecision);
      }
      final transferFailNote = TransferService.pendingTransferFailureNote;
      if (transferFailNote != null && transferFailNote.trim().isNotEmpty) {
        final capturedNote = transferFailNote;
        final deferredFail = DeferredPrompt(
          capturedNote,
          onCommit: () async {
            if (TransferService.pendingTransferFailureNote == capturedNote) {
              TransferService.pendingTransferFailureNote = null;
            }
          },
        );
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Previous Transfer Notice',
            zhTWTitle: '上輪轉帳餘額提醒',
            zhCNTitle: '上轮转账余额提醒',
            content: deferredFail.text,
          ),
        );
        turnEffects.add(deferredFail);
      }
    }

    // 備注變更放在動態區最尾端，確保最高注意力權重，不會被前面大量記憶與摘要稀釋。
    if (remarkChangePrompt.isNotEmpty) {
      dynamicParts.add(
        SystemContextMarkdown.section(
          enTitle: 'Display Remark Changed',
          zhTWTitle: '備注剛剛變更（務必回應）',
          zhCNTitle: '备注刚刚变更（务必回应）',
          content: remarkChangePrompt.text,
        ),
      );
    }

    final liveDynamicPart = SystemContextMarkdown.join(dynamicParts);
    var structured = StructuredPrompt(
      sessionIdentity: sessionIdentity,
      staticPart: staticBundle.staticPart,
      profilePart: staticBundle.profilePart,
      windowPart: staticBundle.windowPart,
      controlPart: SystemContextMarkdown.join(controlParts),
      liveStatePart: liveDynamicPart,
      cacheChannel: PromptCacheChannel.text,
    );
    if (_abortIfGenerationStopped(generationSerial)) return;

    final localWeatherEnabled =
        sessionIdentity.contextMode == ContextMode.daily &&
        await WeatherSenseService.isEnabledForCharacter(_activeCharacterId);
    var preflightWebIntentExecuted = false;
    var preflightSearchHasNoEvidence = false;
    Uri? preflightBrowserUrl = webSearchEnabled
        ? WebSearchIntentParser.firstSafePublicHttpsUrl(userMsgWithId.text)
        : null;
    String? preflightExplicitQuery =
        webSearchEnabled &&
            preflightBrowserUrl == null &&
            userMsgWithId.id != null
        ? WebSearchIntentParser.explicitUserQuery(
            userMsgWithId.text,
            localWeatherEnabled: localWeatherEnabled,
          )
        : null;

    // 若當前訊息為短追問（如「有嗎有嗎」「查到了嗎」），從歷史對話向前尋找上一條明確的搜尋請求
    if (webSearchEnabled &&
        preflightExplicitQuery == null &&
        userMsgWithId.id != null) {
      final isShortFollowUp = RegExp(
        r'^(?:有嗎|有吗|查到了嗎|查到了吗|結果呢|结果呢|怎麼樣了|怎么样了|找到了嗎|找到了吗|查出來了嗎|查出来了吗|有沒有|有没有|\?|？)+$',
      ).hasMatch(userMsgWithId.text.trim());
      if (isShortFollowUp) {
        for (final m in workingMessages.reversed.skip(1)) {
          if (m.isUser) {
            preflightBrowserUrl = WebSearchIntentParser.firstSafePublicHttpsUrl(
              m.text,
            );
            if (preflightBrowserUrl != null) break;
            preflightExplicitQuery = WebSearchIntentParser.explicitUserQuery(
              m.text,
              localWeatherEnabled: localWeatherEnabled,
            );
            if (preflightExplicitQuery != null) break;
          }
        }
      }
    }

    if (preflightExplicitQuery != null) {
      preflightWebIntentExecuted = true;
      if (kDebugMode) {
        debugPrint(
          '[WebSearch] Executing pre-flight search '
          '(queryChars=${preflightExplicitQuery.runes.length})',
        );
      }
      await _runWebSearchIntent(
        query: preflightExplicitQuery,
        userMessageId: userMsgWithId.id!,
        generationSerial: generationSerial,
      );
      final preSearchResult = _pendingWebSearchResult;
      if (preSearchResult != null) {
        final evidence = WebSearchFollowUp.evidenceFor(preSearchResult);
        if (evidence != null && evidence.isNotEmpty) {
          structured = structured.copyWith(ephemeralEvidencePart: evidence);
        }
      }
      if (_pendingWebSearchFailureContext.isNotEmpty) {
        structured = structured.copyWith(
          liveStatePart: SystemContextMarkdown.join(<String>[
            structured.liveStatePart,
            _pendingWebSearchFailureContext,
          ]),
        );
      }
      preflightSearchHasNoEvidence = WebSearchFollowUp.hasNoVerifiedEvidence(
        result: preSearchResult,
        failureContext: _pendingWebSearchFailureContext,
      );
    }
    if (_abortIfGenerationStopped(generationSerial)) return;

    // Keep the first pass visible. Search intent is parsed after the stream,
    // while protocol tags are already hidden by the shared display sanitizer.
    // Deferring this pass made every provider look like a static loader.
    final deferInitialStreamForSearchDecision = preflightSearchHasNoEvidence;

    if (mounted) {
      _refreshChatState(() {
        _setGenerating(true);
        _clearStreamQueue();
      });
    } else {
      _clearStreamQueue();
    }

    final rawReply = StringBuffer();
    var streamCompleted = false;
    IosReplyBackgroundTask? backgroundReply;
    ReplyNotificationPayload? completionNotification;
    var replyPersisted = false;
    var requestUsage = const ApiUsage();
    var primaryRequestLaunched = false;
    var primaryUsageRecorded = false;
    try {
      final enableVibration = await enableVibrationF;

      var nonEmpty = workingMessages
          .where(
            (m) =>
                !m.isUserFirstContinuation &&
                !m.isWindowContinueMarker &&
                (m.text.isNotEmpty || m.imagePaths.isNotEmpty),
          )
          .toList();
      var previousWindowTurns = await previousWindowTurnsF;
      final refreshed = await historicalImageRefreshF;
      if (refreshed.isNotEmpty) {
        Message latest(Message message) =>
            message.id == null ? message : refreshed[message.id] ?? message;
        previousWindowTurns = previousWindowTurns.map(latest).toList();
        nonEmpty = nonEmpty.map(latest).toList();
        for (var index = 0; index < _messages.length; index++) {
          final id = _messages[index].id;
          if (id != null && refreshed.containsKey(id)) {
            _messages[index] = refreshed[id]!;
          }
        }
      }

      OpenAICompatibleCapabilities? targetCapabilities;
      if (providerName == 'openai_compatible') {
        targetCapabilities = await ApiSettings.getOaiCompatCapabilities();
      }
      final textOnlyTarget = ApiSettings.isKnownTextOnlyChatTarget(
        provider: providerName,
        model: model,
        capabilities: targetCapabilities,
      );
      Future<ImageDescriptionResult>? currentImageDescription;
      var requestUserMessage = nonEmpty.firstWhere(
        (message) => message.id == userMsgWithId.id,
        orElse: () => userMsgWithId,
      );
      if (requestUserMessage.imagePaths.isNotEmpty) {
        currentImageDescription = ImageDescriptionService.describeAndPersist(
          message: requestUserMessage,
          currentProvider: providerName,
          currentModel: model,
        );
        if (textOnlyTarget) {
          final described = await currentImageDescription;
          if (!described.hasDescription) {
            throw ApiConfigException(
              L.pick(
                en: 'This model cannot read images. Configure a vision model under Sidebar → Interactions → Stickers, or switch to a vision-capable chat model.',
                zhTW: '這個模型無法讀圖。請在「側邊欄 → 互動 → 表情辨識模型」設定視覺模型，或切換支援圖片的聊天模型。',
                zhCN: '这个模型无法读图。请在“侧边栏 → 互动 → 表情识别模型”设置视觉模型，或切换支持图片的聊天模型。',
              ),
            );
          }
          await DatabaseHelper.lockMessageImageDescriptions(<int>[
            requestUserMessage.id!,
          ]);
          requestUserMessage =
              await DatabaseHelper.getMessageById(requestUserMessage.id!) ??
              requestUserMessage;
          nonEmpty = nonEmpty
              .map(
                (message) => message.id == requestUserMessage.id
                    ? requestUserMessage
                    : message,
              )
              .toList();
        }
      }
      final historyPersonaIds = <String>{
        for (final message in <Message>[...previousWindowTurns, ...nonEmpty])
          if (message.isUser &&
              (message.userPersonaId?.trim().isNotEmpty ?? false))
            message.userPersonaId!.trim(),
      };
      final labelUserPersonas = historyPersonaIds.length > 1;
      var history = <Map<String, String>>[];
      for (final message in previousWindowTurns) {
        history.add(
          await _promptHistoryEntry(
            message,
            uploadImages: false,
            includeUserPersonaIdentity: labelUserPersonas,
          ),
        );
      }
      for (final m in nonEmpty) {
        history.add(
          await _promptHistoryEntry(
            m,
            uploadImages: !textOnlyTarget && m.id == userMsgWithId.id,
            includeUserPersonaIdentity: labelUserPersonas,
          ),
        );
      }

      // ═══ B4 滯後截斷（保護前綴緩存）═══
      final keepFrom = await _hysteresisKeepFrom(
        history.map((m) => (m['content'] ?? '').toString()).toList(),
      );
      if (keepFrom > 0 && keepFrom < history.length) {
        var start = keepFrom;
        history = history.sublist(keepFrom);
        // 截斷後保證從 user 開頭（部分 provider 嚴格要求交替）
        while (history.length > 1 && history.first['role'] != 'user') {
          history.removeAt(0);
          start++;
        }
        // 砍頭點同步為窗口錨點：重開窗按同一起點載入，
        // 砍頭與重開窗的炸點合併成同一次
        final currentWindowStart = start - previousWindowTurns.length;
        final anchorMsgId =
            currentWindowStart >= 0 && currentWindowStart < nonEmpty.length
            ? nonEmpty[currentWindowStart].id
            : null;
        if (anchorMsgId != null) {
          unawaited(_persistContextAnchor(anchorMsgId));
        }
      }

      if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
        _finishFailedGeneration();
        return;
      }
      _activeRequestThinkingDisplay = thinkingDisplay;
      _activeRequestThinkingGeneration = generationSerial;
      final costStrategy = await ModelCostPolicy.resolveEffectiveStrategy(
        provider: providerName,
        model: model,
      );
      if (_abortIfGenerationStopped(generationSerial)) return;
      if (costStrategy.promptCacheEnabled) {
        await ApiSettings.recordSentThinkingState(
          conversationId: widget.conversationId,
          provider: providerName,
          model: model,
          cacheChannel: PromptCacheChannel.text,
          enabled: thinkingDisplay.showsNativeReasoning,
        );
      }
      backgroundReply = await IosReplyBackgroundTask.begin(
        source: userMsgWithId,
        replyProvider: providerName,
        replyModel: model,
        onExpire: () {
          if (_isCurrentGeneration(generationSerial)) _stopActiveGeneration();
        },
      );
      Future<void> consumePrimaryStream() async {
        primaryRequestLaunched = true;
        await for (final chunk in adapter.sendMessageStream(
          messages: history,
          model: model,
          structuredPrompt: structured,
          onUsage: (usage) => requestUsage = usage,
        )) {
          if (!_isCurrentGeneration(generationSerial)) return;
          if (_stopGenerationRequested) break;
          await turnEffects.commit();
          rawReply.write(chunk);
          if (backgroundReply != null) {
            await backgroundReply.recordLazy(
              () => ThinkingModePolicy.sanitizeVisibleReply(
                ThinkingModePolicy.moveProtocolTagsOutsideThinking(
                  _cleanIncompleteReply(rawReply.toString()),
                ),
                enabled: thinkingEnabled,
                handwritten: handwrittenThinking,
              ),
            );
          }
          if (mounted && !deferInitialStreamForSearchDecision) {
            _onStreamChunk(chunk);
          }
        }
      }

      if (preflightBrowserUrl != null) {
        preflightWebIntentExecuted = true;
        final browserReply = await _runBrowserActionLoop(
          initialActions: <HoltAction>[
            HoltAction(
              type: BrowserToolBridge.toolName,
              arguments: <String, Object?>{
                'action': 'open',
                'url': preflightBrowserUrl.toString(),
              },
              transport: HoltActionTransport.json,
            ),
          ],
          initialVisibleText: '',
          history: history,
          adapter: adapter,
          model: model,
          structuredPrompt: structured,
          providerName: providerName,
          generationSerial: generationSerial,
        );
        rawReply.write(browserReply);
      } else if (preflightSearchHasNoEvidence) {
        // The technical reason remains in the Thinking/diagnostic surface.
        // Do not pay for a model pass that could blend stale provider errors
        // from chat history into a false account of the current attempt.
        rawReply.write(
          L.pick(
            en: 'I could not find reliable results just now. Let us try again later.',
            zhTW: '剛才沒有查到可靠的結果，晚一點再試試吧。',
            zhCN: '刚才没有查到可靠的结果，晚一点再试试吧。',
          ),
        );
      } else {
        try {
          await consumePrimaryStream();
        } on VisionUnsupportedByModelException {
          if (rawReply.isNotEmpty || currentImageDescription == null) rethrow;
          final described = await currentImageDescription;
          if (!described.hasDescription) {
            throw ApiConfigException(
              L.pick(
                en: 'The selected model rejected image input, and no vision model could create a fallback description. Configure a vision model under Sidebar → Interactions → Stickers.',
                zhTW: '目前模型拒絕了圖片輸入，也沒有可用的辨識模型產生備援描述。請在「側邊欄 → 互動 → 表情辨識模型」完成設定。',
                zhCN: '当前模型拒绝了图片输入，也没有可用的识别模型生成备用描述。请在“侧边栏 → 互动 → 表情识别模型”完成设置。',
              ),
            );
          }
          await DatabaseHelper.lockMessageImageDescriptions(<int>[
            requestUserMessage.id!,
          ]);
          requestUserMessage =
              await DatabaseHelper.getMessageById(requestUserMessage.id!) ??
              requestUserMessage;
          final latestUserIndex = history.lastIndexWhere(
            (entry) => entry['role'] == 'user',
          );
          if (latestUserIndex < 0) rethrow;
          history[latestUserIndex] = requestUserMessage.toPromptHistoryEntry(
            includeUserPersonaIdentity: labelUserPersonas,
            withSentTime: _historyCarriesTime,
          );
          await consumePrimaryStream();
        }
        if (mounted && !deferInitialStreamForSearchDecision) {
          _closeModelStreamInput();
        }
      }
      streamCompleted = true;
      if (_stopGenerationRequested) {
        replyPersisted =
            await _persistIncompleteReply(
              rawReply.toString(),
              replyProvider: providerName,
              replyModel: model,
            ) !=
            null;
        _finishFailedGeneration();
        return;
      }
      await turnEffects.commit();
      final replyText = ThinkingModePolicy.sanitizeVisibleReply(
        ThinkingModePolicy.moveProtocolTagsOutsideThinking(rawReply.toString()),
        enabled: thinkingEnabled,
        handwritten: handwrittenThinking,
      );
      if (!_isCurrentGeneration(generationSerial)) return;
      final browserActions = ModelActionProtocol.decodeJson(replyText)
          .where((action) => action.type == BrowserToolBridge.toolName)
          .take(1)
          .toList(growable: false);
      var normalizedActionReply =
          ModelActionProtocol.normalizeForLegacyProcessors(replyText);
      if (bodySenseActive &&
          ModelActionProtocol.decodeJson(
            replyText,
          ).any((action) => action.type == BodySenseService.toolName)) {
        normalizedActionReply = await _runBodyReadFollowUp(
          initialVisibleText: normalizedActionReply,
          history: history,
          adapter: adapter,
          model: model,
          structuredPrompt: structured,
          providerName: providerName,
          generationSerial: generationSerial,
          characterName: charName,
          userName: userNicknameStr,
        );
      }
      if (webSearchEnabled && browserActions.isNotEmpty) {
        normalizedActionReply = await _runBrowserActionLoop(
          initialActions: browserActions,
          initialVisibleText: normalizedActionReply,
          history: history,
          adapter: adapter,
          model: model,
          structuredPrompt: structured,
          providerName: providerName,
          generationSerial: generationSerial,
        );
      }
      for (final outcome in await IosEventKitService.runActions(
        replyText,
        conversationId: conversationId,
      )) {
        if (!mounted) break;
        _showChatNotice(
          !outcome.ok
              ? L.pick(
                  en: 'Could not save "${outcome.title}". Check Calendar and Reminders access in iPhone Settings.',
                  zhTW: '「${outcome.title}」沒有寫進去，請到 iPhone 設定檢查行事曆與提醒事項權限',
                  zhCN: '“${outcome.title}”没有写进去，请到 iPhone 设置检查日历与提醒事项权限',
                )
              : outcome.isEvent
              ? L.pick(
                  en: 'Added to Calendar: ${outcome.title}',
                  zhTW: '已加入行事曆：${outcome.title}',
                  zhCN: '已加入日历：${outcome.title}',
                )
              : L.pick(
                  en: 'Added to Reminders: ${outcome.title}',
                  zhTW: '已加入提醒事項：${outcome.title}',
                  zhCN: '已加入提醒事项：${outcome.title}',
                ),
          tone: outcome.ok ? ThemedNoticeTone.neutral : ThemedNoticeTone.error,
        );
      }
      String? stickerCollectLogLine;
      if (latestUserImagePaths.isNotEmpty &&
          await StickerService.isModelCollectEnabled(_activeCharacterId)) {
        final collectAction = ModelActionProtocol.decodeJson(replyText)
            .where((action) => action.type == StickerService.toolNameCollect)
            .firstOrNull;
        if (collectAction != null) {
          final args = collectAction.arguments;
          final rawIndex = args['image_index'];
          final idx = rawIndex is num
              ? rawIndex.toInt().clamp(0, latestUserImagePaths.length - 1)
              : (int.tryParse(rawIndex?.toString() ?? '') ?? 0).clamp(
                  0,
                  latestUserImagePaths.length - 1,
                );
          final rawReplace = args['replace_id'];
          final replaceId = rawReplace is num
              ? rawReplace.toInt()
              : int.tryParse(rawReplace?.toString() ?? '');
          final desc = (args['desc'] ?? args['line'] ?? '').toString();
          final scene = (args['scene'] ?? '').toString();
          final outcome = await StickerService.collectStickerFromImage(
            characterId: _activeCharacterId,
            imagePath: latestUserImagePaths[idx],
            desc: desc,
            scene: scene,
            replaceId: replaceId,
          );
          if (outcome.saved) {
            if (outcome.status == StickerCollectStatus.replaced &&
                replaceId != null) {
              _windowCollectedStickers.removeWhere((s) => s.id == replaceId);
            }
            if (outcome.stickerId != null) {
              _windowCollectedStickers.add((
                id: outcome.stickerId!,
                desc: outcome.desc,
                scene: scene,
              ));
            }
            stickerCollectLogLine = '✨ 收藏表情：${outcome.desc}';
            if (mounted) {
              _showChatNotice(
                outcome.status == StickerCollectStatus.replaced
                    ? L.pick(
                        en: '$charName swapped a sticker in their collection',
                        zhTW:
                            '$charName替換了一張自收表情包（${outcome.used}/${outcome.limit}）',
                        zhCN:
                            '$charName替换了一张自收表情包（${outcome.used}/${outcome.limit}）',
                      )
                    : L.pick(
                        en: '$charName saved this image as a sticker',
                        zhTW:
                            '$charName把這張圖收進表情包了（${outcome.used}/${outcome.limit}）',
                        zhCN:
                            '$charName把这张图收进表情包了（${outcome.used}/${outcome.limit}）',
                      ),
              );
            }
          } else if (outcome.status == StickerCollectStatus.limitReached &&
              mounted) {
            _showChatNotice(
              L.pick(
                en: '$charName\'s sticker collection is full (${outcome.used}/${outcome.limit})',
                zhTW: '$charName自收表情包已滿（${outcome.used}/${outcome.limit}）',
                zhCN: '$charName自收表情包已满（${outcome.used}/${outcome.limit}）',
              ),
              actionLabel: L.pick(en: 'Raise', zhTW: '調高上限', zhCN: '调高上限'),
              onAction: () {
                if (!mounted) return;
                Navigator.of(
                  context,
                ).pushNamed('/sticker', arguments: _activeCharacterId);
              },
            );
          }
        }
      }
      final webSearchIntent = WebSearchIntentParser.parse(
        normalizedActionReply,
      );
      var replyTextWithoutWebSearch = webSearchIntent.visibleText;
      GuidePersonaDraft? newCharacterDraft;
      if (isNewCharacterCommand) {
        newCharacterDraft = GuideService.extractPersonaDraft(
          replyTextWithoutWebSearch,
        );
        replyTextWithoutWebSearch = GuideService.stripPersonaDraft(
          replyTextWithoutWebSearch,
        );
      }
      final visibleInitialText = webSearchIntent.query == null
          ? replyTextWithoutWebSearch
          : '';
      // Finish revealing the already accepted visible stream before replacing
      // it with the canonical final text. Otherwise fast relay providers can
      // swap a partially revealed Thinking reply for the whole body in one
      // frame, which looks like the final prose flashes into place.
      if (visibleInitialText.isNotEmpty) {
        await _finishStreamPresentation();
        if (!_isCurrentGeneration(generationSerial) ||
            _stopGenerationRequested) {
          _finishFailedGeneration();
          return;
        }
      }
      if (mounted) {
        _refreshChatState(() {
          _clearStreamQueue();
          _streamingText = visibleInitialText;
        });
      } else {
        _clearStreamQueue();
        _streamingText = visibleInitialText;
      }

      // The provider-visible reply is complete at this point. Do not keep the
      // bubble, avatar, or stop affordance in a streaming state while local
      // memory/emotion/timeline actions finish in the background. Any later
      // provider pass explicitly reopens the stream below.
      await _markVisibleReplyComplete();
      if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
        _finishFailedGeneration();
        return;
      }

      // ═══ 記錄真實 API 用量（不再用估算，避免雙重計算）═══
      await _tokenTracker.recordRealUsage(
        provider: providerName,
        model: model,
        usage: requestUsage,
        characterId: _activeCharacterId,
        conversationId: widget.conversationId,
        requestKind: ApiRequestKind.chat,
      );
      primaryUsageRecorded = true;

      // 檢查本次是否命中緩存
      final cacheRead = requestUsage.cacheReadTokens;
      if (cacheRead > 0) {
        CacheSession.markCacheHit(widget.conversationId);
      }
      _showCacheUsageWarningIfNeeded(requestUsage);

      // ═══ 模型自主記憶：開啟時才執行 <memo>/<persona_note> 落庫 ═══
      var processedText = (memoryWriteEnabled || isSpiderWebEnabled)
          ? await _processScopedMemoryReply(
              replyTextWithoutWebSearch,
              emotionEnabled: emotionEnabled,
              provider: providerName,
              modelId: model,
              sourceMessageId: userMsgWithId.id,
            )
          : MemoryActions.stripReply(
              replyTextWithoutWebSearch,
              windowId: widget.conversationId,
              captureSearchQuery: true,
            );

      // ═══ 蛛網專屬標籤：<memo_link> 與 <force_recall> 處理 ═══
      if (isSpiderWebEnabled) {
        processedText = await SpiderWebCore.processReply(
          processedText,
          characterId: _activeCharacterId,
          windowId: widget.conversationId,
        );
      }

      // ═══ 商店系統：<buy> 處理 ═══
      processedText = await ShopService.processReply(
        processedText,
        characterName: _characterName,
        characterId: _activeCharacterId,
        conversationId: widget.conversationId,
      );

      // ═══ 情緒座標：<emo> 打點入庫並剝離 ═══
      // 同輪有 <memo> 時，點綁定那條記憶（同一輪 = 同一情緒時刻），
      // 翻舊帳由此能撈回「點 + 原記憶」
      processedText = emotionEnabled
          ? await EmotionCoordinates.processReply(
              processedText,
              characterId: _emotionScopeId,
              memoryId: MemoryActions.lastInsertedMemoryIdFor(
                widget.conversationId,
              ),
            )
          : EmotionCoordinates.stripReply(processedText);
      // ═══ 心情流光：<mood_color> 計輪、冷卻允許時換色並剝離 ═══
      processedText = await MoodGlowService.processReply(
        processedText,
        conversationId: widget.conversationId,
        mode: sessionIdentity.contextMode,
        characterId: _activeCharacterId,
      );
      processedText = await UserAvatarGlowService.processReply(
        processedText,
        persona: turnPersona,
        characterId: _activeCharacterId,
      );
      // ═══ 生物鐘：<clock> 標籤入庫並剝離 ═══
      if (bioclockEnabled) {
        processedText = await BioClockService.processReply(
          processedText,
          characterId: _activeCharacterId,
          userName: userNicknameStr,
        );
      }
      // ═══ 角色生活化：只處理明確 <life_fix>；事件由摘要模型候選
      //     經本地驗證後寫入，不再掃回覆關鍵詞。═══
      if (await MemorySettings.getTimelineEnabled()) {
        processedText = sessionIdentity.contextMode == ContextMode.daily
            ? await CharacterTimelineService.processLifeFix(
                _activeCharacterId,
                processedText,
              )
            : CharacterTimelineService.stripLifeFix(processedText);
      }
      _isFirstRoundInWindow = false;
      processedText = await HomeNoteService.processReply(
        processedText,
        characterId: _activeCharacterId,
        userPersonaId: turnPersona.id,
        enabled: toolFeatures.modelGreetingEnabled,
      );
      // ═══ 悄悄話：關閉覆蓋時仍剝標籤，但不接受模型寫入 ═══
      final whisperResult = await WhisperService.processReply(
        processedText,
        characterId: _activeCharacterId,
        rpStoryline: _whisperStoryline,
      );
      processedText = whisperResult.text;
      if (whisperResult.updated && mounted) {
        _refreshChatState(() {
          _whisperState = whisperResult.state;
        });
      }
      // ═══ 刮刮樂：<scratch> 標籤處理 ═══
      ScratchData? pendingScratch;
      final scratchMatch = RegExp(
        r'<scratch\s+who="(\w+)"\s*/>',
      ).firstMatch(processedText);
      if (scratchMatch != null) {
        processedText = processedText
            .replaceAll(RegExp(r'<scratch\s+[^>]*/>'), '')
            .trim();
        if (toolFeatures.scratchEnabled) {
          final who = scratchMatch.group(1) ?? 'char';
          // AI 觸發 → 扣角色的幣
          final ok = await ScratchService.spend(
            _activeCharacterId,
            ScratchService.ticketCost,
          );
          if (ok) {
            pendingScratch = ScratchData(
              cost: ScratchService.ticketCost,
              who: who,
              prizes: ScratchService.rollPrizes(),
              scratched: false,
              userPersonaId: turnPersona.id,
            );
          } else if (mounted) {
            _showChatNotice(
              L.pick(
                en: '$_characterName does not have enough shells to send a scratch card.',
                zhTW: '【$_characterName】貝殼不足，無法送出刮刮樂',
              ),
              duration: const Duration(seconds: 2),
            );
          }
        }
      }
      // ═══ 生成 UI memoryLog 之前清理殘餘標籤 ═══
      String? drawPrompt;
      final drawEventMatch = RegExp(r'<draw\s*/>').firstMatch(processedText);
      if (drawEventMatch != null) {
        if (toolFeatures.imageGenerationEnabled) {
          drawPrompt = L.pick(
            en: '(reference image uploaded manually by the user / or retained by the system)',
            zhTW: '(由用戶手動上傳參考圖 / 或系統保留)',
          );
        }
        processedText = processedText
            .replaceAll(RegExp(r'<draw\s*/>'), '')
            .trim();
      }
      // ═══ 轉帳：<transfer> 標籤處理 ═══
      TransferData? pendingTransfer;
      final transferMatch = RegExp(
        r'<transfer\s+amount="(\d+)"\s*/>',
      ).firstMatch(processedText);
      if (transferMatch != null) {
        processedText = processedText
            .replaceAll(RegExp(r'<transfer\s+[^>]*/>'), '')
            .trim();
        final requestedAmount = int.tryParse(transferMatch.group(1) ?? '') ?? 0;
        if (toolFeatures.transferEnabled && requestedAmount > 0) {
          final charCoins = await ScratchService.getCoins(_activeCharacterId);
          // 不再替還沒收下的轉帳預留：一筆沒點的大額轉帳會把之後每一筆都卡死。
          // 收下時才以角色當時的餘額為上限結算（TransferService.acceptTransfer）。
          final effectiveAmount =
              TransferService.resolveOutgoingCharTransferAmount(
                requestedAmount: requestedAmount,
                characterCoins: charCoins,
              );
          if (effectiveAmount <= 0) {
            TransferService.pendingTransferFailureNote = L.pick(
              en: 'Your transfer of $requestedAmount shells did not go through because your shell balance is 0.',
              zhTW: '你上一輪想轉的 $requestedAmount 貝殼沒有成功送出，因為你目前貝殼餘額為 0。',
              zhCN: '你上一轮想转的 $requestedAmount 贝壳没有成功送出，因为你目前贝壳余额为 0。',
            );
            if (mounted) {
              _showChatNotice(
                L.pick(
                  en: '$_characterName does not have enough shells to send a transfer.',
                  zhTW: '【$_characterName】貝殼餘額不足，未能發起轉帳',
                  zhCN: '【$_characterName】贝壳余额不足，未能发起转账',
                ),
                duration: const Duration(seconds: 2),
              );
            }
          } else {
            if (effectiveAmount < requestedAmount) {
              TransferService.pendingTransferFailureNote = L.pick(
                en: 'You tried to transfer $requestedAmount shells, but only $effectiveAmount shells were available, so the transfer was adjusted to $effectiveAmount shells.',
                zhTW:
                    '你上一輪想轉 $requestedAmount 貝殼，但可用餘額只有 $effectiveAmount 貝殼，實際轉出金額已自動調整為 $effectiveAmount 貝殼。',
                zhCN:
                    '你上一轮想转 $requestedAmount 贝壳，但可用余额只有 $effectiveAmount 贝壳，实际转出金额已自动调整为 $effectiveAmount 贝壳。',
              );
              if (mounted) {
                _showChatNotice(
                  L.pick(
                    en: '$_characterName had $effectiveAmount available shells; transfer adjusted to $effectiveAmount.',
                    zhTW:
                        '【$_characterName】貝殼不足，轉帳已自動調整為可用餘額 $effectiveAmount 貝殼',
                    zhCN:
                        '【$_characterName】贝壳不足，转账已自动调整为可用余额 $effectiveAmount 贝壳',
                  ),
                  duration: const Duration(seconds: 3),
                );
              }
            }
            pendingTransfer = TransferData(
              amount: effectiveAmount,
              direction: 'toUser', // AI 觸發 → 角色轉給 user
              userPersonaId: turnPersona.id,
            );
          }
        }
      }
      // ═══ 轉帳回應：<transfer_accept/> / <transfer_decline/> ═══
      // AI 對用戶發起的 toChar 轉帳做出回應
      final hasAccept = RegExp(
        r'<transfer_accept\s*/>',
      ).hasMatch(processedText);
      final hasDecline = RegExp(
        r'<transfer_decline\s*/>',
      ).hasMatch(processedText);
      if (hasAccept || hasDecline) {
        processedText = processedText
            .replaceAll(RegExp(r'<transfer_accept\s*/>'), '')
            .replaceAll(RegExp(r'<transfer_decline\s*/>'), '')
            .trim();
      }
      if (toolFeatures.transferEnabled && (hasAccept || hasDecline)) {
        // 找到最近一條 pending 的 toChar 轉帳
        final pendingKey = _findPendingToCharTransfer();
        if (pendingKey != null) {
          if (hasAccept) {
            final accepted = await TransferService.acceptTransfer(
              pendingKey,
              _activeCharacterId,
              fallbackUserPersonaId: turnPersona.id,
            );
            if (accepted) _walletChanged = true;
          } else {
            await TransferService.declineTransfer(pendingKey);
          }
          final updated = await TransferService.getData(pendingKey);
          if (updated != null) _transferDataMap[pendingKey] = updated;
        }
      }
      // ═══ 結婚證簽署：<sign_marriage/>（text/image 雙路徑同款）═══
      if (_ChatScreenState._signMarriageRe.hasMatch(processedText)) {
        processedText = processedText
            .replaceAll(_ChatScreenState._signMarriageRe, '')
            .trim();
        await MarriageService.sign(_activeCharacterId);
        unawaited(_refreshMarriageState());
      }
      // ═══ 結婚證主動遞出：<propose_marriage/> → 她的消息尾掛可簽證書 ═══
      if (_ChatScreenState._proposeMarriageRe.hasMatch(processedText)) {
        processedText = processedText
            .replaceAll(_ChatScreenState._proposeMarriageRe, '')
            .trim();
        processedText =
            '$processedText\n$_ChatScreenState._marriageCertCharTag';
        await MarriageService.markCharProposed(_activeCharacterId);
        unawaited(_refreshMarriageState());
      }
      // ═══ 模型發起通話：<call>開場白</call> / <call opening="..."/> / <call/> ═══
      String? pendingCallOpening;
      final callTagRe = RegExp(
        r'<call(?:\s+[^>]*)?>([\s\S]*?)</call>|<call(?:\s+[^>]*?)?\s*/>',
        caseSensitive: false,
      );
      final callOpeningAttrRe = RegExp(
        r'''(?:opening|message|text)\s*=\s*["']([^"']*)["']''',
        caseSensitive: false,
      );
      final callMatch = callTagRe.firstMatch(processedText);
      if (callMatch != null) {
        if (sessionIdentity.contextMode == ContextMode.daily) {
          final bodyOpening = (callMatch.group(1) ?? '').trim();
          final attrOpening =
              callOpeningAttrRe
                  .firstMatch(callMatch.group(0) ?? '')
                  ?.group(1)
                  ?.trim() ??
              '';
          pendingCallOpening = bodyOpening.isNotEmpty
              ? bodyOpening
              : attrOpening;
        }
        processedText = processedText.replaceAll(callTagRe, '').trim();
      }
      // ═══ 模型畫畫：先出字後出圖（圖在後台生成，好了自己掛上）═══
      final drawMatch = RegExp(
        r'<draw>([\s\S]*?)</draw>',
      ).firstMatch(processedText);
      if (drawMatch != null) {
        processedText = processedText
            .replaceAll(RegExp(r'<draw>[\s\S]*?</draw>'), '')
            .trim();
        if (toolFeatures.imageGenerationEnabled) {
          drawPrompt = drawMatch.group(1)!.trim();
        }
      }
      // ═══ 歷史搜尋：<search_chat> 觸發可視化搜索 + 自動追加回覆 ═══
      final searchQuery = MemoryActions.lastSearchQueryFor(
        widget.conversationId,
      );
      if (searchQuery != null) {
        if (!_isCurrentGeneration(generationSerial)) return;
        if (_stopGenerationRequested) {
          _finishFailedGeneration();
          return;
        }
        // Phase 1: 顯示搜索中狀態
        if (mounted) {
          _refreshChatState(() {
            _chatSearching = true;
            _chatSearchQuery = searchQuery;
            _chatSearchResults = [];
            _streamingText = processedText;
          });
          _scrollToBottom();
        }
        final searchResult = await _toolRunner.run(
          call: ToolCall.create(
            name: _chatSearchToolName,
            arguments: <String, Object?>{'query': searchQuery},
          ),
          context: ToolContext(
            conversationId: widget.conversationId,
            characterId: _activeCharacterId,
            mode: ToolRunMode.local,
            metadata: <String, Object?>{
              'generation_serial': generationSerial,
              'current_context_mode': sessionIdentity.contextMode.storageValue,
              'current_continuity_id': sessionIdentity.continuityId,
            },
          ),
        );
        if (!_isCurrentGeneration(generationSerial)) return;
        if (_stopGenerationRequested || searchResult.isCancelled) {
          _finishFailedGeneration();
          return;
        }
        final searchFailed = !searchResult.isSuccess;
        final searchResults = searchFailed
            ? <Map<String, dynamic>>[]
            : searchResult.requireData<List<Map<String, dynamic>>>();
        // Phase 2: 顯示搜索結果
        if (mounted) {
          _refreshChatState(() {
            _chatSearching = false;
            _chatSearchResults = searchResults;
          });
          _scrollToBottom();
        }
        {
          final nick = userNicknameStr.isNotEmpty
              ? userNicknameStr
              : L.pick(en: 'the other person', zhTW: '對方');
          final resultLines = searchResults
              .map((r) {
                final isGroup = (r['is_group'] as int? ?? 0) == 1;
                final isUser = (r['is_user'] as int? ?? 0) == 1;
                final String who;
                if (isUser) {
                  who = nick;
                } else if (isGroup) {
                  final speakerId = r['speaker_character_id']?.toString() ?? '';
                  final speakerName = (r['speaker_name']?.toString() ?? '')
                      .trim();
                  who = speakerId == _activeCharacterId
                      ? L.pick(en: 'you', zhTW: '你')
                      : (speakerName.isNotEmpty
                            ? speakerName
                            : L.pick(en: 'member', zhTW: '群友', zhCN: '群友'));
                } else {
                  who = L.pick(en: 'you', zhTW: '你');
                }
                final rawDate = r['created_at']?.toString() ?? '';
                final parsedDate = DateTime.tryParse(rawDate);
                final date = parsedDate == null
                    ? rawDate
                    : ConversationTimeContext.formatAbsoluteTimestamp(
                        parsedDate,
                        locale: L.locale,
                      );
                var t = r['text']?.toString() ?? '';
                if (t.length > 200) t = '${t.substring(0, 200)}…';
                final rowMode = ContextMode.fromStorage(r['context_mode']);
                final modeLabel = rowMode == ContextMode.rp
                    ? 'RP'
                    : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常');
                final groupName = (r['group_name']?.toString() ?? '').trim();
                final groupPrefix = isGroup && groupName.isNotEmpty
                    ? '[${L.pick(en: 'Group', zhTW: '群聊', zhCN: '群聊')}·$groupName]'
                    : '';
                return '$groupPrefix[$modeLabel][$date] $who${L.pick(en: ': ', zhTW: '：')}$t';
              })
              .toList(growable: false);
          final retrievalContext = ChatSearchFollowUp.context(
            query: searchQuery,
            excerpts: resultLines,
            failed: searchFailed,
            scope: sessionIdentity.contextMode.storageValue,
          );
          // Phase 3: 二次流式生成
          final buf = StringBuffer();
          var followUsage = const ApiUsage();
          if (mounted) {
            _refreshChatState(() {
              _clearStreamQueue();
              _streamingText = '';
            });
          }
          if (_stopGenerationRequested) {
            _finishFailedGeneration();
            return;
          }
          await for (final chunk in adapter.sendMessageStream(
            messages: history,
            model: model,
            structuredPrompt: structured.copyWith(
              liveStatePart: SystemContextMarkdown.join(<String>[
                structured.liveStatePart,
                retrievalContext,
              ]),
            ),
            onUsage: (usage) => followUsage = usage,
          )) {
            if (!_isCurrentGeneration(generationSerial)) return;
            if (_stopGenerationRequested) break;
            buf.write(chunk);
            if (mounted) _onStreamChunk(chunk);
          }
          if (mounted) _closeModelStreamInput();
          await _tokenTracker.recordRealUsage(
            provider: providerName,
            model: model,
            usage: followUsage,
            characterId: _activeCharacterId,
            conversationId: widget.conversationId,
            requestKind: ApiRequestKind.chat,
          );
          if (followUsage.cacheReadTokens > 0) {
            CacheSession.markCacheHit(widget.conversationId);
          }
          var followUp = memoryWriteEnabled
              ? await _processScopedMemoryReply(
                  buf.toString(),
                  emotionEnabled: emotionEnabled,
                  resetState: false,
                  provider: providerName,
                  modelId: model,
                  sourceMessageId: userMsgWithId.id,
                )
              : MemoryActions.stripReply(
                  buf.toString(),
                  windowId: widget.conversationId,
                  resetState: false,
                );
          // ═══ 蛛網：follow-up 也需要處理 <memo_link>/<force_recall> ═══
          if (isSpiderWebEnabled) {
            followUp = await SpiderWebCore.processReply(
              followUp,
              characterId: _activeCharacterId,
              windowId: widget.conversationId,
            );
          }
          followUp = await ShopService.processReply(
            followUp,
            characterName: _characterName,
            characterId: _activeCharacterId,
            conversationId: widget.conversationId,
          );
          followUp = emotionEnabled
              ? await EmotionCoordinates.processReply(
                  followUp,
                  characterId: _emotionScopeId,
                  memoryId: MemoryActions.lastInsertedMemoryIdFor(
                    widget.conversationId,
                  ),
                )
              : EmotionCoordinates.stripReply(followUp);
          // 二段回覆不計輪、不換色，只剝標籤；但首頁問候語照常保存。
          followUp = MoodGlowService.strip(followUp);
          followUp = (await HomeNoteService.processReply(
            followUp,
            characterId: _activeCharacterId,
            userPersonaId: turnPersona.id,
            enabled: toolFeatures.modelGreetingEnabled,
          )).replaceAll(RegExp(r'<draw>[\s\S]*?</draw>'), '').trim();
          if (followUp.isNotEmpty) {
            processedText = followUp;
          }
        }
        // Phase 4: 清除搜索卡片
        MemoryActions.clearSearchQuery(widget.conversationId);
        if (mounted) {
          _refreshChatState(() {
            _chatSearching = false;
            _chatSearchQuery = '';
            _chatSearchResults = [];
          });
        }
      }

      // ═══ 商店瀏覽：<shop_view/> two-pass（清單只在起念時注入，零緩存污染）═══
      if (_ChatScreenState._shopViewTagRe.hasMatch(processedText)) {
        processedText = processedText
            .replaceAll(_ChatScreenState._shopViewTagRe, '')
            .trim();
        if (await ShopService.isEnabled()) {
          final catalog = await ShopService.buildShopListPromptText();
          final injection =
              '${L.pick(en: '【Hidden Shop Catalog | invisible to user】', zhTW: '【隱藏商店清單｜user 不可見】')}\n$catalog\n---\n${L.pick(en: 'Use the latest shell-balance context. To buy, put <buy item="full-id" target="self or user"/> at the end of the next reply (use user to gift it). Otherwise continue naturally. Do not mention the catalog or system.', zhTW: '餘額以上下文最新的貝殼提示為準。想買就在接下來的回覆末尾用 <buy item="完整id" target="self或user"/>（送對方用 user）；不想買就自然繼續。不要提清單或系統本身。', zhCN: '余额以上下文最新的贝壳提示为准。想买就在接下来的回复末尾用 <buy item="完整id" target="self或user"/>（送对方用 user）；不想买就自然继续。不要提清单或系统本身。')}';
          final followHistory = [
            ...history,
            if (processedText.trim().isNotEmpty)
              {'role': 'assistant', 'content': processedText},
            {'role': 'user', 'content': injection},
          ];
          final buf = StringBuffer();
          var followUsage = const ApiUsage();
          if (mounted) {
            _visibleReplyComplete = false;
            _streamRevision.value++;
            _onStreamChunk('\n\n');
          }
          if (_stopGenerationRequested) {
            _finishFailedGeneration();
            return;
          }
          await for (final chunk in adapter.sendMessageStream(
            messages: followHistory,
            model: model,
            structuredPrompt: structured,
            onUsage: (usage) => followUsage = usage,
          )) {
            if (!_isCurrentGeneration(generationSerial)) return;
            if (_stopGenerationRequested) break;
            buf.write(chunk);
            if (mounted) _onStreamChunk(chunk);
          }
          if (mounted) _closeModelStreamInput();
          await _tokenTracker.recordRealUsage(
            provider: providerName,
            model: model,
            usage: followUsage,
            characterId: _activeCharacterId,
            conversationId: widget.conversationId,
            requestKind: ApiRequestKind.chat,
          );
          if (followUsage.cacheReadTokens > 0) {
            CacheSession.markCacheHit(widget.conversationId);
          }
          var followUp = MemoryActions.stripReply(
            buf.toString(),
            windowId: widget.conversationId,
            resetState: false,
          );
          followUp = await ShopService.processReply(
            followUp,
            characterName: _characterName,
            characterId: _activeCharacterId,
            conversationId: widget.conversationId,
          );
          followUp = emotionEnabled
              ? await EmotionCoordinates.processReply(
                  followUp,
                  characterId: _emotionScopeId,
                  memoryId: null,
                )
              : EmotionCoordinates.stripReply(followUp);
          // 二段回覆不計輪、不換色，只剝標籤。
          followUp = MoodGlowService.strip(followUp);
          followUp = followUp
              .replaceAll(RegExp(r'<home>[\s\S]*?</home>'), '')
              .trim();
          if (followUp.isNotEmpty) {
            processedText = '$processedText\n\n$followUp'.trim();
          }
        }
      }

      processedText = await _extractDiaryAndStore(
        processedText,
        sourceMessageId: userMsgWithId.id,
        diaryEnabled: toolFeatures.diaryEnabled,
      );
      var emailDraftExtraction = EmailDraftTool.extract(processedText);
      EmailDraft? pendingEmailDraft = emailDraftExtraction.draft;
      processedText = emailDraftExtraction.visibleText;
      processedText = _extractXPostAndStrip(processedText);

      final webSearchQuery = !preflightWebIntentExecuted
          ? (webSearchIntent.query ??
                (webSearchEnabled
                    ? WebSearchIntentParser.explicitUserQuery(
                        userMsgWithId.text,
                        localWeatherEnabled: localWeatherEnabled,
                      )
                    : null))
          : null;
      if (webSearchQuery != null && userMsgWithId.id != null) {
        if (mounted) {
          _refreshChatState(() => _streamingText = processedText);
        } else {
          _streamingText = processedText;
        }
        await _runWebSearchIntent(
          query: webSearchQuery,
          userMessageId: userMsgWithId.id!,
          generationSerial: generationSerial,
        );
        final webSearchResult = _pendingWebSearchResult;
        if (webSearchResult != null ||
            _pendingWebSearchFailureContext.isNotEmpty) {
          final followUp = await _generateWebSearchFollowUp(
            result: webSearchResult,
            failureContext: _pendingWebSearchFailureContext,
            history: history,
            adapter: adapter,
            model: model,
            structuredPrompt: structured,
            providerName: providerName,
            generationSerial: generationSerial,
          );
          if (followUp.isNotEmpty) processedText = followUp;
        }
      }

      final groundedSearchResult = _pendingWebSearchResult;
      if (groundedSearchResult != null &&
          groundedSearchResult.successes.isNotEmpty) {
        processedText = WebSearchFollowUp.ensureGroundedReply(
          reply: processedText,
          batch: groundedSearchResult,
        );
      }

      await _markVisibleReplyComplete();
      if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
        _finishFailedGeneration();
        return;
      }

      // 搜尋後的二次回覆也可產生草稿，並保證協議標籤不進聊天文字。
      processedText = await _extractDiaryAndStore(
        processedText,
        sourceMessageId: userMsgWithId.id,
        diaryEnabled: toolFeatures.diaryEnabled,
      );
      emailDraftExtraction = EmailDraftTool.extract(processedText);
      pendingEmailDraft = emailDraftExtraction.draft ?? pendingEmailDraft;
      processedText = emailDraftExtraction.visibleText;
      // A web-search/shop second pass can replace or append the first reply.
      // Accept the optional user-avatar color from the final text as well;
      // repeated processing is idempotent when the first pass already handled it.
      processedText = await UserAvatarGlowService.processReply(
        processedText,
        persona: turnPersona,
        characterId: _activeCharacterId,
      );

      // ═══ 記憶過程日誌：只記寫入本地的操作 ═══
      // （注入給模型的內容不顯示——那是給她看的，不是給你看的）
      final moodLine = MoodGlowService.consumeLastMoodLine();
      final memLogLines = <String>[
        ...MemoryActions.lastActionLogFor(widget.conversationId),
        ...EmotionCoordinates.lastPointLog,
        if (moodLine.isNotEmpty) moodLine,
        ...BioClockService.consumeLastActionLog(),
        ...HomeNoteService.consumeLastActionLog(),
        ?stickerCollectLogLine,
        if (drawPrompt != null) '🎨 生成中…',
      ];
      final memLog = memLogLines.isEmpty
          ? ''
          : '${memLogLines.join('\n')}\nDone';
      if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
        _finishFailedGeneration();
        return;
      }
      await _finishStreamPresentation();
      if (!_isCurrentGeneration(generationSerial) || _stopGenerationRequested) {
        _finishFailedGeneration();
        return;
      }
      final completedWebSearchResult = _pendingWebSearchResult;
      final completedWebSearchTrace = completedWebSearchResult
          ?.toDisplayTrace();
      processedText = VisibleModelOutput.reply(
        processedText,
        thinkingEnabled: thinkingEnabled,
        handwritten: handwrittenThinking,
      );
      processedText = await StickerService.keepOwnStickers(
        processedText,
        _activeCharacterId,
      );
      if (processedText.trim().isEmpty &&
          drawPrompt == null &&
          pendingCallOpening == null) {
        _reportEmptyVisibleReply(
          rawReply: rawReply.toString(),
          provider: providerName,
          model: model,
          usage: requestUsage,
        );
      }
      final aiMsg = Message(
        conversationId: conversationId,
        characterId: _activeCharacterId,
        userPersonaId: turnPersona.id,
        userPersonaSnapshot: turnPersona.toPromptSnapshot(),
        text: processedText,
        isUser: false,
        splitMode: _splitReplyActive,
        cacheHit: cacheRead > 0,
        replyProvider: providerName,
        replyModel: model,
        memoryLog: memLog,
        webSearchTrace: completedWebSearchTrace,
        emailDraft: pendingEmailDraft,
        personaCard: newCharacterDraft == null
            ? null
            : PersonaCardState(draft: newCharacterDraft),
      );
      final insertedId = await DatabaseHelper.insertMessage(aiMsg);
      unawaited(UserSettings.markFirstChatReplyReceived());
      replyPersisted = true;
      final notificationCharacter =
          await DatabaseHelper.getCharacter(_activeCharacterId) ??
          <String, dynamic>{'id': _activeCharacterId, 'name': _characterName};
      if (streamCompleted && !_stopGenerationRequested) {
        completionNotification =
            await ReplyNotificationService.notifyCompletion(
              character: notificationCharacter,
              reply: _isStampOnlyReply(aiMsg)
                  ? MessageStamp.facesIn(aiMsg.text).first
                  : aiMsg.text,
              conversationId: conversationId,
            );
      }
      final repairIdentity = _requiredSessionIdentity;
      unawaited(
        ContextSummaryRepairService.processScope(
          characterId: repairIdentity.characterId,
          contextMode: repairIdentity.contextMode,
          continuityId: repairIdentity.continuityId,
        ),
      );
      await _clearChatDiagnosticForSource(userMsgWithId.id!);
      await _bindMemoryProposalsToMessage(insertedId);
      await MemoryActions.bindSelfNotesToMessage(
        widget.conversationId,
        insertedId,
      );
      final profileRevision =
          await CharacterProfileAutoEditService.applyFromReply(
            characterId: _activeCharacterId,
            contextMode: sessionIdentity.contextMode,
            conversationId: conversationId,
            messageId: insertedId,
            rawReply: replyText,
          );
      if (profileRevision != null && mounted) {
        _refreshChatState(() {
          _characterProfileRevisionsByMessageId[insertedId] = profileRevision;
          final updatedName = profileRevision.after['name'];
          if (updatedName != null && updatedName.trim().isNotEmpty) {
            _characterName = updatedName.trim();
          }
        });
      }
      unawaited(
        MarriageService.scanMessage(
          aiMsg.text,
          _activeCharacterId,
        ).then((_) => _refreshMarriageState()),
      );
      // 用插入後的 id 重建（避免 msg_null 導致收藏串連）
      final aiMsgWithId = Message(
        id: insertedId,
        conversationId: aiMsg.conversationId,
        characterId: aiMsg.characterId,
        userPersonaId: aiMsg.userPersonaId,
        userPersonaSnapshot: aiMsg.userPersonaSnapshot,
        text: aiMsg.text,
        isUser: false,
        splitMode: aiMsg.splitMode,
        cacheHit: aiMsg.cacheHit,
        replyProvider: aiMsg.replyProvider,
        replyModel: aiMsg.replyModel,
        status: aiMsg.status,
        createdAt: aiMsg.createdAt,
        imagePath: aiMsg.imagePath,
        imagePaths: aiMsg.imagePaths,
        imageDescriptions: aiMsg.imageDescriptions,
        imageDescriptionLocked: aiMsg.imageDescriptionLocked,
        memoryLog: aiMsg.memoryLog,
        webSearchTrace: aiMsg.webSearchTrace,
        emailDraft: aiMsg.emailDraft,
        personaCard: aiMsg.personaCard,
      );

      // 記錄命中的 messageId
      if (cacheRead > 0 && mounted) {
        _cacheHitIndices.add(_messages.length);
      }

      if (mounted) {
        _refreshChatState(() {
          _markFreshAssistantContext(insertedId);
          _messages.add(aiMsgWithId);
          if (completedWebSearchResult != null) {
            _webSearchResultsByMessageId[insertedId] = completedWebSearchResult;
          }
          _pendingWebSearchResult = null;
          _pendingWebSearchFailureContext = '';
          _webSearchActivity = null;
          _clearStreamQueue();
          _setGenerating(false);
        });
      } else {
        _pendingWebSearchResult = null;
        _pendingWebSearchFailureContext = '';
        _webSearchActivity = null;
        _clearStreamQueue();
        _setGenerating(false);
      }
      await _applyCharacterStamps(aiMsg.text);
      if (drawPrompt != null && aiMsgWithId.id != null) {
        _runDrawAsync(aiMsgWithId.id!, drawPrompt, memLog, _activeCharacterId);
      }

      // ═══ 商店：消費本輪 <buy> 結果（送禮系統訊息即時上屏 + 失敗提示）═══
      await _consumeBuyResults(widget.conversationId);

      // ═══ X 發文：確認卡 → 發送 ═══
      await _handleXPost();

      // ═══ 模型來電：停 2.5 秒再響鈴（像她想了想才撥）═══
      if (pendingCallOpening != null) {
        _scheduleIncomingCall(pendingCallOpening);
      }

      // ═══ 刮刮樂：存數據 + 彈出刮卡 ═══
      if (pendingScratch != null && aiMsgWithId.id != null) {
        final msgId = 'msg_${aiMsgWithId.id}';
        await ScratchService.saveData(msgId, pendingScratch);
        _scratchDataMap[msgId] = pendingScratch;
        if (mounted) {
          // 稍等氣泡動畫完成再彈出
          Future.delayed(const Duration(milliseconds: 500), () {
            if (!mounted) return;
            showScratchDialog(
              context,
              messageId: msgId,
              data: pendingScratch!,
              characterId: _activeCharacterId,
            ).then((_) async {
              // 刮完後更新本地 map + 刷新氣泡
              final updated = await ScratchService.getData(msgId);
              if (updated != null) _scratchDataMap[msgId] = updated;
              if (mounted) _refreshChatState(() {});
            });
          });
        }
      }

      // ═══ 轉帳：存數據 ═══
      if (pendingTransfer != null && aiMsgWithId.id != null) {
        final msgId = 'msg_${aiMsgWithId.id}';
        await TransferService.saveData(msgId, pendingTransfer);
        _transferDataMap[msgId] = pendingTransfer;
        if (mounted) _refreshChatState(() {});
      }

      // ═══ 回覆完成震動 + Cache 命中震動 ═══
      final cacheDisplay = _getCacheDisplay(providerName, requestUsage);
      if (mounted) {
        if (cacheDisplay != null && cacheDisplay.$1.contains('hit')) {
          HapticFeedback.heavyImpact(); // cache 命中用重震動
        } else if (enableVibration) {
          HapticFeedback.mediumImpact(); // 普通回覆用中震動
        }
      }

      await _recordCompletedRound(
        conversationId: conversationId,
        userText: promptVisibleOutboundText.isEmpty && hasImages
            ? '（圖片）'
            : promptVisibleOutboundText,
        assistantText: aiMsgWithId.text,
        heartbeatHistory: history,
        structuredPrompt: structured,
        adapter: adapter,
        model: model,
        provider: providerName,
      );

      // ═══ AI 自動命名 ═══
      if (_shouldAutoName) {
        _shouldAutoName = false;
        _autoNameConversation(
          _titleTextForFirstMessage(
            titleSeedText,
            pendingTransfer,
            pendingScratchGift,
          ),
          aiMsg.text,
          conversationId: conversationId,
        );
      }
    } on ApiConfigException catch (e) {
      if (!_isCurrentGeneration(generationSerial)) return;
      _finishFailedGeneration();
      await _persistApiFailure(
        e,
        sourceMessageId: userMsgWithId.id!,
        provider: providerName,
        model: model,
      );
    } catch (e) {
      if (!_isCurrentGeneration(generationSerial)) return;
      if (streamCompleted && replyPersisted && !_messages.last.isUser) {
        // 回覆已經存好也顯示了，壞的是後面的收尾。掛重試卡只會讓同一句
        // 重複回一次、再壞在同一個地方，所以只記進錯誤紀錄。
        _finishFailedGeneration();
        await AppErrorLogService.record(
          error: e,
          trigger: 'chat_reply_follow_up',
          source: 'chat',
          provider: providerName,
          model: model,
        );
        return;
      }
      final incomplete = streamCompleted
          ? null
          : await _persistIncompleteReply(
              rawReply.toString(),
              replyProvider: providerName,
              replyModel: model,
            );
      replyPersisted = replyPersisted || incomplete != null;
      _finishFailedGeneration();
      if (_stopGenerationRequested) return;
      await _persistApiFailure(
        e,
        sourceMessageId: userMsgWithId.id!,
        anchorMessageId: incomplete?.id,
        provider: providerName,
        model: model,
      );
    } finally {
      if (primaryRequestLaunched && !primaryUsageRecorded) {
        try {
          await _tokenTracker.recordRealUsage(
            provider: providerName,
            model: model,
            usage: requestUsage,
            characterId: _activeCharacterId,
            conversationId: widget.conversationId,
            requestKind: ApiRequestKind.chat,
            requestStatus: _stopGenerationRequested ? 'cancelled' : 'failure',
          );
        } catch (error) {
          debugPrint('[Usage] Failed to persist incomplete request: $error');
        }
      }
      await backgroundReply?.finish(
        discard: replyPersisted,
        completed:
            replyPersisted && streamCompleted && !_stopGenerationRequested,
        notificationTitle: completionNotification?.title,
        notificationBody: completionNotification?.body,
        notificationPlaceholder: completionNotification?.placeholder,
        notificationCharacterId: completionNotification?.characterId,
        notificationAvatarPath: completionNotification?.avatarPath,
      );
      if (_activeRequestThinkingGeneration == generationSerial) {
        _activeRequestThinkingDisplay = null;
        _activeRequestThinkingGeneration = null;
      }
      if (identical(_activeGenerationAdapter, adapter)) {
        _activeGenerationAdapter = null;
      }
    }
    if (mounted) _scrollToBottom();
  }

  /// 日常窗口的歷史帶發送時間；RP 不跟現實時間走。保活快照要用同一個判斷，
  /// 不然兩邊字節對不上，快取會斷。
  bool get _historyCarriesTime =>
      _sessionIdentity?.contextMode != ContextMode.rp;

  /// 歷史消息轉 API 格式。本輪圖片真實上傳 base64；舊圖只使用
  /// [Message.promptTextWithImageContext] 的已鎖定視覺描述，避免重傳
  /// 與快取前綴在後續輪次發生突變。
  /// 本輪的圖壞掉時 [ImageService.toBase64DataUrl] 的 FormatException
  /// 會往上拋，讓使用者知道；舊圖不上傳，所以不會拖累之後每一輪。
  Future<Map<String, String>> _promptHistoryEntry(
    Message m, {
    required bool uploadImages,
    bool includeUserPersonaIdentity = false,
  }) async {
    final withSentTime = _historyCarriesTime;
    if (m.imagePaths.isEmpty) {
      return m.toPromptHistoryEntry(
        includeUserPersonaIdentity: includeUserPersonaIdentity,
        withSentTime: withSentTime,
      );
    }
    if (!uploadImages) {
      return m.toPromptHistoryEntry(
        includeUserPersonaIdentity: includeUserPersonaIdentity,
        withSentTime: withSentTime,
      );
    }
    final text = m.toPromptHistoryEntry(
      includeUserPersonaIdentity: includeUserPersonaIdentity,
      withSentTime: withSentTime,
      includeImageContext: false,
    )['content']!;
    final count = m.imagePaths.length;
    if (uploadImages && m.isUser) {
      final dataUrls = <String>[];
      for (final path in m.imagePaths) {
        final dataUrl = await ImageService.toBase64DataUrl(path);
        if (dataUrl != null) dataUrls.add(dataUrl);
      }
      if (dataUrls.isNotEmpty) {
        return <String, String>{
          'role': 'user',
          'content': text.isNotEmpty ? text : '（$count張圖片）',
          'image_data_url': dataUrls.first,
          'image_data_urls': jsonEncode(dataUrls),
        };
      }
    }
    return m.toPromptHistoryEntry(
      includeUserPersonaIdentity: includeUserPersonaIdentity,
      withSentTime: withSentTime,
    );
  }

  /// 構建用戶檔案 prompt
  Future<String> _buildUserProfilePrompt() async {
    final persona = _userPersona;
    return persona == null
        ? ''
        : UserPersonaService.buildIdentityPrompt(persona);
  }

  /// AI 自動命名（異步，不阻塞聊天）
  Future<void> _autoNameConversation(
    String userText,
    String aiText, {
    String? conversationId,
  }) async {
    try {
      final convId = conversationId ?? widget.conversationId;
      final adapter = await ApiSettings.buildAdapter(
        thinkingEnabledOverride: false,
      );
      final model = await ApiSettings.getModel();
      final provider = await ApiSettings.getApiProvider();
      final char = await DatabaseHelper.getCharacter(_activeCharacterId);
      final characterName = (char?['name'] as String? ?? _characterName).trim();
      final relationship = (char?['relationship'] as String? ?? '').trim();
      final characterProfile = truncateGraphemes(
        (char?['description'] as String? ?? '').trim(),
        500,
      );
      final userName = _userPersonaName;
      final cleanUser = VisibleModelOutput.finalOnly(userText);
      final cleanCharacter = VisibleModelOutput.finalOnly(aiText);
      final dialogueUser = truncateGraphemes(cleanUser, 160);
      final dialogueCharacter = truncateGraphemes(cleanCharacter, 160);
      final localFallback = truncateGraphemes(
        cleanUser.isNotEmpty
            ? cleanUser.replaceAll(RegExp(r'\s+'), ' ').trim()
            : L.pick(en: 'New conversation', zhTW: '新的對話', zhCN: '新的对话'),
        20,
      );

      ApiUsage? usage;
      final response = await adapter.sendMessage(
        messages: [
          {
            'role': 'user',
            'content':
                '${L.pick(en: 'Character name: ', zhTW: '角色姓名：')}$characterName\n'
                '${L.pick(en: 'Other person: ', zhTW: '對方姓名：')}$userName\n'
                '${L.pick(en: 'Relationship: ', zhTW: '兩人關係：')}$relationship\n'
                '${L.pick(en: 'Character profile: ', zhTW: '角色設定：')}$characterProfile\n\n'
                '${L.pick(en: 'Other person: ', zhTW: '對方：')}$dialogueUser\n'
                '${L.pick(en: 'Character: ', zhTW: '角色：')}$dialogueCharacter',
          },
        ],
        model: model,
        systemPrompt: L.pick(
          en: 'Name this conversation in the character\'s own voice. Reflect their tone, how they address the other person, and their relationship; make it feel like a title the character would naturally choose, not a neutral category label. Keep it to 2–8 words. Output only the title, without wrapping quotes or explanation.',
          zhTW:
              '用角色本人的語氣替這段對話取名。參照角色的說話方式、對對方的稱呼與兩人關係，像角色自己自然取出的名字，不要寫成中性的分類標籤，也不必每次都硬塞對方姓名。控制在 4～12 字；只輸出標題，不加外層引號或解釋。',
        ),
        onUsage: (value) => usage = value,
      );
      await _tokenTracker.recordRealUsage(
        provider: provider,
        model: model,
        usage: usage ?? const ApiUsage(),
        characterId: _activeCharacterId,
        conversationId: widget.conversationId,
        requestKind: ApiRequestKind.conversationTitle,
      );

      var title = VisibleModelOutput.finalOnly(
        response,
      ).trim().split('\n').first.trim();
      title = title.replaceFirst(
        RegExp(r'^(?:標題|标题|title)\s*[:：]\s*', caseSensitive: false),
        '',
      );
      title = title.replaceAll(RegExp(r'''^[「」『』“”"']+|[「」『』“”"']+$'''), '');
      title = truncateGraphemes(title.trim(), 20);
      if (title.isEmpty || VisibleModelOutput.containsInternalMarkup(title)) {
        title = localFallback;
      }
      if (title.isNotEmpty) {
        await DatabaseHelper.updateConversation(convId, title: title);
        if (!mounted) return;
        _refreshChatState(() => _conversationTitle = title);
      }
    } catch (_) {
      // 命名失敗不影響聊天
    }
  }
}
