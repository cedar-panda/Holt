// ignore_for_file: invalid_use_of_protected_member

part of 'home_screen.dart';

extension _HomeGroupChatMethods on _HomeScreenState {
  GroupChat? get _activeGroupChat {
    if (_groupChats.isEmpty) return null;
    if (_currentGroupPage < 0 || _currentGroupPage >= _groupChats.length) {
      return null;
    }
    return _groupChats[_currentGroupPage];
  }

  Future<void> _loadGroupChats({String? selectGroupId}) async {
    final generation = ++_groupLoadGeneration;
    try {
      final groups = await DatabaseGroupChatsExtension.getGroupChats();
      if (!mounted) return;
      var targetIndex = _currentGroupPage;
      if (selectGroupId != null && selectGroupId.isNotEmpty) {
        final found = groups.indexWhere((g) => g.id == selectGroupId);
        if (found >= 0) targetIndex = found;
      }
      if (groups.isEmpty) {
        targetIndex = 0;
      } else if (targetIndex >= groups.length) {
        targetIndex = groups.length - 1;
      }
      final latest = <String, GroupConversation>{};
      for (final g in groups) {
        // 「繼續對話」只接真的聊過的窗口，點開就退出的空窗口不算。
        final convs = await groupWindowsWorthListing(
          g.id,
          await DatabaseGroupChatsExtension.getGroupConversations(g.id),
        );
        // 列表是星標優先；「最近聊」要的是時間最新的那個。
        if (convs.isNotEmpty) {
          latest[g.id] = convs.reduce(
            (a, b) => b.updatedAt.isAfter(a.updatedAt) ? b : a,
          );
        }
      }
      // 快速切換時比較早開始的那次晚到：丟掉，不要把新的結果蓋回去。
      if (!mounted || generation != _groupLoadGeneration) return;
      final outgoing = _groupCarouselController;
      _groupCarouselController = PageController(
        initialPage: targetIndex,
        viewportFraction: 0.72,
      );
      _disposeAfterDetach(outgoing);
      setState(() {
        _groupChats = groups;
        _latestGroupConversations = latest;
        _currentGroupPage = targetIndex;
        _groupCarouselRevision++;
      });
    } catch (e) {
      debugPrint('_loadGroupChats failed: $e');
    }
  }

  Widget _buildHomeTrackSwitcher() {
    // 無框無底：選中只靠重點色＋字重。有首頁背景時重點色可能看不清，
    // 改用背景自適應的前景色。
    final palette = _homeForegroundPalette;
    final activeFg = palette?.primary ?? YanciTheme.accent;
    final idleFg =
        palette?.secondary ?? YanciTheme.textSecondary.withValues(alpha: 0.62);
    return Row(
      key: const ValueKey('home-track-switcher'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildTrackPill(
          key: const ValueKey('home-track-solo'),
          label: L.pick(en: 'Solo', zhTW: '單人', zhCN: '单人'),
          active: !_homeGroupTrackActive,
          activeFg: activeFg,
          idleFg: idleFg,
          onTap: () {
            if (!_homeGroupTrackActive) return;
            HapticFeedback.selectionClick();
            setState(() => _homeGroupTrackActive = false);
          },
        ),
        _buildTrackPill(
          key: const ValueKey('home-track-group'),
          label: _groupChats.isEmpty
              ? L.pick(en: 'Groups', zhTW: '群聊', zhCN: '群聊')
              : L.pick(
                  en: 'Groups (${_groupChats.length})',
                  zhTW: '群聊 (${_groupChats.length})',
                  zhCN: '群聊 (${_groupChats.length})',
                ),
          active: _homeGroupTrackActive,
          activeFg: activeFg,
          idleFg: idleFg,
          onTap: () {
            if (_homeGroupTrackActive) return;
            HapticFeedback.selectionClick();
            setState(() => _homeGroupTrackActive = true);
            unawaited(_loadGroupChats());
          },
        ),
      ],
    );
  }

