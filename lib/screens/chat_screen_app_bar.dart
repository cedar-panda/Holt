// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

/// 頂欄左右圖示的透明度：比角色名字（0.94）低一號存在感。
const double _headerIconAlpha = 0.58;

extension _ChatAppBarMethods on _ChatScreenState {
  Widget _buildAppBar() {
    final headerPrimary =
        _boundChatForeground?.primary ?? YanciTheme.textPrimary;
    final headerSecondary =
        _boundChatForeground?.secondary ?? YanciTheme.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: YanciTheme.spacingSm,
        vertical: YanciTheme.spacingXs,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // ═══ 置中的標題區域 ═══
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth:
                  MediaQuery.sizeOf(context).width *
                  (_showHeaderModelDetails
                      ? 0.58
                      : _sessionIdentity?.contextMode == ContextMode.daily
                      ? 0.34
                      : 0.48),
            ),
            child: AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          _characterDisplayName,
                          // 上下留白平均分，字形跟返回鍵同一條中線，不會看起來偏高。
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.2,
                            leadingDistribution: TextLeadingDistribution.even,
                            fontWeight: FontWeight.w400,
                            color: headerPrimary.withValues(alpha: 0.94),
                            fontFamily: YanciTheme.fontFamily,
                            letterSpacing: 0.5,
                            decoration: TextDecoration.none,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      _buildCostModeRecommendationSwitch(),
                    ],
                  ),
                  if (_showHeaderModelDetails)
                    ChatHeaderModelAttention(
                      accentColor: YanciTheme.accent,
                      playAttention: _headerModelNeedsAttention,
                      onAttentionComplete: () {
                        if (!mounted || !_headerModelNeedsAttention) return;
                        setState(() => _headerModelNeedsAttention = false);
                      },
                      child: Semantics(
                        button: true,
                        label: L.pick(
                          en: 'Choose model',
                          zhTW: '選擇模型',
                          zhCN: '选择模型',
                        ),
                        child: GestureDetector(
                          key: _modelPickerAnchorKey,
                          behavior: HitTestBehavior.opaque,
                          onTap: _showModelPicker,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 22),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (_localModelLoading) ...<Widget>[
                                    SizedBox(
                                      width: 10,
                                      height: 10,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.5,
                                        color: headerSecondary.withValues(
                                          alpha: 0.62,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Flexible(
                                    child: Text(
                                      _localModelLoading
                                          ? L.pick(
                                              en: 'Loading…',
                                              zhTW: '加載中…',
                                              zhCN: '加载中…',
                                            )
                                          : _shortModelName(_currentModel),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: headerSecondary.withValues(
                                          alpha: 0.72,
                                        ),
                                        fontFamily: YanciTheme.fontFamily,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                  if (_tokenTracker.totalTokens >
                                      0) ...<Widget>[
                                    Text(
                                      ' · ',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: headerSecondary.withValues(
                                          alpha: 0.32,
                                        ),
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    Flexible(
                                      child: Text(
                                        '${_tokenTracker.formatTokens()} tokens',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: headerSecondary.withValues(
                                            alpha: 0.58,
                                          ),
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 3),
                                  Icon(
                                    Icons.unfold_more_rounded,
                                    size: 10,
                                    color: headerSecondary.withValues(
                                      alpha: 0.52,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // ═══ 左右按鈕 ═══
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // 返回鍵：圖示縮小、存在感比名字（0.94）低一號；IconButton
              // 本身仍是 48×48，點擊範圍不變。右上角狀態鍵同一透明度。
              IconButton(
                tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                icon: Icon(
                  Icons.arrow_back_ios_rounded,
                  size: 17,
                  color: headerPrimary.withValues(alpha: _headerIconAlpha),
                ),
                onPressed: () => Navigator.of(context).pop(_walletChanged),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: _showHeaderModelDetails
                        ? null
                        : ChatWindowStatusButton(
                            color: headerPrimary.withValues(
                              alpha: _headerIconAlpha,
                            ),
                            accentColor: YanciTheme.accent,
                            playAttention: _statusButtonNeedsAttention,
                            onAttentionComplete: () {
                              if (!mounted || !_statusButtonNeedsAttention) {
                                return;
                              }
                              setState(
                                () => _statusButtonNeedsAttention = false,
                              );
                            },
                            onPressed: _showWindowStatus,
                          ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _shortModelName(String model) {
    if (model.isEmpty) {
      return L.pick(en: 'Select model', zhTW: '選擇模型', zhCN: '选择模型');
    }
    // 本地模型：local:qwen3-1.7b-q4 → 📱 Qwen3 1.7B
    if (model.startsWith('local:')) {
      final key = model.substring(6);
      final info = LocalModelService.availableModels
          .where((m) => m.key == key)
          .firstOrNull;
      var localName = info != null
          ? L.pick(en: info.nameEn, zhTW: info.name)
          : LocalModelService.fallbackDisplayNameForKey(key);
      if (localName.length > 16) localName = '${localName.substring(0, 14)}…';
      return '📱 $localName';
    }
    if (ApiSettings.isLocalApiModelId(model)) {
      var localApiName = ApiSettings.extractLocalApiModel(model);
      if (localApiName.length > 16) {
        localApiName = '${localApiName.substring(0, 14)}…';
      }
      return '🖥 $localApiName';
    }
    var name = model;
    if (name.contains('/')) name = name.split('/').last;
    // 去掉日期後綴
    name = name.replaceAll(RegExp(r'-\d{8}$'), '');
    // 簡化 Claude 模型名：claude-sonnet-4.5 → sonnet 4.5
    name = name.replaceAll('claude-', '');
    // 簡化其他常見前綴
    name = name.replaceAll('gpt-', 'gpt');
    name = name.replaceAll('gemini-', 'gemini ');
    name = name.replaceAll('deepseek-', 'ds-');
    // 頂欄空間有限，太長就截
    if (name.length > 18) name = '${name.substring(0, 16)}…';
    return name;
  }

  String _fullModelName(String model) {
    if (model.isEmpty) {
      return L.pick(en: 'Select model', zhTW: '選擇模型', zhCN: '选择模型');
    }
    if (model.startsWith('local:')) {
      final key = model.substring(6);
      final info = LocalModelService.availableModels
          .where((m) => m.key == key)
          .firstOrNull;
      return info != null
          ? L.pick(en: info.nameEn, zhTW: info.name)
          : LocalModelService.fallbackDisplayNameForKey(key);
    }
    if (ApiSettings.isLocalApiModelId(model)) {
      return ApiSettings.extractLocalApiModel(model);
    }
    var name = model;
    if (name.contains('/')) name = name.split('/').last;
    name = name.replaceAll(RegExp(r'-\d{8}$'), '');
    name = name.replaceAll('claude-', '');
    name = name.replaceAll('gpt-', 'gpt');
    name = name.replaceAll('gemini-', 'gemini ');
    name = name.replaceAll('deepseek-', 'ds-');
    return name;
  }

  Color? _savedThemeColor(String? hex) {
    if (hex == null) return null;
    final normalized = hex.replaceAll('#', '').trim();
    final value = int.tryParse(
      normalized.length == 6 ? 'FF$normalized' : normalized,
      radix: 16,
    );
    return value == null ? null : Color(value);
  }

  /// 空窗口中央的藥丸按鈕。有自訂背景時墊一層跟輸入框同色的底，
  /// 圖上局部再亮再暗，字都讀得到。
  Widget _buildStartPill({
    Key? key,
    required VoidCallback onPressed,
    required String label,
  }) => PressableScale(
    child: OutlinedButton(
      key: key,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(190, 48),
        backgroundColor: _noticeColors?.surface.withValues(alpha: 0.62),
        side: BorderSide(color: _inkAccent.withValues(alpha: 0.3), width: 0.8),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        // 顏色要寫在這裡：bodyText 自帶主題字色，會蓋掉按鈕的前景色。
        style: YanciTheme.bodyText.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: _inkPrimary,
        ),
      ),
    ),
  );

  Widget _buildEmptyState() {
    // 主題底色上淡一點好看；疊在照片上再淡就看不見了。
    final onImage = _boundChatForeground != null;
    final isRp = _requiredSessionIdentity.contextMode == ContextMode.rp;
    final showDailyContinuation = !isRp && _canContinuePreviousRpChapter;
    final showRpChapterChoices =
        isRp && _hasAnyRpWindow && !_rpStartChoiceResolved;
    final hasMultipleRpStorylines = _rpStorylines.length > 1;
    final showPlaceholder = !isRp || !_hasAnyRpWindow;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline_rounded,
              size: 48,
              color: _inkSecondary.withValues(alpha: onImage ? 0.6 : 0.3),
            ),
            const SizedBox(height: YanciTheme.spacingMd),
            if (showPlaceholder)
              Text(
                L.get('chat_placeholder'),
                textAlign: TextAlign.center,
                style: YanciTheme.bodySmall.copyWith(
                  color: _inkSecondary.withValues(alpha: onImage ? 0.9 : 0.5),
                ),
              ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: FirstVisitHint(
                id: 'new_window',
                visibleKey: const ValueKey('new-window-weak-guidance'),
                body: L.pick(
                  en: 'This window keeps the current TA, your identity and Daily/RP mode as a snapshot. Later profile edits will not rewrite this conversation.',
                  zhTW: '這個窗口會固定目前的 TA、你的身分與日常／RP 模式；之後修改人設，不會改寫這段舊對話。',
                  zhCN: '这个窗口会固定当前的 TA、你的身份与日常／RP 模式；之后修改人设，不会改写这段旧对话。',
                ),
                guideQuestion: L.pick(
                  en: 'How do chat windows preserve identities and modes?',
                  zhTW: '聊天窗口怎麼固定身分與模式？',
                  zhCN: '聊天窗口怎么固定身份与模式？',
                ),
              ),
            ),
            if (showDailyContinuation) ...<Widget>[
              const SizedBox(height: 24),
              Semantics(
                button: true,
                label: L.pick(
                  en: 'Continue the previous conversation. Let them respond first.',
                  zhTW: '繼續上一窗口的對話，讓 TA 先自然回應',
                  zhCN: '继续上一窗口的对话，让 TA 先自然回应',
                ),
                child: _buildStartPill(
                  onPressed: _continuePreviousRpChapter,
                  label: L.pick(
                    en: 'Continue this conversation',
                    zhTW: '繼續這段對話',
                    zhCN: '继续这段对话',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                L.pick(
                  en: 'Let them respond first',
                  zhTW: '讓 TA 先自然回應',
                  zhCN: '让 TA 先自然回应',
                ),
                textAlign: TextAlign.center,
                style: YanciTheme.bodySmall.copyWith(
                  color: _inkSecondary.withValues(alpha: onImage ? 0.9 : 0.58),
                  height: 1.35,
                ),
              ),
            ],
            if (showRpChapterChoices) ...<Widget>[
              const SizedBox(height: 24),
              _buildStartPill(
                key: const ValueKey('rp-continue-chapter-action'),
                onPressed: hasMultipleRpStorylines
                    ? _selectCurrentRpChapter
                    : _continuePreviousRpChapter,
                label: hasMultipleRpStorylines
                    ? L.pick(
                        en: 'Choose current chapter',
                        zhTW: '選擇當前篇章',
                        zhCN: '选择当前篇章',
                      )
                    : L.pick(
                        en: 'Continue this chapter',
                        zhTW: '繼續這一篇章',
                        zhCN: '继续这一篇章',
                      ),
              ),
              const SizedBox(height: 10),
              _buildStartPill(
                key: const ValueKey('rp-open-new-chapter-action'),
                onPressed: _openNewRpChapter,
                label: L.pick(
                  en: 'Open a new chapter',
                  zhTW: '開啟新篇章',
                  zhCN: '开启新篇章',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
