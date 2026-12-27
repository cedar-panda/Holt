// ignore_for_file: invalid_use_of_protected_member

part of 'home_screen.dart';

String _formatNoteTimestamp(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty) return '';
  final parsed = DateTime.tryParse(value)?.toLocal();
  if (parsed != null) {
    String twoDigits(int number) => number.toString().padLeft(2, '0');
    return '${twoDigits(parsed.month)}/${twoDigits(parsed.day)} '
        '${twoDigits(parsed.hour)}:${twoDigits(parsed.minute)}';
  }
  final friendly = value.replaceFirst('T', ' ');
  return friendly.length <= 16 ? friendly : friendly.substring(0, 16);
}

typedef HomeNotesSheetBuilder =
    Widget Function(BuildContext context, ScrollController scrollController);

/// Keeps the notes sheet above the IME and lets it grow from its compact
/// resting height to the full available height.
class HomeNotesSheetViewport extends StatelessWidget {
  const HomeNotesSheetViewport({super.key, this.child, this.builder})
    : assert((child == null) != (builder == null));

  final Widget? child;
  final HomeNotesSheetBuilder? builder;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedPadding(
      duration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: .78,
        minChildSize: .48,
        maxChildSize: 1,
        snap: !reducedMotion,
        snapSizes: const [.78, 1],
        builder: (context, scrollController) =>
            builder?.call(context, scrollController) ?? child!,
      ),
    );
  }
}

