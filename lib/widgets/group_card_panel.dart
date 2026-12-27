import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../screens/group_chat_launcher.dart';
import '../screens/group_chat_screen.dart';
import '../screens/rp_worldbook_screen.dart';
import '../services/group_chat_engine.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'context_mode_pill.dart';
import 'first_load_indicator.dart';
import 'group_chat_editor_sheet.dart';
import 'group_summary_sheet.dart';
import 'page_ink.dart';

/// 「角色」頁切到「群聊」時的內容：群聊卡輪盤＋點進去的入口
/// （群設定、群世界書、群記憶、歷史窗口），版型跟角色卡一樣。
class GroupCardPanel extends StatefulWidget {
  const GroupCardPanel({super.key, this.background});

  /// 頁面底下鋪著的自訂背景，歷史抽屜沿用；null＝主題。
  final BackgroundPreset? background;

  @override
  State<GroupCardPanel> createState() => GroupCardPanelState();
}

class GroupCardPanelState extends State<GroupCardPanel> {
  PageInkColors get ink => PageInk.of(context);

  final PageController _pageCtrl = PageController(viewportFraction: 0.82);
  List<GroupChat> _groups = const <GroupChat>[];
  List<Map<String, dynamic>> _characters = const <Map<String, dynamic>>[];
  int _page = 0;
  bool _loading = true;
  Object? _loadError;

  Map<String, Map<String, dynamic>> get _charById => {
    for (final c in _characters) (c['id']?.toString() ?? ''): c,
  };

  GroupChat? get _current =>
      _groups.isEmpty ? null : _groups[_page.clamp(0, _groups.length - 1)];

  @override
  void initState() {
    super.initState();
    unawaited(reload());
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> reload({String? selectGroupId}) async {
    if (!_loading) return _readGroups(selectGroupId: selectGroupId);
    if (_loadError != null) setState(() => _loadError = null);
    final error = await catchFirstLoad(
      () => _readGroups(selectGroupId: selectGroupId),
      trigger: 'group_list_first_load',
    );
    if (error != null && mounted && _loading) {
      setState(() => _loadError = error);
    }
  }

  Future<void> _readGroups({String? selectGroupId}) async {
    final groups = await DatabaseGroupChatsExtension.getGroupChats();
    final characters = await DatabaseHelper.getCharacters();
    if (!mounted) return;
    var page = _page;
    if (selectGroupId != null) {
      final found = groups.indexWhere((g) => g.id == selectGroupId);
      if (found >= 0) page = found;
    }
    setState(() {
      _groups = groups;
      _characters = characters;
      _page = groups.isEmpty ? 0 : page.clamp(0, groups.length - 1);
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageCtrl.hasClients && _pageCtrl.page?.round() != _page) {
        _pageCtrl.jumpToPage(_page);
      }
    });
  }

