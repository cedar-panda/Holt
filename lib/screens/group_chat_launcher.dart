import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../services/chat_composer_draft_store.dart';
import '../services/group_chat_engine.dart';
import '../services/group_worldbook.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/chat_backdrop.dart';
import '../widgets/context_mode_pill.dart';
import '../widgets/history_drawer.dart';
import 'group_chat_screen.dart';

/// 首頁群聊軌道、角色頁群聊卡、群聊頁換模式都從這裡開窗口與歷史，
/// 流程只寫一份。

Future<Map<String, Map<String, dynamic>>> _charactersById() async => {
  for (final c in await DatabaseHelper.getCharacters())
    (c['id']?.toString() ?? ''): c,
};

/// RP 窗口開始前選一本世界書；只有群世界書可用就直接用它。取消回傳 null。
Future<String?> _pickWorldbook(BuildContext context, GroupChat group) async {
  final sources = await GroupWorldbook.candidates(
    group,
    await _charactersById(),
  );
  if (sources.length == 1 || !context.mounted) return sources.first.ownerId;
  final picked = await showModalBottomSheet<GroupWorldbookSource>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    backgroundColor: YanciTheme.surfacePanel,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
            child: Text(
              L.pick(
                en: 'Which worldbook should this window share?',
                zhTW: '這個窗口要共用哪一本世界書？',
                zhCN: '这个窗口要共用哪一本世界书？',
              ),
              style: YanciTheme.headingMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              L.pick(
                en: 'Members without a worldbook follow this one. Group summaries only write to the group worldbook.',
                zhTW: '沒有世界書的成員跟著用這本。群裡的事只寫進群世界書，不動成員自己的。',
                zhCN: '没有世界书的成员跟着用这本。群里的事只写进群世界书，不动成员自己的。',
              ),
              style: YanciTheme.bodySmall,
            ),
          ),
          for (final source in sources)
            ListTile(
              leading: Icon(
                source.isGroupBook
                    ? Icons.groups_rounded
                    : Icons.menu_book_rounded,
                color: YanciTheme.accent,
              ),
              title: Text(source.label, style: YanciTheme.bodyText),
              onTap: () => Navigator.pop(ctx, source),
            ),
        ],
      ),
    ),
  );
  return picked?.ownerId;
}

/// 開新窗口並進去。RP 先選世界書；回來時一句都沒說、也沒草稿的空窗口刪掉。
/// [replace]：從群聊頁換模式時，用新窗口取代目前這頁。
/// [continueFrom]：接續那個窗口（帶它最後兩段摘要＋最後幾條）；同是 RP 就沿用它那本世界書。
Future<void> startGroupChatWindow(
  BuildContext context,
  GroupChat group, {
  bool replace = false,
  GroupConversation? continueFrom,
}) async {
  var worldbookOwnerId = '';
  final inheritedBook =
      continueFrom?.chatMode == ContextMode.rp &&
          group.chatMode == ContextMode.rp
      ? continueFrom!.worldbookOwnerId
      : '';
  if (inheritedBook.isNotEmpty) {
    worldbookOwnerId = inheritedBook;
  } else if (group.chatMode == ContextMode.rp) {
    final picked = await _pickWorldbook(context, group);
    if (picked == null) return;
    worldbookOwnerId = picked;
  }
  final conv = await GroupChatEngine.createConversation(
    group,
    worldbookOwnerId: worldbookOwnerId,
    continuedFrom: continueFrom?.id ?? '',
  );
  if (!context.mounted) return;
  await ChatBackdrop.warmGroup(context, group.id);
  if (!context.mounted) return;
  final route = PreparedPageRoute<void>(
    builder: (_) => GroupChatScreen(groupId: group.id, conversationId: conv.id),
  );
  final navigator = Navigator.of(context);
  await (replace ? navigator.pushReplacement(route) : navigator.push(route));
  final hasDraft = await ChatComposerDraftStore.has(
    ChatComposerDraftScope.groupConversation,
    conv.id,
  );
  if (await DatabaseGroupChatsExtension.getGroupMessageCount(conv.id) == 0 &&
      !hasDraft) {
    await DatabaseGroupChatsExtension.deleteGroupConversation(conv.id);
  }
}

/// 歷史裡只列真的聊過的窗口（或留著草稿的）。點開就退出的空窗口平常回來就刪；
/// 閃退、被系統收掉來不及刪的，也不會出現在歷史和首頁「繼續對話」裡。
Future<List<GroupConversation>> groupWindowsWorthListing(
  String groupId,
  List<GroupConversation> windows,
) async {
  final talked =
      await DatabaseGroupChatsExtension.getGroupConversationIdsWithMessages(
        groupId,
      );
  return <GroupConversation>[
    for (final conv in windows)
      if (talked.contains(conv.id) ||
          await ChatComposerDraftStore.has(
            ChatComposerDraftScope.groupConversation,
            conv.id,
          ))
        conv,
  ];
}

/// 疊起來的成員頭像：首頁群聊卡、角色頁群聊卡、歷史抽屜每列共用。
class GroupAvatarStack extends StatelessWidget {
  const GroupAvatarStack({
    super.key,
    required this.group,
    required this.charactersById,
    this.maxCount = GroupChat.maxMembers,
    this.size = 36,
  });