  Widget _buildTrackPill({
    required Key key,
    required String label,
    required bool active,
    required Color activeFg,
    required Color idleFg,
    required VoidCallback onTap,
  }) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: AnimatedDefaultTextStyle(
                duration: duration,
                curve: Curves.easeOutCubic,
                // 行高的上下留白平均分：中文字形不會因字型的上伸部比較大而看起來偏高。
                style: YanciTheme.bodySmall.copyWith(
                  fontSize: 13,
                  height: 1.2,
                  leadingDistribution: TextLeadingDistribution.even,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? activeFg : idleFg,
                ),
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupGreeting() {
    final imagePrimary = _homeForegroundPalette?.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: _buildFittedGreeting(
        _defaultHomeGreeting(),
        TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w300,
          color: imagePrimary ?? YanciTheme.textPrimary.withValues(alpha: 0.7),
          fontFamily: YanciTheme.fontFamily,
          letterSpacing: _HomeScreenState._greetingLetterSpacing,
          height: 1.4,
        ),
      ),
    );
  }

  Widget _buildGroupCarousel() {
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final textScaleExtra = ((textScale - 1).clamp(0, 0.6) * 48).toDouble();
    // 尺寸跟單人卡同一套：卡高、輪盤高、viewport 都對齊。
    final carouselH = (isIos ? 136.0 : 156.0) + textScaleExtra;
    final cardH = (isIos ? 108.0 : 128.0) + textScaleExtra;
    final carouselWidth = min(MediaQuery.sizeOf(context).width - 28, 380.0);

    if (_groupChats.isEmpty) {
      return SizedBox(
        height: carouselH,
        child: Center(
          child: PressableScale(
            child: GestureDetector(
              key: const ValueKey('home-create-first-group'),
              onTap: () => _openCreateOrEditGroupSheet(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                decoration: BoxDecoration(
                  color: YanciTheme.surfacePanel.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: YanciTheme.accent.withValues(alpha: 0.32),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.group_add_rounded,
                      size: 20,
                      color: YanciTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      L.pick(
                        en: 'Create Group Chat (2–5 chars)',
                        zhTW: '新建多模型群聊（2～5 位角色）',
                        zhCN: '新建多模型群聊（2～5 位角色）',
                      ),
                      style: YanciTheme.bodyText.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final charById = <String, Map<String, dynamic>>{
      for (final c in _characters) (c['id']?.toString() ?? ''): c,
    };
    final backgroundPreset = _boundBackgroundPreset;
    final backgroundPath = backgroundPreset?.homePath.trim() ?? '';
    final hasCustomBackground =
        backgroundPreset != null &&
        backgroundPath.isNotEmpty &&
        File(backgroundPath).existsSync();
    final controller =
        _groupCarouselController ??
        PageController(initialPage: _currentGroupPage, viewportFraction: 0.72);
    _groupCarouselController = controller;

    // 末尾多一張「＋新建群聊」卡
    final itemCount = _groupChats.length + 1;

    return SizedBox(
      height: carouselH,
      child: Center(
        child: SizedBox(
          width: carouselWidth,
          child: PageView.builder(
            key: ValueKey('home-group-carousel-$_groupCarouselRevision'),
            controller: controller,
            itemCount: itemCount,
            onPageChanged: (index) {
              HapticFeedback.selectionClick();
              setState(() => _currentGroupPage = index);
            },
            itemBuilder: (ctx, index) {
              return AnimatedBuilder(
                animation: controller,
                builder: (ctx, _) {
                  double page;
                  try {
                    page = controller.page ?? _currentGroupPage.toDouble();
                  } catch (_) {
                    page = _currentGroupPage.toDouble();
                  }
                  // 與單人卡同一條縮放／淡入曲線：靜止只留中間那張。
                  final diff = (page - index).abs();
                  final scale = (1.0 - diff * 0.12).clamp(0.84, 1.0);
                  final isCenter = diff < 0.5;
                  final distanceFromRest = (page - _currentGroupPage.toDouble())
                      .abs();
                  final revealDuringSwipe = (distanceFromRest / 0.25).clamp(
                    0.0,
                    1.0,
                  );
                  final opacity = isCenter
                      ? 1.0
                      : (1.0 - diff * 0.38).clamp(0.0, 1.0) * revealDuringSwipe;
                  final blurOpacity = isCenter
                      ? (1 - revealDuringSwipe).clamp(0.0, 1.0)
                      : 0.0;
                  final isAddCard = index == _groupChats.length;
                  return Center(
                    child: PressableScale(
                      child: GestureDetector(
                        key: isAddCard
                            ? const ValueKey('home-add-group-card')
                            : null,
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (index != _currentGroupPage) {
                            controller.animateToPage(
                              index,
                              duration: const Duration(milliseconds: 320),
                              curve: Curves.easeOutCubic,
                            );
                          } else if (isAddCard) {
                            _openCreateOrEditGroupSheet();
                          } else {
                            _startNewGroupChat(groupOverride: _groupChats[index]);
                          }
                        },
                        onLongPress: isAddCard
                            ? null
                            : () => _openCreateOrEditGroupSheet(
                                existing: _groupChats[index],
                              ),
                        child: Transform.scale(
                          scale: scale,
                          child: Opacity(
                            opacity: opacity,
                            child: _homeCardFrame(
                              isCenter: isCenter,
                              hasCustomBackground: hasCustomBackground,
                              height: cardH,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hasCustomBackground && blurOpacity > 0.001)
                                    _HomeCardRegionBlur(
                                      key: ValueKey(
                                        'home-group-card-blur-$index-$backgroundPath',
                                      ),
                                      preset: backgroundPreset,
                                      opacity: blurOpacity,
                                      settled: distanceFromRest < 0.01,
                                    ),
                                  isAddCard
                                      ? _buildAddGroupCardBody()
                                      : _buildGroupCardBody(
                                          _groupChats[index],
                                          charById,
                                          isCenter: isCenter,
                                        ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildAddGroupCardBody() {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.add_circle_outline_rounded,
            size: 22,
            color: _homeForegroundPalette?.primary ?? YanciTheme.accent,
          ),
          const SizedBox(width: 8),
          Text(
            L.pick(en: 'New Group Chat', zhTW: '新建群聊', zhCN: '新建群聊'),
            style: _withHomeCardHalo(
              TextStyle(
                fontSize: 14,
                color: _homeForegroundPalette?.primary ?? YanciTheme.accent,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 卡片尺寸跟單人卡一致；疊頭像要放得下 [GroupChat.maxMembers] 位。
  static const double _groupCardAvatarSize = 48;

  /// 群聊卡內容：第一行「模式 群名（人數）＋設定」，第二行置中疊頭像。
  Widget _buildGroupCardBody(
    GroupChat group,
    Map<String, Map<String, dynamic>> charById, {
    required bool isCenter,
  }) {
    final secondary =
        _homeForegroundPalette?.secondary ??
        YanciTheme.textPrimary.withValues(alpha: 0.64);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 10),
      child: Column(
        children: [
          Row(
            children: [
              ContextModeLabel(mode: group.chatMode, compact: true),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${group.name} (${group.members.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _withHomeCardHalo(
                    TextStyle(
                      fontSize: isCenter ? 16 : 14,
                      fontWeight: FontWeight.w400,
                      color: isCenter
                          ? (_homeForegroundPalette?.primary ??
                                YanciTheme.accent)
                          : secondary,
                      fontFamily: YanciTheme.fontFamily,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: L.pick(en: 'Edit group', zhTW: '編輯群聊', zhCN: '编辑群聊'),
                onPressed: () => _openCreateOrEditGroupSheet(existing: group),
                icon: Icon(
                  Icons.tune_rounded,
                  size: 17,
                  color: secondary.withValues(alpha: 0.7),
                ),
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: GroupAvatarStack(
                  group: group,
                  charactersById: charById,
                  size: _groupCardAvatarSize,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCreateOrEditGroupSheet({GroupChat? existing}) async {
    if (_characters.length < GroupChat.minMembers) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Create at least 2 characters first to start a group chat.',
              zhTW: '至少需要 2 個角色才能建立群聊喔，先去角色頁建立一位新夥伴吧！',
              zhCN: '至少需要 2 个角色才能创建群聊哦，先去角色页创建一位新伙伴吧！',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final backdrop = await homeSheetBackdrop(_boundBackgroundPreset);
    if (!mounted) return;
    final saved = await showGroupChatEditorSheet(
      context,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      existing: existing,
      characters: _characters,
    );
    if (!mounted) return;
    await _loadGroupChats(selectGroupId: saved?.id);
  }

  Future<void> _startNewGroupChat({GroupChat? groupOverride}) async {
    final group = groupOverride ?? _activeGroupChat;
    if (group == null) {
      await _openCreateOrEditGroupSheet();
      return;
    }
    if (_isStartingChat) return;
    _isStartingChat = true;
    try {
      await startGroupChatWindow(context, group);
      if (mounted) await _loadGroupChats(selectGroupId: group.id);
    } finally {
      _isStartingChat = false;
    }
  }

  Future<void> _showGroupConversationList() async {
    final group = _activeGroupChat;
    if (group == null) {
      await _openCreateOrEditGroupSheet();
      return;
    }
    final backdrop = await homeSheetBackdrop(_boundBackgroundPreset);
    if (!mounted) return;
    await showGroupHistoryDrawer(
      context,
      group,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      onChanged: () {
        if (mounted) unawaited(_loadGroupChats(selectGroupId: group.id));
      },
    );
  }

  /// 群聊軌道心跳下面的「繼續對話」：這個群最近聊的窗口。
  Widget? _buildRecentGroupEntry() {
    final group = _activeGroupChat;
    final conv = group == null ? null : _latestGroupConversations[group.id];
    if (group == null || conv == null) return null;
    return _buildActiveConvEntry(
      title: conv.title.trim(),
      showManualSummary: false,
      onTap: () async {
        await ChatBackdrop.warmGroup(context, group.id);
        if (!mounted) return;
        await Navigator.of(context).push(
          PreparedPageRoute<void>(
            builder: (_) =>
                GroupChatScreen(groupId: group.id, conversationId: conv.id),
          ),
        );
        if (mounted) await _loadGroupChats(selectGroupId: group.id);
      },
    );
  }
}
