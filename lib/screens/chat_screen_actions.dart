part of 'chat_screen.dart';

extension _ChatActionMethods on _ChatScreenState {
  Future<void> _savePersonaCardDraft(
    int messageId,
    GuidePersonaDraft draft,
  ) async {
    final inCurrent = _messages.any((message) => message.id == messageId);
    final inOlder = _olderMessages.any((message) => message.id == messageId);
    if (!inCurrent && !inOlder) return;
    final state = PersonaCardState(draft: draft);
    if (!await DatabaseHelper.updateMessagePersonaCard(messageId, state)) {
      return;
    }
    if (!mounted) return;
    _refreshChatState(() {
      for (var index = 0; index < _messages.length; index++) {
        if (_messages[index].id == messageId) {
          _messages[index] = _copyMessageWithPersonaCard(
            _messages[index],
            state,
          );
        }
      }
      for (var index = 0; index < _olderMessages.length; index++) {
        if (_olderMessages[index].id == messageId) {
          _olderMessages[index] = _copyMessageWithPersonaCard(
            _olderMessages[index],
            state,
          );
        }
      }
    });
  }

  Future<bool> _addCharacterFromPersonaCard(
    int messageId,
    GuidePersonaDraft draft,
  ) async {
    if (draft.name.trim().isEmpty) {
      _showChatNotice(
        L.pick(en: 'A name is required.', zhTW: '請先填寫角色名。', zhCN: '请先填写角色名。'),
      );
      return false;
    }
    final characterId = const Uuid().v4();
    final state = PersonaCardState(
      draft: draft,
      createdCharacterId: characterId,
    );
    final now = DateTime.now().toIso8601String();
    final added = await DatabaseHelper.addCharacterFromPersonaCard(
      messageId: messageId,
      cardState: state,
      character: <String, Object?>{
        'id': characterId,
        'name': draft.name.trim(),
        'gender': draft.gender.trim(),
        'relationship': draft.relationship.trim(),
        'description': draft.description.trim(),
        'race': draft.race.trim(),
        'skill': draft.skill.trim(),
        'age': draft.age.trim(),
        'height': draft.height.trim(),
        'avatar_path': '',
        'tts_voice_id': null,
        'draw_anchor_user': '',
        'draw_anchor_char': '',
        'draw_style': '',
        'whisper_model_override': 0,
        'created_at': now,
        'updated_at': now,
      },
    );
    if (!added || !mounted) return false;
    _refreshChatState(() {
      for (var index = 0; index < _messages.length; index++) {
        if (_messages[index].id == messageId) {
          _messages[index] = _copyMessageWithPersonaCard(
            _messages[index],
            state,
          );
        }
      }
      for (var index = 0; index < _olderMessages.length; index++) {
        if (_olderMessages[index].id == messageId) {
          _olderMessages[index] = _copyMessageWithPersonaCard(
            _olderMessages[index],
            state,
          );
        }
      }
    });
    _showChatNotice(
      L.pick(en: 'Character added.', zhTW: '已加入角色。', zhCN: '已加入角色。'),
    );
    return true;
  }

  Message _copyMessageWithPersonaCard(
    Message message,
    PersonaCardState cardState,
  ) => Message(
    id: message.id,
    conversationId: message.conversationId,
    characterId: message.characterId,
    userPersonaId: message.userPersonaId,
    userPersonaSnapshot: message.userPersonaSnapshot,
    text: message.text,
    isUser: message.isUser,
    imagePath: message.imagePath,
    imagePaths: message.imagePaths,
    imageDescriptions: message.imageDescriptions,
    imageDescriptionLocked: message.imageDescriptionLocked,
    splitMode: message.splitMode,
    cacheHit: message.cacheHit,
    replyProvider: message.replyProvider,
    replyModel: message.replyModel,
    status: message.status,
    revision: message.revision,
    memoryLog: message.memoryLog,
    webSearchTrace: message.webSearchTrace,
    quote: message.quote,
    stamps: message.stamps,
    emailDraft: message.emailDraft,
    personaCard: cardState,
    createdAt: message.createdAt,
  );

  void _openPersonaCharacter(String characterId) {
    Navigator.of(context).pushNamed('/character', arguments: characterId);
  }

