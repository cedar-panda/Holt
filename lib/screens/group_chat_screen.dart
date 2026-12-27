import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../services/api_adapter.dart';
import '../services/background_foreground_service.dart';
import '../services/background_preset_service.dart';
import '../services/chat_composer_draft_store.dart';
import '../services/group_chat_engine.dart';
import '../services/group_memory_service.dart';
import '../services/group_shell_ledger.dart';
import '../services/group_window_summary_service.dart';
import '../services/image_description_service.dart';
import '../services/image_service.dart';
import '../services/ios_reply_background_task.dart';
import '../services/locale_strings.dart';
import '../services/chat_long_screenshot_service.dart';
import '../services/scratch_service.dart';
import '../services/settings_manager.dart';
import '../services/sticker_service.dart';
import '../services/tool_feature_settings.dart';
import '../services/user_persona_service.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../utils/split_reply_parser.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/chat_backdrop.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_floating_pill.dart';
import '../widgets/context_mode_pill.dart' show ContextModeLabel, SegmentedPill;
import '../widgets/gradient_background.dart';
import '../widgets/group_chat_editor_sheet.dart';
import '../widgets/group_memory_card.dart';
import '../widgets/group_summary_sheet.dart';
import '../widgets/input_bar.dart';
import '../widgets/long_screenshot_options_sheet.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/pending_image_tray.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/shell_coin_icon.dart';
import '../widgets/sticker_picker_sheet.dart';
import '../widgets/sticker_preview_quality.dart';
import '../widgets/themed_notice.dart';
import '../widgets/thinking_sticky_capsule.dart';
import 'group_chat_launcher.dart';
import 'rp_worldbook_screen.dart';
import 'home_screen.dart' show HomeNotesSheetViewport;
import '../widgets/selection_handles.dart';