  /// 頂欄「＋」在群聊模式下建群。
  Future<void> createGroup() async {
    if (_characters.length < GroupChat.minMembers) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Create at least 2 characters first to start a group chat.',
              zhTW: '至少需要 2 個角色才能建立群聊喔。',
              zhCN: '至少需要 2 个角色才能创建群聊哦。',
            ),
          ),
        ),
      );
      return;
    }
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    final saved = await showGroupChatEditorSheet(
      context,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      characters: _characters,
    );
    await reload(selectGroupId: saved?.id);
  }

  Future<void> _editGroup(GroupChat group) async {
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    final saved = await showGroupChatEditorSheet(
      context,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      existing: group,
      characters: _characters,
    );
    await reload(selectGroupId: saved?.id);
  }

  Future<void> _openMemory(GroupChat group) async {
    final memories = await DatabaseGroupChatsExtension.getGroupMemories(
      group.id,
    );
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    await showGroupMemorySheet(
      context,
      group: group,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      initialMemories: memories,
      charactersById: _charById,
      memberName: (m) => GroupChatEngine.memberInGroupDisplayName(
        _charById[m.characterId],
        groupNickname: m.groupNickname,
      ),
      onGroupChanged: (_) => unawaited(reload(selectGroupId: group.id)),
    );
  }

  Future<void> _openSummary(GroupChat group) async {
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    await showGroupSummarySheet(
      context,
      group: group,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
    );
  }

  Widget _buildCard(GroupChat group, int index) {
    final isCurrent = index == _page;
    return AnimatedScale(
      scale: isCurrent ? 1.0 : 0.92,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: GestureDetector(
        onTap: () => unawaited(_editGroup(group)),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: YanciTheme.surfacePanel.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isCurrent
                  ? YanciTheme.accent.withValues(alpha: 0.3)
                  : YanciTheme.glassBorder,
              width: 0.7,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GroupAvatarStack(
                group: group,
                charactersById: _charById,
                size: 52,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  ContextModeLabel(mode: group.chatMode, compact: true),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YanciTheme.headingMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                group.members
                    .map(
                      (m) => GroupChatEngine.memberDisplayName(
                        _charById[m.characterId],
                      ),
                    )
                    .join('、'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: YanciTheme.bodySmall,
              ),
              if (group.topic.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '「${group.topic.trim()}」',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: YanciTheme.bodySmall.copyWith(
                    color: YanciTheme.textSecondary.withValues(alpha: 0.7),
                  ),
                ),
              ],
              const Spacer(),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: YanciTheme.accent,
                  ),
                  onPressed: () async {
                    await startGroupChatWindow(context, group);
                    await reload(selectGroupId: group.id);
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                  label: Text(L.pick(en: 'Chat', zhTW: '開始群聊', zhCN: '开始群聊')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openHistory(GroupChat group) async {
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    await showGroupHistoryDrawer(
      context,
      group,
      colors: backdrop?.colors,
      preset: backdrop?.preset,
      onChanged: () => unawaited(reload(selectGroupId: group.id)),
    );
  }

  Widget _entry({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: ink.accent),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: ink.on(YanciTheme.bodyText))),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: ink.faint(ink.secondary, 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.all(40),
        child: FirstLoadIndicator(
          error: _loadError,
          color: ink.palette?.primary,
          onRetry: () => unawaited(reload()),
        ),
      );
    }
    if (_groups.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          children: [
            Icon(
              Icons.groups_outlined,
              size: 48,
              color: ink.faint(ink.secondary, 0.3),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: ink.palette?.primary,
              ),
              onPressed: () => unawaited(createGroup()),
              icon: const Icon(Icons.group_add_rounded),
              label: Text(
                L.pick(
                  en: 'Create a group chat',
                  zhTW: '新建群聊（2～5 位角色）',
                  zhCN: '新建群聊（2～5 位角色）',
                ),
              ),
            ),
          ],
        ),
      );
    }
    final group = _current!;
    return Column(
      children: [
        const SizedBox(height: 12),
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * 0.36).clamp(
            300.0,
            340.0,
          ),
          child: PageView.builder(
            controller: _pageCtrl,
            itemCount: _groups.length,
            onPageChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() => _page = i);
            },
            itemBuilder: (_, i) => _buildCard(_groups[i], i),
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              _entry(
                icon: Icons.tune_rounded,
                label: L.pick(en: 'Group settings', zhTW: '群設定', zhCN: '群设置'),
                onTap: () => unawaited(_editGroup(group)),
              ),
              _entry(
                icon: Icons.auto_stories_outlined,
                label: L.pick(en: 'Group memory', zhTW: '群記憶', zhCN: '群记忆'),
                onTap: () => unawaited(_openMemory(group)),
              ),
              _entry(
                icon: Icons.summarize_outlined,
                label: L.pick(en: 'Group summaries', zhTW: '群摘要', zhCN: '群摘要'),
                onTap: () => unawaited(_openSummary(group)),
              ),
              if (group.chatMode == ContextMode.rp)
                _entry(
                  icon: Icons.menu_book_rounded,
                  label: L.pick(
                    en: 'Group worldbook',
                    zhTW: '群世界書',
                    zhCN: '群世界书',
                  ),
                  onTap: () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => RpWorldbookScreen(
                          characterId: group.worldbookOwnerId,
                          continuityId: GroupChat.worldbookContinuityId,
                        ),
                      ),
                    ),
                  ),
                ),
              _entry(
                icon: Icons.history_rounded,
                label: L.pick(
                  en: 'History windows',
                  zhTW: '歷史窗口',
                  zhCN: '历史窗口',
                ),
                onTap: () => unawaited(_openHistory(group)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