extension _HomeSheetMethods on _HomeScreenState {
  Future<void> _showNotesSheet() async {
    final characterId = _activeCharacterId;
    final mode = await ContextModeSettings.effectiveMode(characterId);
    final resolvedPersona = await UserPersonaService.resolveForNewWindow(
      characterId: characterId,
      contextMode: mode,
    );
    if (!mounted || characterId != _activeCharacterId) return;
    final userPersonaId = resolvedPersona.persona.id;
    final ctrl = TextEditingController();
    var notes = await DatabaseHelper.getNotes(
      limit: 100,
      characterId: characterId,
      userPersonaId: userPersonaId,
    );
    var selectedNoteId = await UserSettings.getHomeNoteDisplayId(
      characterId: characterId,
      userPersonaId: userPersonaId,
    );
    if (selectedNoteId != null &&
        !notes.any((note) => note['id'] == selectedNoteId)) {
      await UserSettings.clearHomeNoteDisplayId(
        characterId: characterId,
        userPersonaId: userPersonaId,
      );
      selectedNoteId = null;
    }
    selectedNoteId ??=
        (await DatabaseHelper.getLatestNote(
              characterId: characterId,
              userPersonaId: userPersonaId,
            ))?['id']
            as int?;
    if (!mounted || characterId != _activeCharacterId) {
      ctrl.dispose();
      return;
    }

    showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return HomeNotesSheetViewport(
            builder: (ctx, sheetScrollController) => Container(
              key: const ValueKey('home-notes-sheet'),
              decoration: BoxDecoration(
                color: YanciTheme.surfacePanel.withValues(alpha: .98),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(YanciTheme.radiusSheet),
                ),
                border: Border(
                  top: BorderSide(color: YanciTheme.glassBorder, width: .5),
                ),
              ),
              child: CustomScrollView(
                key: const ValueKey('home-notes-list'),
                controller: sheetScrollController,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        YanciTheme.spacingMd,
                        10,
                        YanciTheme.spacingMd,
                        YanciTheme.spacingMd,
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: YanciTheme.textSecondary.withValues(
                                alpha: .3,
                              ),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: YanciTheme.spacingMd),
                          Row(
                            children: [
                              Icon(
                                Icons.sticky_note_2_outlined,
                                size: 16,
                                color: YanciTheme.accent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                L.get('note_title'),
                                style: YanciTheme.headingMedium,
                              ),
                              const Spacer(),
                              Text(
                                L.pick(
                                  en: 'Tap one to show it on Home',
                                  zhTW: '點選一張顯示在首頁',
                                  zhCN: '点选一张显示在首页',
                                ),
                                style: YanciTheme.bodySmall.copyWith(
                                  fontSize: 10.5,
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: .58,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: YanciTheme.spacingMd),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: ctrl,
                                  autofocus: true,
                                  style: YanciTheme.bodyText.copyWith(
                                    fontSize: 14,
                                  ),
                                  decoration: YanciTheme.themedInputDecoration(
                                    hintText: L.pick(
                                      en: 'Write something…',
                                      zhTW: '寫點什麼……',
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox.square(
                                dimension: 44,
                                child: IconButton(
                                  key: const ValueKey('home-note-send'),
                                  tooltip: L.pick(
                                    en: 'Save note',
                                    zhTW: '儲存便利貼',
                                    zhCN: '保存便签',
                                  ),
                                  onPressed: () async {
                                    final content = ctrl.text.trim();
                                    if (content.isEmpty) return;
                                    final id = await DatabaseHelper.addNote(
                                      content,
                                      characterId: characterId,
                                      userPersonaId: userPersonaId,
                                    );
                                    await UserSettings.saveHomeNoteDisplayId(
                                      characterId: characterId,
                                      userPersonaId: userPersonaId,
                                      noteId: id,
                                    );
                                    notes = await DatabaseHelper.getNotes(
                                      limit: 100,
                                      characterId: characterId,
                                      userPersonaId: userPersonaId,
                                    );
                                    selectedNoteId = id;
                                    ctrl.clear();
                                    if (characterId == _activeCharacterId) {
                                      unawaited(
                                        _loadLatestNote(
                                          characterId: characterId,
                                        ),
                                      );
                                    }
                                    if (ctx.mounted) setSheetState(() {});
                                  },
                                  style: IconButton.styleFrom(
                                    backgroundColor: YanciTheme.accent
                                        .withValues(alpha: .15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        YanciTheme.radiusSm,
                                      ),
                                    ),
                                  ),
                                  icon: Icon(
                                    Icons.send_rounded,
                                    size: 18,
                                    color: YanciTheme.accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (notes.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          L.get('note_empty'),
                          style: YanciTheme.bodySmall.copyWith(
                            color: YanciTheme.textSecondary.withValues(
                              alpha: .4,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        YanciTheme.spacingMd,
                        0,
                        YanciTheme.spacingMd,
                        16 + MediaQuery.paddingOf(ctx).bottom,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate((ctx, index) {
                          final note = notes[index];
                          final id = note['id'] as int;
                          final selected = id == selectedNoteId;
                          return Dismissible(
                            key: ValueKey(id),
                            direction: DismissDirection.endToStart,
                            confirmDismiss: (_) => showHoltDialog<bool>(
                              context: ctx,
                              builder: (dialogContext) => AlertDialog(
                                title: Text(
                                  L.pick(
                                    en: 'Delete this note?',
                                    zhTW: '刪除這張便利貼？',
                                    zhCN: '删除这张便签？',
                                  ),
                                ),
                                content: Text(
                                  L.pick(
                                    en: 'This action cannot be undone.',
                                    zhTW: '此操作無法復原。',
                                    zhCN: '此操作无法恢复。',
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, false),
                                    child: Text(L.get('cancel')),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, true),
                                    child: Text(
                                      L.pick(
                                        en: 'Delete',
                                        zhTW: '刪除',
                                        zhCN: '删除',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ).then((value) => value ?? false),
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 16),
                              child: Icon(
                                Icons.delete_outline,
                                size: 16,
                                color: Colors.red.withValues(alpha: .5),
                              ),
                            ),
                            onDismissed: (_) async {
                              await DatabaseHelper.deleteNote(id);
                              if (selected) {
                                await UserSettings.clearHomeNoteDisplayId(
                                  characterId: characterId,
                                  userPersonaId: userPersonaId,
                                );
                                selectedNoteId = null;
                              }
                              notes = await DatabaseHelper.getNotes(
                                limit: 100,
                                characterId: characterId,
                                userPersonaId: userPersonaId,
                              );
                              selectedNoteId ??=
                                  (await DatabaseHelper.getLatestNote(
                                        characterId: characterId,
                                        userPersonaId: userPersonaId,
                                      ))?['id']
                                      as int?;
                              if (characterId == _activeCharacterId) {
                                unawaited(
                                  _loadLatestNote(characterId: characterId),
                                );
                              }
                              if (ctx.mounted) setSheetState(() {});
                            },
                            child: Semantics(
                              button: true,
                              selected: selected,
                              label: selected
                                  ? L.pick(
                                      en: 'Shown on Home',
                                      zhTW: '正在首頁顯示',
                                      zhCN: '正在首页显示',
                                    )
                                  : L.pick(
                                      en: 'Show this note on Home',
                                      zhTW: '在首頁顯示這張便利貼',
                                      zhCN: '在首页显示这张便签',
                                    ),
                              child: InkWell(
                                key: ValueKey('home-note-select-$id'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () async {
                                  await UserSettings.saveHomeNoteDisplayId(
                                    characterId: characterId,
                                    userPersonaId: userPersonaId,
                                    noteId: id,
                                  );
                                  selectedNoteId = id;
                                  if (characterId == _activeCharacterId) {
                                    unawaited(
                                      _loadLatestNote(characterId: characterId),
                                    );
                                  }
                                  if (ctx.mounted) setSheetState(() {});
                                },
                                child: Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: YanciTheme.aiBubble.withValues(
                                      alpha: selected ? .42 : .3,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: selected
                                          ? YanciTheme.accent.withValues(
                                              alpha: .55,
                                            )
                                          : Colors.transparent,
                                      width: .8,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          note['content'] as String,
                                          style: YanciTheme.bodyText.copyWith(
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            _formatNoteTimestamp(
                                              note['created_at'],
                                            ),
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: YanciTheme.textSecondary
                                                  .withValues(alpha: .42),
                                            ),
                                          ),
                                          if (selected) ...[
                                            const SizedBox(height: 4),
                                            Icon(
                                              Icons.check_circle_rounded,
                                              size: 15,
                                              color: YanciTheme.accent,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }, childCount: notes.length),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(ctrl.dispose);
  }

  Future<void> _showConversationList() async {
    final charId = _activeCharacterId;
    var historyFilter = await ContextModeSettings.historyFilter(charId);
    final initialConversations = await DatabaseHelper.getConversations(
      characterId: charId,
    );
    if (!mounted) return;

    // 優先標記保活中的窗口；若該角色目前沒有保活中的窗口，改標記最近聊過的那一個，
    // 讓「最近在聊的窗口」在任何時候都一眼找得到。
    final keepAliveId = KeepAliveService.instance.activeConversationId;
    final hasKeepAliveForChar =
        keepAliveId != null &&
        initialConversations.any((c) => c.id == keepAliveId);
    final latestConv = initialConversations.isEmpty
        ? null
        : initialConversations.reduce(
            (a, b) => b.updatedAt.isAfter(a.updatedAt) ? b : a,
          );
    final resolvedCurrentId = hasKeepAliveForChar
        ? keepAliveId
        : latestConv?.id;

    final backdrop = await homeSheetBackdrop(_boundBackgroundPreset);
    if (!mounted) return;
    final palette = backdrop?.colors.palette;

    Future<List<HistoryDrawerEntry>> load(String query) async {
      final found = query.isEmpty
          ? await DatabaseHelper.getConversations(characterId: charId)
          : await DatabaseHelper.searchConversations(
              query,
              characterId: charId,
            );
      final lastTexts = await DatabaseHelper.getLastMessageTexts(charId);
      return <HistoryDrawerEntry>[
        for (final conv in ContextModeSettings.filterConversations(
          found,
          historyFilter,
        ))
          HistoryDrawerEntry(
            id: conv.id,
            title:
                conv.title ?? L.pick(en: 'New chat', zhTW: '新對話', zhCN: '新对话'),
            preview: historyPreviewText(lastTexts[conv.id] ?? ''),
            updatedAt: conv.updatedAt,
            starred: conv.isStarred,
            badge: ContextModeLabel(
              mode: conv.contextMode,
              compact: true,
              color: palette?.secondary,
            ),
          ),
      ];
    }

    await showHistoryDrawer(
      context,
      load: load,
      currentId: resolvedCurrentId,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      emptyText: L.get('history_empty'),
      headerLeadingBuilder: (reload) {
        void choose(ConversationHistoryFilter next) {
          historyFilter = next;
          unawaited(ContextModeSettings.setHistoryFilter(charId, next));
          reload();
        }

        if (palette != null) {
          return SizedBox(
            width: 168,
            child: SegmentedPill<ConversationHistoryFilter>(
              values: ConversationHistoryFilter.values,
              selected: historyFilter,
              labelOf: (filter) => switch (filter) {
                ConversationHistoryFilter.all => L.pick(
                  en: 'All',
                  zhTW: '全部',
                  zhCN: '全部',
                ),
                ConversationHistoryFilter.daily => L.pick(
                  en: 'Daily',
                  zhTW: '日常',
                  zhCN: '日常',
                ),
                ConversationHistoryFilter.rp => 'RP',
              },
              onChanged: choose,
              height: 36,
              palette: palette,
            ),
          );
        }
        return HistoryModePill(
          value: historyFilter.name,
          backgroundColor: YanciTheme.surfacePanel,
          onChanged: (raw) => choose(
            ConversationHistoryFilter.values.firstWhere(
              (value) => value.name == raw,
            ),
          ),
        );
      },
      onOpen: (entry) async {
        await _pushChatRoute(arguments: entry.id, restoreCharacterId: charId);
        await _refreshAfterChatReturn();
      },
      onNew: _startNewChat,
      onRename: (entry, title) =>
          DatabaseHelper.updateConversation(entry.id, title: title),
      onToggleStar: (entry) =>
          DatabaseHelper.toggleStarConversation(entry.id, !entry.starred),
      onDelete: (entry) async {
        // 刪掉正在保活的窗口要先停保活，不然背景還會替它續命。
        if (KeepAliveService.instance.activeConversationId == entry.id) {
          await KeepAliveService.instance.stop();
        }
        await DatabaseHelper.deleteConversation(entry.id);
      },
    );
  }
}