  final GroupChat group;
  final Map<String, Map<String, dynamic>> charactersById;
  final int maxCount;
  final double size;

  @override
  Widget build(BuildContext context) {
    final members = group.members.take(maxCount).toList();
    final overlap = size * 0.3;
    return SizedBox(
      width: size + max(0, members.length - 1) * (size - overlap),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < members.length; i++)
            Positioned(
              left: i * (size - overlap),
              child: _circle(charactersById[members[i].characterId]),
            ),
        ],
      ),
    );
  }

  Widget _circle(Map<String, dynamic>? row) {
    final avatarPath = (row?['avatar_path']?.toString() ?? '').trim();
    final hasAvatar = avatarPath.isNotEmpty && File(avatarPath).existsSync();
    final name = GroupChatEngine.memberDisplayName(row);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: YanciTheme.surfacePanel,
        border: Border.all(color: YanciTheme.surfacePanel, width: 2),
      ),
      child: CircleAvatar(
        radius: size / 2 - 2,
        backgroundColor: YanciTheme.accent.withValues(alpha: 0.18),
        backgroundImage: hasAvatar ? FileImage(File(avatarPath)) : null,
        child: hasAvatar
            ? null
            : Text(
                name.isNotEmpty ? name[0] : '?',
                style: YanciTheme.bodySmall.copyWith(
                  fontSize: size / 3,
                  color: YanciTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

/// 「小柏：讀詩吧」；群事件（改名、轉帳）本身就是一句完整的話，不加名字。
String _groupHistoryPreview(GroupMessage? message) {
  if (message == null) return '';
  final text = historyPreviewText(message.text);
  final speaker = message.speakerName.trim();
  if (text.isEmpty || message.eventKind.isNotEmpty || speaker.isEmpty) {
    return text;
  }
  return '$speaker：$text';
}

/// 群聊的歷史抽屜（跟單人同一個抽屜）。[onChanged]：開過窗口、刪過窗口後
/// 讓呼叫端刷新自己的群列表。
Future<void> showGroupHistoryDrawer(
  BuildContext context,
  GroupChat group, {
  AdaptiveSheetColors? colors,
  BackgroundPreset? preset,
  VoidCallback? onChanged,
}) async {
  Future<List<HistoryDrawerEntry>> load(String query) async {
    final found = query.isEmpty
        ? await DatabaseGroupChatsExtension.getGroupConversations(group.id)
        : await DatabaseGroupChatsExtension.searchGroupConversations(
            group.id,
            query,
          );
    final lastMessages = await DatabaseGroupChatsExtension.getLastGroupMessages(
      group.id,
    );
    final visible = await groupWindowsWorthListing(group.id, found);
    return <HistoryDrawerEntry>[
      for (final conv in visible)
        HistoryDrawerEntry(
          id: conv.id,
          title: conv.title.trim().isEmpty
              ? L.pick(
                  en: 'Untitled Group Chat',
                  zhTW: '未命名群聊窗口',
                  zhCN: '未命名群聊窗口',
                )
              : conv.title.trim(),
          preview: _groupHistoryPreview(lastMessages[conv.id]),
          updatedAt: conv.updatedAt,
          starred: conv.isStarred,
          badge: ContextModeLabel(
            mode: conv.chatMode,
            compact: true,
            color: colors?.palette?.secondary,
          ),
        ),
    ];
  }

  // 「在聊中」標在首頁「繼續對話」會接的那個窗口：這個群最近聊的。
  final windows = await groupWindowsWorthListing(
    group.id,
    await DatabaseGroupChatsExtension.getGroupConversations(group.id),
  );
  if (!context.mounted) return;
  final latest = windows.isEmpty
      ? null
      : windows.reduce((a, b) => b.updatedAt.isAfter(a.updatedAt) ? b : a);
  await showHistoryDrawer(
    context,
    load: load,
    currentId: latest?.id,
    colors: colors,
    preset: preset,
    emptyText: L.pick(
      en: 'No group chat history yet. Tap the heartbeat on Home to start!',
      zhTW: '這個群還沒有歷史窗口，點首頁中央心電圖開始第一場群聊吧！',
      zhCN: '这个群还没有历史窗口，点首页中央心电图开始第一场群聊吧！',
    ),
    onOpen: (entry) async {
      await ChatBackdrop.warmGroup(context, group.id);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        PreparedPageRoute<void>(
          builder: (_) =>
              GroupChatScreen(groupId: group.id, conversationId: entry.id),
        ),
      );
      onChanged?.call();
    },
    onNew: () async {
      await startGroupChatWindow(context, group);
      onChanged?.call();
    },
    onRename: (entry, title) =>
        DatabaseGroupChatsExtension.updateGroupConversationTitle(
          entry.id,
          title,
        ),
    onToggleStar: (entry) =>
        DatabaseGroupChatsExtension.setGroupConversationStarred(
          entry.id,
          !entry.starred,
        ),
    onDelete: (entry) async {
      await DatabaseGroupChatsExtension.deleteGroupConversation(entry.id);
      onChanged?.call();
    },
  );
}