  Future<void> _openRpStoryArchive() async {
    final identity = _sessionIdentity;
    if (identity == null ||
        identity.contextMode != ContextMode.rp ||
        !mounted) {
      return;
    }
    final rows = await DatabaseHelper.getRpStorylines(_activeCharacterId);
    if (!mounted) return;
    final storylineIndex = rows.indexWhere(
      (row) => row['id']?.toString() == identity.continuityId,
    );
    final storylineName = storylineIndex < 0
        ? L.pick(en: 'Current storyline', zhTW: '當前故事線', zhCN: '当前故事线')
        : rpStorylineDisplayName(rows[storylineIndex], storylineIndex + 1);
    final palette = ChatBackgroundPresetScope.of(context)?.palette;
    final panelColor = palette?.inputBarBg ?? YanciTheme.surfacePanel;
    final choice = await showModalBottomSheet<String>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: (sheetContext) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: ColoredBox(
          color: panelColor,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              10,
              18,
              18 + MediaQuery.paddingOf(sheetContext).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 3,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: YanciTheme.textSecondary.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                _rpArchiveChoice(
                  sheetContext,
                  value: 'worldbook',
                  icon: Icons.public_rounded,
                  title: L.pick(en: 'Worldbook', zhTW: '世界書', zhCN: '世界书'),
                  subtitle: L.pick(
                    en: 'Search, read, and edit recalled setting entries',
                    zhTW: '搜尋、閱讀與修改召回設定',
                    zhCN: '搜索、阅读与修改召回设定',
                  ),
                ),
                _rpArchiveChoice(
                  sheetContext,
                  value: 'relationships',
                  icon: Icons.hub_outlined,
                  title: L.pick(
                    en: 'Relationships',
                    zhTW: '人物關係',
                    zhCN: '人物关系',
                  ),
                  subtitle: L.pick(
                    en: 'Characters, pairwise relations, and live states',
                    zhTW: '人物、逐對關係與當前劇情狀態',
                    zhCN: '人物、逐对关系与当前剧情状态',
                  ),
                ),
                _rpArchiveChoice(
                  sheetContext,
                  value: 'storyline',
                  icon: Icons.alt_route_rounded,
                  title: L.pick(
                    en: 'Current storyline',
                    zhTW: '當前故事線',
                    zhCN: '当前故事线',
                  ),
                  subtitle: storylineName,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final route = switch (choice) {
      'worldbook' => MaterialPageRoute<void>(
        builder: (_) => RpWorldbookScreen(
          characterId: _activeCharacterId,
          continuityId: identity.continuityId,
        ),
      ),
      'relationships' => MaterialPageRoute<void>(
        builder: (_) => RpStoryRelationshipScreen(
          characterId: _activeCharacterId,
          continuityId: identity.continuityId,
        ),
      ),
      _ => MaterialPageRoute<void>(
        builder: (_) => RpStorylineScreen(characterId: _activeCharacterId),
      ),
    };
    await Navigator.of(context).push(route);
  }

  Widget _rpArchiveChoice(
    BuildContext sheetContext, {
    required String value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) => Semantics(
    button: true,
    label: title,
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => Navigator.pop(sheetContext, value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 62),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 22, color: YanciTheme.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: YanciTheme.bodyText),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: YanciTheme.textSecondary.withValues(alpha: 0.4),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _refreshMarriageState() async {
    final unlocked = await MarriageService.isUnlocked(_activeCharacterId);
    final married = await MarriageService.isMarried(_activeCharacterId);
    final date = married
        ? await MarriageService.marriageDate(_activeCharacterId)
        : null;
    if (_userNameCache.isEmpty) {
      final nick = _userPersonaName;
      _userNameCache = nick.isNotEmpty ? nick : '對方';
    }
    final collectEnabled = await StickerService.isModelCollectEnabled(
      _activeCharacterId,
    );
    if (!mounted) return;
    if (unlocked != _marriageUnlocked ||
        married != _isMarried ||
        date != _marriageDate ||
        collectEnabled != _modelCollectStickersEnabled) {
      _refreshChatState(() {
        _marriageUnlocked = unlocked;
        _isMarried = married;
        _marriageDate = date;
        _modelCollectStickersEnabled = collectEnabled;
      });
    }
  }

  Future<void> _toggleModelCollectStickers() async {
    final next = !_modelCollectStickersEnabled;
    await StickerService.setCharacterModelCollectOverride(
      _activeCharacterId,
      next,
    );
    if (!mounted) return;
    _refreshChatState(() => _modelCollectStickersEnabled = next);
    final name = _characterDisplayName.isEmpty
        ? L.pick(en: 'Character', zhTW: '角色', zhCN: '角色')
        : _characterDisplayName;
    _showChatNotice(
      next
          ? L.pick(
              en: '$name can now collect stickers on their own',
              zhTW: '已開啟 $name 自行收藏想要的表情包',
              zhCN: '已开启 $name 自行收藏想要的表情包',
            )
          : L.pick(
              en: '$name will not collect stickers on their own',
              zhTW: '已關閉 $name 自行收藏想要的表情包',
              zhCN: '已关闭 $name 自行收藏想要的表情包',
            ),
    );
  }

  Future<void> _openChatShop() async {
    if (!(await ToolFeatureSettings.load()).shopEnabled) return;
    if (!mounted) return;
    // 先選對象：給自己買（普通模式）or 送TA（掛起隨消息）
    final target = await showHoltDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          L.pick(en: 'Browse shop', zhTW: '逛商店'),
          style: TextStyle(
            fontSize: 15,
            color: YanciTheme.textPrimary,
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'self'),
            child: Row(
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 18,
                  color: YanciTheme.accent,
                ),
                const SizedBox(width: 10),
                Text(
                  L.pick(en: 'Buy for myself', zhTW: '給自己買'),
                  style: TextStyle(color: YanciTheme.textPrimary),
                ),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'char'),
            child: Row(
              children: [
                Icon(
                  Icons.card_giftcard_rounded,
                  size: 18,
                  color: YanciTheme.accent,
                ),
                const SizedBox(width: 10),
                Text(
                  L.pick(en: 'Gift with next message', zhTW: '送給TA（隨下一條消息）'),
                  style: TextStyle(color: YanciTheme.textPrimary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (target == null || !mounted) return;
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => target == 'self'
          ? ShopBottomSheet(
              mode: ShopMode.normal,
              userPersonaId: _userPersona?.id ?? 'default',
              inviteCharName: _characterName,
              onInviteBrowse: _sendShopInvite,
            )
          : ShopBottomSheet(
              mode: ShopMode.giftPending,
              userPersonaId: _userPersona?.id ?? 'default',
              targetCharId: _activeCharacterId,
              pendingScopeId: widget.conversationId,
              onGiftPending: (reservation) {
                _refreshChatState(() => _pendingGift = reservation);
              },
              inviteCharName: _characterName,
              onInviteBrowse: _sendShopInvite,
            ),
    );
  }

  /// 邀請角色一起逛商店：邀請標記入庫（帶短說明），
  /// 商品清單走動態注入跟隨接下來 3 輪 user 消息——有連續性、不永駐歷史。
  Future<void> _sendShopInvite() async {
    if (!_isChatReady || _isGenerating || _imageGenerationActive) return;
    if (!await ShopService.isEnabled()) return;
    _shopInviteRoundsLeft = _ChatScreenState._shopInviteRounds;
    const text =
        '[shop_invite]'
        '（系統說明：對方邀請你一起逛商店，商品清單會隨接下來幾輪消息附上。'
        '想逛就陪著逛，不想逛也可以用你自己的方式拒絕。這段說明對方看不到）';
    await _onSendMessage(text);
  }

  /// 她遞的證書：點卡片 → 簽字/拒絕/再想想。
  /// 簽字落狀態；拒絕需二次確認；兩者都以隱藏事件告知她、觸發反應。
  Future<void> _signCharCert() async {
    if (_isMarried || _isGenerating || !_isChatReady) return;
    final choice = await showHoltDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          L.pick(en: 'Sign the certificate?', zhTW: '在證書上簽字？', zhCN: '在证书上签字？'),
          style: TextStyle(
            fontSize: 16,
            color: YanciTheme.textPrimary,
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        content: Text(
          L.pick(
            en: 'Sign your name next to $_characterName\'s. This cannot be undone.',
            zhTW: '在 $_characterName 的名字旁簽下你的名字。簽了就不能反悔了。',
            zhCN: '在 $_characterName 的名字旁签下你的名字。签了就不能反悔了。',
          ),
          style: TextStyle(
            fontSize: 13,
            color: YanciTheme.textSecondary,
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'later'),
            child: Text(
              L.pick(en: 'Not yet', zhTW: '再想想', zhCN: '再想想'),
              style: TextStyle(color: YanciTheme.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'decline'),
            child: Text(
              L.pick(en: 'Decline', zhTW: '拒絕', zhCN: '拒绝'),
              style: TextStyle(
                color: YanciTheme.textSecondary.withValues(alpha: 0.9),
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'sign'),
            child: Text(
              L.pick(en: 'Sign', zhTW: '簽字', zhCN: '签字'),
              style: TextStyle(
                color: YanciTheme.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'later') return;

    if (choice == 'decline') {
      // 拒絕二次確認：她會知道
      final sure = await showHoltDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            L.pick(en: 'Decline for real?', zhTW: '確定拒絕？', zhCN: '确定拒绝？'),
            style: TextStyle(
              fontSize: 16,
              color: YanciTheme.textPrimary,
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
          content: Text(
            L.pick(
              en: '$_characterName will know you declined.',
              zhTW: '$_characterName 會知道你拒絕了。',
              zhCN: '$_characterName 会知道你拒绝了。',
            ),
            style: TextStyle(
              fontSize: 13,
              color: YanciTheme.textSecondary,
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                style: TextStyle(color: YanciTheme.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                L.pick(en: 'Decline', zhTW: '拒絕', zhCN: '拒绝'),
                style: TextStyle(
                  color: YanciTheme.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
      // 隱藏事件：她知道你拒了，立刻反應。證書留在原地，反悔還能簽
      await _onSendMessage(MarriageService.declinedEventNote());
      return;
    }

    await MarriageService.sign(_activeCharacterId);
    await _refreshMarriageState();
    // 隱藏事件：她知道你簽了，立刻反應
    await _onSendMessage(MarriageService.signedEventNote());
  }

  /// 同逛期間的動態清單。只有實際送達模型後才遞減輪數。
  Future<DeferredPrompt> _shopBrowsePrompt() async {
    if (_shopInviteRoundsLeft <= 0) return DeferredPrompt.empty();
    if (!await ShopService.isEnabled()) {
      return DeferredPrompt.empty();
    }
    final catalog = await ShopService.buildShopListPromptText();
    final header = L.pick(
      en: '【Browsing the Shop Together】You are browsing the shop together. Current catalog:',
      zhTW: '【一起逛商店】你們正在一起逛商店，當前商品清單：',
    );
    final instruction = L.pick(
      en: 'Talk about the items, offer suggestions, or buy something you like with <buy item="full-id" target="self or user"/>. You may also show no interest. The catalog is invisible to the other person; do not mention the catalog or system.',
      zhTW:
          '聊商品、給建議、看上什麼用 <buy item="完整id" target="self或user"/> 買，或不感興趣都隨你。清單對方看不到，正文不要提清單或系統本身。',
      zhCN:
          '聊商品、给建议、看上什么用 <buy item="完整id" target="self或user"/> 买，或不感兴趣都随你。清单对方看不到，正文不要提清单或系统本身。',
    );
    return DeferredPrompt(
      '$header\n$catalog\n$instruction',
      onCommit: () async {
        if (_shopInviteRoundsLeft > 0) _shopInviteRoundsLeft--;
      },
    );
  }

  Future<void> _openChatBackpack() async {
    if (!(await ToolFeatureSettings.load()).shopEnabled || !mounted) return;
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BackpackBottomSheet(
        ownerId: 'user',
        userPersonaId: _userPersona?.id ?? 'default',
        pendingScopeId: widget.conversationId,
        targetCharId: _activeCharacterId,
        onGiftOut: (reservation) =>
            _refreshChatState(() => _pendingGift = reservation),
      ),
    );
  }

  Future<void> _cancelPendingGift() async {
    if (_pendingGift == null) return;
    final canceled = await ShopService.cancelPendingGift(widget.conversationId);
    if (canceled && mounted) _refreshChatState(() => _pendingGift = null);
  }

  /// 發送時消費掛起禮物：入角色背包 + 返回消息尾標記
  Future<String> _consumePendingGift() async {
    if (_pendingGift == null) return '';
    final nick = _userPersonaName;
    final giver = nick.isNotEmpty ? nick : '對方';
    final delivered = await ShopService.deliverPendingGift(
      widget.conversationId,
      giverName: giver,
    );
    if (delivered == null) {
      if (mounted) _refreshChatState(() => _pendingGift = null);
      return '';
    }
    if (mounted) _refreshChatState(() => _pendingGift = null);
    return '\n[gift:${delivered.itemName}]';
  }

  /// 找到最近一條 pending 的 toChar 轉帳 key
  String? _findPendingToCharTransfer() {
    // 從後往前找（最近的 pending toChar）
    for (final msg in _messages.reversed) {
      if (msg.id == null) continue;
      final key = 'msg_${msg.id}';
      final td = _transferDataMap[key];
      if (td != null && td.direction == 'toChar' && td.status == 'pending') {
        return key;
      }
    }
    return null;
  }

  /// 轉帳操作完成後刷新 map + UI
  Future<void> _refreshTransfer(String? messageId) async {
    if (messageId == null) return;
    final previous = _transferDataMap[messageId];
    final updated = await TransferService.getData(messageId);
    if (updated != null) {
      _transferDataMap[messageId] = updated;
      if (updated.direction == 'toUser' &&
          previous?.status == 'pending' &&
          updated.status != 'pending') {
        if (updated.status == 'accepted') {
          _walletChanged = true;
          TransferService.pendingUserTransferDecisionNote = L.pick(
            en: 'The user just accepted your transfer of ${updated.amount} shells.',
            zhTW: '對方剛剛收下了你轉過去的 ${updated.amount} 貝殼。',
            zhCN: '对方刚刚收下了你转过去的 ${updated.amount} 贝壳。',
          );
        } else if (updated.status == 'declined') {
          TransferService.pendingUserTransferDecisionNote = L.pick(
            en: 'The user just declined/returned your transfer of ${updated.amount} shells.',
            zhTW: '對方剛剛退還了你轉過去的 ${updated.amount} 貝殼（沒有收下）。',
            zhCN: '对方刚刚退还了你转过去的 ${updated.amount} 贝壳（没有收下）。',
          );
        }
      }
    }
    if (mounted) _refreshChatState(() {});
  }

  Future<void> _onTransferToChar(int amount) async {
    if (!(await ToolFeatureSettings.load()).transferEnabled) return;
    if (amount <= 0) return;
    final userPersonaId = _userPersona?.id ?? 'default';
    final userCoins = await ScratchService.getUserCoins(userPersonaId);
    if (userCoins < amount) {
      if (mounted) {
        _showChatNotice(
          L.pick(en: 'Not enough coins', zhTW: '貝殼不夠了'),
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }
    // 掛上 pending，等用戶按發送時和輸入文字一起出去。
    // 真正扣款仍在對方接受時發生，維持原本轉帳狀態機。
    if (mounted) {
      _refreshChatState(() {
        _pendingUserTransfer = TransferData(
          amount: amount,
          direction: 'toChar',
          userPersonaId: userPersonaId,
        );
      });
    } else {
      _pendingUserTransfer = TransferData(
        amount: amount,
        direction: 'toChar',
        userPersonaId: userPersonaId,
      );
    }
  }

  Future<ScratchData?> _createScratchGiftData(String scratcher) async {
    final userPersonaId = _userPersona?.id ?? 'default';
    final ok = await ScratchService.spendUser(
      ScratchService.ticketCost,
      userPersonaId,
    );
    if (!ok) {
      if (mounted) {
        _showChatNotice(
          L.pick(en: 'Not enough coins', zhTW: '貝殼不夠了'),
          duration: const Duration(seconds: 2),
        );
      }
      return null;
    }
    _walletChanged = true;

    final prizes = ScratchService.rollPrizes();
    final autoReveal = scratcher == 'char'; // 讓 TA 刮 → 自動揭曉
    final scratchData = ScratchData(
      cost: ScratchService.ticketCost,
      who: scratcher,
      prizes: prizes,
      scratched: autoReveal,
      userPersonaId: userPersonaId,
    );

    // 如果是讓 TA 刮，App 本地直接揭曉並把獎勵加到角色幣。
    if (autoReveal) {
      int totalCoins = prizes.fold(0, (sum, p) => sum + p.coins);
      if (totalCoins > 0) {
        await ScratchService.earn(_activeCharacterId, totalCoins);
      }
    }

    return scratchData;
  }

  /// 用戶從 + 菜單購買刮刮卡。
  /// user 自己刮：立即建立本地刮卡；
  /// char 刮：像轉帳一樣掛到待發，送出時本地揭曉並讓 AI 回應。
  Future<void> _onScratchGift(String scratcher) async {
    if (!(await ToolFeatureSettings.load()).scratchEnabled) return;
    if (scratcher == 'char') {
      final userCoins = await ScratchService.getUserCoins(
        _userPersona?.id ?? 'default',
      );
      if (userCoins < ScratchService.ticketCost) {
        if (mounted) {
          _showChatNotice(
            L.pick(en: 'Not enough coins', zhTW: '貝殼不夠了'),
            duration: const Duration(seconds: 2),
          );
        }
        return;
      }
      if (mounted) {
        _refreshChatState(() => _pendingScratchGiftWho = 'char');
      } else {
        _pendingScratchGiftWho = 'char';
      }
      return;
    }

    final scratchData = await _createScratchGiftData(scratcher);
    if (scratchData == null) return;

    // 存入消息（user 側）
    final msg = Message(
      conversationId: widget.conversationId,
      characterId: _activeCharacterId,
      userPersonaId: _userPersona?.id,
      userPersonaSnapshot: _userPersona?.toPromptSnapshot() ?? '',
      text: '',
      isUser: true,
    );
    final insertedId = await DatabaseHelper.insertMessage(msg);
    _markMessageSentInSession();
    final msgKey = 'msg_$insertedId';
    await ScratchService.saveData(msgKey, scratchData);
    _scratchDataMap[msgKey] = scratchData;

    // 帶 id 的完整 Message
    final savedMsg = Message(
      id: insertedId,
      conversationId: widget.conversationId,
      characterId: _activeCharacterId,
      userPersonaId: msg.userPersonaId,
      userPersonaSnapshot: msg.userPersonaSnapshot,
      text: '',
      isUser: true,
    );
    if (mounted) {
      _refreshChatState(() {
        _messages.add(savedMsg);
      });

      Future.delayed(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        showScratchDialog(
          context,
          messageId: msgKey,
          data: scratchData,
          characterId: _activeCharacterId,
        ).then((_) async {
          final updated = await ScratchService.getData(msgKey);
          if (updated != null) _scratchDataMap[msgKey] = updated;
          if (mounted) _refreshChatState(() {});
        });
      });
    }
  }

  /// 選了掛在輸入欄上方，等用戶打完文字按發送一起出去。
  Future<void> _showStickerPicker() async {
    final picked = await showStickerPicker(
      context,
      userPersonaId: _userPersona?.id,
      characterName: _characterDisplayName,
      modelCollectEnabled: _modelCollectStickersEnabled,
      onToggleModelCollect: _toggleModelCollectStickers,
    );
    if (picked == null || !mounted) return;
    _refreshChatState(() => _pendingSticker = picked);
  }

  void _toggleManualSummaryMessage(int messageId) {
    _refreshChatState(() {
      if (_manualSummarySelectedIds.contains(messageId)) {
        _manualSummarySelectedIds.remove(messageId);
      } else {
        _manualSummarySelectedIds.add(messageId);
      }
    });
  }

  Future<void> _confirmManualSummarySelected() async {
    final selected = _messages
        .where(
          (message) =>
              message.id != null &&
              _manualSummarySelectedIds.contains(message.id),
        )
        .toList();
    if (selected.isEmpty) return;

    final confirmed = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          L.pick(en: 'Summarize selected messages', zhTW: '摘要選取消息'),
          style: TextStyle(color: YanciTheme.textPrimary),
        ),
        content: Text(
          L.pick(
            en: 'Summarizes the selected user and character messages without changing the original chat.',
            zhTW: '會把已勾選的 user / char 消息打包摘要，不會改動原聊天內容。',
          ),
          style: TextStyle(color: YanciTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(L.pick(en: 'Cancel', zhTW: '取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L.pick(en: 'Start', zhTW: '開始摘要')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    await _runManualSummaryForMessages(selected);
  }

  Future<void> _runManualSummaryForMessages(List<Message> messages) async {
    _refreshChatState(() => _manualSummaryRunning = true);
    _showChatNotice(
      L.pick(en: 'Creating summary…', zhTW: '正在整理摘要……', zhCN: '正在整理摘要……'),
    );
    final conv = await DatabaseHelper.getConversation(widget.conversationId);
    final characterId = conv?.characterId ?? _activeCharacterId;
    try {
      await ManualSummaryService.summarizeMessages(
        conversationId: widget.conversationId,
        characterId: characterId,
        messages: messages,
      );
      if (!mounted) return;
      _refreshChatState(() {
        _manualSummarySelecting = false;
        _manualSummarySelectedIds.clear();
      });
      _showChatNotice(
        L.pick(
          en: 'Manual summary completed.',
          zhTW: '手動摘要已完成。',
          zhCN: '手动摘要已完成。',
        ),
      );
    } on ManualSummaryPolicyFailure catch (e) {
      if (!mounted) return;
      _showManualSummaryFailureSnack(
        excerpt: e.excerpt,
        characterId: characterId,
      );
    } catch (e) {
      await AppErrorLogService.record(
        error: e,
        trigger: 'functional_summary_model_request',
        source: 'functional_model',
      );
      if (!mounted) return;
      _showChatNotice(
        '${L.pick(en: 'Summary failed', zhTW: '摘要失敗', zhCN: '摘要失败')}：$e',
        tone: ThemedNoticeTone.error,
      );
    } finally {
      if (mounted) _refreshChatState(() => _manualSummaryRunning = false);
    }
  }

  void _showManualSummaryFailureSnack({
    required String excerpt,
    required String characterId,
  }) {
    _showChatNotice(
      L.pick(
        en: 'Summary failed. Please edit it manually.',
        zhTW: '摘要失敗，請手動摘要。',
      ),
      tone: ThemedNoticeTone.error,
      actionLabel: L.pick(en: 'Edit', zhTW: '編輯'),
      onAction: () => _openManualSummaryCleanPage(
        excerpt: excerpt,
        characterId: characterId,
      ),
    );
  }

  Future<void> _openManualSummaryCleanPage({
    required String excerpt,
    required String characterId,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ManualSummaryCleanScreen(
          conversationId: widget.conversationId,
          characterId: characterId,
          title: _conversationTitle.isNotEmpty
              ? _conversationTitle
              : _characterName,
          initialExcerpt: excerpt,
        ),
      ),
    );
  }

  /// 編輯消息
  Future<void> _deleteMessagesFrom(
    int index, {
    required bool includeIndex,
  }) async {
    _invalidateGenerationState();
    final start = includeIndex ? index : index + 1;
    if (start < 0 || start >= _messages.length) return;

    final toDelete = _messages.sublist(start);
    final deletedIds = toDelete.map((m) => m.id).whereType<int>().toList();
    await DatabaseHelper.deleteChatDiagnosticsForMessages(deletedIds);
    _chatDiagnostics.removeWhere(
      (event) =>
          deletedIds.contains(event.sourceMessageId) ||
          deletedIds.contains(event.anchorMessageId),
    );
    // Revert attached profile updates newest-first so sequential updates to the
    // same field unwind cleanly back to the pre-turn state.
    for (final m in toDelete.reversed) {
      if (m.id != null) {
        await CharacterProfileAutoEditService.revertRevisionsForMessage(m.id!);
        _characterProfileRevisionsByMessageId.remove(m.id);
      }
    }
    for (final m in toDelete) {
      if (m.id != null) {
        final key = 'msg_${m.id}';
        _scratchDataMap.remove(key);
        _transferDataMap.remove(key);
        await DatabaseHelper.deleteMessageById(m.id!, reason: 'history_edit');
      } else {
        await DatabaseHelper.deleteMessageByFingerprint(
          m,
          reason: 'history_edit',
        );
      }
    }
    _cacheHitIndices.clear();
    if (!mounted) return;
    _refreshChatState(() {
      _messages.removeRange(start, _messages.length);
    });
    unawaited(_refreshCharacterHeaderName());
  }

  /// 編輯發送窗之外的老消息 → 自動開分支對話：
  /// 複製該消息之前的全部前文到新對話，帶著編輯後的文本進新窗自動發送。
  /// 原對話一字不動。
  void _editAsBranch(int dbMessageId) {
    Message? msg;
    for (final m in _olderMessages) {
      if (m.id == dbMessageId) {
        msg = m;
        break;
      }
    }
    if (msg == null) return;
    final branchMessage = msg;
    final branchFromId = branchMessage.id!;
    showHoltDialog(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[
          MarriageService.stripHiddenCertMetadata(branchMessage.text),
        ],
        builder: (ctx, controllers) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          ),
          title: Text(
            L.pick(en: 'Edit & branch', zhTW: '編輯並開分支'),
            style: YanciTheme.headingMedium,
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.45,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: controllers.single,
                    maxLines: null,
                    minLines: 2,
                    autofocus: true,
                    style: YanciTheme.bodyText.copyWith(fontSize: 14),
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          YanciTheme.radiusSm,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    L.pick(
                      en: 'A new branch conversation will start from here. The original stays untouched.',
                      zhTW: '將以這裡為起點開一個新的分支對話，原對話原封不動。',
                    ),
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 12,
                      color: YanciTheme.textSecondary.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                L.get('chat_cancel'),
                style: TextStyle(color: YanciTheme.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () async {
                final newText = controllers.single.text.trim();
                Navigator.pop(ctx);
                // 只有圖片、沒有字的訊息也能開分支。
                final images = branchMessage.imagePaths
                    .where((p) => p.trim().isNotEmpty && p != 'generating')
                    .toList(growable: false);
                if (newText.isEmpty && images.isEmpty) return;
                final branchId = await DatabaseHelper.branchConversation(
                  sourceConversationId: widget.conversationId,
                  beforeMessageId: branchFromId,
                  title:
                      '⑂ ${_conversationTitle.isNotEmpty ? _conversationTitle : _characterName}',
                );
                if (!mounted) return;
                await Navigator.push(
                  context,
                  PreparedPageRoute(
                    builder: (_) => ChatScreen(
                      conversationId: branchId,
                      initialAutoSendText: newText,
                      initialAutoSendImagePaths: images,
                      initialAutoSendQuote: branchMessage.quote,
                    ),
                  ),
                );
                // 回到原窗：緩存會話歸屬還原（分支窗接管過 CacheSession）
                if (mounted) {
                  CacheSession.bind(_requiredSessionIdentity);
                }
              },
              child: Text(
                L.pick(en: 'Branch', zhTW: '開分支'),
                style: TextStyle(color: YanciTheme.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _editMessage(int index) {
    final msg = _messages[index];
    final initialImages = msg.imagePaths
        .where((p) => p.trim().isNotEmpty && p != 'generating')
        .toList(growable: false);
    final editableImages = List<String>.from(initialImages);
    bool imagesChanged() {
      if (editableImages.length != initialImages.length) return true;
      for (var i = 0; i < editableImages.length; i++) {
        if (editableImages[i] != initialImages[i]) return true;
      }
      return false;
    }

    showHoltDialog(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[
          MarriageService.stripHiddenCertMetadata(msg.text),
        ],
        builder: (ctx, controllers) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
            ),
            title: Text(L.get('chat_edit'), style: YanciTheme.headingMedium),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.52,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (editableImages.isNotEmpty) ...[
                      Text(
                        L.pick(
                          en: 'Attached images (tap × to remove)',
                          zhTW: '已附帶圖片（點 × 可刪除）',
                          zhCN: '已附带图片（点 × 可删除）',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 12,
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < editableImages.length; i++)
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: File(editableImages[i]).existsSync()
                                      ? Image.file(
                                          File(editableImages[i]),
                                          width: 64,
                                          height: 64,
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          width: 64,
                                          height: 64,
                                          color: YanciTheme.textSecondary
                                              .withValues(alpha: 0.14),
                                          alignment: Alignment.center,
                                          child: Icon(
                                            Icons.image_outlined,
                                            size: 24,
                                            color: YanciTheme.textSecondary,
                                          ),
                                        ),
                                ),
                                Positioned(
                                  top: -6,
                                  right: -6,
                                  child: GestureDetector(
                                    key: ValueKey('edit-remove-image-$i'),
                                    onTap: () => setDialogState(
                                      () => editableImages.removeAt(i),
                                    ),
                                    child: Container(
                                      width: 22,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.72,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: controllers.single,
                      maxLines: null,
                      minLines: 2,
                      autofocus: true,
                      style: YanciTheme.bodyText.copyWith(fontSize: 14),
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            YanciTheme.radiusSm,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  L.get('chat_cancel'),
                  style: TextStyle(color: YanciTheme.textSecondary),
                ),
              ),
              // 保存只更新這一條；後續消息必須保留，避免無提示資料損失。
              TextButton(
                onPressed: () async {
                  final newText = controllers.single.text.trim();
                  final nextImages = List<String>.from(editableImages);
                  final hasImageChange = imagesChanged();
                  Navigator.pop(ctx);
                  if ((newText.isEmpty && nextImages.isEmpty) ||
                      msg.id == null ||
                      (newText == msg.text && !hasImageChange)) {
                    return;
                  }
                  await DatabaseHelper.updateMessageText(
                    msg.id!,
                    newText,
                    imagePaths: hasImageChange ? nextImages : null,
                  );
                  if (msg.isUser) {
                    await _dropIncompleteAnchorsForSource(msg.id!);
                    await _clearChatDiagnosticForSource(msg.id!);
                  }
                  final reloaded = await DatabaseHelper.getMessageById(msg.id!);
                  if (!mounted) return;
                  _refreshChatState(() {
                    final currentIndex = _messages.indexWhere(
                      (message) => message.id == msg.id,
                    );
                    if (currentIndex < 0) return;
                    _messages[currentIndex] =
                        reloaded ??
                        Message(
                          id: msg.id,
                          conversationId: msg.conversationId,
                          characterId: msg.characterId,
                          userPersonaId: msg.userPersonaId,
                          userPersonaSnapshot: msg.userPersonaSnapshot,
                          text: newText,
                          isUser: msg.isUser,
                          imagePath: nextImages.isEmpty
                              ? null
                              : nextImages.first,
                          imagePaths: nextImages,
                          imageDescriptions: nextImages.isEmpty
                              ? const <String>[]
                              : msg.imageDescriptions,
                          imageDescriptionLocked: nextImages.isEmpty
                              ? false
                              : msg.imageDescriptionLocked,
                          splitMode: msg.splitMode,
                          cacheHit: msg.cacheHit,
                          replyProvider: msg.replyProvider,
                          replyModel: msg.replyModel,
                          status: msg.status,
                          revision: msg.revision + 1,
                          memoryLog: msg.memoryLog,
                          webSearchTrace: msg.webSearchTrace,
                          quote: msg.quote,
                          stamps: msg.stamps,
                          createdAt: msg.createdAt,
                        );
                  });
                },
                child: Text(
                  L.get('chat_save'),
                  style: TextStyle(color: YanciTheme.accent),
                ),
              ),
              // 重新發送（刪後續 + 重新送 AI）
              TextButton(
                onPressed: () async {
                  final newText = controllers.single.text.trim();
                  final nextImages = List<String>.from(editableImages);
                  final hasImageChange = imagesChanged();
                  Navigator.pop(ctx);
                  if (newText.isEmpty && nextImages.isEmpty) return;

                  final downstreamCount = _messages.length - index - 1;
                  if (downstreamCount > 0) {
                    if (!mounted) return;
                    final action = await showHoltDialog<String>(
                      context: context,
                      builder: (confirmContext) => AlertDialog(
                        title: Text(
                          L.pick(
                            en: 'Resend from here?',
                            zhTW: '從這裡重新發送？',
                            zhCN: '从这里重新发送？',
                          ),
                        ),
                        content: Text(
                          L.pick(
                            en: 'Resending will remove $downstreamCount later message(s). You can create a branch instead and keep the original conversation untouched.',
                            zhTW:
                                '重新發送會移除後面的 $downstreamCount 條消息。也可以改開分支，完整保留原對話。',
                            zhCN:
                                '重新发送会移除后面的 $downstreamCount 条消息。也可以改开分支，完整保留原对话。',
                          ),
                        ),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.pop(confirmContext),
                            child: Text(L.get('chat_cancel')),
                          ),
                          if (msg.id != null)
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(confirmContext, 'branch'),
                              child: Text(
                                L.pick(
                                  en: 'Create branch',
                                  zhTW: '改開分支',
                                  zhCN: '改开分支',
                                ),
                              ),
                            ),
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(confirmContext, 'resend'),
                            child: Text(
                              L.get('chat_resend'),
                              style: const TextStyle(color: Colors.redAccent),
                            ),
                          ),
                        ],
                      ),
                    );
                    if (action == null || !mounted) return;
                    if (action == 'branch' && msg.id != null) {
                      final branchId = await DatabaseHelper.branchConversation(
                        sourceConversationId: widget.conversationId,
                        beforeMessageId: msg.id!,
                        title:
                            '⑂ ${_conversationTitle.isNotEmpty ? _conversationTitle : _characterName}',
                      );
                      if (!mounted) return;
                      await Navigator.push(
                        context,
                        PreparedPageRoute(
                          builder: (_) => ChatScreen(
                            conversationId: branchId,
                            initialAutoSendText: newText,
                            initialAutoSendImagePaths: nextImages,
                            initialAutoSendQuote: msg.quote,
                          ),
                        ),
                      );
                      if (mounted) CacheSession.bind(_requiredSessionIdentity);
                      return;
                    }
                  }

                  // A user edit/resend keeps the same turn identity. Its prompt
                  // and reply are archived together, even when the text changed.
                  if (msg.isUser && msg.id != null) {
                    await _resendEditedUserMessage(
                      index,
                      newText,
                      imagePaths: hasImageChange ? nextImages : null,
                    );
                    return;
                  }

                  await _deleteMessagesFrom(index, includeIndex: true);
                  if (!mounted) return;
                  _onSendMessage(newText);
                },
                child: Text(
                  L.get('chat_resend'),
                  style: TextStyle(color: YanciTheme.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 通話從文字窗口目前的有效錨點接續，不能重新切成「最近 N 則」。
  /// 兩種 mode 的 system 不同，但 messages 必須維持同一條 append-only
  /// 歷史，OpenRouter 才能保留 text/call 兩份 prefix cache。
  Future<List<Map<String, String>>> _callInitialHistory() async {
    final imageMessages = _messages
        .where((message) => message.imagePaths.isNotEmpty)
        .toList(growable: false);
    await ImageDescriptionService.awaitPendingForConversation(imageMessages);
    final refreshed = <int, Message>{};
    await Future.wait(
      imageMessages.map((message) async {
        final id = message.id;
        if (id == null) return;
        final current = await DatabaseHelper.getMessageById(id);
        if (current != null) refreshed[id] = current;
      }),
    );
    final nonEmpty = _messages
        .map(
          (message) =>
              message.id == null ? message : refreshed[message.id] ?? message,
        )
        .where(
          (message) =>
              (message.text.trim().isNotEmpty ||
                  message.imagePaths.isNotEmpty) &&
              !message.isWindowContinueMarker,
        )
        .toList(growable: false);
    if (nonEmpty.isEmpty) return <Map<String, String>>[];

    var start = _contextKeepFrom.clamp(0, nonEmpty.length - 1);
    while (start < nonEmpty.length - 1 && !nonEmpty[start].isUser) {
      start++;
    }
    return nonEmpty
        .skip(start)
        .map((message) => message.toPromptHistoryEntry())
        .toList(growable: false);
  }

  /// 打開通話界面（outgoing = 用戶主動；incoming = 模型 `<call>` 發起）
  Future<CallPromptParts?> _prepareCallPromptParts() async {
    try {
      final charId = _activeCharacterId;
      final sessionIdentity = _requiredSessionIdentity;
      final systemPrompt = _userPersona?.promptContent ?? '';
      final userProfile = await _buildUserProfilePrompt();
      final selfNotesEnabled =
          sessionIdentity.contextMode == ContextMode.daily &&
          await MemorySettings.getSelfNotesEnabled();
      // 必須和文字聊天 `_sendMessageLocked` 的靜態前綴逐字一致，通話才能
      // 吃到文字聊天已建的緩存：自我註記用同一個格式化函式與注入上限。
      final selfNotes = selfNotesEnabled
          ? await DatabaseHelper.getSelfNotesForPrompt(
              charId,
              limit: await MemorySettings.getSelfNotesInjectionLimit(),
            )
          : '';
      final userNickname = _userPersonaName;
      final toolFeatures = await ToolFeatureSettings.loadForContext(
        sessionIdentity.contextMode,
      );
      final memoryWriteEnabled =
          toolFeatures.memoryEnabled &&
          await MemorySettings.getMemoryWriteEnabled();
      final providerName = await ApiSettings.getApiProviderName();
      final charData = await DatabaseHelper.getCharacter(charId);
      final pinnedProfile = await _resolveOrPinCharacterProfileSnapshot(
        conversationId: widget.conversationId,
        charData: charData,
        mode: sessionIdentity.contextMode,
      );
      final isSpiderWebEnabled =
          toolFeatures.memoryEnabled &&
          sessionIdentity.contextMode == ContextMode.daily &&
          (charData?['is_spider_web_enabled'] as int? ?? 0) == 1;
      final staticWindowSummary = await _buildStaticWindowSummaryPrompt(charId);
      final freeDiaryEnabled = await MemorySettings.getFreeDiaryEnabled();
      // 聯網搜尋說明也要跟文字聊天一致（否則靜態前綴不同、緩存不共用）；
      // 通話中不執行搜尋，由通話規則另行說明。
      final bundle = await _buildCommonStaticParts(
        characterId: charId,
        continuityId: sessionIdentity.continuityId,
        systemPrompt: systemPrompt,
        charDesc: pinnedProfile.profileText,
        characterName: pinnedProfile.name,
        characterRemark: charData?['remark'] as String? ?? '',
        userProfile: userProfile,
        selfNotes: selfNotes,
        userNickname: userNickname,
        isSpiderWebEnabled: isSpiderWebEnabled,
        memoryWriteEnabled: memoryWriteEnabled,
        emotionEnabled: toolFeatures.emotionEnabled,
        bioclockEnabled: toolFeatures.bioclockEnabled,
        imagegenEnabled: toolFeatures.imageGenerationEnabled,
        webSearchEnabled: toolFeatures.webSearchEnabled,
        whisperModelOverrideEnabled:
            (charData?['whisper_model_override'] as int? ?? 1) == 1,
        autoProfileEditEnabled: pinnedProfile.autoEditEnabled,
        providerName: providerName,
        staticWindowSummary: staticWindowSummary,
        contextMode: sessionIdentity.contextMode,
        toolFeatures: toolFeatures,
        freeDiaryEnabled: freeDiaryEnabled,
      );
      return CallPromptParts(
        staticPart: bundle.staticPart,
        profilePart: bundle.profilePart,
        windowPart: bundle.windowPart,
      );
    } catch (error) {
      debugPrint('通話靜態前綴構建失敗，退回舊前綴: $error');
      return null;
    }
  }

  Future<void> _openCall({
    bool incoming = false,
    String openingLine = '',
  }) async {
    if (!_isChatReady || _sessionIdentity?.contextMode != ContextMode.daily) {
      return;
    }
    if (_openingCall) return;
    _openingCall = true;
    // 通話與聊天共用同一份靜態前綴（_buildCommonStaticParts 同款）——
    // 前綴一致 = 同一個緩存 namespace，接通第一輪就命中聊天已建的緩存。
    // 各快照字段（習慣/自我註記/表情包/背包）走 ??= 初始化，
    // 與聊天窗口天然同一份，不會分叉。準備改在轉場後並行，
    // 第一輪模型請求仍會等它完成；構建失敗才退回 CallScreen 舊拼法。
    final promptPartsFuture = _prepareCallPromptParts();
    final initialHistoryFuture = _callInitialHistory();
    final characterName = _characterDisplayName.isEmpty
        ? L.pick(en: 'Character', zhTW: '角色')
        : _characterDisplayName;
    try {
      var startConnected = false;
      if (incoming && await IosCallKitService.isEnabled()) {
        final outcome = await IosCallKitService.presentIncomingCall(
          callerName: characterName,
        );
        if (!mounted) return;
        if (outcome == IosCallKitOutcome.declined) {
          await _handleCallResult(
            const CallResult('declined', Duration.zero),
            incoming: true,
          );
          return;
        }
        if (outcome == IosCallKitOutcome.answered) {
          startConnected = true;
        }
        if (outcome == IosCallKitOutcome.failed &&
            IosCallKitService.lastError != null) {
          _showChatNotice(
            L.pick(
              en: 'System CallKit unavailable (${IosCallKitService.lastError}), using in-app call',
              zhTW: '系統原生來電無法彈出（${IosCallKitService.lastError}），已改用 App 內來電',
              zhCN: '系统原生来电无法弹出（${IosCallKitService.lastError}），已改用 App 内来电',
            ),
          );
        }
      }
      if (!mounted) return;
      final result = await Navigator.push<CallResult>(
        context,
        PreparedPageRoute<CallResult>(
          builder: (_) => CallScreen(
            characterName: characterName,
            conversationId: widget.conversationId,
            incoming: incoming,
            startConnected: startConnected,
            openingLine: openingLine,
            cacheStaticSnapshot: _cacheWindowSummaryStaticSnapshot,
            promptPartsFuture: promptPartsFuture,
            initialHistoryFuture: initialHistoryFuture,
          ),
        ),
      );
      if (!mounted) return;
      await _loadMessages();
      await _backfillAfterMessages();
      if (result != null) await _handleCallResult(result, incoming: incoming);
    } finally {
      _openingCall = false;
    }
  }

  /// 模型來電：延遲 2.5s 響鈴
  void _scheduleIncomingCall(String openingLine) {
    if (_sessionIdentity?.contextMode != ContextMode.daily) return;
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (!mounted || _sessionIdentity?.contextMode != ContextMode.daily) {
        return;
      }
      _openCall(incoming: true, openingLine: openingLine);
    });
  }

  /// 通話結果 → 隱藏事件注入（模型可見、氣泡不顯示）
  /// 拒接 → 立刻觸發她的反應；正常掛斷/未接/信號中斷 → 靜默入庫，下次她自然知道
  Future<void> _handleCallResult(
    CallResult result, {
    required bool incoming,
  }) async {
    String? eventText;
    switch (result.event) {
      case 'declined':
        // 方向分開：她打來你拒 = declined（她讀到「對方掛了你的電話」）；
        // 你打去她拒 = declined_by_you（她讀到「你拒接了對方的電話」）——
        // 混用一個標記時她自己拒的那條語義是反的
        // declined_by_you 語義隨事件動態帶上（偶發，不進靜態工具區）
        eventText = incoming
            ? '[call_event:declined]'
            : '[call_event:declined_by_you]'
                  '（系統說明：你剛拒接了對方打來的電話，對方看得到你拒接了；'
                  '想的話可以用文字補一句為什麼沒接。這段說明對方看不到）';
        break;
      case 'missed':
        eventText = '[call_event:missed]';
        break;
      case 'ended':
        final m = result.duration.inMinutes.toString().padLeft(2, '0');
        final s = (result.duration.inSeconds % 60).toString().padLeft(2, '0');
        // 沒說上話就掛 = 也算掛她電話
        if (incoming && !result.anyExchange) {
          eventText = '[call_event:declined]';
        } else {
          eventText = '[call_event:ended $m:$s]';
        }
        break;
      case 'signal_lost':
        final m = result.duration.inMinutes.toString().padLeft(2, '0');
        final s = (result.duration.inSeconds % 60).toString().padLeft(2, '0');
        eventText = '[call_event:signal_lost $m:$s]';
        break;
    }
    if (eventText == null) return;

    if (eventText.startsWith('[call_event:declined')) {
      // 拒接（不論哪邊拒的）→ 她立刻有反應：
      // 你拒她 = 她對被掛反應；她拒你 = 她補一句文字說明為什麼沒接
      await _onSendMessage(eventText);
    } else {
      // 靜默入庫：進歷史（她下次說話時知道），不觸發回覆
      final msg = Message(
        conversationId: widget.conversationId,
        characterId: _activeCharacterId,
        text: eventText,
        isUser: true,
      );
      final id = await DatabaseHelper.insertMessage(msg);
      if (mounted) {
        _refreshChatState(() {
          _messages.add(
            Message(
              id: id,
              conversationId: msg.conversationId,
              characterId: msg.characterId,
              text: msg.text,
              isUser: true,
              createdAt: msg.createdAt,
            ),
          );
        });
      }
    }
  }

  Future<void> _captureLongScreenshot() async {
    if (_isCapturingLongScreenshot) return;
    if (_isGenerating) {
      _showLongScreenshotSnack(
        L.pick(
          en: 'Wait for this reply to finish before taking a screenshot.',
          zhTW: '等這段回覆完成後再截圖。',
        ),
      );
      return;
    }

    _refreshChatState(() => _isCapturingLongScreenshot = true);
    try {
      // 直接讀取整個窗口，範圍選擇不受目前 UI 是否已載入更早消息限制。
      final allMessages = await DatabaseHelper.getMessages(
        widget.conversationId,
      );
      if (!mounted) return;
      final visibleMessages = allMessages
          .where(
            (message) =>
                !message.isRpChapterContinuation &&
                !message.isWindowContinueMarker &&
                !message.isStampEvent &&
                !_isStampOnlyReply(message) &&
                !_ChatScreenState._callActionRe.hasMatch(message.text.trim()),
          )
          .toList(growable: false);
      if (visibleMessages.isEmpty) {
        _showLongScreenshotSnack(
          L.pick(en: 'There is no chat to capture yet.', zhTW: '目前沒有可截取的對話。'),
        );
        return;
      }

      final options = await showLongScreenshotOptionsSheet(
        context: context,
        messages: visibleMessages
            .map(
              (message) => LongScreenshotMessageOption(
                speaker: message.isUser
                    ? L.pick(en: 'You', zhTW: '你')
                    : (_characterName.isEmpty
                          ? L.pick(en: 'Character', zhTW: '角色')
                          : _characterName),
                preview: _longScreenshotPreview(message),
                time: _longScreenshotOptionTime(message.createdAt),
              ),
            )
            .toList(growable: false),
        maxSelectionCount: 20,
      );
      if (!mounted || options == null) return;

      final captureMessages = visibleMessages.sublist(
        options.startIndex,
        options.endIndex + 1,
      );
      await _loadLongScreenshotCardData(captureMessages);
      await _precacheLongScreenshotImages(captureMessages);
      if (!mounted) return;
      final items = _buildLongScreenshotItems(
        captureMessages,
        expandThinking: options.expandThinking,
        includeMemory: options.includeMemory,
        includeEmotion: options.includeEmotion,
      );
      final result = await ChatLongScreenshotService.captureAndSave(
        context: context,
        items: items,
        backgroundGradient: YanciTheme.backgroundGradient,
      );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      _showNonBlockingModelHint(
        L.pick(
          en:
              '${options.messageCount} messages saved to Gallery.'
              '${result.downscaled ? ' The selection was very long and was reduced; choose a shorter range to keep native sharpness.' : ''}',
          zhTW:
              '已將 ${options.messageCount} 條消息保存到相簿。'
              '${result.downscaled ? '所選內容過長，圖片已縮小；縮短範圍可保持原生清晰度。' : ''}',
        ),
        actionLabel: L.pick(en: 'Share', zhTW: '分享'),
        onAction: () => unawaited(_shareLongScreenshot(result.bytes)),
      );
    } catch (error) {
      if (!mounted) return;
      _showLongScreenshotSnack(
        L.pick(en: 'Long screenshot failed: $error', zhTW: '長截圖失敗：$error'),
        isError: true,
      );
    } finally {
      if (mounted) _refreshChatState(() => _isCapturingLongScreenshot = false);
    }
  }

  String _longScreenshotOptionTime(DateTime time) {
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$month/$day $hour:$minute';
  }

  String _longScreenshotPreview(Message message) {
    final call = _ChatScreenState._callDividerRe.firstMatch(
      message.text.trim(),
    );
    if (call != null) {
      return switch (call.group(1)) {
        'ended' => L.pick(en: 'Call ended', zhTW: '通話已結束'),
        'signal_lost' => L.pick(en: 'Call dropped', zhTW: '通話中斷'),
        'declined' => L.pick(en: 'Call declined', zhTW: '已拒絕來電'),
        'declined_by_you' => L.pick(en: 'Declined by them', zhTW: '對方已拒絕'),
        _ => L.pick(en: 'Missed call', zhTW: '未接來電'),
      };
    }

    var preview =
        collapseRepeatedThinking(
              MarriageService.stripHiddenCertMetadata(message.text),
            )
            .replaceAll(
              RegExp(r'<think(?:ing)?>([\s\S]*?)</think(?:ing)?>'),
              '',
            )
            .replaceAll(RegExp(r'\[[^\]\n]+:[^\]\n]*\]'), '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    if (preview.isEmpty && message.imagePath != null) {
      preview = L.pick(en: 'Image', zhTW: '圖片');
    }
    if (preview.isEmpty) preview = L.pick(en: 'Message', zhTW: '消息');
    final runes = preview.runes.toList(growable: false);
    return runes.length <= 48
        ? preview
        : '${String.fromCharCodes(runes.take(48))}…';
  }

  Future<void> _loadLongScreenshotCardData(List<Message> messages) async {
    for (final message in messages) {
      final id = message.id;
      if (id == null) continue;
      final key = 'msg_$id';
      if (!_scratchDataMap.containsKey(key)) {
        final scratch = await ScratchService.getData(key);
        if (scratch != null) _scratchDataMap[key] = scratch;
      }
      if (!_transferDataMap.containsKey(key)) {
        final transfer = await TransferService.getData(key);
        if (transfer != null) _transferDataMap[key] = transfer;
      }
    }
  }

  Future<void> _precacheLongScreenshotImages(List<Message> messages) async {
    final paths = <String>{
      if (_showChatAvatar && _userAvatarPath != null) _userAvatarPath!,
      if (_showChatAvatar && _charAvatarPath != null) _charAvatarPath!,
      for (final message in messages)
        if (message.imagePath != null && message.imagePath != 'generating')
          message.imagePath!,
    }.where((path) => File(path).existsSync()).toList(growable: false);

    // Small batches avoid decoding every photo at once on memory-constrained
    // phones while still keeping the capture wait short.
    for (var i = 0; i < paths.length; i += 3) {
      final end = (i + 3).clamp(0, paths.length);
      await Future.wait<void>(
        paths.sublist(i, end).map((path) async {
          try {
            await precacheImage(
              FileImage(File(path)),
              context,
            ).timeout(const Duration(seconds: 3));
          } catch (_) {
            // ChatBubble already renders a broken-image fallback.
          }
        }),
      );
      if (!mounted) return;
    }
  }

  List<Widget> _buildLongScreenshotItems(
    List<Message> messages, {
    required bool expandThinking,
    required bool includeMemory,
    required bool includeEmotion,
  }) {
    final charReplyAfter = List<bool>.filled(messages.length, false);
    var seenCharReply = false;
    for (var i = messages.length - 1; i >= 0; i--) {
      charReplyAfter[i] = seenCharReply;
      if (!messages[i].isUser && messages[i].text.trim().isNotEmpty) {
        seenCharReply = true;
      }
    }

    final items = <Widget>[];
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      final callMatch = _ChatScreenState._callDividerRe.firstMatch(
        message.text.trim(),
      );
      if (callMatch != null) {
        final kind = callMatch.group(1)!;
        final duration = callMatch.group(2);
        final (label, icon) = switch (kind) {
          'ended' => (
            L.pick(en: 'Call ended', zhTW: '通話已結束'),
            Icons.call_end_rounded,
          ),
          'signal_lost' => (
            L.pick(en: 'Call dropped', zhTW: '通話中斷'),
            Icons.signal_cellular_connected_no_internet_0_bar_rounded,
          ),
          'declined' => (
            L.pick(en: 'Call declined', zhTW: '已拒絕來電'),
            Icons.phone_disabled_rounded,
          ),
          'declined_by_you' => (
            L.pick(en: 'Declined by them', zhTW: '對方已拒絕'),
            Icons.phone_disabled_rounded,
          ),
          _ => (
            L.pick(en: 'Missed call', zhTW: '未接來電'),
            Icons.phone_missed_rounded,
          ),
        };
        items.add(
          _buildLongScreenshotCallDivider(
            duration == null ? label : '$label · $duration',
            icon,
          ),
        );
        continue;
      }

      final splitParts =
          _splitReplyActive && !message.isUser && message.splitMode
          ? splitReplyParagraphs(MessageStamp.strip(message.text))
          : const <String>[];
      if (splitParts.length > 1) {
        final parts = splitParts;
        for (var partIndex = 0; partIndex < parts.length; partIndex++) {
          final isLastPart = partIndex == parts.length - 1;
          items.add(
            _buildLongScreenshotBubble(
              message: message,
              text: parts[partIndex].trim(),
              timestamp: isLastPart ? message.createdAt : null,
              stamps: _stampsForPart(
                message,
                part: partIndex,
                partCount: parts.length,
              ),
              imagePath: partIndex == 0 ? message.imagePath : null,
              imagePaths: partIndex == 0
                  ? message.imagePaths
                  : const <String>[],
              messageKey: 'longshot_${message.id}_$partIndex',
              expandThinking: expandThinking,
              includeMemory: includeMemory,
              includeEmotion: includeEmotion,
              includeMetadataLog: isLastPart,
            ),
          );
        }
        continue;
      }

      final sentGiftMatch = message.isUser
          ? _ChatScreenState._giftTagRe.firstMatch(message.text)
          : null;
      final receivedGiftMatch = message.isUser
          ? null
          : _ChatScreenState._receivedGiftTagRe.firstMatch(message.text);
      final giftMatch = sentGiftMatch ?? receivedGiftMatch;
      if (message.quote case final quote?) items.add(_buildSentQuote(quote));
      items.add(
        _buildLongScreenshotBubble(
          message: message,
          text: message.text,
          timestamp: message.createdAt,
          stamps: message.stamps,
          imagePath: message.imagePath,
          imagePaths: message.imagePaths,
          messageKey: 'longshot_${message.id}',
          giftName: giftMatch?.group(1)?.trim(),
          giftAccepted:
              receivedGiftMatch != null ||
              (sentGiftMatch != null && charReplyAfter[i]),
          giftReceivedFromCharacter: receivedGiftMatch != null,
          includeCards: true,
          expandThinking: expandThinking,
          includeMemory: includeMemory,
          includeEmotion: includeEmotion,
        ),
      );
    }
    return items;
  }

  Widget _buildLongScreenshotBubble({
    required Message message,
    required String text,
    required DateTime? timestamp,
    required List<MessageStamp> stamps,
    required String? imagePath,
    List<String> imagePaths = const <String>[],
    required String messageKey,
    String? giftName,
    bool giftAccepted = false,
    bool giftReceivedFromCharacter = false,
    bool includeCards = false,
    bool includeMetadataLog = true,
    required bool expandThinking,
    required bool includeMemory,
    required bool includeEmotion,
  }) {
    final hasMarriageCert =
        (message.isUser &&
            _ChatScreenState._marriageCertTagRe.hasMatch(message.text)) ||
        (!message.isUser &&
            message.text.contains(_ChatScreenState._marriageCertCharTag));
    final persistedMessageKey = 'msg_${message.id}';
    return ChatBubble(
      key: ValueKey<String>(messageKey),
      text: text,
      isUser: message.isUser,
      timestamp: timestamp,
      stamps: stamps,
      imagePath: imagePath,
      imagePaths: imagePaths,
      messageId: persistedMessageKey,
      conversationId: widget.conversationId,
      conversationTitle: _characterName,
      characterId: _activeCharacterId,
      showAvatar: _showChatAvatar,
      avatarPath: message.isUser ? _userAvatarPath : _charAvatarPath,
      showToolbar: false,
      cacheHit: false,
      incomplete: message.isIncomplete,
      captureMode: true,
      // Long screenshots currently render the selected theme gradient, not the
      // custom chat image. Keep their bubbles on the same theme palette instead
      // of leaking image-adaptive colors into an image with no such background.
      forceThemeBubbleColors: true,
      thinkingExpandedOverride:
          expandThinking || includeMemory || includeEmotion,
      includeThinkingDetails: expandThinking,
      includeMemoryDetails: includeMemory,
      includeEmotionDetails: includeEmotion,
      memoryLog: includeMetadataLog ? message.memoryLog : '',
      webSearchTrace: includeMetadataLog ? message.webSearchTrace : null,
      scratchData: includeCards ? _scratchDataMap[persistedMessageKey] : null,
      transferData: includeCards ? _transferDataMap[persistedMessageKey] : null,
      giftName: giftName,
      giftAccepted: giftAccepted,
      giftReceivedFromCharacter: giftReceivedFromCharacter,
      marriageCert: includeCards && hasMarriageCert
          ? MarriageCertDisplay(
              userName: _userNameCache,
              charName: _characterName,
              signed: _isMarried,
              date: _marriageDate,
            )
          : null,
    );
  }

  Widget _buildLongScreenshotCallDivider(String label, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 0.6,
              color: YanciTheme.accent.withValues(alpha: 0.22),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 12,
                  color: YanciTheme.accent.withValues(alpha: 0.55),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: YanciTheme.accent.withValues(alpha: 0.65),
                    fontFamily: YanciTheme.fontFamily,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              height: 0.6,
              color: YanciTheme.accent.withValues(alpha: 0.22),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _shareLongScreenshot(Uint8List bytes) async {
    try {
      final size = MediaQuery.sizeOf(context);
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[
            XFile.fromData(
              bytes,
              mimeType: 'image/png',
              name: 'holt_longshot.png',
            ),
          ],
          title: L.pick(en: 'Holt long screenshot', zhTW: 'Holt 長截圖'),
          sharePositionOrigin: Rect.fromLTWH(
            size.width / 2,
            size.height / 2,
            1,
            1,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showLongScreenshotSnack(
        L.pick(en: 'Share failed: $error', zhTW: '分享失敗：$error'),
        isError: true,
      );
    }
  }

  void _showLongScreenshotSnack(String text, {bool isError = false}) {
    if (!mounted) return;
    _showChatNotice(
      text,
      duration: const Duration(seconds: 3),
      tone: isError ? ThemedNoticeTone.error : ThemedNoticeTone.neutral,
    );
  }

  void _showNonBlockingModelHint(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _showChatNotice(message, actionLabel: actionLabel, onAction: onAction);
  }

  void _showCostModeRecommendation(ModelCostModeRecommendation? mode) {
    _costModeRecommendationTimer?.cancel();
    if (!mounted) return;
    _refreshChatState(() {
      _costModeRecommendation = mode;
      _costModeGuideRevision++;
    });
    if (mode == null) return;

    _showNonBlockingModelHint(switch (mode) {
      ModelCostModeRecommendation.promptCache => L.pick(
        en: 'This model supports cache hits. Flip the small switch beside the character name to enable them.',
        zhTW: '此模型支援緩存命中，打開角色名右側的小開關就行。',
        zhCN: '此模型支持缓存命中，打开角色名右侧的小开关就行。',
      ),
      ModelCostModeRecommendation.contextLimit => L.pick(
        en: 'This model is better suited to a context send limit. Flip the small switch beside the character name to enable it.',
        zhTW: '此模型較適合上下文發送限制，打開角色名右側的小開關就行。',
        zhCN: '此模型较适合上下文发送限制，打开角色名右侧的小开关就行。',
      ),
    });
    _costModeRecommendationTimer = Timer(const Duration(minutes: 5), () {
      if (!mounted || _costModeRecommendation != mode) return;
      _refreshChatState(() => _costModeRecommendation = null);
    });
  }

  Future<void> _activateCostModeRecommendation() async {
    final mode = _costModeRecommendation;
    if (mode == null) return;
    HapticFeedback.selectionClick();
    switch (mode) {
      case ModelCostModeRecommendation.promptCache:
        await ModelCostPolicy.setPromptCachingEnabled(true);
        break;
      case ModelCostModeRecommendation.contextLimit:
        await ModelCostPolicy.setContextLimitEnabled(true);
        break;
    }
    final summaryAvailable = (await MemorySettings.getSummaryModel())
        .trim()
        .isNotEmpty;
    if (!mounted) return;
    _costModeRecommendationTimer?.cancel();
    _refreshChatState(() => _costModeRecommendation = null);
    _showChatNotice(switch (mode) {
      ModelCostModeRecommendation.promptCache =>
        summaryAvailable
            ? L.pick(
                en: 'Cache hits and its summary are now on.',
                zhTW: '已開啟緩存命中，並自動開啟專用摘要。',
                zhCN: '已开启缓存命中，并自动开启专用摘要。',
              )
            : L.pick(
                en: 'Cache hits are on. Summary stays off until a summary model is selected.',
                zhTW: '已開啟緩存命中；尚未選擇摘要模型，摘要維持關閉。',
                zhCN: '已开启缓存命中；尚未选择摘要模型，摘要维持关闭。',
              ),
      ModelCostModeRecommendation.contextLimit =>
        summaryAvailable
            ? L.pick(
                en: 'Context send limit and its summary are now on.',
                zhTW: '已開啟上下文發送限制，並自動開啟專用摘要。',
                zhCN: '已开启上下文发送限制，并自动开启专用摘要。',
              )
            : L.pick(
                en: 'Context send limit is on. Summary stays off until a summary model is selected.',
                zhTW: '已開啟上下文發送限制；尚未選擇摘要模型，摘要維持關閉。',
                zhCN: '已开启上下文发送限制；尚未选择摘要模型，摘要维持关闭。',
              ),
    }, duration: const Duration(seconds: 2));
  }

  /// 換到某個模型後，名字右邊冒出來的建議：點一下就開，開完自己收掉。
  Widget _buildCostModeRecommendationSwitch() {
    final mode = _costModeRecommendation;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.85, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: mode == null
          ? const SizedBox(key: ValueKey<String>('cost-mode-empty'))
          : _costModeSwitch(mode),
    );
  }

  Widget _costModeSwitch(ModelCostModeRecommendation mode) {
    final hint = switch (mode) {
      ModelCostModeRecommendation.promptCache => L.pick(
        en: 'Enable cache hits',
        zhTW: '開啟緩存命中',
        zhCN: '开启缓存命中',
      ),
      ModelCostModeRecommendation.contextLimit => L.pick(
        en: 'Enable context send limit',
        zhTW: '開啟上下文發送限制',
        zhCN: '开启上下文发送限制',
      ),
    };
    return Semantics(
      key: ValueKey<ModelCostModeRecommendation>(mode),
      button: true,
      label: hint,
      child: Tooltip(
        message: hint,
        child: SizedBox(
          width: 38,
          height: 28,
          // 整顆等比縮到 18 高，跟名字的字高差不多。
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: FittedBox(
              child: HoltSwitch(
                compact: true,
                value: false,
                activeColor: _inkAccent,
                inactiveTrackColor: _inkAccent.withValues(alpha: 0.22),
                onChanged: (value) {
                  if (value) unawaited(_activateCostModeRecommendation());
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _modelCostPolicyMessage(ModelCostPolicyNotice notice) {
    return switch (notice) {
      ModelCostPolicyNotice.inklingContextLimitRecommended => L.pick(
        en: 'Inkling does not use prompt cache. You can enable the context send limit instead.',
        zhTW: 'Inkling 不使用提示詞緩存，可以改為開啟上下文發送限制。',
        zhCN: 'Inkling 不使用提示词缓存，可以改为开启上下文发送限制。',
      ),
      ModelCostPolicyNotice.claudeCacheRecommended => L.pick(
        en: 'Enable cache hits to reduce Claude costs.',
        zhTW: '請開啟緩存命中以節省 Claude 費用。',
        zhCN: '请开启缓存命中以节省 Claude 费用。',
      ),
      ModelCostPolicyNotice.none => '',
    };
  }

  String _chatModelProviderLabel(String provider) => switch (provider) {
    'openrouter' => 'OpenRouter',
    'xai' => 'xAI',
    'bedrock' => 'AWS Bedrock',
    'vertex_ai' => 'Vertex AI',
    'gemini' => 'Gemini',
    'deepseek' => 'DeepSeek',
    'deepinfra' => 'DeepInfra',
    'qwen' => 'Qwen',
    'sakana' => 'Sakana AI',
    'zenmux' => 'ZenMux',
    'aihubmix' => 'AIHubMix',
    'thinking_machines' => 'Thinking Machines',
    'openai_compatible' => L.pick(
      en: 'Custom API',
      zhTW: '自訂中轉站',
      zhCN: '自定义中转站',
    ),
    'local_api' => L.pick(en: 'Local API', zhTW: '本地 API', zhCN: '本地 API'),
    'local' => L.pick(en: 'On-device', zhTW: '裝置本地', zhCN: '设备本地'),
    _ => provider,
  };

  Future<bool> _thinkingChangeWillInterruptCache({
    required bool nextValue,
    required String provider,
    required String model,
  }) async {
    if (!await MemorySettings.getEnablePromptCaching()) return false;
    if (TokenEstimator.cacheThresholdInfoForModel(
          provider: provider,
          model: model,
        ).kind ==
        CacheThresholdKind.unavailable) {
      return false;
    }
    final lastSent = await ApiSettings.getLastSentThinkingState(
      conversationId: widget.conversationId,
      provider: provider,
      model: model,
      cacheChannel: PromptCacheChannel.text,
    );
    return lastSent != null && lastSent != nextValue;
  }

  String _thinkingChangedNotice({
    required bool interruptsCache,
    required bool requestAlreadyRunning,
  }) {
    if (requestAlreadyRunning && interruptsCache) {
      return L.pick(
        en: 'Thinking will apply from the next reply and rebuild the current cache. This request is already running.',
        zhTW: 'Thinking 會從下一次回覆生效，並中斷目前緩存後重新建立；這次請求已經送出。',
        zhCN: 'Thinking 会从下一次回复生效，并中断当前缓存后重新建立；这次请求已经发出。',
      );
    }
    if (requestAlreadyRunning) {
      return L.pick(
        en: 'Thinking will apply from the next reply. The current request is already running.',
        zhTW: 'Thinking 會從下一次回覆生效；目前這次請求已經送出。',
        zhCN: 'Thinking 会从下一次回复生效；当前这次请求已经发出。',
      );
    }
    return L.pick(
      en: 'Changing Thinking will interrupt the current cache. The next reply will rebuild it.',
      zhTW: 'Thinking 模式已變更，下一次回覆將中斷目前緩存並重新建立。',
      zhCN: 'Thinking 模式已变更，下一次回复将中断当前缓存并重新建立。',
    );
  }

  Future<List<ChatModelPickerEntry>> _loadChatModelPickerEntries() async {
    final starred = await ApiSettings.getRankedStarredModelEntries();
    final uniqueProviders = starred.map((entry) => entry.provider).toSet();
    final configuredEntries = await Future.wait(
      uniqueProviders.map(
        (provider) async => MapEntry(
          provider,
          await ApiSettings.hasUsableProviderConfiguration(provider),
        ),
      ),
    );
    final providerConfigured = Map<String, bool>.fromEntries(configuredEntries);
    return List<ChatModelPickerEntry>.generate(starred.length, (index) {
      final favorite = starred[index];
      final modelId = favorite.modelId;
      final provider = favorite.provider;
      return ChatModelPickerEntry(
        id: modelId,
        label: _fullModelName(modelId),
        provider: provider,
        providerLabel: _chatModelProviderLabel(provider),
        isLocal:
            LocalModelService.isLocalModelId(modelId) ||
            ApiSettings.isLocalApiModelId(modelId),
        isProviderConfigured: providerConfigured[provider] ?? false,
      );
    }, growable: false);
  }

  Future<void> _setWindowReasoningEffort(
    String effort, {
    required String provider,
  }) async {
    final normalized = ReasoningEffort.normalize(effort);
    final enabled = (await _windowThinkingDisplay()).showsNativeReasoning;
    final contextLimitEnabled = await MemorySettings.getContextLimitEnabled();
    final interruptsCache = contextLimitEnabled
        ? false
        : await _thinkingChangeWillInterruptCache(
            nextValue: enabled,
            provider: provider,
            model: _currentModel,
          );
    // 強度跟模型快照同一套：記在角色身上（同時寫回全域）。
    await ApiSettings.setReasoningEffort(
      normalized,
      characterId: _activeCharacterId,
    );
    if (!mounted || contextLimitEnabled) return;
    final requestAlreadyRunning = _isGenerating;
    if (!interruptsCache && !requestAlreadyRunning) return;
    _showChatNotice(
      _thinkingChangedNotice(
        interruptsCache: interruptsCache,
        requestAlreadyRunning: requestAlreadyRunning,
      ),
      duration: const Duration(seconds: 2),
    );
  }

  Future<ThinkingDisplay> _windowThinkingDisplay() =>
      ApiSettings.getThinkingDisplay(
        characterId: _activeCharacterId,
        conversationId: widget.conversationId,
      );

  Future<String> _windowReasoningEffort() => ApiSettings.getReasoningEffort(
    characterId: _activeCharacterId,
    conversationId: widget.conversationId,
  );

  Future<void> _setWindowThinkingDisplay(
    ThinkingDisplay display, {
    required String provider,
  }) async {
    final previous = await _windowThinkingDisplay();
    if (previous == display) return;
    final contextLimitEnabled = await MemorySettings.getContextLimitEnabled();
    // 手寫的規則在可快取的 control 層：進出手寫一定重建；
    // 關↔模型只差請求參數，沿用原本「上次送出的狀態」判斷。
    final touchesHandwritten =
        previous == ThinkingDisplay.handwritten ||
        display == ThinkingDisplay.handwritten;
    final interruptsCache = contextLimitEnabled
        ? false
        : touchesHandwritten
        ? await MemorySettings.getEnablePromptCaching()
        : await _thinkingChangeWillInterruptCache(
            nextValue: display.showsNativeReasoning,
            provider: provider,
            model: _currentModel,
          );
    await ApiSettings.setThinkingDisplay(
      display,
      characterId: _activeCharacterId,
    );
    if (mounted) {
      _refreshChatState(() => _generationThinkingDisplay = display);
    }
    if (!mounted || contextLimitEnabled) return;
    final requestAlreadyRunning = _isGenerating;
    if (!interruptsCache && !requestAlreadyRunning) return;
    _showChatNotice(
      _thinkingChangedNotice(
        interruptsCache: interruptsCache,
        requestAlreadyRunning: requestAlreadyRunning,
      ),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _editHandwrittenThinkingPrompt() async {
    final changed = await showHandwrittenThinkingPromptSheet(
      context,
      characterId: _activeCharacterId,
    );
    if (!changed || !mounted) return;
    if (await MemorySettings.getContextLimitEnabled() ||
        !await MemorySettings.getEnablePromptCaching() ||
        !mounted) {
      return;
    }
    _showChatNotice(
      L.pick(
        en: 'Handwritten thinking prompt changed. The next reply will rebuild the current cache.',
        zhTW: '手寫思考鏈 prompt 已變更，下一次回覆將中斷目前緩存並重新建立。',
        zhCN: '手写思考链 prompt 已变更，下一次回复将中断当前缓存并重新建立。',
      ),
      duration: const Duration(seconds: 2),
    );
  }

  void _showUnavailableModelNotice(ChatModelPickerEntry entry) {
    _showChatNotice(
      L.pick(
        en: 'Finish setting up ${entry.providerLabel} before switching to this model.',
        zhTW: '請先完成 ${entry.providerLabel} 的來源設定，再切換到這個模型。',
        zhCN: '请先完成 ${entry.providerLabel} 的来源设置，再切换到这个模型。',
      ),
      duration: const Duration(seconds: 2),
    );
  }

  /// 進入聊天時套用這個角色最後選的模型（同時寫回全域，通話、摘要跟著走）。
  /// 從沒選過、或那個來源已不可用：顯示「選擇模型」，發送前先選。
  Future<void> _applyCharacterModelSnapshot() async {
    final snapshot = await ApiSettings.getCharacterModelSnapshot(
      _activeCharacterId,
    );
    if (snapshot != null &&
        await ApiSettings.hasUsableProviderConfiguration(snapshot.provider)) {
      final globalProvider = await ApiSettings.getApiProvider();
      final globalModel = await ApiSettings.getModel();
      if (globalProvider != snapshot.provider ||
          globalModel != snapshot.modelId) {
        await ApiSettings.saveProviderModelSelection(
          snapshot.provider,
          snapshot.modelId,
        );
        await ModelCostPolicy.applySelection(
          provider: snapshot.provider,
          model: snapshot.modelId,
          apiKey: snapshot.provider == 'thinking_machines'
              ? await ApiSettings.getThinkingMachinesApiKey()
              : '',
        );
      }
      _currentModel = snapshot.modelId;
      _modelSelectionRequired = false;
      return;
    }
    _currentModel = '';
    _modelSelectionRequired = true;
  }

  Future<void> _applySelectedChatModel(ChatModelPickerEntry entry) async {
    final modelId = entry.id;
    final provider = entry.provider;
    await ApiSettings.saveProviderModelSelection(provider, modelId);
    await ApiSettings.saveCharacterModelSnapshot(
      _activeCharacterId,
      provider: provider,
      model: modelId,
    );
    _modelSelectionRequired = false;
    final policyResult = await ModelCostPolicy.applySelection(
      provider: provider,
      model: modelId,
      apiKey: provider == 'thinking_machines'
          ? await ApiSettings.getThinkingMachinesApiKey()
          : '',
    );
    final recommendation =
        policyResult.recommendation ??
        await ModelCostPolicy.recommendationForSelection(
          provider: provider,
          model: modelId,
        );
    final supportsRenewal = TokenEstimator.supportsCloseWindowKeepAlive(
      provider: provider,
      model: modelId,
    );
    if (!supportsRenewal) {
      await MemorySettings.saveKeepAliveEnabled(false);
    }
    if (!mounted) return;
    _refreshChatState(() => _currentModel = modelId);
    _showHeaderModelConfirmation();
    _showCostModeRecommendation(recommendation);
    if (recommendation == null &&
        policyResult.notice != ModelCostPolicyNotice.none) {
      _showNonBlockingModelHint(_modelCostPolicyMessage(policyResult.notice));
    } else if (recommendation == null &&
        !supportsRenewal &&
        MemorySettings.keepAliveAvailable) {
      _showNonBlockingModelHint(
        L.pick(
          en: 'This model has no confirmed one-hour cache TTL, so automatic renewal remains off.',
          zhTW: '此模型沒有已確認的 1 小時緩存 TTL，自動延續命中已保持關閉。',
        ),
      );
    }
  }

  /// 收藏模型快速切換
  Future<void> _showWindowStatus() async {
    final provider = await ApiSettings.getApiProvider();
    final entries = await _loadChatModelPickerEntries();
    final reasoningEffort = await _windowReasoningEffort();
    final thinkingDisplay = await _windowThinkingDisplay();
    final isDailyWindow = _sessionIdentity?.contextMode != ContextMode.rp;
    // 沒進過群的角色沒有群消息可隔離，開關不顯示，免得看不懂。
    final showGroupMemoryIsolation =
        isDailyWindow &&
        await DatabaseGroupChatsExtension.hasBeenInAnyGroup(_activeCharacterId);
    final groupMemoryIsolated = await MemorySettings.isGroupMemoryIsolated(
      widget.conversationId,
    );
    final weatherSenseEnabled = isDailyWindow && WeatherSenseService.isSupported
        ? await WeatherSenseService.isEnabledForCharacter(_activeCharacterId)
        : false;
    final unhurried = await ToolFeatureSettings.isUnhurriedFor(
      _activeCharacterId,
    );
    Future<ChatWindowStatsSnapshot> loadSnapshot() =>
        ChatWindowStatsService.load(
          conversationId: widget.conversationId,
          provider: provider,
          model: _currentModel,
        );

    final snapshot = await loadSnapshot();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => ChatWindowStatusSheet(
        modelName: _fullModelName(_currentModel),
        liveTokenCount: _tokenTracker.totalTokens,
        initialSnapshot: snapshot,
        loadSnapshot: loadSnapshot,
        colors: AdaptiveSheetColors(_noticeColors),
        preset: _boundBackgroundPreset,
        modelEntries: entries,
        currentModelId: _currentModel,
        currentProvider: provider,
        initialReasoningEffort: reasoningEffort,
        initialThinkingDisplay: thinkingDisplay,
        onReasoningEffortChanged: (effort, activeProvider) =>
            _setWindowReasoningEffort(effort, provider: activeProvider),
        onThinkingDisplayChanged: (display, activeProvider) =>
            _setWindowThinkingDisplay(display, provider: activeProvider),
        onEditHandwrittenPrompt: () =>
            unawaited(_editHandwrittenThinkingPrompt()),
        onModelSelected: _applySelectedChatModel,
        onUnavailableProviderSelected: _showUnavailableModelNotice,
        groupMemoryIsolated: groupMemoryIsolated,
        onGroupMemoryIsolatedChanged: showGroupMemoryIsolation
            ? (value) => unawaited(
                MemorySettings.setGroupMemoryIsolated(
                  widget.conversationId,
                  value,
                ),
              )
            : null,
        weatherSenseEnabled: weatherSenseEnabled,
        onWeatherSenseChanged: isDailyWindow && WeatherSenseService.isSupported
            ? (value) {
                _weatherWindowSnapshot = null;
                unawaited(
                  WeatherSenseService.setEnabledForCharacter(
                    _activeCharacterId,
                    value,
                  ),
                );
              }
            : null,
        unhurried: unhurried,
        onUnhurriedChanged: isDailyWindow
            ? (value) => unawaited(
                ToolFeatureSettings.setUnhurriedFor(_activeCharacterId, value),
              )
            : null,
        longScreenshotBusy: !_isChatReady || _isCapturingLongScreenshot,
        onContinueHere: _canContinueHere
            ? () {
                Navigator.pop(sheetContext);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) unawaited(_confirmAndContinueHere());
                });
              }
            : null,
        onLongScreenshot: () {
          Navigator.pop(sheetContext);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _isChatReady && !_isCapturingLongScreenshot) {
              unawaited(_captureLongScreenshot());
            }
          });
        },
        onEditMemory: (memory, content, triggers) =>
            ChatWindowStatsService.updateMemory(
              memoryId: memory.id,
              conversationId: widget.conversationId,
              content: content,
              triggers: triggers,
            ),
        onArchiveMemory: (memory) => ChatWindowStatsService.archiveMemory(
          memory: memory,
          characterId: _activeCharacterId,
        ),
      ),
    );
  }

  /// 回傳是否真的選了一個模型（發送前強制選擇時用）。
  Future<bool> _showModelPicker() async {
    var selected = false;
    final entries = await _loadChatModelPickerEntries();
    final reasoningEffort = await _windowReasoningEffort();
    final thinkingDisplay = await _windowThinkingDisplay();
    final currentProvider = await ApiSettings.getApiProvider();
    final pickerAccent =
        _savedThemeColor(await ThemeSettings.getCustomColor('accent')) ??
        YanciTheme.accent;
    if (!mounted) return false;

    final anchorRenderObject = _modelPickerAnchorKey.currentContext
        ?.findRenderObject();
    final anchorRect =
        anchorRenderObject is RenderBox && anchorRenderObject.hasSize
        ? anchorRenderObject.localToGlobal(Offset.zero) &
              anchorRenderObject.size
        : null;

    if (entries.isEmpty) {
      _showChatNotice(
        L.get('chat_api_star_hint'),
        duration: const Duration(milliseconds: 1200),
      );
      return false;
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    await showGeneralDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      barrierDismissible: true,
      barrierLabel: 'ModelPicker',
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      transitionBuilder: (context, anim1, anim2, child) => child,
      pageBuilder: (ctx, anim1, anim2) {
        final media = MediaQuery.of(ctx);
        final height = media.size.height;
        final width = media.size.width;
        final preferredTop = (anchorRect?.bottom ?? media.padding.top + 36) + 6;
        final minTop = media.padding.top + 4;
        final maxTopCandidate = height - media.padding.bottom - 120;
        final maxTop = maxTopCandidate < minTop ? minTop : maxTopCandidate;
        final panelTop = preferredTop.clamp(minTop, maxTop).toDouble();
        final availableHeight = height - panelTop - media.padding.bottom - 12;
        final maxPanelHeight = availableHeight < height * 0.5
            ? availableHeight
            : height * 0.5;
        return Stack(
          children: [
            Positioned(
              top: panelTop,
              left: 0,
              right: 0,
              child: Align(
                alignment: Alignment.topCenter,
                child: Material(
                  color: Colors.transparent,
                  child: ChatModelPickerRouteTransition(
                    animation: anim1,
                    reduceMotion: reduceMotion,
                    child: Container(
                      width: (width * 0.74).clamp(240.0, 380.0),
                      constraints: BoxConstraints(maxHeight: maxPanelHeight),
                      child: ChatModelPickerPanel(
                        entries: entries,
                        currentModelId: _currentModel,
                        currentProvider: currentProvider,
                        initialReasoningEffort: reasoningEffort,
                        initialThinkingDisplay: thinkingDisplay,
                        accentColor: pickerAccent,
                        backgroundPalette: _boundChatForeground,
                        onReasoningEffortChanged: (effort) =>
                            _setWindowReasoningEffort(
                              effort,
                              provider: currentProvider,
                            ),
                        onThinkingDisplayChanged: (display) =>
                            _setWindowThinkingDisplay(
                              display,
                              provider: currentProvider,
                            ),
                        onEditHandwrittenPrompt: () =>
                            unawaited(_editHandwrittenThinkingPrompt()),
                        onUnavailableProviderSelected:
                            _showUnavailableModelNotice,
                        onModelSelected: (entry) async {
                          await _applySelectedChatModel(entry);
                          selected = true;
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    return selected;
  }

  Future<void> _showCharacterWhisperSheet() async {
    if (!mounted || _activeCharacterId.trim().isEmpty) return;
    final characterId = _activeCharacterId;
    final storyline = _whisperStoryline;
    final current = await WhisperService.load(
      characterId,
      rpStoryline: storyline,
    );
    if (!mounted || _activeCharacterId != characterId) return;
    final updated = await CharacterWhisperSheet.show(
      context,
      characterId: characterId,
      characterName: _characterDisplayName,
      initialState: current,
      rpStoryline: storyline,
    );
    if (updated == null || !mounted || _activeCharacterId != characterId) {
      return;
    }
    _refreshChatState(() {
      _whisperState = updated;
    });
  }
}