/// 多模型群聊對話頁面（2～5 名 AI 角色，各角色獨立模型、獨立 Cache 軌道與自主改群名／改群內名字）。
class GroupChatScreen extends StatefulWidget {
  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.conversationId,
  });

  final String groupId;
  final String conversationId;

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen>
    with WidgetsBindingObserver {
  // 版面常數與單聊（chat_screen.dart）一致：頂欄浮在訊息上、訊息視窗延伸到
  // 輸入框後方，邊緣用 ScrollEdgeFade 淡入淡出，不出現矩形裁切線。
  static const double _headerHeight = 56;
  static const double _composerViewportUnderlay = 56;
  static const double _listBottomBreathingSpace = 18;
  static const double _directorRowHeight = 48;

  /// 離底部多近算「正在看最新」：只有這時串流與鍵盤才自動貼底。
  static const double _followBottomThreshold = 96;

  final TextEditingController _inputCtrl = TextEditingController();
  late final ChatComposerDraftBinding _composerDraftBinding;
  final ScrollController _scrollCtrl = ScrollController();
  final ThinkingStickyController _thinkingSticky = ThinkingStickyController();

  GroupChat? _group;
  GroupConversation? _conversation;
  List<GroupMessage> _messages = <GroupMessage>[];
  Map<String, Map<String, dynamic>> _charactersById =
      <String, Map<String, dynamic>>{};
  Map<String, Map<String, dynamic>> _pinnedProfilesById =
      <String, Map<String, dynamic>>{};
  String _userName = '';
  String _userAvatarPath = '';
  bool _splitReplyEnabled = true;
  bool _showChatAvatar = false;
  bool _shellEconomyEnabled = false;
  bool _loading = true;

  /// 待發圖片（隨下一句一起送出）。
  final List<String> _pendingImagePaths = <String>[];
  StickerInfo? _pendingSticker;

  /// 圖片描述生成中的訊息。看不到圖的成員開口前會等它（有上限）。
  final Map<int, Future<void>> _imageDescriptionJobs = <int, Future<void>>{};

  /// 表情清單與表情描述：開窗時拍快照，窗內不變（表情清單在 window 層，
  /// 每加一張就重建 cache 是踩過三次的坑）。重開窗才重拍。
  Map<String, String> _stickerPromptByMember = const <String, String>{};
  Map<int, String> _stickerLabels = const <int, String>{};

  /// 每位成員自己能發的表情 ID；回覆裡不在這份的（例如 user 的表情）會被拿掉。
  Map<String, Set<int>> _ownStickerIdsByMember = const <String, Set<int>>{};

  /// 這個窗口的群摘要（列表裡「群摘要已記錄」分隔線用，掛在 toMessageId 那條後面）。
  List<GroupWindowSummary> _windowSummaries = const <GroupWindowSummary>[];

  /// 這個窗口寫下的群記憶，掛在寫下它的那條訊息後面（點一下快捷編輯）。
  Map<int, List<GroupMemory>> _memoriesByMessageId = <int, List<GroupMemory>>{};

  /// 手動摘要：選取模式與已選訊息。
  bool _selectingForSummary = false;
  final Set<int> _selectedForSummary = <int>{};
  bool _summaryBusy = false;
  bool _capturingScreenshot = false;
  bool _generating = false;
  bool _canContinueFromWindow = false;
  GroupConversation? _continuedSourceWindow;
  String _continuedSourcePreview = '';
  String? _mentionQuery;
  int _mentionStartOffset = -1;

  /// 每輪接話隊列的身分。停止／離開時遞增，舊隊列遲到的串流與錯誤一律丟棄；
  /// 用單一 bool 時，停止後立刻再發送會把舊隊列「復活」。
  int _queueToken = 0;
  ApiAdapter? _activeAdapter;

  // 正在串流回覆的成員資訊
  String? _streamingCharId;
  String _streamingCharName = '';
  String _streamingModelLabel = '';
  String _streamingText = '';

  /// 這位成員開始等回覆的時間；等待計時讀它，捲出畫面也照樣算。
  DateTime? _streamingStartedAt;

  bool _showJumpToLatest = false;

  /// 群聊專屬背景；不用圖時為 null。
  BackgroundPreset? _boundBackgroundPreset;
  ChatBubblePalette? _boundChatPalette;
  BackgroundForegroundPalette? _boundChatForeground;

  // 直接壓在聊天背景上的字：有自訂背景取背景圖算出來的字色。
  Color get _inkPrimary =>
      _boundChatForeground?.primary ?? YanciTheme.textPrimary;
  Color get _inkSecondary =>
      _boundChatForeground?.secondary ?? YanciTheme.textSecondary;
  Color get _inkAccent => _boundChatForeground?.primary ?? YanciTheme.accent;

  /// 自己有底的提示（膠囊、卡片）用的配色；null＝照主題色。
  ChatAdaptiveColors? get _noticeColors =>
      ChatBackgroundPresetScope.adaptiveColorsFor(
        _boundBackgroundPreset,
        _boundChatPalette,
      );

  @override
  void initState() {
    super.initState();
    final backdrop = ChatBackdrop.peekGroup(widget.groupId);
    if (backdrop != null) _applyBackdrop(backdrop);
    _composerDraftBinding = ChatComposerDraftBinding(
      scope: ChatComposerDraftScope.groupConversation,
      conversationId: widget.conversationId,
      controller: _inputCtrl,
    );
    _inputCtrl.addListener(_handleComposerTextChange);
    _scrollCtrl.addListener(_handleScroll);
    unawaited(_composerDraftBinding.restore());
    WidgetsBinding.instance.addObserver(this);
    BackgroundPresetService.revision.addListener(_handleGroupBackgroundChanged);
    unawaited(_loadGroupBackground());
    unawaited(_loadAll());
  }

  @override
  void dispose() {
    BackgroundPresetService.revision.removeListener(
      _handleGroupBackgroundChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _queueToken++;
    _activeAdapter?.cancelActive();
    _inputCtrl.removeListener(_handleComposerTextChange);
    _composerDraftBinding.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _thinkingSticky.dispose();
    super.dispose();
  }

  /// 鍵盤升起讓視窗變矮時，原本貼底就繼續貼底，最後幾條不被輸入框蓋住。
  @override
  void didChangeMetrics() {
    if (_isNearBottom) _scrollToBottom(immediate: true);
  }

  void _handleGroupBackgroundChanged() {
    unawaited(_loadGroupBackground());
  }

  Future<void> _loadGroupBackground() async {
    final backdrop = await ChatBackdrop.forGroup(widget.groupId);
    if (!mounted) return;
    setState(() => _applyBackdrop(backdrop));
  }

  void _applyBackdrop(ChatBackdrop backdrop) {
    _boundBackgroundPreset = backdrop.preset;
    _boundChatPalette = backdrop.palette;
    _boundChatForeground = backdrop.foreground;
  }

  /// 同單聊 `splitReplyActiveForStyle`：AI 平鋪模式暫停多氣泡顯示。
  bool get _splitDisplayActive =>
      _splitReplyEnabled && !YanciTheme.aiBubbleFlat;

  String _memberDisplay(GroupChatMember member) {
    return GroupChatEngine.memberInGroupDisplayName(
      _charactersById[member.characterId],
      groupNickname: member.groupNickname,
    );
  }

  Future<void> _loadAll() async {
    final group = await DatabaseGroupChatsExtension.getGroupChat(
      widget.groupId,
    );
    final conv = await DatabaseGroupChatsExtension.getGroupConversation(
      widget.conversationId,
    );
    // 先補完上次閃退沒走完的轉帳／紅包，再讀訊息，事件才會出現在列表裡。
    await GroupShellLedger.recover(widget.conversationId);
    final msgs = await DatabaseGroupChatsExtension.getGroupMessages(
      widget.conversationId,
    );
    final chars = await DatabaseHelper.getCharacters();
    final splitOn = await MemorySettings.getSplitReply();
    final showAvatar = await UserSettings.getShowChatAvatar();
    // 用窗口開窗時綁定的身分，不是現在「我的」選中的身分：
    // prompt 的 profile 區已凍結這個人，名字若跟著切換會讓整段歷史改寫。
    final persona =
        (conv == null
            ? null
            : await UserPersonaService.getPersona(
                conv.userPersonaId,
                includeArchived: true,
              )) ??
        await UserPersonaService.selectedPersona();
    final toolFeatures = await ToolFeatureSettings.load();
    final stickerPrompts = <String, String>{};
    final stickerLabels = <int, String>{};
    final ownStickerIds = <String, Set<int>>{};
    void addLabels(List<StickerInfo> stickers) {
      for (final sticker in stickers) {
        final label = <String?>[sticker.line, sticker.mood, sticker.tags]
            .firstWhere(
              (value) => value != null && value.trim().isNotEmpty,
              orElse: () => '',
            )!
            .trim();
        if (label.isNotEmpty) stickerLabels[sticker.id] = label;
      }
    }

    addLabels(
      await StickerService.getStickers(
        characterId: StickerService.legacyDefaultBucket,
      ),
    );
    addLabels(await StickerService.getUserStickers(userPersonaId: persona.id));
    for (final m in group?.members ?? const <GroupChatMember>[]) {
      stickerPrompts[m.characterId] = toolFeatures.stickersEnabled
          ? await StickerService.buildStickerPrompt(
              characterId: m.characterId,
              userPersonaId: persona.id,
            )
          : '';
      final own = await StickerService.ownStickersFor(m.characterId);
      ownStickerIds[m.characterId] = <int>{for (final st in own) st.id};
      addLabels(own);
    }
    final summaries = await DatabaseGroupChatsExtension.getGroupWindowSummaries(
      widget.conversationId,
    );
    final memoryMarkers = group == null
        ? <int, List<GroupMemory>>{}
        : _placeMemories(
            msgs,
            await DatabaseGroupChatsExtension.getGroupMemories(group.id),
          );
    if (!mounted) return;
    await pageEntranceSettled(context);
    if (!mounted) return;

    final charsMap = <String, Map<String, dynamic>>{
      for (final c in chars) (c['id']?.toString() ?? ''): c,
    };
    final rawPinned = conv?.decodePinnedMemberProfiles() ?? const {};
    final pinnedMap = <String, Map<String, dynamic>>{};
    for (final entry in rawPinned.entries) {
      if (entry.value is Map) {
        pinnedMap[entry.key] = Map<String, dynamic>.from(entry.value as Map);
      }
    }

    setState(() {
      _group = group;
      _conversation = conv;
      _messages = List<GroupMessage>.from(msgs);
      _charactersById = charsMap;
      _pinnedProfilesById = pinnedMap;
      _userName = persona.displayName.trim();
      _userAvatarPath = persona.avatarPath.trim();
      _splitReplyEnabled = splitOn;
      _showChatAvatar = showAvatar;
      _shellEconomyEnabled = toolFeatures.shellEconomyEnabled;
      _stickerPromptByMember = stickerPrompts;
      _stickerLabels = stickerLabels;
      _ownStickerIdsByMember = ownStickerIds;
      _windowSummaries = summaries;
      _memoriesByMessageId = memoryMarkers;
      _loading = false;
    });
    _scrollToBottom(immediate: true, force: true);
    unawaited(revealPreparedPage(context));
    if (msgs.isEmpty && group != null) {
      unawaited(_checkCanContinueFromWindow(group, conv));
    }
  }

  Future<void> _checkCanContinueFromWindow(
    GroupChat group, [
    GroupConversation? conv,
  ]) async {
    final all = await DatabaseGroupChatsExtension.getGroupConversations(
      group.id,
    );
    final worth = await groupWindowsWorthListing(group.id, all);
    final hasOther = worth.any((w) => w.id != widget.conversationId);
    final activeConv = conv ?? _conversation;
    final sourceId = activeConv?.continuedFrom.trim() ?? '';
    GroupConversation? sourceWindow;
    var sourcePreview = '';
    if (sourceId.isNotEmpty) {
      for (final w in all) {
        if (w.id == sourceId) {
          sourceWindow = w;
          break;
        }
      }
      sourceWindow ??= await DatabaseGroupChatsExtension.getGroupConversation(
        sourceId,
      );
      if (sourceWindow != null) {
        final lastMessages =
            await DatabaseGroupChatsExtension.getLastGroupMessages(group.id);
        sourcePreview = lastMessages[sourceWindow.id]?.text.trim() ?? '';
      }
    }
    if (!mounted) return;
    setState(() {
      _canContinueFromWindow = hasOther;
      _continuedSourceWindow = sourceWindow;
      _continuedSourcePreview = sourcePreview;
    });
  }

  void _handleComposerTextChange() {
    final selection = _inputCtrl.selection;
    final text = _inputCtrl.text;
    if (!selection.isValid || !selection.isCollapsed) {
      if (_mentionQuery != null) {
        setState(() {
          _mentionQuery = null;
          _mentionStartOffset = -1;
        });
      }
      return;
    }
    final cursor = selection.baseOffset.clamp(0, text.length);
    final before = text.substring(0, cursor);
    final atIndex = before.lastIndexOf('@');
    if (atIndex >= 0) {
      // 前面不必有空格，句子中間直接打 @ 就能選；後面接的字對不上任何成員時，
      // 接話列會自己換回原本那排。
      final query = before.substring(atIndex + 1);
      if (!RegExp(r'\s').hasMatch(query)) {
        if (_mentionQuery != query || _mentionStartOffset != atIndex) {
          setState(() {
            _mentionQuery = query;
            _mentionStartOffset = atIndex;
          });
        }
        return;
      }
    }
    if (_mentionQuery != null) {
      setState(() {
        _mentionQuery = null;
        _mentionStartOffset = -1;
      });
    }
  }

  void _applyMentionChoice(GroupChatMember member) {
    final query = _mentionQuery;
    final start = _mentionStartOffset;
    if (query == null || start < 0) return;
    final text = _inputCtrl.text;
    final end = (start + 1 + query.length).clamp(0, text.length);
    final insertion = '@${_memberDisplay(member)} ';
    final nextText = text.replaceRange(start, end, insertion);
    final nextCursor = start + insertion.length;
    _inputCtrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    setState(() {
      _mentionQuery = null;
      _mentionStartOffset = -1;
    });
  }

  bool get _isNearBottom {
    if (!_scrollCtrl.hasClients) return true;
    final position = _scrollCtrl.position;
    return position.maxScrollExtent - position.pixels <= _followBottomThreshold;
  }

  void _handleScroll() {
    if (!_scrollCtrl.hasClients) return;
    final position = _scrollCtrl.position;
    final show =
        position.maxScrollExtent - position.pixels >
        JumpToLatestButton.showBeyond;
    if (show != _showJumpToLatest) setState(() => _showJumpToLatest = show);
  }

  /// 長窗口的列表邊捲邊排版，高度要好幾幀才量準，跳一次會停在半路。
  static const int _maxSettlePasses = 8;

  /// 預設只在使用者本來就在底部時跟隨；往上翻舊訊息時不被串流拉回。
  /// 自己發送、剛開窗、按一鍵到底用 [force]；再加 [immediate] 會補跳到真正的底。
  void _scrollToBottom({
    bool immediate = false,
    bool force = false,
    int settlePass = 0,
  }) {
    if (!force && !_isNearBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final position = _scrollCtrl.position;
      // 補跳途中手指已經在滑，就不搶。
      if (settlePass > 0 &&
          position.userScrollDirection != ScrollDirection.idle) {
        return;
      }
      if (!immediate) {
        _scrollCtrl.animateTo(
          position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      _scrollCtrl.jumpTo(position.maxScrollExtent);
      if (force && settlePass < _maxSettlePasses) {
        _scrollToBottom(
          immediate: true,
          force: true,
          settlePass: settlePass + 1,
        );
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  void _stopGeneration() {
    if (!_generating) return;
    _queueToken++;
    _activeAdapter?.cancelActive();
    unawaited(IosReplyBackgroundTask.releasePrepared(widget.conversationId));
    setState(() {
      _generating = false;
      _streamingCharId = null;
      _streamingText = '';
    });
  }

  Future<void> _sendUserMessage(String raw) async {
    final rawTrimmed = raw.trim();
    var text = rawTrimmed;
    final pickedImages = List<String>.of(_pendingImagePaths);
    final pendingSticker = _pendingSticker;
    if (pendingSticker != null) {
      final tag = '[sticker:${pendingSticker.id}]';
      text = text.isEmpty ? tag : '$text\n$tag';
    }
    if ((text.isEmpty && pickedImages.isEmpty) || _generating) return;
    final group = _group;
    final conv = _conversation;
    if (group == null || conv == null) return;

    if (pickedImages.isNotEmpty || pendingSticker != null) {
      setState(() {
        _pendingImagePaths.clear();
        _pendingSticker = null;
      });
    }
    // 挑圖給的是暫存路徑，先複製進 App 目錄，訊息才不會之後變成破圖。
    final imagePaths = pickedImages.isEmpty
        ? const <String>[]
        : await Future.wait(pickedImages.map(ImageService.copyToAppDir));
    final now = DateTime.now();
    final userMsg = GroupMessage(
      conversationId: conv.id,
      groupId: group.id,
      speakerName: _userName,
      text: text,
      imagePaths: imagePaths,
      isUser: true,
      createdAt: now,
    );
    final insertedId = await DatabaseGroupChatsExtension.insertGroupMessage(
      userMsg,
    );
    if (!mounted) return;
    if (rawTrimmed.isNotEmpty && _inputCtrl.text.trim() == rawTrimmed) {
      _inputCtrl.clear();
    }
    final saved = userMsg.copyWith(id: insertedId);
    setState(() => _messages.add(saved));
    if (imagePaths.isNotEmpty) _startImageDescription(saved);
    if (conv.title.trim().isEmpty && text.isNotEmpty) {
      final autoTitle = text.length > 22 ? '${text.substring(0, 22)}…' : text;
      unawaited(
        DatabaseGroupChatsExtension.updateGroupConversationTitle(
          conv.id,
          autoTitle,
        ),
      );
    }
    _scrollToBottom(force: true);

    final responders = GroupChatEngine.selectRespondersForTurn(
      group: group,
      userText: text,
      charactersById: _charactersById,
      history: _messages,
    );
    await _runRespondersQueue(responders);
  }

  /// 輸入框空著就請這位先開口；已經打了字就把 @名字 寫進游標的位置。
  Future<void> _inviteMemberToSpeak(GroupChatMember member) async {
    if (_inputCtrl.text.trim().isNotEmpty) {
      _insertMention(member);
      return;
    }
    if (_generating) return;
    await _runRespondersQueue(<GroupChatMember>[member]);
  }

  void _insertMention(GroupChatMember member) {
    final text = _inputCtrl.text;
    final selection = _inputCtrl.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final insertion = '@${_memberDisplay(member)} ';
    _inputCtrl.value = TextEditingValue(
      text: text.replaceRange(start, end, insertion),
      selection: TextSelection.collapsed(offset: start + insertion.length),
    );
  }

  Future<void> _continueBanter() async {
    if (_generating || _group == null) return;
    final responders = GroupChatEngine.selectRespondersForTurn(
      group: _group!,
      userText: '',
      charactersById: _charactersById,
      history: _messages,
    );
    await _runRespondersQueue(responders);
  }

  Future<void> _applyCharacterGroupActions({
    required GroupChatMember member,
    required ParsedMemberGroupActions actions,
    int? replyMessageId,
  }) async {
    var currentGroup = _group;
    final conv = _conversation;
    if (currentGroup == null || conv == null) return;

    final liveMember = currentGroup.memberFor(member.characterId) ?? member;
    var actorLabel = _memberDisplay(liveMember);

    // 1. 角色主動改自己的群內名字（<group_nick>）
    final nextNick = actions.newGroupNickname?.trim() ?? '';
    if (nextNick.isNotEmpty && nextNick != liveMember.groupNickname.trim()) {
      final previousLabel = actorLabel;
      final refreshed =
          await DatabaseGroupChatsExtension.updateMemberGroupNickname(
            groupId: currentGroup.id,
            characterId: member.characterId,
            groupNickname: nextNick,
          );
      final eventMsg = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
        groupId: currentGroup.id,
        conversationId: conv.id,
        actorCharacterId: member.characterId,
        actorName: nextNick,
        eventKind: GroupMessage.eventMemberNick,
        text: L.pick(
          en: '$previousLabel changed their group nickname to "$nextNick"',
          zhTW: '$previousLabel 將自己的群暱稱改為「$nextNick」',
          zhCN: '$previousLabel 将自己的群昵称改为「$nextNick」',
        ),
      );
      if (refreshed != null) currentGroup = refreshed;
      actorLabel = nextNick;
      if (mounted) {
        setState(() {
          _group = currentGroup;
          if (eventMsg != null) _messages.add(eventMsg);
        });
      }
    }

    // 2. 角色主動改群聊名稱（<group_rename>）
    final nextGroupName = actions.newGroupName?.trim() ?? '';
    if (nextGroupName.isNotEmpty && nextGroupName != currentGroup.name.trim()) {
      final oldName = currentGroup.name;
      final refreshed = await DatabaseGroupChatsExtension.renameGroupChat(
        groupId: currentGroup.id,
        newName: nextGroupName,
      );
      final eventMsg = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
        groupId: currentGroup.id,
        conversationId: conv.id,
        actorCharacterId: member.characterId,
        actorName: actorLabel,
        eventKind: GroupMessage.eventGroupRename,
        text: L.pick(
          en: '$actorLabel renamed the group from "$oldName" to "$nextGroupName"',
          zhTW: '$actorLabel 將群聊名稱從「$oldName」改為「$nextGroupName」',
          zhCN: '$actorLabel 将群聊名称从「$oldName」改为「$nextGroupName」',
        ),
      );
      if (refreshed != null) currentGroup = refreshed;
      if (mounted) {
        setState(() {
          _group = currentGroup;
          if (eventMsg != null) _messages.add(eventMsg);
        });
      }
    }

    // 3. 角色幫 user 改群暱稱（<group_user_nick>，群設定可關）
    final nextUserNick = actions.newUserNickname?.trim() ?? '';
    if (currentGroup.allowCharUserNick &&
        nextUserNick.isNotEmpty &&
        nextUserNick != currentGroup.userNickname.trim()) {
      final refreshed =
          await DatabaseGroupChatsExtension.updateGroupChatSettings(
            groupId: currentGroup.id,
            userNickname: nextUserNick,
          );
      final eventMsg = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
        groupId: currentGroup.id,
        conversationId: conv.id,
        actorCharacterId: member.characterId,
        actorName: actorLabel,
        eventKind: GroupMessage.eventUserNick,
        text: L.pick(
          en: '$actorLabel changed $_userGroupLabel\'s group nickname to "$nextUserNick"',
          zhTW: '$actorLabel 把 $_userGroupLabel 的群暱稱改為「$nextUserNick」',
          zhCN: '$actorLabel 把 $_userGroupLabel 的群昵称改为「$nextUserNick」',
        ),
      );
      if (refreshed != null) currentGroup = refreshed;
      if (mounted) {
        setState(() {
          _group = currentGroup;
          if (eventMsg != null) _messages.add(eventMsg);
        });
      }
    }

    // 4. 撤回自己的一顆氣泡（<group_unsend>）
    for (final snippet in actions.unsendSnippets) {
      await _unsendOwnBubble(
        member: liveMember,
        actorLabel: actorLabel,
        snippet: snippet,
      );
    }

    // 5. 寫入群聊共同記憶（<group_memo>）
    if (actions.groupMemories.isNotEmpty) {
      final savedMemories = <GroupMemory>[];
      final now = DateTime.now();
      final aliases = await GroupMemoryService.groupAliases(currentGroup);
      for (final memo in actions.groupMemories) {
        final saved = await DatabaseGroupChatsExtension.insertGroupMemory(
          GroupMemory(
            groupId: currentGroup.id,
            conversationId: conv.id,
            actorCharacterId: member.characterId,
            content: memo,
            aboutIds: GroupMemoryService.aboutIdsFor(memo, aliases),
            createdAt: now,
            updatedAt: now,
          ),
        );
        if (saved != null) savedMemories.add(saved);
      }
      // 跟單聊「摘要已記錄」一樣：掛在這則回覆後面，點一下就能改。
      final anchorId =
          replyMessageId ?? (_messages.isEmpty ? null : _messages.last.id);
      if (savedMemories.isNotEmpty && anchorId != null && mounted) {
        setState(() {
          (_memoriesByMessageId[anchorId] ??= <GroupMemory>[]).addAll(
            savedMemories,
          );
        });
      }
    }
  }

  Future<void> _runRespondersQueue(List<GroupChatMember> responders) async {
    final conv = _conversation;
    if (_group == null || conv == null || responders.isEmpty) return;

    final token = ++_queueToken;
    bool cancelled() => !mounted || token != _queueToken;
    setState(() => _generating = true);
    // 排隊回覆可能要好幾分鐘，切出去時先借背景時間，不然會整隊停在半路。
    unawaited(IosReplyBackgroundTask.prepare(conv.id));
    final queue = List<GroupChatMember>.of(responders);
    var chained = 0;
    // 一輪裡多人失敗（多半是同一個斷網／額度問題）只在最後報一次，不逐人彈。
    final failedNames = <String>[];
    Object? lastError;

    try {
      while (queue.isNotEmpty) {
        final target = queue.removeAt(0);
        if (cancelled()) break;
        final activeGroup = _group;
        if (activeGroup == null) break;
        final member = activeGroup.memberFor(target.characterId) ?? target;
        final displayName = _memberDisplay(member);
        final route = await GroupChatEngine.resolveMemberRoute(member);
        if (cancelled()) break;
        if (_imageDescriptionJobs.isNotEmpty &&
            await GroupChatEngine.routeIsTextOnly(route)) {
          await _awaitImageDescriptions();
          if (cancelled()) break;
        }

        setState(() {
          _streamingCharId = member.characterId;
          _streamingCharName = displayName;
          _streamingModelLabel = _badgeFor(route.model);
          _streamingText = '';
          _streamingStartedAt = DateTime.now();
        });
        _scrollToBottom();

        try {
          final result = await GroupChatEngine.streamMemberReply(
            group: activeGroup,
            conversation: conv,
            member: member,
            pinnedProfilesById: _pinnedProfilesById,
            liveCharactersById: _charactersById,
            history: List<GroupMessage>.from(_messages),
            userName: _userName,
            splitReplyEnabled: _splitReplyEnabled,
            stickerPrompt: _stickerPromptByMember[member.characterId] ?? '',
            stickerLabels: _stickerLabels,
            allowedStickerIds:
                _ownStickerIdsByMember[member.characterId] ?? const <int>{},
            onAdapterReady: (adapter) => _activeAdapter = adapter,
            onDelta: (partial) {
              if (cancelled()) return;
              setState(() => _streamingText = partial);
              _scrollToBottom();
            },
          );
          _activeAdapter = null;
          if (cancelled()) break;

          int? replyId;
          // 只剩思考（例如後半段是代別人說話被截掉）也算沒說話：存了就是一顆空氣泡。
          if (VisibleModelOutput.finalOnly(result.text).isNotEmpty) {
            final aiMsg = GroupMessage(
              conversationId: conv.id,
              groupId: activeGroup.id,
              speakerCharacterId: member.characterId,
              speakerName: displayName,
              provider: result.provider,
              model: result.model,
              text: result.text,
              cacheHit: result.cacheHit,
              isUser: false,
              createdAt: DateTime.now(),
            );
            final id = await DatabaseGroupChatsExtension.insertGroupMessage(
              aiMsg,
            );
            if (cancelled()) break;
            replyId = id;
            setState(() {
              _messages.add(aiMsg.copyWith(id: id));
              _streamingCharId = null;
              _streamingText = '';
            });
          } else {
            setState(() {
              _streamingCharId = null;
              _streamingText = '';
            });
          }

          await _applyCharacterGroupActions(
            member: member,
            actions: result.actions,
            replyMessageId: replyId,
          );
          chained += _queueFollowUps(
            queue,
            replyText: result.text,
            speakerCharacterId: member.characterId,
            budget: GroupChatEngine.maxChainedRepliesPerTurn - chained,
          );
          HapticFeedback.lightImpact();
          _scrollToBottom();
        } catch (e) {
          _activeAdapter = null;
          // cancelled() 已含 mounted，但 analyzer 要看到直接的 mounted 檢查。
          if (!mounted || cancelled()) break;
          failedNames.add(displayName);
          lastError = e;
        }
      }
      if (failedNames.isNotEmpty && mounted && !cancelled()) {
        showThemedPillNotice(
          context,
          colors: _noticeColors,
          L.pick(
            en: '${failedNames.join(', ')} failed to reply: $lastError',
            zhTW: '${failedNames.join('、')} 回覆失敗：$lastError',
            zhCN: '${failedNames.join('、')} 回复失败：$lastError',
          ),
          tone: ThemedNoticeTone.error,
          duration: const Duration(seconds: 3),
        );
      }
    } finally {
      // 只有仍是目前隊列才收尾；停止後又開的新隊列不能被舊的 finally 關掉。
      if (token == _queueToken) {
        unawaited(
          IosReplyBackgroundTask.releasePrepared(
            conv.id,
            success: failedNames.isEmpty,
          ),
        );
      }
      if (!cancelled()) {
        _activeAdapter = null;
        setState(() {
          _generating = false;
          _streamingCharId = null;
          _streamingText = '';
        });
        unawaited(_maybeWriteIntervalSummary());
      }
    }
  }

  Map<String, String> get _memberNamesById => GroupChatEngine.memberNamesFor(
    _group!,
    pinnedProfilesById: _pinnedProfilesById,
    liveCharactersById: _charactersById,
  );

  /// 聊滿 N 條寫一段群摘要（N 跟全域，或群摘要面板裡設的這個群自己的）。
  /// 成員裡有人走緩存就用緩存那個數。背景跑，不擋下一句。
  Future<void> _maybeWriteIntervalSummary() async {
    final group = _group;
    final conv = _conversation;
    if (group == null || conv == null) return;
    var useCache = false;
    for (final m in group.members) {
      final route = await GroupChatEngine.resolveMemberRoute(m);
      if (GroupChatEngine.memberUsesCache(m, route)) {
        useCache = true;
        break;
      }
    }
    final interval = await GroupWindowSummaryService.intervalFor(
      group,
      useCache: useCache,
    );
    try {
      final written = await GroupWindowSummaryService.maybeWriteByInterval(
        group: group,
        conversation: conv,
        messages: List<GroupMessage>.from(_messages),
        interval: interval,
        userName: _userName,
        memberNamesById: _memberNamesById,
      );
      if (written.isEmpty || !mounted) return;
      setState(
        () => _windowSummaries = <GroupWindowSummary>[
          ..._windowSummaries,
          ...written,
        ],
      );
    } catch (e) {
      // 摘要失敗不擋聊天：下一輪或截歷史時再補。
      debugPrint('group interval summary failed: $e');
    }
  }

  /// 把這個窗口寫下的群記憶掛到「寫下時最後一條訊息」後面。
  static Map<int, List<GroupMemory>> _placeMemories(
    List<GroupMessage> messages,
    List<GroupMemory> memories,
  ) {
    final placed = <int, List<GroupMemory>>{};
    final conversationId = messages.isEmpty
        ? ''
        : messages.first.conversationId;
    for (final memory in memories.reversed) {
      if (memory.conversationId != conversationId) continue;
      GroupMessage? anchor;
      for (final m in messages) {
        if (m.id == null || m.createdAt.isAfter(memory.createdAt)) break;
        anchor = m;
      }
      if (anchor != null) (placed[anchor.id!] ??= <GroupMemory>[]).add(memory);
    }
    return placed;
  }

  void _startImageDescription(GroupMessage msg) {
    final id = msg.id;
    if (id == null) return;
    Future<void> job() async {
      try {
        final urls = <String>[
          for (final path in msg.imagePaths)
            await ImageService.toBase64DataUrl(path) ?? '',
        ];
        final descriptions = await ImageDescriptionService.describeDataUrls(
          urls,
        );
        if (descriptions.isEmpty) return;
        await DatabaseGroupChatsExtension.updateGroupMessageImageDescriptions(
          id,
          descriptions,
        );
        if (!mounted) return;
        setState(() {
          final index = _messages.indexWhere((m) => m.id == id);
          if (index >= 0) {
            _messages[index] = _messages[index].copyWith(
              imageDescriptions: descriptions,
            );
          }
        });
      } catch (e) {
        // 描述失敗不擋聊天：看不到圖的成員會看到「[圖片]」佔位。
        debugPrint('group image description failed: $e');
      }
    }

    _imageDescriptionJobs[id] = job().whenComplete(
      () => _imageDescriptionJobs.remove(id),
    );
  }

  /// 看不到圖的成員開口前等描述；最多等單聊同一個時限，超時就先用佔位送出。
  Future<void> _awaitImageDescriptions() async {
    final jobs = _imageDescriptionJobs.values.toList(growable: false);
    if (jobs.isEmpty) return;
    try {
      await Future.wait(
        jobs,
      ).timeout(ImageDescriptionService.historyWaitTimeout);
    } on TimeoutException {
      debugPrint('group image description still pending; sending placeholder');
    }
  }

  void _addPendingImages(List<String> paths) {
    setState(() {
      for (final path in paths) {
        if (_pendingImagePaths.length >= PendingImageTray.maxImages) break;
        if (!_pendingImagePaths.contains(path)) _pendingImagePaths.add(path);
      }
    });
  }

  String get _personaId => _conversation?.userPersonaId ?? 'default';

  String get _userLabel =>
      _userName.isEmpty ? L.pick(en: 'You', zhTW: '你', zhCN: '你') : _userName;

  /// user 在群裡顯示的名字：有群暱稱用群暱稱。
  String get _userGroupLabel {
    final nick = _group?.userNickname.trim() ?? '';
    return nick.isNotEmpty ? nick : _userLabel;
  }

  bool _guardBusy() {
    if (!_generating) return false;
    showThemedPillNotice(
      context,
      colors: _noticeColors,
      L.pick(
        en: 'Wait for the current replies to finish.',
        zhTW: '等這一輪接完再發喔',
        zhCN: '等这一轮接完再发哦',
      ),
      duration: const Duration(seconds: 2),
    );
    return true;
  }

  /// 表情包：選了掛在輸入框上，跟單聊同一個選擇器。
  Future<void> _openStickerPicker() async {
    if (_guardBusy()) return;
    final picked = await showStickerPicker(context, userPersonaId: _personaId);
    if (picked == null || !mounted) return;
    setState(() => _pendingSticker = picked);
  }

  Future<void> _openTransferSheet() => _openShellSheet(luckyPacket: false);

  Future<void> _openLuckyPacketSheet() => _openShellSheet(luckyPacket: true);

  Future<void> _openShellSheet({required bool luckyPacket}) async {
    final group = _group;
    if (group == null || _guardBusy()) return;
    final balance = await ScratchService.getUserCoins(_personaId);
    if (!mounted) return;
    final request = await showModalBottomSheet<_ShellRequest>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _GroupShellSheet(
        luckyPacket: luckyPacket,
        balance: balance,
        members: group.members,
        memberName: _memberDisplay,
      ),
    );
    if (request == null || !mounted) return;
    if (luckyPacket) {
      await _sendLuckyPacket(request.amount, request.count);
    } else if (request.recipient != null) {
      await _sendShellTransfer(request.recipient!, request.amount);
    }
  }

  /// 扣款、入帳與群聊事件一起成立；閃退恢復見 [GroupShellLedger]。
  Future<bool> _settleShells({
    required Map<String, int> memberShares,
    required String eventKind,
    required String eventText,
  }) async {
    final group = _group;
    final conv = _conversation;
    if (group == null || conv == null) return false;
    final settled = await GroupShellLedger.settle(
      groupId: group.id,
      conversationId: conv.id,
      actorName: _userLabel,
      userAccountId: await ScratchService.prepareUserAccountId(_personaId),
      memberShares: memberShares,
      eventKind: eventKind,
      eventText: eventText,
    );
    if (!settled.funded) {
      if (mounted) {
        showThemedPillNotice(
          context,
          colors: _noticeColors,
          L.pick(en: 'Not enough shells', zhTW: '貝殼不夠了', zhCN: '贝壳不够了'),
          tone: ThemedNoticeTone.error,
          duration: const Duration(seconds: 2),
        );
      }
      return false;
    }
    final event = settled.event;
    if (!mounted) return true;
    if (event != null) setState(() => _messages.add(event));
    HapticFeedback.mediumImpact();
    _scrollToBottom(force: true);
    return true;
  }

  Future<void> _sendShellTransfer(GroupChatMember member, int amount) async {
    final name = _memberDisplay(member);
    final ok = await _settleShells(
      memberShares: <String, int>{member.characterId: amount},
      eventKind: GroupMessage.eventShellTransfer,
      eventText: L.pick(
        en: '$_userLabel sent $amount shells to $name',
        zhTW: '$_userLabel 轉給 $name $amount 貝殼',
        zhCN: '$_userLabel 转给 $name $amount 贝壳',
      ),
    );
    if (ok && mounted) await _runRespondersQueue(<GroupChatMember>[member]);
  }

  /// 拼手氣紅包：發出當下就隨機分給其中幾位，結果寫成群聊事件，
  /// 每位成員下一輪都從歷史裡看到誰搶了多少。手氣最佳的先開口。
  Future<void> _sendLuckyPacket(int total, int count) async {
    final group = _group;
    if (group == null) return;
    final recipients = List<GroupChatMember>.of(group.members)..shuffle();
    final picked = recipients.take(count).toList(growable: false);
    final shares = GroupChatEngine.splitLuckyPacket(total, picked.length);
    var bestIndex = 0;
    for (var i = 1; i < shares.length; i++) {
      if (shares[i] > shares[bestIndex]) bestIndex = i;
    }
    final best = L.pick(en: ' (luckiest)', zhTW: '（手氣最佳）', zhCN: '（手气最佳）');
    final breakdown = [
      for (var i = 0; i < picked.length; i++)
        '${_memberDisplay(picked[i])} ${shares[i]}${i == bestIndex ? best : ''}',
    ].join(L.pick(en: ', ', zhTW: '、', zhCN: '、'));
    final ok = await _settleShells(
      memberShares: <String, int>{
        for (var i = 0; i < picked.length; i++)
          picked[i].characterId: shares[i],
      },
      eventKind: GroupMessage.eventLuckyPacket,
      eventText: L.pick(
        en: '$_userLabel sent a $total-shell lucky red packet ($count shares): $breakdown',
        zhTW: '$_userLabel 發了 $total 貝殼拼手氣紅包（$count 份）：$breakdown',
        zhCN: '$_userLabel 发了 $total 贝壳拼手气红包（$count 份）：$breakdown',
      ),
    );
    if (ok && mounted) {
      await _runRespondersQueue(<GroupChatMember>[picked[bestIndex]]);
    }
  }

  /// 這句裡被 @／提到的群友插到隊列最前面，緊接著回這一句。
  /// 已在隊列後面的人只是提前，不佔連鎖名額。回傳新增了幾棒。
  int _queueFollowUps(
    List<GroupChatMember> queue, {
    required String replyText,
    required String speakerCharacterId,
    required int budget,
  }) {
    final group = _group;
    if (group == null || budget <= 0 || replyText.trim().isEmpty) return 0;
    final followUps = GroupChatEngine.followUpsFromReply(
      replyText: replyText,
      speakerCharacterId: speakerCharacterId,
      group: group,
      charactersById: _charactersById,
    );
    var added = 0;
    var insertAt = 0;
    for (final next in followUps) {
      final queuedAt = queue.indexWhere(
        (m) => m.characterId == next.characterId,
      );
      if (queuedAt >= 0) {
        queue.removeAt(queuedAt);
      } else {
        if (added >= budget) continue;
        added++;
      }
      queue.insert(insertAt++, next);
    }
    return added;
  }

  Future<void> _openGroupMemorySheet() async {
    final group = _group;
    if (group == null) return;
    // 先讀好再開，避免面板先閃一下「還沒有群聊記憶」。
    final memories = await DatabaseGroupChatsExtension.getGroupMemories(
      group.id,
    );
    if (!mounted) return;
    await showGroupMemorySheet(
      context,
      group: group,
      conversationId: widget.conversationId,
      initialMemories: memories,
      charactersById: _charactersById,
      memberName: _memberDisplay,
      onGroupChanged: (updated) {
        if (mounted) setState(() => _group = updated);
      },
      colors: AdaptiveSheetColors(_noticeColors),
      preset: _boundBackgroundPreset,
    );
  }

  Future<void> _openGroupSettings() async {
    final group = _group;
    if (group == null) return;
    final allChars = await DatabaseHelper.getCharacters();
    if (!mounted) return;
    final updated = await showGroupChatEditorSheet(
      context,
      colors: AdaptiveSheetColors(_noticeColors),
      preset: _boundBackgroundPreset,
      existing: group,
      activeConversationId: widget.conversationId,
      characters: allChars,
    );
    if (!mounted) return;
    final stillExists = await DatabaseGroupChatsExtension.getGroupChat(
      group.id,
    );
    if (!mounted) return;
    if (stillExists == null) {
      Navigator.of(context).pop();
      return;
    }
    // 改了日常／RP：開新窗口取代這一頁，舊窗口留在歷史裡。
    final current = _conversation;
    if (updated != null &&
        current != null &&
        updated.chatMode != current.chatMode) {
      await startGroupChatWindow(context, updated, replace: true);
      return;
    }
    final refreshedMsgs = await DatabaseGroupChatsExtension.getGroupMessages(
      widget.conversationId,
    );
    if (!mounted) return;
    setState(() {
      _group = updated ?? stillExists;
      _messages = List<GroupMessage>.from(refreshedMsgs);
    });
    _scrollToBottom();
  }

  /// 角色撤回自己的一顆氣泡：從最近的發言往回找開頭對得上的那顆。原訊息不動
  /// （歷史 append-only，快取不重建），只追加一條撤回事件；畫面按事件把那顆換成提示。
  Future<void> _unsendOwnBubble({
    required GroupChatMember member,
    required String actorLabel,
    required String snippet,
  }) async {
    final conv = _conversation;
    final group = _group;
    if (conv == null || group == null) return;
    final needle = snippet.replaceAll(RegExp(r'\s+'), '');
    if (needle.isEmpty) return;
    final hidden = _unsentParts();
    for (final msg in _messages.reversed.take(_unsendSearchDepth)) {
      if (msg.id == null ||
          msg.isRoomEvent ||
          msg.isUser ||
          msg.speakerCharacterId != member.characterId) {
        continue;
      }
      final parts = splitReplyParagraphs(msg.text);
      for (var i = parts.length - 1; i >= 0; i--) {
        if (hidden[msg.id]?.contains(i) ?? false) continue;
        if (!parts[i].replaceAll(RegExp(r'\s+'), '').contains(needle)) {
          continue;
        }
        final event = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
          groupId: group.id,
          conversationId: conv.id,
          actorCharacterId: member.characterId,
          actorName: actorLabel,
          eventKind: GroupMessage.eventUnsend,
          text: L.pick(
            en: '$actorLabel unsent a message',
            zhTW: '$actorLabel 撤回了一條訊息',
            zhCN: '$actorLabel 撤回了一条消息',
          ),
          eventPayload: jsonEncode(<String, Object?>{
            'message_id': msg.id,
            'index': i,
            'text': parts[i],
          }),
        );
        if (event != null && mounted) setState(() => _messages.add(event));
        return;
      }
    }
  }

  /// 撤回要往回找幾條。
  static const int _unsendSearchDepth = 30;

  /// 還沒被恢復的撤回：訊息 ID → 被撤回的氣泡序號。
  Map<int, Set<int>> _unsentParts() {
    final hidden = <int, Set<int>>{};
    for (final m in _messages) {
      if (m.eventKind != GroupMessage.eventUnsend) continue;
      final payload = _decodeUnsend(m);
      if (payload == null) continue;
      (hidden[payload.messageId] ??= <int>{}).add(payload.index);
    }
    return hidden;
  }

  static ({int messageId, int index, String text})? _decodeUnsend(
    GroupMessage event,
  ) {
    try {
      final raw = jsonDecode(event.eventPayload);
      if (raw is! Map) return null;
      final id = (raw['message_id'] as num?)?.toInt();
      final index = (raw['index'] as num?)?.toInt();
      if (id == null || index == null) return null;
      return (messageId: id, index: index, text: raw['text']?.toString() ?? '');
    } on FormatException {
      return null;
    }
  }

  /// user 點撤回提示：看原文、可以恢復。恢復後追加一條事件，角色們就知道了。
  Future<void> _openUnsentBubble(GroupMessage event, String speakerName) async {
    final payload = _decodeUnsend(event);
    final group = _group;
    final conv = _conversation;
    if (payload == null || event.id == null || group == null || conv == null) {
      return;
    }
    final restore = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          L.pick(
            en: '$speakerName unsent',
            zhTW: '$speakerName 撤回的訊息',
            zhCN: '$speakerName 撤回的消息',
          ),
          style: YanciTheme.headingMedium.copyWith(fontSize: 16),
        ),
        content: SelectableText(
          payload.text,
          style: YanciTheme.bodyText,
          selectionControls: steadySelectionControls,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L.pick(en: 'Restore', zhTW: '恢復', zhCN: '恢复')),
          ),
        ],
      ),
    );
    if (restore != true) return;
    await DatabaseGroupChatsExtension.updateGroupMessage(
      event.id!,
      eventKind: GroupMessage.eventUnsendRestored,
    );
    final notice = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
      groupId: group.id,
      conversationId: conv.id,
      actorName: _userGroupLabel,
      eventKind: GroupMessage.eventUnsendRestored,
      text: L.pick(
        en: '$_userGroupLabel restored the message $speakerName unsent: "${payload.text}"',
        zhTW: '$_userGroupLabel 恢復了 $speakerName 撤回的訊息：「${payload.text}」',
        zhCN: '$_userGroupLabel 恢复了 $speakerName 撤回的消息：「${payload.text}」',
      ),
    );
    if (!mounted) return;
    setState(() {
      final index = _messages.indexWhere((m) => m.id == event.id);
      if (index >= 0) {
        _messages[index] = _messages[index].copyWith(
          eventKind: GroupMessage.eventUnsendRestored,
        );
      }
      if (notice != null) _messages.add(notice);
    });
  }

  // ── 窗口動作（從群摘要面板進來，邏輯跟單聊一致）──

  void _startManualSummarySelection() {
    if (_guardBusy()) return;
    setState(() {
      _selectingForSummary = true;
      _selectedForSummary.clear();
    });
    showThemedPillNotice(
      context,
      colors: _noticeColors,
      L.pick(
        en: 'Tap the messages to summarize',
        zhTW: '點選要摘要的訊息',
        zhCN: '点选要摘要的消息',
      ),
    );
  }

  Widget _buildSummarySelectionBar() {
    final count = _selectedForSummary.length;
    // 全選只選說過的話；群事件（改名、撤回提示）不進摘要，不用選。
    final selectableIds = <int>{
      for (final m in _messages)
        if (m.id != null && !m.isRoomEvent) m.id!,
    };
    final allSelected =
        selectableIds.isNotEmpty &&
        _selectedForSummary.containsAll(selectableIds);
    return SizedBox(
      height: _directorRowHeight,
      child: Row(
        children: [
          const SizedBox(width: 12),
          _buildDirectorChip(
            label: L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消'),
            onTap: _summaryBusy
                ? null
                : () => setState(() {
                    _selectingForSummary = false;
                    _selectedForSummary.clear();
                  }),
          ),
          _buildDirectorChip(
            label: allSelected
                ? L.pick(en: 'Clear', zhTW: '全不選', zhCN: '全不选')
                : L.pick(en: 'Select all', zhTW: '全選', zhCN: '全选'),
            onTap: _summaryBusy
                ? null
                : () => setState(() {
                    if (allSelected) {
                      _selectedForSummary.clear();
                    } else {
                      _selectedForSummary.addAll(selectableIds);
                    }
                  }),
          ),
          _buildDirectorChip(
            label: L.pick(
              en: 'Summarize $count',
              zhTW: '摘要選取的 $count 條',
              zhCN: '摘要选取的 $count 条',
            ),
            emphasized: true,
            onTap: count == 0 || _summaryBusy
                ? null
                : () => unawaited(_confirmManualSummary()),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmManualSummary() async {
    final group = _group;
    final conv = _conversation;
    if (group == null || conv == null) return;
    final selected = _messages
        .where((m) => m.id != null && _selectedForSummary.contains(m.id))
        .toList(growable: false);
    if (selected.isEmpty) return;
    setState(() => _summaryBusy = true);
    showThemedPillNotice(
      context,
      colors: _noticeColors,
      L.pick(en: 'Creating summary…', zhTW: '正在整理摘要……', zhCN: '正在整理摘要……'),
    );
    try {
      final saved = await GroupWindowSummaryService.summarizeSelected(
        group: group,
        conversation: conv,
        selected: selected,
        userName: _userName,
        memberNamesById: _memberNamesById,
      );
      if (!mounted) return;
      setState(() {
        _windowSummaries = <GroupWindowSummary>[..._windowSummaries, saved];
        _selectingForSummary = false;
        _selectedForSummary.clear();
      });
      showThemedPillNotice(
        context,
        colors: _noticeColors,
        L.pick(
          en: 'Manual summary completed.',
          zhTW: '手動摘要已完成。',
          zhCN: '手动摘要已完成。',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        colors: _noticeColors,
        '${L.pick(en: 'Summary failed', zhTW: '摘要失敗', zhCN: '摘要失败')}：$e',
        tone: ThemedNoticeTone.error,
      );
    } finally {
      if (mounted) setState(() => _summaryBusy = false);
    }
  }

  /// 同單聊「繼續在這聊」：錨點前還沒摘要的全部摘掉，插一個錨點；之後上下文從這裡開始，
  /// 前面由摘要接住。會打斷所有成員的快取一次。
  Future<void> _confirmContinueHere() async {
    if (_guardBusy() || _messages.isEmpty) return;
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: AdaptiveSheetColors(_noticeColors),
      preset: _boundBackgroundPreset,
      message: L.pick(
        en: 'This will break the earlier cache~',
        zhTW: '會打斷之前的緩存喔～',
        zhCN: '会打断之前的缓存哦～',
      ),
      cancelLabel: L.pick(en: 'Not yet', zhTW: '再等等', zhCN: '再等等'),
      confirmLabel: L.pick(en: 'Got it', zhTW: '知道了', zhCN: '知道了'),
    );
    if (!confirmed || !mounted) return;
    await _continueHere();
  }

  Future<void> _continueHere() async {
    final group = _group;
    final conv = _conversation;
    if (group == null || conv == null) return;
    setState(() => _summaryBusy = true);
    int? anchorId;
    try {
      final marker = await DatabaseGroupChatsExtension.appendGroupRoomEvent(
        groupId: group.id,
        conversationId: conv.id,
        actorName: _userGroupLabel,
        eventKind: GroupMessage.eventContinueHere,
        text: L.pick(
          en: 'Picking up from here',
          zhTW: '從這裡接著聊',
          zhCN: '从这里接着聊',
        ),
      );
      anchorId = marker?.id;
      if (anchorId == null) return;
      final all = <GroupMessage>[..._messages, marker!];
      await GroupWindowSummaryService.summarizeAllBefore(
        group: group,
        conversation: conv,
        messages: all,
        beforeMessageId: anchorId,
        userName: _userName,
        memberNamesById: _memberNamesById,
      );
      // 錨點最後才落：摘要失敗時上下文不會少掉一段沒人接住的歷史。
      await DatabaseGroupChatsExtension.setGroupConversationAnchor(
        conv.id,
        anchorId,
      );
      final refreshedConv =
          await DatabaseGroupChatsExtension.getGroupConversation(conv.id);
      final summaries =
          await DatabaseGroupChatsExtension.getGroupWindowSummaries(conv.id);
      if (!mounted) return;
      setState(() {
        _conversation = refreshedConv ?? conv;
        _messages = all;
        _windowSummaries = summaries;
      });
      _scrollToBottom(force: true);
    } catch (e) {
      // 沒摘完就不留錨點標記，下次再試。
      if (anchorId != null) {
        await DatabaseGroupChatsExtension.deleteGroupMessage(anchorId);
      }
      if (!mounted) return;
      showThemedPillNotice(
        context,
        colors: _noticeColors,
        L.pick(
          en: 'Could not continue here: $e',
          zhTW: '沒能在這裡接續：$e',
          zhCN: '没能在这里接续：$e',
        ),
        tone: ThemedNoticeTone.error,
      );
    } finally {
      if (mounted) setState(() => _summaryBusy = false);
    }
  }

  Future<void> _captureGroupLongScreenshot() async {
    if (_capturingScreenshot || _guardBusy()) return;
    final visible = _messages
        .where((m) => m.text.trim().isNotEmpty || m.imagePaths.isNotEmpty)
        .toList(growable: false);
    if (visible.isEmpty) return;
    setState(() => _capturingScreenshot = true);
    try {
      final options = await showLongScreenshotOptionsSheet(
        context: context,
        messages: <LongScreenshotMessageOption>[
          for (final m in visible)
            LongScreenshotMessageOption(
              speaker: m.isRoomEvent
                  ? L.pick(en: 'Group', zhTW: '群', zhCN: '群')
                  : m.isUser
                  ? _userGroupLabel
                  : m.speakerName,
              preview: m.text.trim().replaceAll(RegExp(r'\s+'), ' '),
              time:
                  '${m.createdAt.month.toString().padLeft(2, '0')}/'
                  '${m.createdAt.day.toString().padLeft(2, '0')} '
                  '${m.createdAt.hour.toString().padLeft(2, '0')}:'
                  '${m.createdAt.minute.toString().padLeft(2, '0')}',
            ),
        ],
      );
      if (!mounted || options == null) return;
      final items = <Widget>[
        for (final m in visible.sublist(
          options.startIndex,
          options.endIndex + 1,
        ))
          if (m.isRoomEvent)
            _buildRoomEventPill(m)
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: m.isUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(64, 8, 64, 0),
                  child: _speakerText(
                    m.isUser ? _userGroupLabel : m.speakerName,
                    '',
                  ),
                ),
                ChatBubble(
                  text: m.text,
                  isUser: m.isUser,
                  imagePaths: m.imagePaths,
                  timestamp: m.createdAt,
                  showAvatar: true,
                  avatarPath: m.isUser
                      ? _userAvatarPath
                      : (_charactersById[m.speakerCharacterId]?['avatar_path']
                                ?.toString() ??
                            ''),
                  characterId: m.speakerCharacterId,
                  showToolbar: false,
                  captureMode: true,
                  forceThemeBubbleColors: true,
                  animateEntry: false,
                  thinkingExpandedOverride: options.expandThinking,
                  includeThinkingDetails: options.expandThinking,
                ),
              ],
            ),
      ];
      final result = await ChatLongScreenshotService.captureAndSave(
        context: context,
        items: items,
        backgroundGradient: YanciTheme.backgroundGradient,
      );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      showThemedPillNotice(
        context,
        colors: _noticeColors,
        L.pick(
          en: '${options.messageCount} messages saved to Gallery.${result.downscaled ? ' Reduced because it was very long.' : ''}',
          zhTW:
              '已將 ${options.messageCount} 條訊息保存到相簿。${result.downscaled ? '內容太長，圖片已縮小。' : ''}',
          zhCN:
              '已将 ${options.messageCount} 条消息保存到相册。${result.downscaled ? '内容太长，图片已缩小。' : ''}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        colors: _noticeColors,
        L.pick(
          en: 'Long screenshot failed: $e',
          zhTW: '長截圖失敗：$e',
          zhCN: '长截图失败：$e',
        ),
        tone: ThemedNoticeTone.error,
      );
    } finally {
      if (mounted) setState(() => _capturingScreenshot = false);
    }
  }

  Future<void> _deleteMessage(GroupMessage msg) async {
    if (msg.id == null) return;
    await DatabaseGroupChatsExtension.deleteGroupMessage(msg.id!);
    if (!mounted) return;
    setState(() {
      _messages.removeWhere((m) => m.id == msg.id);
    });
  }

  Widget _buildRoomEventPill(GroupMessage msg) {
    final colors = _noticeColors;
    final ink = colors?.text ?? YanciTheme.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: (colors?.surface ?? YanciTheme.surfacePanel).withValues(
              alpha: 0.62,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: YanciTheme.glassBorder.withValues(alpha: 0.5),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (msg.eventKind == GroupMessage.eventShellTransfer ||
                  msg.eventKind == GroupMessage.eventLuckyPacket)
                const ShellCoinIcon(size: 14)
              else
                Icon(
                  switch (msg.eventKind) {
                    GroupMessage.eventUnsend ||
                    GroupMessage.eventUnsendRestored => Icons.undo_rounded,
                    GroupMessage.eventContinueHere =>
                      Icons.playlist_add_check_rounded,
                    _ => Icons.edit_note_rounded,
                  },
                  size: 14,
                  color: ink.withValues(alpha: 0.72),
                ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  msg.text,
                  textAlign: TextAlign.center,
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: ink.withValues(alpha: 0.82),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 相鄰兩條是否同一位說話者（群聊依角色分，事件不併）。
  static bool _sameSpeaker(GroupMessage a, GroupMessage b) {
    if (a.isRoomEvent || b.isRoomEvent || a.isUser != b.isUser) return false;
    return a.isUser || a.speakerCharacterId == b.speakerCharacterId;
  }

  /// 名字標籤對齊氣泡起點：與 ChatBubble 的左距一致（spacingMd＋40 頭像＋8；
  /// 平鋪模式為 max(20, 5.5% 螢幕寬)）。
  double _speakerLabelInset(BuildContext context) => YanciTheme.aiBubbleFlat
      ? math.max(20.0, MediaQuery.sizeOf(context).width * 0.055)
      : YanciTheme.spacingMd + 48;

  /// 平鋪模式：名字與型號放進頭像那一行（頭像右邊），不另起一層。
  bool get _speakerInAvatarRow => YanciTheme.aiBubbleFlat;

  /// 群設定關掉「顯示模型型號」就不帶型號。
  String _badgeFor(String model) =>
      _group?.showModelBadge == false || model.trim().isEmpty
      ? ''
      : GroupChatEngine.shortModelLabel(model);

  Widget _buildSpeakerLabel(
    String name,
    String modelBadge, {
    bool streaming = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(
        left: _speakerLabelInset(context),
        right: YanciTheme.spacingMd,
        top: 6,
      ),
      child: _speakerText(name, modelBadge, streaming: streaming),
    );
  }

  Widget _speakerText(
    String name,
    String modelBadge, {
    bool streaming = false,
  }) {
    return Text.rich(
      TextSpan(
        text: name,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: streaming
              ? _inkAccent.withValues(alpha: 0.85)
              : _inkSecondary.withValues(alpha: 0.85),
        ),
        children: [
          if (modelBadge.isNotEmpty)
            TextSpan(
              text: ' · $modelBadge',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w400,
                color: streaming
                    ? _inkAccent.withValues(alpha: 0.7)
                    : _inkSecondary.withValues(alpha: 0.55),
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: YanciTheme.bodySmall.copyWith(fontSize: 11.5),
    );
  }

  /// 氣泡模式下每顆氣泡之間多留的距離：每顆都帶名字，太擠會像一整段。
  static const double _bubbleGap = 6;

  Widget _buildMessageItem(int index, Map<int, Set<int>> unsent) {
    final msg = _messages[index];
    final Widget body;
    if (msg.isRoomEvent) {
      // 撤回事件畫在原氣泡的位置；恢復提示照常顯示。
      final shownInPlace =
          msg.eventKind == GroupMessage.eventUnsend ||
          (msg.eventKind == GroupMessage.eventUnsendRestored &&
              msg.eventPayload.isNotEmpty);
      body = shownInPlace ? const SizedBox.shrink() : _buildRoomEventPill(msg);
    } else if (msg.isUser) {
      body = _buildUserMessage(index, msg);
    } else {
      body = _buildCharacterMessage(index, msg, unsent[msg.id] ?? const {});
    }
    final memories = msg.id == null
        ? const <GroupMemory>[]
        : _memoriesByMessageId[msg.id] ?? const <GroupMemory>[];
    final summaries = <GroupWindowSummary>[
      for (final summary in _windowSummaries)
        if (summary.toMessageId == msg.id) summary,
    ];
    if (memories.isEmpty && summaries.isEmpty) return body;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        for (final memory in memories) _buildMemoryRecordedDivider(memory),
        for (final summary in summaries) _buildSummaryRecordedDivider(summary),
      ],
    );
  }

  /// 氣泡模式：每顆都帶名字（像真的群聊）；平鋪模式照舊。
  bool get _realGroupBubbles => !YanciTheme.aiBubbleFlat;

  Widget _buildUserMessage(int index, GroupMessage msg) {
    final groupedWithPrevious =
        !_realGroupBubbles &&
        index > 0 &&
        _sameSpeaker(_messages[index - 1], msg);
    final groupedWithNext =
        !_realGroupBubbles &&
        index + 1 < _messages.length &&
        _sameSpeaker(msg, _messages[index + 1]);
    final stickerTagRe = RegExp(r'\[sticker:\d+\]');
    final stickerTags = stickerTagRe
        .allMatches(msg.text)
        .map((m) => m.group(0)!)
        .toList(growable: false);
    final textWithoutStickers = stickerTags.isEmpty
        ? msg.text
        : msg.text.replaceAll(stickerTagRe, '').trim();
    final splitStickerOut =
        stickerTags.isNotEmpty &&
        (textWithoutStickers.isNotEmpty || msg.imagePaths.isNotEmpty);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_realGroupBubbles)
          Padding(
            padding: EdgeInsets.only(
              left: YanciTheme.spacingMd,
              right: YanciTheme.spacingMd + (_showChatAvatar ? 48 : 4),
              top: _bubbleGap,
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: _speakerText(_userGroupLabel, ''),
            ),
          ),
        if (!splitStickerOut)
          ChatBubble(
            text: msg.text,
            isUser: true,
            imagePaths: msg.imagePaths,
            timestamp: msg.createdAt,
            showAvatar: _showChatAvatar,
            showAvatarImage: !groupedWithPrevious,
            groupedWithPrevious: groupedWithPrevious,
            groupedWithNext: groupedWithNext,
            avatarPath: _userAvatarPath,
            animateEntry: true,
            showToolbar: false,
            selectable: _selectingForSummary && msg.id != null,
            selected: _selectedForSummary.contains(msg.id),
            onSelectionToggle: msg.id == null
                ? null
                : () => _toggleSummarySelection(msg.id!),
            onDelete: msg.id == null
                ? null
                : () => unawaited(_confirmDeleteMessage(msg)),
          )
        else ...[
          ChatBubble(
            text: textWithoutStickers,
            isUser: true,
            imagePaths: msg.imagePaths,
            timestamp: msg.createdAt,
            showAvatar: _showChatAvatar,
            showAvatarImage: !groupedWithPrevious,
            groupedWithPrevious: groupedWithPrevious,
            groupedWithNext: true,
            avatarPath: _userAvatarPath,
            animateEntry: true,
            showToolbar: false,
            selectable: _selectingForSummary && msg.id != null,
            selected: _selectedForSummary.contains(msg.id),
            onSelectionToggle: msg.id == null
                ? null
                : () => _toggleSummarySelection(msg.id!),
            onDelete: msg.id == null
                ? null
                : () => unawaited(_confirmDeleteMessage(msg)),
          ),
          for (var sIdx = 0; sIdx < stickerTags.length; sIdx++)
            ChatBubble(
              text: stickerTags[sIdx],
              isUser: true,
              timestamp: msg.createdAt,
              showAvatar: _showChatAvatar,
              showAvatarImage: false,
              groupedWithPrevious: true,
              groupedWithNext: sIdx < stickerTags.length - 1 || groupedWithNext,
              avatarPath: _userAvatarPath,
              animateEntry: true,
              showToolbar: false,
              selectable: _selectingForSummary && msg.id != null,
              selected: _selectedForSummary.contains(msg.id),
              onSelectionToggle: msg.id == null
                  ? null
                  : () => _toggleSummarySelection(msg.id!),
              onDelete: msg.id == null
                  ? null
                  : () => unawaited(_confirmDeleteMessage(msg)),
            ),
        ],
      ],
    );
  }

  Widget _buildCharacterMessage(
    int index,
    GroupMessage msg,
    Set<int> hiddenParts,
  ) {
    final groupedWithPrevious =
        index > 0 && _sameSpeaker(_messages[index - 1], msg);
    final groupedWithNext =
        index + 1 < _messages.length && _sameSpeaker(msg, _messages[index + 1]);
    final charRow = _charactersById[msg.speakerCharacterId];
    final member = _group?.memberFor(msg.speakerCharacterId);
    final avatarPath = (charRow?['avatar_path']?.toString() ?? '').trim();
    final liveGroupName = GroupChatEngine.memberInGroupDisplayName(
      charRow,
      groupNickname: member?.groupNickname ?? '',
    );
    final displayName = liveGroupName.isNotEmpty
        ? liveGroupName
        : msg.speakerName.trim();
    final modelBadge = _badgeFor(msg.model);
    // 撤回按「拆好的段」算；不拆氣泡時把留下的段併回一顆。
    final paragraphs = splitReplyParagraphs(msg.text);
    final kept = <({int index, String text})>[
      for (var i = 0; i < paragraphs.length; i++)
        // 舊資料裡只有協議標籤或只有思考的段，不畫成空氣泡。
        if (!hiddenParts.contains(i) &&
            VisibleModelOutput.finalOnly(paragraphs[i]).isNotEmpty)
          (index: i, text: paragraphs[i]),
    ];
    final parts = _splitDisplayActive || kept.isEmpty
        ? kept
        : <({int index, String text})>[
            (
              index: kept.first.index,
              text: hiddenParts.isEmpty
                  ? msg.text
                  : kept.map((p) => p.text).join('\n\n'),
            ),
          ];
    final isSplit = parts.length > 1 || _realGroupBubbles;
    final onDelete = msg.id == null
        ? null
        : () => unawaited(_confirmDeleteMessage(msg));

    final children = <Widget>[];
    var shown = 0;
    for (var i = 0; i < paragraphs.length; i++) {
      if (hiddenParts.contains(i)) {
        children.add(_buildUnsentPlaceholder(msg, i, displayName));
        continue;
      }
      final partIndex = parts.indexWhere((p) => p.index == i);
      if (partIndex < 0) continue;
      final part = parts[partIndex];
      final isLast = partIndex == parts.length - 1;
      final showLabel =
          !_speakerInAvatarRow &&
          (_realGroupBubbles ? true : shown == 0 && !groupedWithPrevious);
      shown++;
      if (showLabel) {
        children.add(_buildSpeakerLabel(displayName, modelBadge));
      }
      children.add(
        ChatBubble(
          text: part.text.trim(),
          isUser: false,
          messageId: 'group_${msg.id}_$i',
          toolbarMessageId: 'group_${msg.id}',
          toolbarText: msg.text,
          conversationId: msg.conversationId,
          timestamp: isLast ? msg.createdAt : null,
          // 群聊靠頭像分辨誰在說話，不跟隨單聊的頭像開關。
          showAvatar: true,
          avatarSideLabel: _speakerInAvatarRow && shown == 1
              ? _speakerText(displayName, modelBadge)
              : null,
          avatarPath: avatarPath,
          characterId: msg.speakerCharacterId,
          avatarCharacterId: msg.speakerCharacterId,
          // 氣泡模式每顆都獨立帶頭像與名字；平鋪才跟同人連發併在一起。
          showAvatarImage: isSplit || !groupedWithPrevious,
          groupedWithPrevious: !isSplit && groupedWithPrevious,
          groupedWithNext: !isSplit && groupedWithNext,
          // 整條訊息只在最後一顆帶「時間 ⚡ ⋯」；氣泡模式把複製等收進 ⋯。
          showToolbar: isLast,
          toolbarInMenu: _realGroupBubbles,
          cacheHit: isLast && msg.cacheHit,
          replyProvider: isLast ? msg.provider : '',
          replyModel: isLast ? msg.model : '',
          // 正式訊息由串流氣泡接替，不重播入場。
          animateEntry: false,
          stickyReplyKey: 'group_${msg.id}',
          selectable: _selectingForSummary && msg.id != null,
          selected: _selectedForSummary.contains(msg.id),
          onSelectionToggle: msg.id == null
              ? null
              : () => _toggleSummarySelection(msg.id!),
          onDelete: onDelete,
        ),
      );
      if (_realGroupBubbles && !isLast) {
        children.add(const SizedBox(height: _bubbleGap));
      }
    }
    return Padding(
      padding: EdgeInsets.only(top: _realGroupBubbles ? _bubbleGap : 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// 原氣泡位置換成「X 撤回了一條訊息」，user 點了看原文、可恢復。
  Widget _buildUnsentPlaceholder(GroupMessage msg, int index, String name) {
    final event = _messages.lastWhere((m) {
      if (m.eventKind != GroupMessage.eventUnsend) return false;
      final payload = _decodeUnsend(m);
      return payload?.messageId == msg.id && payload?.index == index;
    }, orElse: () => msg);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: identical(event, msg)
          ? null
          : () => unawaited(_openUnsentBubble(event, name)),
      child: _buildRoomEventPill(
        msg.copyWith(
          eventKind: GroupMessage.eventUnsend,
          text: L.pick(
            en: '$name unsent a message · tap to view',
            zhTW: '$name 撤回了一條訊息 · 點一下查看',
            zhCN: '$name 撤回了一条消息 · 点一下查看',
          ),
        ),
      ),
    );
  }

  void _toggleSummarySelection(int id) {
    setState(() {
      if (!_selectedForSummary.remove(id)) _selectedForSummary.add(id);
    });
  }

  /// 跟單聊「摘要已記錄」同款細線：點一下快捷編輯。
  Widget _buildRecordedDivider({
    required String label,
    required String semantics,
    required VoidCallback onTap,
  }) {
    final color = _inkSecondary.withValues(alpha: 0.6);
    return Semantics(
      button: true,
      label: semantics,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 5, 28, 9),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(width: 22, height: 0.6, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontFamily: YanciTheme.fontFamily,
                      letterSpacing: 0.35,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(width: 22, height: 0.6, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMemoryRecordedDivider(GroupMemory memory) {
    final preview = memory.content.length > 14
        ? '${memory.content.substring(0, 14)}…'
        : memory.content;
    return _buildRecordedDivider(
      label: L.pick(
        en: 'Group memory: $preview',
        zhTW: '群記憶已記下：$preview',
        zhCN: '群记忆已记下：$preview',
      ),
      semantics: L.pick(
        en: 'Group memory recorded. Tap to edit.',
        zhTW: '群記憶已記下，點擊編輯',
        zhCN: '群记忆已记下，点击编辑',
      ),
      onTap: () => unawaited(_editRecordedMemory(memory)),
    );
  }

  Widget _buildSummaryRecordedDivider(GroupWindowSummary summary) {
    return _buildRecordedDivider(
      label: L.pick(
        en: 'Group summary recorded',
        zhTW: '群摘要已記錄',
        zhCN: '群摘要已记录',
      ),
      semantics: L.pick(
        en: 'Group summary recorded. Tap to view or edit.',
        zhTW: '群摘要已記錄，點擊查看或編輯',
        zhCN: '群摘要已记录，点击查看或编辑',
      ),
      onTap: () => unawaited(_editRecordedSummary(summary)),
    );
  }

  /// 文字框快捷改；清空＝刪掉。回傳 null 是取消。
  Future<String?> _editTextDialog(String title, String initial) {
    return showHoltDialog<String>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[initial],
        builder: (ctx, controllers) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(title, style: YanciTheme.headingMedium),
          content: TextField(
            controller: controllers.single,
            autofocus: true,
            minLines: 2,
            maxLines: 10,
            style: YanciTheme.bodyText,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(
                L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, controllers.single.text),
              child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editRecordedMemory(GroupMemory memory) async {
    final text = await _editTextDialog(
      L.pick(en: 'Edit group memory', zhTW: '修改群記憶', zhCN: '修改群记忆'),
      memory.content,
    );
    if (text == null || memory.id == null) return;
    if (text.trim().isEmpty) {
      await DatabaseGroupChatsExtension.deleteGroupMemory(memory.id!);
    } else {
      await DatabaseGroupChatsExtension.updateGroupMemory(
        memory.copyWith(content: text.trim()),
      );
    }
    if (!mounted) return;
    setState(() {
      for (final list in _memoriesByMessageId.values) {
        final i = list.indexWhere((m) => m.id == memory.id);
        if (i < 0) continue;
        if (text.trim().isEmpty) {
          list.removeAt(i);
        } else {
          list[i] = memory.copyWith(content: text.trim());
        }
      }
    });
  }

  Future<void> _editRecordedSummary(GroupWindowSummary summary) async {
    final text = await _editTextDialog(
      L.pick(en: 'Edit group summary', zhTW: '修改群摘要', zhCN: '修改群摘要'),
      summary.content,
    );
    if (text == null || summary.id == null) return;
    await DatabaseGroupChatsExtension.updateGroupWindowSummaryContent(
      summary.id!,
      text,
    );
    if (!mounted) return;
    setState(() {
      _windowSummaries = <GroupWindowSummary>[
        for (final s in _windowSummaries)
          if (s.id != summary.id)
            s
          else if (text.trim().isNotEmpty)
            s.copyWith(content: text.trim()),
      ];
    });
  }

  Future<void> _confirmDeleteMessage(GroupMessage msg) async {
    final confirmed = await _confirmGroupDelete(
      context,
      L.pick(en: 'Delete message?', zhTW: '刪除這條群聊訊息？', zhCN: '删除这条群聊消息？'),
      colors: AdaptiveSheetColors(_noticeColors),
      preset: _boundBackgroundPreset,
    );
    if (confirmed) await _deleteMessage(msg);
  }

  Widget _buildStreamingBubble() {
    final speakerId = _streamingCharId;
    if (speakerId == null) return const SizedBox.shrink();
    final charRow = _charactersById[speakerId];
    final avatarPath = (charRow?['avatar_path']?.toString() ?? '').trim();
    // 與單聊一致：串流中只認穩定的空行切分，避免短行先拆後合的跳動。
    final parts = !_splitDisplayActive || _streamingText.isEmpty
        ? <String>[_streamingText]
        : splitReplyParagraphs(_streamingText, allowSingleLineFallback: false);
    return Padding(
      // 跟定稿的訊息同樣的上距，串流結束換成正式訊息時不跳。
      padding: EdgeInsets.only(top: _realGroupBubbles ? _bubbleGap : 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < parts.length; i++) ...[
            if (!_speakerInAvatarRow && (i == 0 || _realGroupBubbles)) ...[
              if (i > 0) const SizedBox(height: _bubbleGap),
              _buildSpeakerLabel(
                _streamingCharName,
                _streamingModelLabel,
                streaming: true,
              ),
            ],
            ChatBubble(
              key: ValueKey<String>('group_streaming_$i'),
              text: parts[i],
              isUser: false,
              isStreaming: i == parts.length - 1,
              waitingSince: _streamingStartedAt,
              stickyReplyKey: 'group_streaming',
              showAvatar: true,
              avatarSideLabel: _speakerInAvatarRow && i == 0
                  ? _speakerText(
                      _streamingCharName,
                      _streamingModelLabel,
                      streaming: true,
                    )
                  : null,
              avatarPath: avatarPath,
              characterId: speakerId,
              avatarCharacterId: speakerId,
              animateEntry: true,
              showToolbar: false,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMessageList(GroupChat? group) {
    final unsent = _unsentParts();
    return ListView.builder(
      controller: _scrollCtrl,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: stableVerticalScrollPhysics,
      padding: EdgeInsets.only(
        // 同單聊：開窗時第一條使用者訊息落在頂部淡出區下方，之後照常捲過淡出。
        top: _messages.isNotEmpty && _messages.first.isUser
            ? _headerHeight + 70 + YanciTheme.spacingSm
            : _headerHeight + YanciTheme.spacingSm,
        // 補回延伸到輸入框與懸掛按鈕後方的高度，最後一條仍留呼吸距離。
        bottom:
            _listBottomBreathingSpace +
            _composerViewportUnderlay +
            (group == null ? 0 : _directorRowHeight),
      ),
      itemCount: _messages.length + (_streamingCharId != null ? 1 : 0),
      itemBuilder: (ctx, i) => i < _messages.length
          ? _buildMessageItem(i, unsent)
          : _buildStreamingBubble(),
    );
  }

  Widget _buildEmptyState(GroupChat? group) {
    final colors = _noticeColors;
    final cardSurface = colors?.surface ?? YanciTheme.glassInputBg;
    final cardAccent = colors?.text ?? YanciTheme.accent;
    final cardSecondary = colors?.text ?? YanciTheme.textSecondary;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, _directorRowHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              group?.topic.trim().isNotEmpty == true
                  ? '「${group!.topic.trim()}」'
                  : L.pick(
                      en: 'Say hi to start the group chat, or tap @member below to invite someone first.',
                      zhTW: '發一句話開啟群聊，或直接點下方「@角色」邀請某位成員先開口。',
                      zhCN: '发一句话开启群聊，或直接点下方「@角色」邀请某位成员先开口。',
                    ),
              textAlign: TextAlign.center,
              style: YanciTheme.bodySmall.copyWith(
                color: _inkSecondary.withValues(alpha: 0.72),
                height: 1.5,
              ),
            ),
            if (_continuedSourceWindow != null && group != null) ...[
              const SizedBox(height: 16),
              Container(
                constraints: const BoxConstraints(maxWidth: 320),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: cardAccent.withValues(alpha: 0.35),
                    width: 0.8,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.link_rounded, size: 16, color: cardAccent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            L.pick(
                              en: 'Continuing "${_continuedSourceWindow!.title.trim().isEmpty ? 'Previous window' : _continuedSourceWindow!.title.trim()}"',
                              zhTW:
                                  '已接續「${_continuedSourceWindow!.title.trim().isEmpty ? '上一個群聊窗口' : _continuedSourceWindow!.title.trim()}」',
                              zhCN:
                                  '已接续“${_continuedSourceWindow!.title.trim().isEmpty ? '上一个群聊窗口' : _continuedSourceWindow!.title.trim()}”',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YanciTheme.bodySmall.copyWith(
                              color: cardAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_continuedSourcePreview.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _continuedSourcePreview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 12,
                          color: cardSecondary.withValues(alpha: 0.78),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(_openContinueFromWindowSheet(group));
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              L.pick(en: 'Change', zhTW: '更換窗口', zhCN: '更换窗口'),
                              style: YanciTheme.bodySmall.copyWith(
                                fontSize: 12,
                                color: cardAccent,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(_clearContinueFromWindow());
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              L.pick(en: 'Cancel', zhTW: '取消接續', zhCN: '取消接续'),
                              style: YanciTheme.bodySmall.copyWith(
                                fontSize: 12,
                                color: cardSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else if (_canContinueFromWindow && group != null) ...[
              const SizedBox(height: 16),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  unawaited(_openContinueFromWindowSheet(group));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cardSurface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: cardAccent.withValues(alpha: 0.35),
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history_rounded, size: 16, color: cardAccent),
                      const SizedBox(width: 7),
                      Text(
                        L.pick(
                          en: 'Continue a previous window',
                          zhTW: '接續之前的窗口',
                          zhCN: '接续之前的窗口',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          color: cardAccent,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openContinueFromWindowSheet(GroupChat group) async {
    final all = await DatabaseGroupChatsExtension.getGroupConversations(
      group.id,
    );
    final windows = (await groupWindowsWorthListing(
      group.id,
      all,
    )).where((w) => w.id != widget.conversationId).toList(growable: false);
    final lastMessages = await DatabaseGroupChatsExtension.getLastGroupMessages(
      group.id,
    );
    if (!mounted || windows.isEmpty) return;
    final picked = await showModalBottomSheet<GroupConversation>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        decoration: BoxDecoration(
          color: YanciTheme.surfacePanel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: YanciTheme.glassBorder, width: 0.6),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 18,
                      color: YanciTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      L.pick(
                        en: 'Continue from which window?',
                        zhTW: '接續哪個窗口？',
                        zhCN: '接续哪个窗口？',
                      ),
                      style: YanciTheme.headingMedium,
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: windows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final w = windows[i];
                    final last = lastMessages[w.id];
                    final title = w.title.trim().isEmpty
                        ? L.pick(
                            en: 'Untitled Group Chat',
                            zhTW: '未命名群聊窗口',
                            zhCN: '未命名群聊窗口',
                          )
                        : w.title.trim();
                    final preview = last?.text.trim() ?? '';
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.pop(ctx, w),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.05,
                          ),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: YanciTheme.glassBorder,
                            width: 0.5,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                ContextModeLabel(
                                  mode: w.chatMode,
                                  compact: true,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: YanciTheme.bodyText.copyWith(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (preview.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(
                                preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: YanciTheme.bodySmall.copyWith(
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: 0.78,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final inheritedWorldbook =
        picked.chatMode == ContextMode.rp &&
            group.chatMode == ContextMode.rp &&
            picked.worldbookOwnerId.trim().isNotEmpty
        ? picked.worldbookOwnerId.trim()
        : null;
    await DatabaseGroupChatsExtension.setGroupConversationContinuedFrom(
      widget.conversationId,
      picked.id,
      worldbookOwnerId: inheritedWorldbook,
    );
    final updatedConv = await DatabaseGroupChatsExtension.getGroupConversation(
      widget.conversationId,
    );
    if (!mounted) return;
    setState(() {
      if (updatedConv != null) _conversation = updatedConv;
      _continuedSourceWindow = picked;
      _continuedSourcePreview = lastMessages[picked.id]?.text.trim() ?? '';
    });
    final pickedTitle = picked.title.trim().isEmpty
        ? L.pick(en: 'previous window', zhTW: '上一個窗口', zhCN: '上一个窗口')
        : picked.title.trim();
    showThemedPillNotice(
      context,
      colors: _noticeColors,
      L.pick(
        en: 'Continuing "$pickedTitle". Send a message to carry on.',
        zhTW: '已接續「$pickedTitle」，直接發送訊息即可接著聊',
        zhCN: '已接续“$pickedTitle”，直接发送消息即可接着聊',
      ),
    );
  }

  Future<void> _clearContinueFromWindow() async {
    await DatabaseGroupChatsExtension.setGroupConversationContinuedFrom(
      widget.conversationId,
      '',
    );
    final updatedConv = await DatabaseGroupChatsExtension.getGroupConversation(
      widget.conversationId,
    );
    if (!mounted) return;
    setState(() {
      if (updatedConv != null) _conversation = updatedConv;
      _continuedSourceWindow = null;
      _continuedSourcePreview = '';
    });
  }

  /// 輸入框上方的懸掛按鈕：輸入 `@` 時自動切換為可過濾的成員補全列；否則顯示原本的 `@角色` 膠囊列。
  Widget _buildDirectorRow(GroupChat group) {
    if (_selectingForSummary) return _buildSummarySelectionBar();
    final mentionQuery = _mentionQuery;
    if (mentionQuery != null) {
      final q = mentionQuery.trim().toLowerCase();
      final matches = group.members
          .where((m) {
            if (q.isEmpty) return true;
            final display = _memberDisplay(m).toLowerCase();
            final base = GroupChatEngine.memberDisplayName(
              _charactersById[m.characterId],
            ).toLowerCase();
            return display.contains(q) || base.contains(q);
          })
          .toList(growable: false);
      if (matches.isNotEmpty) {
        return SizedBox(
          height: _directorRowHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final m in matches)
                _buildDirectorChip(
                  label: '@${_memberDisplay(m)}',
                  emphasized: true,
                  avatarPath:
                      (_charactersById[m.characterId]?['avatar_path']
                                  ?.toString() ??
                              '')
                          .trim(),
                  onTap: () => _applyMentionChoice(m),
                ),
            ],
          ),
        );
      }
    }
    return SizedBox(
      height: _directorRowHeight,
      child: ListView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          if (_messages.isNotEmpty && !_generating)
            _buildDirectorChip(
              label: L.pick(en: '▶ Next turn', zhTW: '▶ 繼續接話', zhCN: '▶ 继续接话'),
              emphasized: true,
              onTap: _continueBanter,
            ),
          for (final m in group.members)
            _buildDirectorChip(
              label: '@${_memberDisplay(m)}',
              avatarPath:
                  (_charactersById[m.characterId]?['avatar_path']?.toString() ??
                          '')
                      .trim(),
              onTap: _generating ? null : () => _inviteMemberToSpeak(m),
            ),
        ],
      ),
    );
  }

  Widget _buildDirectorChip({
    required String label,
    String avatarPath = '',
    bool emphasized = false,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    final colors = _noticeColors;
    final hasAvatar = avatarPath.isNotEmpty && File(avatarPath).existsSync();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
          // 視覺 34pt，熱區 44pt。
          child: SizedBox(
            height: 44,
            child: Center(
              child: AnimatedOpacity(
                opacity: enabled ? 1 : 0.45,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: ChatFloatingPill(
                  colors: colors,
                  preset: _boundBackgroundPreset,
                  strong: emphasized,
                  child: Container(
                    height: 34,
                    padding: EdgeInsets.only(
                      left: hasAvatar ? 4 : 12,
                      right: 12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasAvatar) ...[
                          CircleAvatar(
                            radius: 13,
                            backgroundImage: FileImage(File(avatarPath)),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          label,
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 12,
                            color:
                                colors?.text ??
                                (emphasized
                                    ? YanciTheme.accent
                                    : YanciTheme.textPrimary.withValues(
                                        alpha: 0.86,
                                      )),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openGroupWindowSheet(GroupChat group) async {
    final isRp = _conversation?.chatMode == ContextMode.rp;
    final colors = AdaptiveSheetColors(_noticeColors);
    await showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => AdaptiveSheetFrame(
        colors: colors,
        preset: _boundBackgroundPreset,
        themed: (child) => Container(
          decoration: BoxDecoration(
            color: YanciTheme.surfacePanel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(color: YanciTheme.glassBorder, width: 0.6),
            ),
          ),
          child: child,
        ),
        // 外框已留過底部安全區時，這裡的 SafeArea 就是 0。
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.secondary.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        L.pick(en: 'This window', zhTW: '這個窗口', zhCN: '这个窗口'),
                        style: YanciTheme.headingMedium.copyWith(
                          color: colors.palette?.primary,
                        ),
                      ),
                    ),
                    if (_conversation != null)
                      ContextModeLabel(
                        mode: _conversation!.chatMode,
                        compact: true,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _windowSheetSectionLabel(
                  colors,
                  L.pick(en: 'Group data', zhTW: '群資料', zhCN: '群资料'),
                ),
                const SizedBox(height: 6),
                _windowSheetGroupCard(colors, [
                  _windowSheetRow(
                    colors: colors,
                    icon: Icons.auto_stories_outlined,
                    label: L.pick(en: 'Group memory', zhTW: '群記憶', zhCN: '群记忆'),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      unawaited(_openGroupMemorySheet());
                    },
                  ),
                  _windowSheetRow(
                    colors: colors,
                    icon: Icons.summarize_outlined,
                    label: L.pick(
                      en: 'Group summaries',
                      zhTW: '群摘要',
                      zhCN: '群摘要',
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      unawaited(
                        showGroupSummarySheet(
                          context,
                          group: group,
                          conversationId: widget.conversationId,
                          colors: colors,
                          preset: _boundBackgroundPreset,
                          onGroupChanged: (updated) {
                            if (mounted) setState(() => _group = updated);
                          },
                        ),
                      );
                    },
                  ),
                  if (isRp)
                    _windowSheetRow(
                      colors: colors,
                      icon: Icons.menu_book_rounded,
                      label: L.pick(
                        en: 'Worldbook',
                        zhTW: '群世界書',
                        zhCN: '群世界书',
                      ),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => RpWorldbookScreen(
                                characterId: group.worldbookOwnerId,
                                continuityId: GroupChat.worldbookContinuityId,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  _windowSheetRow(
                    colors: colors,
                    icon: Icons.history_rounded,
                    label: L.pick(
                      en: 'History windows',
                      zhTW: '歷史窗口',
                      zhCN: '历史窗口',
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      unawaited(
                        showGroupHistoryDrawer(
                          context,
                          group,
                          colors: colors,
                          preset: _boundBackgroundPreset,
                        ),
                      );
                    },
                  ),
                ]),
                if (_messages.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _windowSheetSectionLabel(
                    colors,
                    L.pick(en: 'Window actions', zhTW: '窗口操作', zhCN: '窗口操作'),
                  ),
                  const SizedBox(height: 6),
                  _windowSheetGroupCard(colors, [
                    _windowSheetRow(
                      colors: colors,
                      icon: Icons.checklist_rounded,
                      label: L.pick(
                        en: 'Manual summary',
                        zhTW: '手動摘要',
                        zhCN: '手动摘要',
                      ),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _startManualSummarySelection();
                      },
                    ),
                    _windowSheetRow(
                      colors: colors,
                      icon: Icons.photo_size_select_actual_outlined,
                      label: L.pick(
                        en: 'Long screenshot',
                        zhTW: '長截圖',
                        zhCN: '长截图',
                      ),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        unawaited(_captureGroupLongScreenshot());
                      },
                    ),
                    _windowSheetRow(
                      colors: colors,
                      icon: Icons.playlist_add_check_rounded,
                      label: L.pick(
                        en: 'Keep chatting here',
                        zhTW: '繼續在這聊',
                        zhCN: '继续在这聊',
                      ),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        unawaited(_confirmContinueHere());
                      },
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _windowSheetSectionLabel(AdaptiveSheetColors colors, String text) =>
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(
          text,
          style: YanciTheme.bodySmall.copyWith(
            color: colors.secondary,
            fontWeight: FontWeight.w500,
          ),
        ),
      );

  Widget _windowSheetGroupCard(AdaptiveSheetColors colors, List<Widget> rows) =>
      Container(
        decoration: BoxDecoration(
          color: colors.secondary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color:
                (colors.palette?.primary.withValues(alpha: 0.16) ??
                YanciTheme.glassBorder),
            width: 0.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 42,
                  color:
                      (colors.palette?.primary.withValues(alpha: 0.16) ??
                      YanciTheme.glassBorder),
                ),
              rows[i],
            ],
          ],
        ),
      );

  Widget _windowSheetRow({
    required AdaptiveSheetColors colors,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Icon(icon, size: 19, color: colors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: YanciTheme.bodyText.copyWith(color: colors.primary),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colors.secondary.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildHeader(GroupChat? group) {
    final subtitle = group == null
        ? null
        : _conversation?.chatMode == ContextMode.rp
        ? L.pick(
            en: '${group.members.length} members · RP',
            zhTW: '${group.members.length} 位成員 · RP',
            zhCN: '${group.members.length} 位成员 · RP',
          )
        : L.pick(
            en: '${group.members.length} members',
            zhTW: '${group.members.length} 位成員',
            zhCN: '${group.members.length} 位成员',
          );
    return SizedBox(
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(
                Icons.arrow_back_ios_rounded,
                size: 20,
                color: _inkPrimary.withValues(alpha: 0.78),
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openGroupSettings,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group == null
                          ? L.pick(en: 'Group Chat', zhTW: '群聊')
                          : group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YanciTheme.headingMedium.copyWith(
                        fontSize: 15.5,
                        color: _inkPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 11,
                          color: _inkSecondary.withValues(alpha: 0.72),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: L.pick(en: 'This window', zhTW: '這個窗口', zhCN: '这个窗口'),
              onPressed: group == null
                  ? null
                  : () => unawaited(_openGroupWindowSheet(group)),
              icon: Icon(
                Icons.auto_stories_outlined,
                size: 20,
                color: _inkPrimary.withValues(alpha: 0.72),
              ),
            ),
            IconButton(
              tooltip: L.pick(
                en: 'Group settings',
                zhTW: '群聊設定與成員模型',
                zhCN: '群聊设置与成员模型',
              ),
              onPressed: _openGroupSettings,
              icon: Icon(
                Icons.tune_rounded,
                size: 20,
                color: _inkPrimary.withValues(alpha: 0.72),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final Widget viewport;
    if (_loading) {
      viewport = const PageLoadingIndicator();
    } else if (_messages.isEmpty && _streamingCharId == null) {
      viewport = _buildEmptyState(group);
    } else {
      viewport = Positioned(
        top: -_headerHeight,
        left: 0,
        right: 0,
        bottom: -_composerViewportUnderlay,
        child: ScrollEdgeFade(
          controller: _scrollCtrl,
          topInset: _headerHeight - 12,
          topExtent: _headerHeight + 70,
          // 懸掛按鈕也浮在訊息上，底部淡出要多蓋過那一排。
          bottomExtent: 104 + (group == null ? 0 : _directorRowHeight),
          blurSigma: 0,
          alwaysFadeTop: true,
          alwaysFadeBottom: true,
          child: _buildMessageList(group),
        ),
      );
    }

    return GradientBackground(
      scope: YanciBackgroundScope.chat,
      presetOverride: _boundBackgroundPreset,
      chatPaletteOverride: _boundChatPalette,
      foregroundOverride: _boundChatForeground,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: true,
            body: GestureDetector(
              // 點空白處收起鍵盤（與單聊相同）。
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: SafeArea(
                child: Column(
                  children: [
                    const SizedBox(height: _headerHeight),
                    Expanded(
                      child: ThinkingStickyScope(
                        controller: _thinkingSticky,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            viewport,
                            if (group != null)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: _buildDirectorRow(group),
                              ),
                            if (_showJumpToLatest)
                              Positioned(
                                right: YanciTheme.spacingMd,
                                bottom:
                                    YanciTheme.spacingSm +
                                    (group == null ? 0 : _directorRowHeight),
                                child: JumpToLatestButton(
                                  colors: _noticeColors,
                                  preset: _boundBackgroundPreset,
                                  onTap: () => _scrollToBottom(
                                    immediate: true,
                                    force: true,
                                  ),
                                ),
                              ),
                            Positioned(
                              top: 4,
                              left: 0,
                              right: 0,
                              child: ThinkingStickyCapsule(
                                controller: _thinkingSticky,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_pendingImagePaths.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: PendingImageTray(
                          paths: _pendingImagePaths,
                          onRemove: (index) => setState(
                            () => _pendingImagePaths.removeAt(index),
                          ),
                        ),
                      ),
                    if (_pendingSticker != null)
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(
                                File(_pendingSticker!.filePath),
                                width: 48,
                                height: 48,
                                cacheWidth:
                                    StickerPreviewQuality.cacheDimension(
                                      context,
                                      logicalSize: 48,
                                      previousMinimum: 64,
                                    ),
                                cacheHeight:
                                    StickerPreviewQuality.cacheDimension(
                                      context,
                                      logicalSize: 48,
                                      previousMinimum: 64,
                                    ),
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                                errorBuilder: (_, _, _) => Container(
                                  width: 48,
                                  height: 48,
                                  color: YanciTheme.glassInputBg,
                                  child: const Icon(
                                    Icons.broken_image,
                                    size: 16,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _pendingSticker!.line ??
                                    _pendingSticker!.mood ??
                                    '',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: L.pick(
                                en: 'Remove sticker',
                                zhTW: '取消表情',
                                zhCN: '取消表情',
                              ),
                              onPressed: () =>
                                  setState(() => _pendingSticker = null),
                              constraints: const BoxConstraints.tightFor(
                                width: 44,
                                height: 44,
                              ),
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: YanciTheme.textSecondary.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    InputBar(
                      sendStyle: sendButtonStyleFromName(
                        YanciTheme.sendButtonStyle,
                      ),
                      sendCustomPath: YanciTheme.sendButtonCustomPath,
                      externalController: _inputCtrl,
                      userPersonaId: _personaId,
                      // 群聊的＋：圖片、表情包、轉帳（先選收款人）與拼手氣紅包。
                      onImagesPicked: _addPendingImages,
                      onStickerTap: () => unawaited(_openStickerPicker()),
                      showTransfer: _shellEconomyEnabled,
                      onTransferTap: () => unawaited(_openTransferSheet()),
                      onLuckyPacketTap: _shellEconomyEnabled
                          ? () => unawaited(_openLuckyPacketSheet())
                          : null,
                      showScratch: false,
                      showShop: false,
                      showBackpack: false,
                      hasPendingContent:
                          _pendingImagePaths.isNotEmpty ||
                          _pendingSticker != null,
                      hintText: L.pick(
                        en: 'Message the group (use @name to mention)…',
                        zhTW: '在群裡說點什麼（輸入 @名字 可指定回覆）…',
                        zhCN: '在群里说点什么（输入 @名字 可指定回复）…',
                      ),
                      onSend: (text) => unawaited(_sendUserMessage(text)),
                      isSendBlocked: _loading || group == null || _generating,
                      isGeneratingResponse: _generating,
                      onStopGeneration: _stopGeneration,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // 頂欄疊在 Scaffold 外面，沒有 Material 祖先時文字會出現黃色雙底線。
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(bottom: false, child: _buildHeader(group)),
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool> _confirmGroupDelete(
  BuildContext context,
  String title, {
  required AdaptiveSheetColors colors,
  required BackgroundPreset? preset,
}) => showAdaptiveConfirm(
  context: context,
  colors: colors,
  preset: preset,
  title: title,
  confirmLabel: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
  destructive: true,
);

/// 群聊記憶與 1v1 記憶開關面板。群聊頁與角色頁的群聊卡共用；
/// 從群聊卡打開時沒有窗口，[conversationId] 留空。
Future<void> showGroupMemorySheet(
  BuildContext context, {
  required GroupChat group,
  String conversationId = '',
  required List<GroupMemory> initialMemories,
  required Map<String, Map<String, dynamic>> charactersById,
  required String Function(GroupChatMember member) memberName,
  ValueChanged<GroupChat>? onGroupChanged,
  AdaptiveSheetColors? colors,
  BackgroundPreset? preset,
}) {
  return showModalBottomSheet<void>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _GroupMemorySheet(
      group: group,
      conversationId: conversationId,
      initialMemories: initialMemories,
      charactersById: charactersById,
      memberName: memberName,
      onGroupChanged: onGroupChanged,
      colors: colors ?? AdaptiveSheetColors(null),
      preset: preset,
    ),
  );
}

/// 可上拉到全高、整頁可捲動；輸入框 controller 由自身 state 持有，
/// 退場動畫結束後才 dispose。
class _GroupMemorySheet extends StatefulWidget {
  const _GroupMemorySheet({
    required this.group,
    required this.conversationId,
    required this.initialMemories,
    required this.charactersById,
    required this.memberName,
    required this.onGroupChanged,
    required this.colors,
    required this.preset,
  });

  final GroupChat group;
  final String conversationId;
  final List<GroupMemory> initialMemories;
  final Map<String, Map<String, dynamic>> charactersById;
  final String Function(GroupChatMember member) memberName;
  final ValueChanged<GroupChat>? onGroupChanged;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<_GroupMemorySheet> createState() => _GroupMemorySheetState();
}

class _GroupMemorySheetState extends State<_GroupMemorySheet> {
  final TextEditingController _addCtrl = TextEditingController();
  AdaptiveSheetColors get _colors => widget.colors;
  late GroupChat _group = widget.group;
  late List<GroupMemory> _memories = widget.initialMemories;
  Set<String> _departedIds = const <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadDepartures());
  }

  Future<void> _loadDepartures() async {
    final departures = await DatabaseGroupChatsExtension.getGroupDepartures();
    if (mounted) {
      setState(() => _departedIds = departures[_group.id] ?? const <String>{});
    }
  }

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  String _modeShort(SoloMemoryAccessMode mode) => switch (mode) {
    SoloMemoryAccessMode.isolated => L.pick(
      en: 'Isolated',
      zhTW: '隔離',
      zhCN: '隔离',
    ),
    SoloMemoryAccessMode.discreet => L.pick(
      en: 'Discreet',
      zhTW: '默契',
      zhCN: '默契',
    ),
    SoloMemoryAccessMode.full => L.pick(en: 'Full', zhTW: '全開', zhCN: '全开'),
  };

  Future<void> _reloadMemories() async {
    final next = await DatabaseGroupChatsExtension.getGroupMemories(_group.id);
    if (mounted) setState(() => _memories = next);
  }

  Future<void> _setMode(
    GroupChatMember member,
    SoloMemoryAccessMode mode,
  ) async {
    final updated =
        await DatabaseGroupChatsExtension.updateMemberSoloMemoryMode(
          groupId: _group.id,
          characterId: member.characterId,
          mode: mode,
        );
    if (updated == null || !mounted) return;
    setState(() => _group = updated);
    widget.onGroupChanged?.call(updated);
  }

  Future<void> _addMemory() async {
    final text = _addCtrl.text.trim();
    if (text.isEmpty) return;
    final now = DateTime.now();
    final aliases = await GroupMemoryService.groupAliases(_group);
    // 你手動記的事，現在群裡的人都記得。
    await DatabaseGroupChatsExtension.insertGroupMemory(
      GroupMemory(
        groupId: _group.id,
        conversationId: widget.conversationId,
        content: text,
        aboutIds: GroupMemoryService.aboutIdsFor(text, aliases),
        rememberedBy: <String>[for (final m in _group.members) m.characterId],
        createdAt: now,
        updatedAt: now,
      ),
    );
    _addCtrl.clear();
    await _reloadMemories();
  }

  Future<void> _deleteMemory(GroupMemory memory) async {
    final confirmed = await _confirmGroupDelete(
      context,
      L.pick(en: 'Delete this memory?', zhTW: '刪除這條群聊記憶？', zhCN: '删除这条群聊记忆？'),
      colors: widget.colors,
      preset: widget.preset,
    );
    if (!confirmed) return;
    await DatabaseGroupChatsExtension.deleteGroupMemory(memory.id!);
    await _reloadMemories();
  }

  Widget _buildMemberModeRow(GroupChatMember member) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.memberName(member),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodyText.copyWith(
                fontWeight: FontWeight.w500,
                color: _colors.palette?.primary,
              ),
            ),
          ),
          // 跟群設定同一款主題膠囊，不用 Material 預設的分段按鈕。
          SizedBox(
            width: 168,
            child: SegmentedPill<SoloMemoryAccessMode>(
              values: SoloMemoryAccessMode.values,
              selected: member.soloMemoryMode,
              labelOf: _modeShort,
              palette: _colors.palette,
              onChanged: (mode) => unawaited(_setMode(member, mode)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMemoryTile(GroupMemory memory) {
    return GroupMemoryCard(
      key: ValueKey<int?>(memory.id),
      memory: memory,
      people: GroupMemoryPerson.forGroup(
        _group,
        widget.charactersById,
        _departedIds,
      ),
      onDelete: memory.id == null
          ? null
          : () => unawaited(_deleteMemory(memory)),
      colors: _colors,
      preset: widget.preset,
    );
  }

  @override
  Widget build(BuildContext context) {
    return HomeNotesSheetViewport(
      builder: (context, scrollController) => AdaptiveSheetFrame(
        colors: _colors,
        preset: widget.preset,
        themed: (child) => DecoratedBox(
          decoration: BoxDecoration(
            color: YanciTheme.surfacePanel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(color: YanciTheme.glassBorder, width: 0.6),
            ),
          ),
          child: child,
        ),
        // 整片（含把手與標題）都在同一個捲動視圖裡：往上拖先拉高面板，
        // 拉滿後再捲內容。
        child: ListView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(
            20,
            10,
            20,
            20 +
                (_colors.surface == null
                    ? MediaQuery.paddingOf(context).bottom
                    : 0),
          ),
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: _colors.secondary.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.auto_stories_outlined,
                  size: 20,
                  color: _colors.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L.pick(
                      en: 'Group Memories & 1v1 Memory Switch',
                      zhTW: '群聊記憶與 1v1 記憶開關',
                      zhCN: '群聊记忆与 1v1 记忆开关',
                    ),
                    style: YanciTheme.headingMedium.copyWith(
                      fontSize: 16.5,
                      color: _colors.palette?.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              L.pick(
                en: 'Per-character 1v1 memory access (Isolated / Discreet / Full)',
                zhTW: '各角色在群內的 1v1 記憶調用權限（隔離 / 默契保密 / 全開可 Cue）',
                zhCN: '各角色在群内的 1v1 记忆调用权限（隔离 / 默契保密 / 全开可 Cue）',
              ),
              style: YanciTheme.bodySmall.copyWith(color: _colors.secondary),
            ),
            const SizedBox(height: 8),
            ..._group.members.map(_buildMemberModeRow),
            Divider(
              height: 22,
              color: _colors.palette?.primary.withValues(alpha: 0.16),
            ),
            Text(
              L.pick(
                en: 'Shared Group Memories (${_memories.length})',
                zhTW: '本群共同記憶（${_memories.length} 條）',
                zhCN: '本群共同记忆（${_memories.length} 条）',
              ),
              style: YanciTheme.bodyText.copyWith(
                fontWeight: FontWeight.w600,
                color: _colors.palette?.primary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _addCtrl,
                    style: _colors.palette == null
                        ? null
                        : _colors.on(YanciTheme.bodyText),
                    cursorColor: _colors.palette?.primary,
                    decoration: _colors.field(
                      hintText: L.pick(
                        en: 'Add a shared memory for this group…',
                        zhTW: '手動記一條本群共同回憶或約定…',
                        zhCN: '手动记一条本群共同回忆或约定…',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _colors.accent,
                    foregroundColor: _colors.surface,
                  ),
                  onPressed: () => unawaited(_addMemory()),
                  child: Text(L.pick(en: 'Add', zhTW: '新增', zhCN: '新增')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_memories.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  L.pick(
                    en: 'No group memories yet. Characters will also save notable shared moments automatically.',
                    zhTW: '還沒有群聊記憶。對話中出現值得留存的共同事件時，角色也會自動記下。',
                    zhCN: '还没有群聊记忆。对话中出现值得留存的共同事件时，角色也会自动记下。',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    color: _colors.secondary,
                  ),
                ),
              )
            else
              ..._memories.map(_buildMemoryTile),
          ],
        ),
      ),
    );
  }
}

class _ShellRequest {
  const _ShellRequest({required this.amount, this.count = 1, this.recipient});

  final int amount;
  final int count;
  final GroupChatMember? recipient;
}

/// 群聊貝殼面板：轉帳（選一位＋金額）或拼手氣紅包（總額＋份數）。
/// 只收集輸入；扣款在呼叫端一次結算。
class _GroupShellSheet extends StatefulWidget {
  const _GroupShellSheet({
    required this.luckyPacket,
    required this.balance,
    required this.members,
    required this.memberName,
  });

  final bool luckyPacket;
  final int balance;
  final List<GroupChatMember> members;
  final String Function(GroupChatMember member) memberName;

  @override
  State<_GroupShellSheet> createState() => _GroupShellSheetState();
}

class _GroupShellSheetState extends State<_GroupShellSheet> {
  final TextEditingController _amountCtrl = TextEditingController();
  GroupChatMember? _recipient;
  late int _count = widget.members.length;

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  int get _amount => int.tryParse(_amountCtrl.text.trim()) ?? 0;

  String? get _problem {
    final amount = _amount;
    if (amount <= 0) return null;
    if (amount > widget.balance) {
      return L.pick(en: 'Not enough shells', zhTW: '貝殼不夠', zhCN: '贝壳不够');
    }
    if (widget.luckyPacket && amount < _count) {
      return L.pick(
        en: 'Each share needs at least 1 shell',
        zhTW: '每份至少 1 貝殼',
        zhCN: '每份至少 1 贝壳',
      );
    }
    return null;
  }

  bool get _canSubmit =>
      _amount > 0 &&
      _problem == null &&
      (widget.luckyPacket || _recipient != null);

  Widget _pill(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? YanciTheme.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: selected
                    ? YanciTheme.accent.withValues(alpha: 0.55)
                    : YanciTheme.glassBorder,
                width: 0.7,
              ),
            ),
            child: Text(
              label,
              style: YanciTheme.bodySmall.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? YanciTheme.accent : YanciTheme.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: YanciTheme.surfacePanel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: YanciTheme.glassBorder, width: 0.6),
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const ShellCoinIcon(size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.luckyPacket
                        ? L.pick(
                            en: 'Lucky red packet',
                            zhTW: '拼手氣紅包',
                            zhCN: '拼手气红包',
                          )
                        : L.pick(en: 'Transfer', zhTW: '轉帳', zhCN: '转账'),
                    style: YanciTheme.headingMedium.copyWith(fontSize: 16),
                  ),
                ),
                Text(
                  L.pick(
                    en: 'Balance ${widget.balance}',
                    zhTW: '餘額 ${widget.balance}',
                    zhCN: '余额 ${widget.balance}',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    color: YanciTheme.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              widget.luckyPacket
                  ? L.pick(en: 'Shares', zhTW: '分成幾份', zhCN: '分成几份')
                  : L.pick(en: 'To', zhTW: '轉給誰', zhCN: '转给谁'),
              style: YanciTheme.bodySmall.copyWith(
                color: YanciTheme.textSecondary,
              ),
            ),
            Wrap(
              spacing: 8,
              children: widget.luckyPacket
                  ? [
                      for (var n = 1; n <= widget.members.length; n++)
                        _pill(
                          L.pick(en: '$n', zhTW: '$n 份', zhCN: '$n 份'),
                          _count == n,
                          () => setState(() => _count = n),
                        ),
                    ]
                  : [
                      for (final m in widget.members)
                        _pill(
                          widget.memberName(m),
                          _recipient?.characterId == m.characterId,
                          () => setState(() => _recipient = m),
                        ),
                    ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _amountCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              decoration: YanciTheme.themedInputDecoration(
                hintText: widget.luckyPacket
                    ? L.pick(en: 'Total shells', zhTW: '紅包總額', zhCN: '红包总额')
                    : L.pick(en: 'Amount', zhTW: '金額', zhCN: '金额'),
              ),
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  problem,
                  style: YanciTheme.bodySmall.copyWith(color: Colors.redAccent),
                ),
              ),
            if (widget.luckyPacket)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  L.pick(
                    en: 'Split at random among random members right away; the luckiest one speaks first.',
                    zhTW: '發出就隨機分給其中幾位，金額也隨機；手氣最佳的會先開口。',
                    zhCN: '发出就随机分给其中几位，金额也随机；手气最佳的会先开口。',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11,
                    color: YanciTheme.textSecondary,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: YanciTheme.accent,
                ),
                onPressed: _canSubmit
                    ? () => Navigator.pop(
                        context,
                        _ShellRequest(
                          amount: _amount,
                          count: _count,
                          recipient: _recipient,
                        ),
                      )
                    : null,
                child: Text(
                  widget.luckyPacket
                      ? L.pick(en: 'Send', zhTW: '塞進紅包', zhCN: '塞进红包')
                      : L.pick(en: 'Transfer', zhTW: '轉過去', zhCN: '转过去'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
