import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:gal/gal.dart';
import '../theme/app_theme.dart';
import '../services/sticker_service.dart';
import '../services/locale_strings.dart';
import '../services/tts_service.dart';
import '../services/api_adapter.dart';
import '../services/settings_manager.dart';
import '../services/memory_guard_service.dart';
import '../services/memory_actions.dart';
import '../services/provider_model_catalog.dart';
import '../memory/database.dart';
import '../models/memory_action_proposal.dart';
import '../models/message_extras.dart';
import '../models/web_search_trace.dart';
import '../models/background_preset.dart';
import '../services/scratch_service.dart';
import '../services/transfer_service.dart';
import '../services/marriage_service.dart';
import 'gift_card.dart';
import 'marriage_cert_card.dart';
import 'scratch_card.dart';
import 'transfer_card.dart';
import 'tts_play_button.dart';
import 'voice_strip_bubble.dart';
import 'sticker_image.dart';
import 'adaptive_sheet.dart';
import 'bubble_action_glyph.dart';
import 'bubble_action_panel.dart';
import 'chat_avatar.dart';
import 'web_search_thinking_node.dart';
import 'thinking_detail_sheet.dart';
import 'thinking_context_widgets.dart';
import 'thinking_sticky_capsule.dart';
import 'themed_notice.dart';
import 'saved_memory_sheet.dart';
import 'heartbeat_line.dart';
import 'gradient_background.dart';
import 'message_image_grid.dart';
import 'message_quote_line.dart';
import 'message_stamps.dart';
import '../utils/markdown_headings.dart';
import '../utils/thinking_blocks.dart';
import 'selection_handles.dart';
import '../theme/holt_page_transitions.dart';

/// 聊天氣泡 — 思考鏈 + markdown + 表情包圖片 + 長按菜單
class ChatBubble extends StatefulWidget {
  final String text;
  final bool isUser;
  final bool isStreaming;
  final DateTime? timestamp;
  final VoidCallback? onEdit;

  /// 長按選單加入「刪除」；AI 氣泡有它時也開放長按選單（群聊用）。
  final VoidCallback? onDelete;

  /// 長按選單加入「回覆」（跟右滑同一件事，給不方便滑的人）。
  final VoidCallback? onReply;

  /// 長按選單最上面多一排貼貼；位置是氣泡內的比例（0～1）。
  final void Function(String face, Offset position)? onStamp;
  final List<MessageStamp> stamps;
  final ValueChanged<MessageStamp>? onStampRemoved;

  /// false＝先收著時間，由外層（雙擊）決定何時打開。
  final bool showTimestamp;
  final String? messageId;
  final String? imagePath;
  final List<String> imagePaths;
  final String? conversationId;
  final String? conversationTitle;
  final String? characterId;
  final String? avatarPath;
  final String? avatarPersonaId;
  final String? avatarCharacterId;
  final bool showAvatar;
  final bool showAvatarImage;

  /// 平鋪模式頭像右邊的一行（群聊用來放發言人名字與型號，不另起一層）。
  final Widget? avatarSideLabel;

  /// 這輪開始等回覆的時間。等待計時從這裡算，氣泡捲出畫面再捲回來也不歸零。
  final DateTime? waitingSince;

  /// 同一條回覆的各顆氣泡共用這個 key；懸浮思考膠囊用它判斷整條回覆還在不在畫面裡。
  final Object? stickyReplyKey;
  final bool groupedWithPrevious;
  final bool groupedWithNext;
  final bool tightGroupWithPrevious;
  final bool tightGroupWithNext;
  final bool showToolbar;
  final String? toolbarText;
  final String? toolbarMessageId;

  /// 複製／收藏／朗讀收進「⋯」裡，時間戳那排只剩「時間 ⚡ ⋯」（群聊氣泡模式，沉浸用）。
  final bool toolbarInMenu;
  final bool cacheHit;
  final String replyProvider;
  final String replyModel;
  final bool incomplete;
  final VoidCallback? onRetryIncomplete;
  final bool selectable;
  final bool selected;
  final VoidCallback? onSelectionToggle;
  final bool captureMode;

  /// Whether this widget should play the message entrance animation.
  /// Persisted assistant messages have already animated on the streaming
  /// surface, so replaying here would briefly make completed text invisible.
  final bool animateEntry;

  /// Smoothly reveals metadata that only becomes available after the streamed
  /// reply is parsed and persisted. Historical messages render immediately.
  final bool animateContextReveal;
  final bool forceThemeBubbleColors;
  final bool? thinkingExpandedOverride;
  final bool includeThinkingDetails;
  final bool includeMemoryDetails;
  final bool includeEmotionDetails;
  final int pendingMemoryActionCount;
  final bool hasUnreadMemoryActions;
  final VoidCallback? onMemoryReviewTap;
  final List<MemoryActionProposal> pendingMemoryProposals;
  final Future<void> Function(MemoryActionProposal proposal, String decision)?
  onInlineMemoryProposal;
  final WebSearchDisplayTrace? webSearchTrace;

  /// 記憶過程日誌（注入/寫入/刪除/合併，Done 收尾），空則不顯示
  final String memoryLog;

  /// 刮刮樂數據（非 null 時在氣泡下方顯示迷你卡片）
  final ScratchData? scratchData;

  /// 轉帳數據（非 null 時在氣泡下方顯示轉帳卡片）
  final TransferData? transferData;
  final String transferUserPersonaId;
  final VoidCallback? onTransferUpdated;

  /// 禮物名稱（非 null 時在氣泡下方顯示禮物卡片）
  final String? giftName;

  /// 對方已回覆 → 禮物卡片顯示「已收下」
  final bool giftAccepted;

  /// 角色從商店送給 user；顯示「已收到」而不是「禮物已送出」。
  final bool giftReceivedFromCharacter;

  /// 結婚證書（非 null 時在氣泡下方顯示證書卡）
  final MarriageCertDisplay? marriageCert;

  /// 她遞的證書未簽時，點擊卡片簽署
  final VoidCallback? onCertSignTap;

  const ChatBubble({
    super.key,
    required this.text,
    required this.isUser,
    this.isStreaming = false,
    this.timestamp,
    this.onEdit,
    this.onDelete,
    this.onReply,
    this.onStamp,
    this.stamps = const <MessageStamp>[],
    this.onStampRemoved,
    this.showTimestamp = true,
    this.messageId,
    this.imagePath,
    this.imagePaths = const <String>[],
    this.conversationId,
    this.conversationTitle,
    this.characterId,
    this.avatarPath,
    this.avatarPersonaId,
    this.avatarCharacterId,
    this.showAvatar = false,
    this.showAvatarImage = true,
    this.avatarSideLabel,
    this.waitingSince,
    this.stickyReplyKey,
    this.groupedWithPrevious = false,
    this.groupedWithNext = false,
    this.tightGroupWithPrevious = false,
    this.tightGroupWithNext = false,
    this.showToolbar = true,
    this.toolbarText,
    this.toolbarMessageId,
    this.toolbarInMenu = false,
    this.cacheHit = false,
    this.replyProvider = '',
    this.replyModel = '',
    this.incomplete = false,
    this.onRetryIncomplete,
    this.selectable = false,
    this.selected = false,
    this.onSelectionToggle,
    this.captureMode = false,
    this.animateEntry = true,
    this.animateContextReveal = false,
    this.forceThemeBubbleColors = false,
    this.thinkingExpandedOverride,
    this.includeThinkingDetails = true,
    this.includeMemoryDetails = true,
    this.includeEmotionDetails = true,
    this.pendingMemoryActionCount = 0,
    this.hasUnreadMemoryActions = false,
    this.onMemoryReviewTap,
    this.pendingMemoryProposals = const [],
    this.onInlineMemoryProposal,
    this.webSearchTrace,
    this.memoryLog = '',
    this.scratchData,
    this.transferData,
    this.transferUserPersonaId = 'default',
    this.onTransferUpdated,
    this.giftName,
    this.giftAccepted = false,
    this.giftReceivedFromCharacter = false,
    this.marriageCert,
    this.onCertSignTap,
  });

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble>
    with SingleTickerProviderStateMixin {
  static String? _checkedChatBackgroundPath;
  static bool _checkedChatBackgroundExists = false;
  BackgroundPreset? _scopedBackgroundPreset;
  ChatBackgroundPresetScope? _chatBackgroundScope;

  bool _thinkingExpanded = false;
  bool _memLogExpanded = false;
  final ThinkingSheetCoordinator _thinkingSheet = ThinkingSheetCoordinator();

  /// 懸浮膠囊：思考入口的位置、正在聽的捲動、所屬的頁面控制器。
  final GlobalKey _thinkingLauncherKey = GlobalKey();

  static const String _stampMenuPrefix = 'stamp:';

  /// 氣泡本體，貼貼的座標以它為準。
  final GlobalKey _stampAreaKey = GlobalKey();
  ScrollPosition? _stickyPosition;
  ThinkingStickyController? _sticky;
  Object? _stickyRegisteredKey;
  bool _stickyCheckScheduled = false;
  String? _inlineMemoryBusyId;
  bool _isSaved = false;
  late AnimationController _entryCtrl;

  late Animation<double> _bubbleOpacity;
  late Animation<double> _scaleY;
  late Animation<double> _scaleX;
  late Animation<double> _contentOpacity;
  late Animation<double> _avatarOpacity; // 頭像原地漸顯，不參與氣泡縮放
  bool _didStartEntryAnimation = false;
  late bool _contextRevealVisible;
  bool _didScheduleContextReveal = false;

  @override
  void initState() {
    super.initState();
    _contextRevealVisible = !widget.animateContextReveal;
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );

    _bubbleOpacity = Tween(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryCtrl,
        curve: const Interval(0.0, 0.15, curve: Curves.easeOut),
      ),
    );

    _scaleY =
        TweenSequence<double>([
          TweenSequenceItem(
            tween: Tween(
              begin: 0.3,
              end: 1.08,
            ).chain(CurveTween(curve: Curves.easeOut)),
            weight: 35,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 1.08,
              end: 0.96,
            ).chain(CurveTween(curve: Curves.easeInOut)),
            weight: 15,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 0.96,
              end: 1.0,
            ).chain(CurveTween(curve: Curves.easeOut)),
            weight: 10,
          ),
        ]).animate(
          CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.0, 0.6)),
        );

    _scaleX =
        TweenSequence<double>([
          TweenSequenceItem(
            tween: Tween(
              begin: 0.3,
              end: 0.5,
            ).chain(CurveTween(curve: Curves.easeOut)),
            weight: 30,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 0.5,
              end: 1.03,
            ).chain(CurveTween(curve: Curves.easeOut)),
            weight: 30,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 1.03,
              end: 1.0,
            ).chain(CurveTween(curve: Curves.easeInOut)),
            weight: 10,
          ),
        ]).animate(
          CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.0, 0.7)),
        );

    _contentOpacity = Tween(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryCtrl,
        curve: const Interval(0.55, 0.85, curve: Curves.easeIn),
      ),
    );

    _avatarOpacity = Tween(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryCtrl,
        curve: const Interval(0.0, 0.65, curve: Curves.easeOut),
      ),
    );

    _checkSaved();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindSticky();
    if (_didStartEntryAnimation) return;
    _didStartEntryAnimation = true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!widget.animateEntry || widget.captureMode || reduceMotion) {
      _entryCtrl.value = 1;
    } else {
      _entryCtrl.forward();
    }
    if (!_contextRevealVisible && !_didScheduleContextReveal) {
      _didScheduleContextReveal = true;
      if (widget.captureMode || reduceMotion) {
        _contextRevealVisible = true;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _contextRevealVisible = true);
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ChatBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    _registerStickyPart();
    _thinkingSheet.notify();
  }

  Widget _contextReveal(Widget child) {
    // 一般顯示時氣泡上方只剩 Thinking，串流途中就已經出現過了；
    // 定稿換成正式訊息時再從 0 展開一次，會把第一顆氣泡往下頂。直接顯示。
    if (!widget.captureMode && widget.thinkingExpandedOverride == null) {
      return child;
    }
    final reduceMotion =
        widget.captureMode || MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final visible =
        !widget.animateContextReveal || _contextRevealVisible || reduceMotion;
    return ClipRect(
      child: AnimatedAlign(
        key: const ValueKey('context-reveal-anchor'),
        alignment: Alignment.topLeft,
        heightFactor: visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: child,
        ),
      ),
    );
  }

  Future<void> _checkSaved() async {
    final messageId = widget.toolbarMessageId ?? widget.messageId;
    if (widget.isUser || messageId == null) return;
    try {
      final saved = await DatabaseHelper.isMessageSaved(messageId);
      if (mounted) setState(() => _isSaved = saved);
    } catch (_) {}
  }

  Future<void> _toggleSave() async {
    final messageId = widget.toolbarMessageId ?? widget.messageId;
    final text = widget.toolbarText ?? widget.text;
    if (messageId == null) return;
    HapticFeedback.lightImpact();
    try {
      if (_isSaved) {
        await DatabaseHelper.unsaveMessage(messageId);
      } else {
        await DatabaseHelper.saveMessage(
          messageId: messageId,
          content: VoiceStripParser.readable(MessageStamp.strip(text))
              .replaceAll(TtsService.audioTagRe, '')
              .replaceAll(RegExp(r'\[call_event:[^\]]*\]'), '')
              .trim(),
          characterId: widget.characterId ?? 'default',
          conversationId: widget.conversationId,
        );
      }
      if (mounted) setState(() => _isSaved = !_isSaved);
    } catch (e) {
      debugPrint('收藏失敗: $e');
    }
  }

  /// 回覆至少還要露出這麼多，思考膠囊才黏上去（快整條捲走時就不黏了）。
  static const double _kStickyMinVisible = 24;

  void _bindSticky() {
    final sticky = widget.captureMode
        ? null
        : ThinkingStickyScope.maybeOf(context);
    final position = sticky == null
        ? null
        : Scrollable.maybeOf(context)?.position;
    if (!identical(position, _stickyPosition)) {
      _stickyPosition?.removeListener(_updateSticky);
      _stickyPosition = position;
      position?.addListener(_updateSticky);
    }
    if (!identical(sticky, _sticky)) {
      _sticky?.release(this);
      _unregisterStickyPart();
      _sticky = sticky;
    }
    _registerStickyPart();
  }

  void _registerStickyPart() {
    final sticky = _sticky;
    final key = widget.isUser ? null : widget.stickyReplyKey;
    if (_stickyRegisteredKey == key) return;
    _unregisterStickyPart();
    if (sticky == null || key == null) return;
    sticky.registerPart(key, context);
    _stickyRegisteredKey = key;
  }

  void _unregisterStickyPart() {
    final key = _stickyRegisteredKey;
    if (key == null) return;
    _sticky?.unregisterPart(key, context);
    _stickyRegisteredKey = null;
  }

  /// 不只捲動：串流長高、定稿換成正式訊息、拆成多顆時版面也會變，
  /// 每次重建後補量一次，最新那條的思考沒在畫面裡也能馬上黏上去。
  void _scheduleStickyCheck() {
    if (_sticky == null || widget.isUser || _stickyCheckScheduled) return;
    _stickyCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stickyCheckScheduled = false;
      _updateSticky();
    });
  }

  /// 這條回覆還在畫面裡、思考入口已經捲出頂部 → 膠囊黏上；否則放開。
  void _updateSticky() {
    final sticky = _sticky;
    if (sticky == null || !mounted) return;
    final launcher = _thinkingLauncherKey.currentContext?.findRenderObject();
    final self = context.findRenderObject();
    final line = sticky.lineY;
    if (line == null ||
        launcher is! RenderBox ||
        !launcher.attached ||
        !launcher.hasSize ||
        self is! RenderBox ||
        !self.attached ||
        !self.hasSize) {
      sticky.release(this);
      return;
    }
    final launcherBottom = launcher
        .localToGlobal(Offset(0, launcher.size.height))
        .dy;
    final ownBottom = self.localToGlobal(Offset(0, self.size.height)).dy;
    // 多氣泡時看整條回覆的最後一顆，不是只看掛思考的第一顆。
    final replyKey = widget.stickyReplyKey;
    final replyBottom = replyKey == null ? null : sticky.replyBottom(replyKey);
    final selfBottom = replyBottom == null || replyBottom < ownBottom
        ? ownBottom
        : replyBottom;
    if (launcherBottom <= line && selfBottom > line + _kStickyMinVisible) {
      sticky.claim(this, () => unawaited(_showThinkingSheet()));
    } else {
      sticky.release(this);
    }
  }

  void _updateContextState(VoidCallback update) {
    setState(update);
    _thinkingSheet.notify();
  }

  ThinkingContextLogParts _contextLogParts() {
    return parseThinkingContextLog(
      widget.memoryLog,
      includeMemory: widget.includeMemoryDetails,
      includeEmotion: widget.includeEmotionDetails,
    );
  }

  @override
  void dispose() {
    _cacheHitPopover?.remove();
    _cacheHitPopover = null;
    _replyInfoPopover?.remove();
    _replyInfoPopover = null;
    _stickyPosition?.removeListener(_updateSticky);
    _unregisterStickyPart();
    _sticky?.release(this);
    _thinkingSheet.dispose();
    _entryCtrl.dispose();
    super.dispose();
  }

  void _showImageMenu(BuildContext ctx, String imagePath) {
    HapticFeedback.mediumImpact();
    final backdrop = _thinkingSheetBackdrop();
    final colors = AdaptiveSheetColors(
      backdrop == null
          ? null
          : (surface: backdrop.tint, text: _chatBackgroundBubbleTextColor()),
    );
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: ctx,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => AdaptiveSheetFrame(
        colors: colors,
        preset: backdrop?.preset,
        themed: (child) => Container(
          margin: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: YanciTheme.overlaySurface,
            borderRadius: BorderRadius.circular(YanciTheme.radiusInput),
            border: Border.all(color: YanciTheme.glassBorder, width: 0.5),
          ),
          child: SafeArea(child: child),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                Icons.save_alt_rounded,
                color: colors.accent,
                size: 20,
              ),
              title: Text(
                L.pick(en: 'Save Image', zhTW: '保存圖片', zhCN: '保存图片'),
                style: TextStyle(fontSize: 15, color: colors.primary),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _saveImage(imagePath);
              },
            ),
            Divider(
              height: 0.5,
              color: colors.palette?.primary.withValues(alpha: 0.16),
            ),
            ListTile(
              leading: Icon(
                Icons.close_rounded,
                color: colors.secondary,
                size: 20,
              ),
              title: Text(
                L.get('chat_cancel'),
                style: TextStyle(fontSize: 15, color: colors.secondary),
              ),
              onTap: () => Navigator.pop(sheetContext),
            ),
          ],
        ),
      ),
    );
  }

  /// 全屏查看圖片（不壓縮畫質 + 可保存；多圖可左右滑）
  void _openFullScreenImage(
    BuildContext ctx,
    List<String> paths,
    int initialIndex,
  ) {
    if (paths.isEmpty) return;
    Navigator.of(ctx).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black87,
        barrierDismissible: true,
        pageBuilder: (context, anim, secondAnim) => FadeTransition(
          opacity: anim,
          child: ImageGalleryViewer(
            paths: paths,
            initialIndex: initialIndex.clamp(0, paths.length - 1),
            onSave: _saveImage,
          ),
        ),
        transitionDuration: const Duration(milliseconds: 200),
      ),
    );
  }

  Future<void> _saveImage(String imagePath) async {
    try {
      final file = File(imagePath);
      if (!await file.exists()) throw Exception('文件不存在');

      await Gal.putImage(imagePath);

      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Saved to Gallery', zhTW: '已保存到相冊'),
        duration: const Duration(milliseconds: 1500),
      );
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Save failed: $e', zhTW: '保存失敗：$e'),
        tone: ThemedNoticeTone.error,
        duration: const Duration(milliseconds: 2000),
      );
    }
  }

  Future<void> _speakText(String text) async {
    final provider = await TtsSettings.getTtsProvider();
    final model = await TtsSettings.getTtsElevenlabsModel();
    final keepTags =
        provider == 'elevenlabs' &&
        (model == 'eleven_v3' || model == 'eleven_v4');
    final clean = TtsService.extractSpeechContent(
      text,
      keepAudioTags: keepTags,
    );
    if (clean.isEmpty || !TtsService.hasSpeakableContent(clean)) return;
    TtsService.speak(
      clean,
      // 必須和 TtsPlayButton 監聽的 id 一致：拆分回覆的最後一段
      // messageId 是 msg_X_N、工具列用 msg_X，不一致時有聲音但沒動畫。
      messageId: widget.toolbarMessageId ?? widget.messageId,
      conversationId: widget.conversationId,
      conversationTitle: widget.conversationTitle,
      characterId: widget.characterId,
    );
  }

  (String?, String) _parseThinking(String rawText) {
    final text = collapseRepeatedThinking(rawText);
    final closed = RegExp(
      r'<(?:think|thinking|thought)\b[^>]*>(.*?)'
      r'</(?:think|thinking|thought)\s*>',
      dotAll: true,
      caseSensitive: false,
    );
    final match = closed.firstMatch(text);
    if (match != null) {
      final thinking = match.group(1)?.trim() ?? '';
      return (
        thinking.isEmpty ? null : thinking,
        text.replaceFirst(closed, '').trim(),
      );
    }
    // 開標籤存在但未閉合：可能仍在串流，也可能是模型在
    // token 上限處正常結束。任何情況都不應把 <think> 原始標籤顯示為正文。
    final open = RegExp(
      r'<(?:think|thinking|thought)\b[^>]*>',
      caseSensitive: false,
    ).firstMatch(text);
    if (open != null) {
      final before = text.substring(0, open.start).trim();
      final thinking = text.substring(open.end).trim();
      // 思考還沒吐字：不畫空的思考入口，氣泡照樣顯示「正在輸入中」。
      return (thinking.isEmpty ? null : thinking, before);
    }
    return (null, text);
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// 氣泡本體（文字、語音條、表情）共用：貼貼蓋在上面，長按叫出選單。
  Widget _withStampsAndMenu(Widget content, BubbleBackdropColors? colors) {
    final stamped = StampLayer(
      key: _stampAreaKey,
      stamps: widget.stamps,
      onRemove: widget.captureMode ? null : widget.onStampRemoved,
      child: content,
    );
    final hasMenu =
        widget.isUser ||
        widget.onDelete != null ||
        widget.onReply != null ||
        widget.onStamp != null;
    if (!hasMenu || widget.captureMode) return stamped;
    return GestureDetector(
      onLongPressStart: (details) =>
          unawaited(_showContextMenu(context, details.globalPosition, colors)),
      child: stamped,
    );
  }

  Future<void> _placeStamp(String face) async {
    final area = _stampAreaKey.currentContext?.findRenderObject();
    if (area is! RenderBox || !area.hasSize) return;
    final bounds = area.localToGlobal(Offset.zero) & area.size;
    final center = await pickStampPosition(context, face: face, bounds: bounds);
    if (center == null || !mounted) return;
    widget.onStamp!(
      face,
      Offset(
        (center.dx - bounds.left) / bounds.width,
        (center.dy - bounds.top) / bounds.height,
      ),
    );
  }

  Future<void> _showContextMenu(
    BuildContext ctx,
    Offset pos,
    BubbleBackdropColors? colors,
  ) async {
    final ink = BubbleActionPanel.textColor(colors);
    PopupMenuItem<String> item(String value, Widget icon, String label) =>
        PopupMenuItem<String>(
          value: value,
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: ink,
                  fontFamily: YanciTheme.fontFamily,
                ),
              ),
            ],
          ),
        );
    final v = await showMenu<String>(
      context: ctx,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      // 底、邊框與圓角都由 BubbleActionPanel 畫，選單本身透明。
      color: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      menuPadding: EdgeInsets.zero,
      items: [
        BubbleMenuEntry(
          child: BubbleActionPanel(
            colors: colors,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.onStamp != null)
                  StampPickRow(
                    ink: ink,
                    onPick: (face) =>
                        Navigator.pop(ctx, '$_stampMenuPrefix$face'),
                    onEdit: (emoji) => unawaited(() async {
                      final face = await BubbleActionPanel.editStampFaces(
                        ctx,
                        emoji: emoji,
                        colors: colors,
                      );
                      // 選單還開著：編輯完看得到新的那排，點了顏文字才收。
                      if (face != null && ctx.mounted) {
                        Navigator.pop(ctx, '$_stampMenuPrefix$face');
                      }
                    }()),
                  ),
                item(
                  'copy',
                  BubbleActionGlyph(
                    type: BubbleActionGlyphType.copy,
                    color: ink,
                  ),
                  L.get('chat_copy'),
                ),
                if (widget.onReply != null)
                  item(
                    'reply',
                    ReplyArrow(size: 16, color: ink),
                    L.pick(en: 'Reply', zhTW: '回覆', zhCN: '回复'),
                  ),
                if (widget.isUser && widget.onEdit != null)
                  item(
                    'edit',
                    Icon(Icons.edit_outlined, size: 16, color: ink),
                    L.pick(en: 'Edit and resend', zhTW: '編輯重發', zhCN: '编辑重发'),
                  ),
                if (widget.onDelete != null)
                  item(
                    'delete',
                    Icon(Icons.delete_outline_rounded, size: 16, color: ink),
                    L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    if (v == 'copy') {
      Clipboard.setData(
        ClipboardData(
          text: VoiceStripParser.readable(
            MarriageService.stripHiddenCertMetadata(
              MessageStamp.strip(widget.text),
            ),
          ),
        ),
      );
      if (!ctx.mounted) return;
      showThemedPillNotice(
        ctx,
        L.get('chat_copied'),
        duration: const Duration(milliseconds: 800),
      );
    } else if (v == 'edit') {
      widget.onEdit?.call();
    } else if (v == 'delete') {
      widget.onDelete?.call();
    } else if (v == 'reply') {
      widget.onReply?.call();
    } else if (v != null && v.startsWith(_stampMenuPrefix)) {
      await _placeStamp(v.substring(_stampMenuPrefix.length));
    }
  }

  bool _usesSingleLinePill(
    BuildContext context,
    String text,
    double screenWidth,
  ) {
    final value = text.trim();
    if (value.isEmpty || value.contains('\n')) return false;
    // 區塊型 Markdown 與表情標籤即使字面只有一行，也不是短句氣泡。
    if (RegExp(
      r'^(#{1,6}|>|[-*+]\s|\d+[.)]\s|```|\[sticker:)',
    ).hasMatch(value)) {
      return false;
    }
    final maxTextWidth =
        screenWidth * (widget.showAvatar ? 0.62 : 0.72) -
        YanciTheme.spacingMd * 2;
    if (maxTextWidth <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(text: value, style: YanciTheme.bodyText),
      maxLines: 2,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxTextWidth);
    return painter.computeLineMetrics().length == 1;
  }

  BorderRadius _bubbleBorderRadius({
    required bool singleLine,
    required double radius,
  }) {
    final outer = Radius.circular(singleLine ? YanciTheme.radiusPill : radius);
    final softJoined = Radius.circular(
      singleLine ? 14.0 : (radius * 0.70).clamp(8.0, 22.0),
    );
    final tightJoined = Radius.circular((radius * 0.32).clamp(5.5, 7.5));
    final previousJoined = widget.tightGroupWithPrevious
        ? tightJoined
        : softJoined;
    final nextJoined = widget.tightGroupWithNext ? tightJoined : softJoined;
    if (widget.isUser) {
      return BorderRadius.only(
        topLeft: outer,
        bottomLeft: outer,
        topRight: widget.groupedWithPrevious ? previousJoined : outer,
        bottomRight: widget.groupedWithNext ? nextJoined : outer,
      );
    }
    return BorderRadius.only(
      topLeft: widget.groupedWithPrevious ? previousJoined : outer,
      bottomLeft: widget.groupedWithNext ? nextJoined : outer,
      topRight: outer,
      bottomRight: outer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sw = MediaQuery.of(context).size.width;
    _chatBackgroundScope = ChatBackgroundPresetScope.of(context);
    _scopedBackgroundPreset = _chatBackgroundScope?.preset;
    final hasCustomChatBackground =
        !widget.forceThemeBubbleColors &&
        (_chatBackgroundScope == null
            ? _hasCustomChatBackground()
            : _chatBackgroundScope!.hasCustomImage);
    final BubbleBackdropColors? backdropColors = hasCustomChatBackground
        ? (
            backdrop: _chatBackgroundScope?.preset,
            surface: _chatBackgroundAiBubbleColor(),
            text: _chatBackgroundBubbleTextColor(),
            onBackground:
                _chatBackgroundScope?.foreground?.secondary ??
                _chatBackgroundBubbleTextColor(),
          )
        : null;
    final r = YanciTheme.radiusBubble.clamp(6.0, 32.0);
    final (thinking, rawDisplay) = widget.isUser
        ? (null, widget.text)
        : _parseThinking(widget.text);
    var displayText =
        VoiceStripParser.stripAudioTagsOutsideVoice(
              MarriageService.stripHiddenCertMetadata(
                widget.isUser ? rawDisplay : MessageStamp.strip(rawDisplay),
              ),
            )
            .replaceAll(RegExp(r'\[call_event:[^\]]*\]'), '') // 通話事件隱藏
            .replaceAll(RegExp(r'\[call_action:[^\]]*\]'), '') // 通話操作隱藏
            .replaceAll(RegExp(r'\[transfer:\d+\]'), '') // 轉帳標記隱藏（卡片顯示）
            .replaceAll(RegExp(r'\[gift:[^\]\n]{1,40}\]'), '') // 送禮標記隱藏
            .replaceAll(
              RegExp(r'\[gift_received:[^\]\n]{1,40}\]'),
              '',
            ) // 角色送達禮物標記隱藏
            .replaceAll(RegExp(r'\[scratch_gift:\w+\]'), '') // 刮刮卡禮物標記隱藏
            .trim();
    if (widget.isUser && displayText.startsWith('[shop_invite]')) {
      final name = widget.conversationTitle ?? '';
      displayText = L.pick(
        en: '🛍 Invited ${name.isEmpty ? 'them' : name} to browse the shop together',
        zhTW: '🛍 邀請${name.isEmpty ? '對方' : ' $name '}一起逛商店',
      );
    }
    if (!widget.isUser) {
      // 協議標籤清單統一在 ProtocolTags（含殘缺標籤），這裡只是保險層。
      displayText = VisibleModelOutput.protocolStripped(displayText);
    }
    final imagePaths = widget.imagePaths.isNotEmpty
        ? widget.imagePaths
        : (widget.imagePath == null
              ? const <String>[]
              : <String>[widget.imagePath!]);
    final hasImageContent = imagePaths.isNotEmpty;
    final hasBubbleContent = displayText.isNotEmpty || widget.isStreaming;

    final contextLog = _contextLogParts();
    final visibleMemoryLog = contextLog.memoryLog;
    final visibleEmotionLog = contextLog.emotionLog;
    final visibleEmotionCoordinate = contextLog.emotionCoordinate;

    final shouldShowScratch =
        widget.scratchData != null &&
        (widget.scratchData!.who == 'user' ? widget.isUser : !widget.isUser);

    final transferData = widget.transferData;
    final shouldShowTransfer =
        transferData != null &&
        ((transferData.direction == 'toChar' && widget.isUser) ||
            (transferData.direction == 'toUser' && !widget.isUser));

    final shouldShowGift = widget.giftName != null;

    final shouldShowMarriageCert = widget.marriageCert != null;

    // 一般顯示：思考留在氣泡上方，心情（色點）和記憶（工具列圖示）收到氣泡底下。
    // 長截圖與強制展開照舊整棵樹排在上方。
    final splitTails =
        !widget.captureMode && widget.thinkingExpandedOverride == null;
    final hasMood =
        !widget.isUser &&
        (visibleEmotionLog.isNotEmpty || visibleEmotionCoordinate.isNotEmpty);
    final hasMemo =
        !widget.isUser &&
        (visibleMemoryLog.isNotEmpty ||
            widget.pendingMemoryActionCount > 0 ||
            _inlineMemoryProposals.isNotEmpty);
    final hasTails = splitTails && (hasMood || hasMemo);
    final treeMemoryLog = splitTails ? '' : visibleMemoryLog;
    final treeEmotionLog = splitTails ? '' : visibleEmotionLog;
    final treeEmotionCoordinate = splitTails ? '' : visibleEmotionCoordinate;
    _scheduleStickyCheck();
    final hasContextTree =
        !widget.isUser &&
        ((widget.includeThinkingDetails && thinking != null) ||
            widget.webSearchTrace != null ||
            (!splitTails &&
                (hasMood || hasMemo || widget.pendingMemoryActionCount > 0)));

    final hasAnyContent =
        hasBubbleContent ||
        hasImageContent ||
        hasContextTree ||
        shouldShowScratch ||
        shouldShowTransfer ||
        shouldShowGift ||
        shouldShowMarriageCert;

    if (!hasAnyContent) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: _entryCtrl,
      builder: (context, _) {
        final origin = widget.isUser
            ? Alignment.bottomRight
            : Alignment.bottomLeft;
        final aiFlatMode = !widget.isUser && YanciTheme.aiBubbleFlat;
        return Padding(
          padding: EdgeInsets.only(
            left: widget.isUser
                ? sw * (widget.showAvatar ? 0.15 : 0.2)
                : aiFlatMode
                ? math.max(20.0, sw * 0.055)
                : YanciTheme.spacingMd,
            right: widget.isUser
                ? YanciTheme.spacingMd
                : aiFlatMode
                ? math.max(40.0, sw * 0.115)
                : sw * (widget.showAvatar ? 0.15 : 0.2),
            top: widget.groupedWithPrevious
                ? (widget.tightGroupWithPrevious ? 1.5 : 2)
                : YanciTheme.spacingSm,
            bottom: widget.groupedWithNext
                ? (widget.tightGroupWithNext ? 1.5 : 2)
                : YanciTheme.spacingSm,
          ),
          child: Align(
            alignment: widget.isUser
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: widget.isUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.selectable && !widget.isUser) ...[
                      _buildSelectionMark(),
                      const SizedBox(width: 8),
                    ],
                    if (widget.showAvatar && !widget.isUser && !aiFlatMode) ...[
                      // 上方掛著 Thinking 入口時，頭像讓出那一行的高度，
                      // 跟氣泡頂端對齊（和沒有 Thinking 的氣泡一樣），不跟入口並排。
                      Padding(
                        padding: EdgeInsets.only(
                          top: splitTails && hasContextTree
                              ? kThinkingLauncherHeight
                              : 0,
                        ),
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: widget.showAvatarImage
                              ? Opacity(
                                  opacity: _avatarOpacity.value,
                                  child: _buildAvatar(),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Column(
                        crossAxisAlignment: widget.isUser
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (aiFlatMode && widget.showAvatar) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: widget.showAvatarImage
                                      ? Opacity(
                                          opacity: _avatarOpacity.value,
                                          child: _buildAvatar(),
                                        )
                                      : null,
                                ),
                                if (widget.avatarSideLabel != null &&
                                    widget.showAvatarImage) ...[
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: SizedBox(
                                      height: 40,
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: widget.avatarSideLabel,
                                      ),
                                    ),
                                  ),
                                ],
                                if (hasContextTree) ...[
                                  const SizedBox(width: 12),
                                  Flexible(
                                    child: _contextReveal(
                                      RepaintBoundary(
                                        key: const ValueKey(
                                          'avatar-side-context-anchor',
                                        ),
                                        child: _buildContextTree(
                                          thinking:
                                              widget.includeThinkingDetails
                                              ? thinking
                                              : null,
                                          memoryLog: treeMemoryLog,
                                          emotionLog: treeEmotionLog,
                                          emotionCoordinate:
                                              treeEmotionCoordinate,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                          ] else if (hasContextTree)
                            _contextReveal(
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: RepaintBoundary(
                                  key: const ValueKey(
                                    'avatar-side-context-anchor',
                                  ),
                                  child: _buildContextTree(
                                    thinking: widget.includeThinkingDetails
                                        ? thinking
                                        : null,
                                    memoryLog: treeMemoryLog,
                                    emotionLog: treeEmotionLog,
                                    emotionCoordinate: treeEmotionCoordinate,
                                  ),
                                ),
                              ),
                            ),
                          Opacity(
                            key: const ValueKey('chat-bubble-entry-opacity'),
                            opacity: _bubbleOpacity.value,
                            child: Transform(
                              alignment: origin,
                              transform: Matrix4.diagonal3Values(
                                _scaleX.value,
                                _scaleY.value,
                                1,
                              ),
                              // 尾巴那排（時間、複製、重生成…）不能算進氣泡的內在寬度：
                              // 放在 IntrinsicWidth 裡時，短短的最後一顆會被工具列撐成工具列那麼寬。
                              child: Column(
                                crossAxisAlignment: widget.isUser
                                    ? CrossAxisAlignment.end
                                    : CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IntrinsicWidth(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (hasImageContent)
                                          // 外層 Column 是 stretch：不包 Align 的話，
                                          // 配文比縮略圖寬時圖會被硬拉到配文寬度。
                                          Align(
                                            alignment: widget.isUser
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                            child: MessageImageGrid(
                                              paths: imagePaths,
                                              onTap: (path) {
                                                final viewable = imagePaths
                                                    .where(
                                                      (p) => p != 'generating',
                                                    )
                                                    .toList();
                                                _openFullScreenImage(
                                                  context,
                                                  viewable,
                                                  viewable.indexOf(path),
                                                );
                                              },
                                              onLongPress: (path) =>
                                                  _showImageMenu(context, path),
                                            ),
                                          ),
                                        if (hasImageContent && hasBubbleContent)
                                          const SizedBox(height: 6),
                                        if (hasBubbleContent)
                                          _alignBesideImages(
                                            hasImages: hasImageContent,
                                            child: Builder(
                                              builder: (context) {
                                                final overlayAsset =
                                                    widget.isUser
                                                    ? YanciTheme.bubbleUserAsset
                                                    : YanciTheme.bubbleAiAsset;
                                                final imageBackgroundBubbleColor =
                                                    hasCustomChatBackground
                                                    ? (widget.isUser
                                                          ? _chatBackgroundUserBubbleColor()
                                                          : _chatBackgroundAiBubbleColor())
                                                    : null;
                                                final imageBackgroundBubbleOpacity =
                                                    hasCustomChatBackground
                                                    ? _chatBackgroundBubbleOpacity()
                                                    : 1.0;
                                                final isSingleLinePill =
                                                    _usesSingleLinePill(
                                                      context,
                                                      displayText,
                                                      sw,
                                                    );
                                                final bubbleRadius =
                                                    _bubbleBorderRadius(
                                                      singleLine:
                                                          isSingleLinePill,
                                                      radius: r,
                                                    );
                                                final baseBubbleColor =
                                                    imageBackgroundBubbleColor ??
                                                    (widget.isUser
                                                        ? YanciTheme.userBubble
                                                        : YanciTheme.aiBubble);
                                                final presetAiGradient =
                                                    imageBackgroundBubbleColor ==
                                                            null &&
                                                        !widget.isUser
                                                    ? YanciTheme
                                                          .aiBubbleGradient
                                                    : null;
                                                final baseBorderColor =
                                                    widget.isUser
                                                    ? YanciTheme
                                                          .userBubbleBorder
                                                    : YanciTheme.aiBubbleBorder;
                                                final stickerSegments =
                                                    displayText.contains(
                                                      '[sticker:',
                                                    )
                                                    ? StickerService.parseResponse(
                                                        displayText,
                                                      )
                                                    : const <ChatSegment>[];
                                                final sanitizedVoiceText =
                                                    !widget.isUser
                                                    ? VoiceStripParser.stripUnclosedOrStrayVoiceTags(
                                                        displayText,
                                                      )
                                                    : displayText;
                                                final pureVoiceText =
                                                    !widget.isUser
                                                    ? VoiceStripParser.extractPureVoiceText(
                                                        sanitizedVoiceText,
                                                      )
                                                    : null;
                                                if (pureVoiceText != null) {
                                                  return _withStampsAndMenu(
                                                    VoiceStripBubble(
                                                      spokenText: pureVoiceText,
                                                      stripKey:
                                                          widget.messageId ??
                                                          'voice_${widget.characterId ?? 'c'}_${pureVoiceText.hashCode}',
                                                      characterId:
                                                          widget.characterId,
                                                      conversationId:
                                                          widget.conversationId,
                                                      conversationTitle: widget
                                                          .conversationTitle,
                                                      isStreaming:
                                                          widget.isStreaming,
                                                      colors: backdropColors,
                                                    ),
                                                    backdropColors,
                                                  );
                                                }
                                                final isPureSticker =
                                                    stickerSegments
                                                        .isNotEmpty &&
                                                    stickerSegments.any(
                                                      (s) =>
                                                          s is StickerSegment,
                                                    ) &&
                                                    stickerSegments.every(
                                                      (s) =>
                                                          s is StickerSegment ||
                                                          (s is TextSegment &&
                                                              s.text
                                                                  .trim()
                                                                  .isEmpty),
                                                    );
                                                final detachedUserStickerIds =
                                                    widget.isUser &&
                                                        !isPureSticker
                                                    ? stickerSegments
                                                          .whereType<
                                                            StickerSegment
                                                          >()
                                                          .map(
                                                            (s) => s.stickerId,
                                                          )
                                                          .toList(
                                                            growable: false,
                                                          )
                                                    : const <int>[];
                                                final bubbleDisplayText =
                                                    detachedUserStickerIds
                                                        .isNotEmpty
                                                    ? sanitizedVoiceText
                                                          .replaceAll(
                                                            RegExp(
                                                              r'\[sticker:\d+\]',
                                                            ),
                                                            '',
                                                          )
                                                          .trim()
                                                    : sanitizedVoiceText;
                                                final unframedBubble =
                                                    aiFlatMode || isPureSticker;
                                                final bubble = Container(
                                                  key: const ValueKey(
                                                    'chat-bubble-surface',
                                                  ),
                                                  padding: isPureSticker
                                                      ? const EdgeInsets.symmetric(
                                                          horizontal: 2.0,
                                                          vertical: 2.0,
                                                        )
                                                      : EdgeInsets.symmetric(
                                                          horizontal: aiFlatMode
                                                              ? 4.0
                                                              : 15.0,
                                                          vertical: aiFlatMode
                                                              ? 6.0
                                                              : 12,
                                                        ),
                                                  decoration: unframedBubble
                                                      ? null
                                                      : BoxDecoration(
                                                          color:
                                                              baseBubbleColor,
                                                          gradient:
                                                              presetAiGradient ??
                                                              YanciTheme.bubbleGlazeGradient(
                                                                baseBubbleColor,
                                                                isDark:
                                                                    YanciTheme
                                                                        .isDark,
                                                              ),
                                                          borderRadius:
                                                              bubbleRadius,
                                                          border:
                                                              overlayAsset ==
                                                                  null
                                                              ? Border.all(
                                                                  color: YanciTheme.bubbleGlazeBorderColor(
                                                                    baseBorderColor.withValues(
                                                                      alpha:
                                                                          baseBorderColor
                                                                              .a *
                                                                          imageBackgroundBubbleOpacity,
                                                                    ),
                                                                    isDark: YanciTheme
                                                                        .isDark,
                                                                  ),
                                                                  width: 0.65,
                                                                )
                                                              : null,
                                                          boxShadow:
                                                              YanciTheme.bubbleGlazeShadows(
                                                                    isDark: YanciTheme
                                                                        .isDark,
                                                                  )
                                                                  .map(
                                                                    (
                                                                      shadow,
                                                                    ) => BoxShadow(
                                                                      color: shadow.color.withValues(
                                                                        alpha:
                                                                            shadow.color.a *
                                                                            imageBackgroundBubbleOpacity *
                                                                            (widget.tightGroupWithNext
                                                                                ? 0.45
                                                                                : 1.0),
                                                                      ),
                                                                      blurRadius:
                                                                          shadow
                                                                              .blurRadius *
                                                                          (widget.tightGroupWithNext
                                                                              ? 0.5
                                                                              : 1.0),
                                                                      spreadRadius:
                                                                          shadow
                                                                              .spreadRadius,
                                                                      offset: Offset(
                                                                        shadow
                                                                            .offset
                                                                            .dx,
                                                                        shadow.offset.dy *
                                                                            (widget.tightGroupWithNext
                                                                                ? 0.35
                                                                                : 1.0),
                                                                      ),
                                                                    ),
                                                                  )
                                                                  .toList(),
                                                        ),
                                                  child: Opacity(
                                                    opacity:
                                                        _contentOpacity.value,
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          widget.isUser
                                                          ? CrossAxisAlignment
                                                                .end
                                                          : CrossAxisAlignment
                                                                .start,
                                                      children: [
                                                        if (bubbleDisplayText
                                                            .isNotEmpty)
                                                          Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .end,
                                                            children: [
                                                              Flexible(
                                                                child: _MixedContent(
                                                                  backdropColors:
                                                                      backdropColors,
                                                                  onStamp:
                                                                      widget.onStamp ==
                                                                              null ||
                                                                          widget
                                                                              .captureMode
                                                                      ? null
                                                                      : (
                                                                          face,
                                                                        ) => unawaited(
                                                                          _placeStamp(
                                                                            face,
                                                                          ),
                                                                        ),
                                                                  text:
                                                                      bubbleDisplayText,
                                                                  characterId:
                                                                      widget
                                                                          .characterId,
                                                                  conversationId:
                                                                      widget
                                                                          .conversationId,
                                                                  conversationTitle:
                                                                      widget
                                                                          .conversationTitle,
                                                                  messageId: widget
                                                                      .messageId,
                                                                  isStreaming:
                                                                      widget
                                                                          .isStreaming,
                                                                  color:
                                                                      hasCustomChatBackground
                                                                      ? _chatBackgroundBubbleTextColor()
                                                                      : YanciTheme
                                                                            .textOnBubble,
                                                                  selectable:
                                                                      !widget
                                                                          .isUser,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        if (displayText
                                                                .isEmpty &&
                                                            widget.isStreaming)
                                                          _TypingIndicator(
                                                            startedAt: widget
                                                                .waitingSince,
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                );

                                                final bubbleWithOverlay =
                                                    overlayAsset != null &&
                                                        !isPureSticker
                                                    ? Stack(
                                                        children: [
                                                          bubble,
                                                          Positioned.fill(
                                                            child: IgnorePointer(
                                                              child: Opacity(
                                                                opacity:
                                                                    imageBackgroundBubbleOpacity,
                                                                child: Image.asset(
                                                                  overlayAsset,
                                                                  key: const ValueKey(
                                                                    'themed-bubble-frame',
                                                                  ),
                                                                  scale: 16,
                                                                  fit: BoxFit
                                                                      .fill,
                                                                  centerSlice:
                                                                      const Rect.fromLTRB(
                                                                        20,
                                                                        20,
                                                                        60,
                                                                        60,
                                                                      ),
                                                                  filterQuality:
                                                                      FilterQuality
                                                                          .high,
                                                                  errorBuilder:
                                                                      (
                                                                        _,
                                                                        _,
                                                                        _,
                                                                      ) =>
                                                                          const SizedBox.shrink(),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                    : bubble;

                                                final contentWithDetachedStickers =
                                                    detachedUserStickerIds
                                                        .isEmpty
                                                    ? bubbleWithOverlay
                                                    : Column(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .end,
                                                        children: [
                                                          if (bubbleDisplayText
                                                              .isNotEmpty)
                                                            bubbleWithOverlay,
                                                          for (final sid
                                                              in detachedUserStickerIds) ...[
                                                            if (bubbleDisplayText
                                                                .isNotEmpty)
                                                              const SizedBox(
                                                                height: 6,
                                                              ),
                                                            StickerImage(
                                                              stickerId: sid,
                                                              characterId: widget
                                                                  .characterId,
                                                            ),
                                                          ],
                                                        ],
                                                      );

                                                return _withStampsAndMenu(
                                                  contentWithDetachedStickers,
                                                  backdropColors,
                                                );
                                              },
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if ((hasBubbleContent || hasImageContent) &&
                                      (widget.timestamp != null || hasTails) &&
                                      !widget.isStreaming)
                                    Opacity(
                                      opacity: _contentOpacity.value,
                                      child: Padding(
                                        // AI 這排的起點：氣泡模式貼齊氣泡左緣，
                                        // 平鋪模式對齊正文第一個字（正文左邊距 4）。
                                        padding: EdgeInsets.only(
                                          top: 3,
                                          left: widget.isUser || aiFlatMode
                                              ? 4
                                              : 0,
                                          right: 4,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          mainAxisAlignment: widget.isUser
                                              ? MainAxisAlignment.end
                                              : MainAxisAlignment.start,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            if (splitTails && hasMood)
                                              _buildMoodDot(
                                                visibleEmotionLog,
                                                visibleEmotionCoordinate,
                                              ),
                                            if (widget.timestamp != null &&
                                                widget.showTimestamp)
                                              Text(
                                                _formatTime(widget.timestamp!),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color:
                                                      _chatBackgroundScope
                                                          ?.foreground
                                                          ?.secondary ??
                                                      YanciTheme.textSecondary
                                                          .withValues(
                                                            alpha: 0.4,
                                                          ),
                                                ),
                                              ),
                                            if (splitTails && hasMemo)
                                              _buildMemoIcon(visibleMemoryLog),
                                            if (!widget.isUser &&
                                                widget.showToolbar &&
                                                !widget.toolbarInMenu) ...[
                                              const SizedBox(width: 5),
                                              _buildToolbarTapTarget(
                                                label: L.get('chat_copy'),
                                                onTap: () {
                                                  HapticFeedback.lightImpact();
                                                  Clipboard.setData(
                                                    ClipboardData(
                                                      text:
                                                          VoiceStripParser.readable(
                                                            widget.toolbarText ??
                                                                displayText,
                                                          ),
                                                    ),
                                                  );
                                                  showThemedPillNotice(
                                                    context,
                                                    L.get('chat_copied'),
                                                    duration: const Duration(
                                                      milliseconds: 800,
                                                    ),
                                                  );
                                                },
                                                child: _buildCopyIcon(),
                                              ),
                                              _buildToolbarTapTarget(
                                                label: _isSaved
                                                    ? L.pick(
                                                        en: 'Remove bookmark',
                                                        zhTW: '取消書籤',
                                                        zhCN: '取消书签',
                                                      )
                                                    : L.pick(
                                                        en: 'Bookmark',
                                                        zhTW: '加入書籤',
                                                        zhCN: '加入书签',
                                                      ),
                                                onTap: _toggleSave,
                                                child: _buildBookmarkIcon(
                                                  color: _isSaved
                                                      ? YanciTheme.accent
                                                      : null,
                                                ),
                                              ),
                                              _buildToolbarTapTarget(
                                                label: L.pick(
                                                  en: 'Read aloud',
                                                  zhTW: '朗讀',
                                                  zhCN: '朗读',
                                                ),
                                                onTap: () => _speakText(
                                                  widget.toolbarText ??
                                                      widget.text,
                                                ),
                                                child: _buildActionIconSlot(
                                                  key: const ValueKey(
                                                    'bubble-action-tts',
                                                  ),
                                                  child: IgnorePointer(
                                                    child: TtsPlayButton(
                                                      messageId:
                                                          widget
                                                              .toolbarMessageId ??
                                                          widget.messageId,
                                                      idleColor:
                                                          _chatBackgroundScope
                                                              ?.foreground
                                                              ?.secondary,
                                                      onTap: () => _speakText(
                                                        widget.toolbarText ??
                                                            widget.text,
                                                      ),
                                                      size:
                                                          _kToolbarSideIconSize *
                                                          _kTtsIconBoost *
                                                          _toolbarGlyphScale(),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (widget.cacheHit) ...[
                                              SizedBox(
                                                width: widget.toolbarInMenu
                                                    ? 2
                                                    : 0,
                                              ),
                                              Semantics(
                                                button: true,
                                                label: L.pick(
                                                  en: 'Context cache hit',
                                                  zhTW: '命中上下文緩存',
                                                  zhCN: '命中上下文缓存',
                                                ),
                                                child: Builder(
                                                  builder: (anchorContext) =>
                                                      GestureDetector(
                                                        key: const ValueKey(
                                                          'bubble-cache-hit',
                                                        ),
                                                        behavior:
                                                            HitTestBehavior
                                                                .opaque,
                                                        onTap: () =>
                                                            _showCacheHitPopover(
                                                              anchorContext,
                                                            ),
                                                        child: SizedBox(
                                                          width: 28,
                                                          height: 44,
                                                          child: Center(
                                                            child: Icon(
                                                              Icons
                                                                  .bolt_rounded,
                                                              size:
                                                                  16 *
                                                                  _toolbarGlyphScale(),
                                                              color:
                                                                  _cacheHitColor(),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                ),
                                              ),
                                            ],
                                            if (!widget.isUser &&
                                                widget.showToolbar) ...[
                                              Tooltip(
                                                message: L.pick(
                                                  en: 'Model and provider',
                                                  zhTW: '模型與渠道',
                                                  zhCN: '模型与渠道',
                                                ),
                                                child: Semantics(
                                                  button: true,
                                                  label: L.pick(
                                                    en: 'View reply model and provider',
                                                    zhTW: '查看回覆模型與渠道',
                                                    zhCN: '查看回复模型与渠道',
                                                  ),
                                                  child: Builder(
                                                    builder: (anchorContext) => GestureDetector(
                                                      key: const ValueKey(
                                                        'bubble-reply-info',
                                                      ),
                                                      behavior: HitTestBehavior
                                                          .opaque,
                                                      onTap: () =>
                                                          _showReplyInfo(
                                                            anchorContext,
                                                          ),
                                                      child: SizedBox(
                                                        width: 28,
                                                        height: 44,
                                                        child: Center(
                                                          child: Icon(
                                                            Icons
                                                                .more_horiz_rounded,
                                                            size:
                                                                17 *
                                                                _toolbarGlyphScale(),
                                                            color:
                                                                _chatBackgroundScope
                                                                    ?.foreground
                                                                    ?.secondary ??
                                                                YanciTheme
                                                                    .textSecondary
                                                                    .withValues(
                                                                      alpha:
                                                                          0.55,
                                                                    ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (widget.incomplete) ...[
                                              const SizedBox(width: 7),
                                              Icon(
                                                Icons.error_outline_rounded,
                                                size: 14,
                                                color: Colors.orange.withValues(
                                                  alpha: 0.8,
                                                ),
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                L.pick(
                                                  en: 'Interrupted',
                                                  zhTW: '回覆中斷',
                                                ),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.orange
                                                      .withValues(alpha: 0.8),
                                                ),
                                              ),
                                              if (widget.onRetryIncomplete !=
                                                  null) ...[
                                                const SizedBox(width: 5),
                                                TextButton(
                                                  onPressed:
                                                      widget.onRetryIncomplete,
                                                  style: TextButton.styleFrom(
                                                    minimumSize: const Size(
                                                      44,
                                                      44,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                        ),
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  child: Text(
                                                    L.pick(
                                                      en: 'Retry',
                                                      zhTW: '重試',
                                                    ),
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: YanciTheme.accent,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (shouldShowScratch || shouldShowTransfer)
                            Opacity(
                              opacity: _bubbleOpacity.value,
                              child: Transform(
                                alignment: origin,
                                transform: Matrix4.diagonal3Values(
                                  _scaleX.value,
                                  _scaleY.value,
                                  1,
                                ),
                                child: Column(
                                  crossAxisAlignment: widget.isUser
                                      ? CrossAxisAlignment.end
                                      : CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (shouldShowScratch &&
                                        widget.messageId != null &&
                                        widget.characterId != null)
                                      IntrinsicWidth(
                                        child: ScratchMiniCard(
                                          messageId: widget.messageId!,
                                          data: widget.scratchData!,
                                          characterId: widget.characterId!,
                                          fallbackUserPersonaId:
                                              widget.transferUserPersonaId,
                                        ),
                                      ),
                                    if (shouldShowTransfer &&
                                        widget.messageId != null &&
                                        widget.characterId != null)
                                      TransferMiniCard(
                                        messageId:
                                            widget.toolbarMessageId ??
                                            widget.messageId!,
                                        data: widget.transferData!,
                                        characterId: widget.characterId!,
                                        fallbackUserPersonaId:
                                            widget.transferUserPersonaId,
                                        canAct:
                                            widget.transferData!.direction ==
                                                'toUser' &&
                                            widget.transferData!.status ==
                                                'pending',
                                        onUpdated: widget.onTransferUpdated,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (shouldShowGift)
                            GiftMiniCard(
                              giftName: widget.giftName!,
                              accepted: widget.giftAccepted,
                              receivedFromCharacter:
                                  widget.giftReceivedFromCharacter,
                            ),
                          if (shouldShowMarriageCert)
                            MarriageCertCard(
                              userName: widget.marriageCert!.userName,
                              charName: widget.marriageCert!.charName,
                              signed: widget.marriageCert!.signed,
                              date: widget.marriageCert!.date,
                              onSignTap: widget.onCertSignTap,
                            ),
                        ],
                      ),
                    ),
                    if (widget.showAvatar && widget.isUser) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: widget.showAvatarImage
                            ? Opacity(
                                opacity: _avatarOpacity.value,
                                child: _buildAvatar(),
                              )
                            : null,
                      ),
                    ],
                    if (widget.selectable && widget.isUser) ...[
                      const SizedBox(width: 8),
                      _buildSelectionMark(),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSelectionMark() {
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      label: L.pick(
        en: selected ? 'Deselect message' : 'Select message',
        zhTW: selected ? '取消選取消息' : '選取消息',
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onSelectionToggle,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? YanciTheme.accent : Colors.transparent,
              border: Border.all(
                color: selected
                    ? YanciTheme.accent
                    : YanciTheme.textSecondary.withValues(alpha: 0.35),
                width: 1.2,
              ),
            ),
            child: selected
                ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }

  double _chatBackgroundBubbleOpacity() {
    if (widget.forceThemeBubbleColors) return YanciTheme.bubbleOpacity;
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) {
        return YanciTheme.bubbleOpacity;
      }
      return _scopedBackgroundPreset?.chatBubbleOpacity ??
          _chatBackgroundScope?.palette?.bubbleOpacity ??
          YanciTheme.bubbleOpacity;
    }
    final preset = _scopedBackgroundPreset;
    if (preset == null) return YanciTheme.chatBackgroundBubbleOpacity;
    return preset.chatBubbleOpacity ?? YanciTheme.chatBackgroundBubbleOpacity;
  }

  Color _chatBackgroundAiBubbleColor() {
    if (widget.forceThemeBubbleColors) return YanciTheme.aiBubble;
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) return YanciTheme.aiBubble;
      final custom = _scopedBackgroundPreset?.chatAiBubbleColor == null
          ? YanciTheme.bubbleColorOverride(
                  YanciTheme.presetId,
                  ThemeBubbleColorRole.aiBubble,
                ) ??
                _chatBackgroundScope?.palette?.aiBubble
          : Color(_scopedBackgroundPreset!.chatAiBubbleColor!);
      final base = custom == null
          ? YanciTheme.aiBubble
          : YanciTheme.applyBubbleBrightness(custom);
      return base.withValues(alpha: _chatBackgroundBubbleOpacity());
    }
    final preset = _scopedBackgroundPreset;
    if (preset == null) {
      return YanciTheme.chatBackgroundAiBubbleColor;
    }
    return (preset.chatAiBubbleColor == null
            ? YanciTheme.chatBackgroundAiBubbleColor.withValues(alpha: 1)
            : YanciTheme.applyBubbleBrightness(
                Color(preset.chatAiBubbleColor!),
              ))
        .withValues(alpha: _chatBackgroundBubbleOpacity());
  }

  Color _chatBackgroundUserBubbleColor() {
    if (widget.forceThemeBubbleColors) return YanciTheme.userBubble;
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) return YanciTheme.userBubble;
      final custom = _scopedBackgroundPreset?.chatUserBubbleColor == null
          ? YanciTheme.bubbleColorOverride(
                  YanciTheme.presetId,
                  ThemeBubbleColorRole.userBubble,
                ) ??
                _chatBackgroundScope?.palette?.userBubble
          : Color(_scopedBackgroundPreset!.chatUserBubbleColor!);
      final base = custom == null
          ? YanciTheme.userBubble
          : YanciTheme.applyBubbleBrightness(custom);
      return base.withValues(alpha: _chatBackgroundBubbleOpacity());
    }
    final preset = _scopedBackgroundPreset;
    if (preset == null) {
      return YanciTheme.chatBackgroundUserBubbleColor;
    }
    return (preset.chatUserBubbleColor == null
            ? YanciTheme.chatBackgroundUserBubbleColor.withValues(alpha: 1)
            : YanciTheme.applyBubbleBrightness(
                Color(preset.chatUserBubbleColor!),
              ))
        .withValues(alpha: _chatBackgroundBubbleOpacity());
  }

  Color _chatBackgroundBubbleTextColor() {
    if (widget.forceThemeBubbleColors) return YanciTheme.textOnBubble;
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) return YanciTheme.textOnBubble;
      final manual = _scopedBackgroundPreset?.chatBubbleTextColor;
      return manual == null
          ? YanciTheme.bubbleColorOverride(
                  YanciTheme.presetId,
                  ThemeBubbleColorRole.textOnBubble,
                ) ??
                _chatBackgroundScope?.palette?.bubbleText ??
                YanciTheme.textOnBubble
          : Color(manual);
    }
    final preset = _scopedBackgroundPreset;
    if (preset == null) return YanciTheme.chatBackgroundBubbleTextColor;
    return preset.chatBubbleTextColor == null
        ? YanciTheme.chatBackgroundBubbleTextColor
        : Color(preset.chatBubbleTextColor!);
  }

  Color _chatBackgroundThinkingTextColor() {
    if (widget.forceThemeBubbleColors) {
      return Color.lerp(
        YanciTheme.textSecondary,
        YanciTheme.textPrimary,
        0.34,
      )!;
    }
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) {
        return Color.lerp(
          YanciTheme.textSecondary,
          YanciTheme.textPrimary,
          0.34,
        )!;
      }
      final manual = _scopedBackgroundPreset?.chatThinkingTextColor;
      return manual == null
          ? _chatBackgroundScope?.palette?.thinkingText ??
                Color.lerp(
                  YanciTheme.textSecondary,
                  YanciTheme.textPrimary,
                  0.34,
                )!
          : Color(manual);
    }
    final preset = _scopedBackgroundPreset;
    if (preset == null) return YanciTheme.chatBackgroundThinkingTextColor;
    return preset.chatThinkingTextColor == null
        ? YanciTheme.chatBackgroundThinkingTextColor
        : Color(preset.chatThinkingTextColor!);
  }

  Color _thinkingTreeLabelColor() {
    if (widget.forceThemeBubbleColors) {
      return Color.lerp(
        YanciTheme.textSecondary,
        YanciTheme.textPrimary,
        0.12,
      )!;
    }
    final scopedColor = _scopedBackgroundPreset?.chatThinkingTextColor;
    if (_chatBackgroundScope != null) {
      if (!_chatBackgroundScope!.hasCustomImage) {
        return Color.lerp(
          YanciTheme.textSecondary,
          YanciTheme.textPrimary,
          0.12,
        )!;
      }
      if (scopedColor != null) return Color(scopedColor);
      return _chatBackgroundScope?.palette?.thinkingText ??
          Color.lerp(YanciTheme.textSecondary, YanciTheme.textPrimary, 0.12)!;
    }
    if (YanciTheme.chatBackgroundThinkingTextOverride != null) {
      return YanciTheme.chatBackgroundThinkingTextColor;
    }
    return Color.lerp(YanciTheme.textSecondary, YanciTheme.textPrimary, 0.12)!;
  }

  Color _thinkingTreeBodyColor() => _chatBackgroundThinkingTextColor();

  bool _hasCustomChatBackground([String? overridePath]) {
    final path = overridePath ?? YanciTheme.chatBackgroundImagePath;
    if (path == _checkedChatBackgroundPath) {
      return _checkedChatBackgroundExists;
    }
    _checkedChatBackgroundPath = path;
    _checkedChatBackgroundExists = path.isNotEmpty && File(path).existsSync();
    return _checkedChatBackgroundExists;
  }

  Widget _buildThinkingMarkdown(String text, {Key? key, bool inSheet = false}) {
    return ThinkingMarkdown(
      key: key,
      text: text,
      bodyColor: _thinkingTreeBodyColor(),
      fontSize: inSheet ? 13 : 11,
    );
  }

  Widget? _buildPendingMemoryActionBadge() {
    final count = widget.pendingMemoryActionCount;
    if (count <= 0) return null;
    final badgeColor = widget.hasUnreadMemoryActions
        ? const Color(0xFFD86B72)
        : YanciTheme.textSecondary;
    final label = L.pick(
      en: '$count pending',
      zhTW: '$count 待確認',
      zhCN: '$count 待确认',
    );
    return Semantics(
      button: widget.onMemoryReviewTap != null,
      label: L.pick(
        en: '$count pending memory proposals. Open review.',
        zhTW: '$count 個記憶提案待確認，點擊開啟提案匣。',
        zhCN: '$count 个记忆提案待确认，点击打开提案匣。',
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onMemoryReviewTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 24),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: badgeColor.withValues(alpha: 0.28),
              width: 0.6,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: badgeColor,
              fontSize: 9,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  /// Thinking 資訊樹中的 Memory 分支；情緒與記憶同輪時收在這裡。
  Widget _buildMemoryLog(
    String log, {
    String emotionLog = '',
    String emotionCoordinate = '',
    bool inSheet = false,
    BuildContext? sheetContext,
  }) {
    final forcedExpanded = widget.thinkingExpandedOverride == true;
    final hasInlineProposals = _inlineMemoryProposals.isNotEmpty;
    final logWidget = _buildToolLog(
      log,
      containerKey: const ValueKey('memory-log-container'),
      label: 'Memory',
      icon: Icons.auto_awesome_outlined,
      expanded: forcedExpanded || _memLogExpanded || hasInlineProposals,
      onTap: forcedExpanded || hasInlineProposals
          ? null
          : () => _updateContextState(() => _memLogExpanded = !_memLogExpanded),
      headerTrailing: _buildPendingMemoryActionBadge(),
      inSheet: inSheet,
      sheetContext: sheetContext,
      trailing: emotionLog.isNotEmpty || emotionCoordinate.isNotEmpty
          ? _buildEmotionBranch(emotionLog, emotionCoordinate, inSheet: inSheet)
          : null,
    );
    final proposals = _inlineMemoryProposals;
    if (proposals.isEmpty) return logWidget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        logWidget,
        for (final proposal in proposals)
          _buildInlineMemoryProposal(proposal, sheetContext: sheetContext),
      ],
    );
  }

  List<MemoryActionProposal> get _inlineMemoryProposals => widget
      .pendingMemoryProposals
      .where(
        (proposal) =>
            proposal.action == MemoryActionProposal.actionCreate &&
            proposal.canExecute,
      )
      .toList(growable: false);

  Future<void> _runInlineMemoryProposal(
    MemoryActionProposal proposal,
    String decision, {
    BuildContext? sheetContext,
  }) async {
    final callback = widget.onInlineMemoryProposal;
    if (callback == null || _inlineMemoryBusyId != null) return;
    _updateContextState(() => _inlineMemoryBusyId = proposal.id);
    try {
      await callback(proposal, decision);
    } catch (error) {
      final message = L.pick(
        en: 'Memory update failed: $error',
        zhTW: '記憶處理失敗：$error',
        zhCN: '记忆处理失败：$error',
      );
      if (sheetContext != null && sheetContext.mounted) {
        showThemedPillNotice(
          sheetContext,
          message,
          tone: ThemedNoticeTone.error,
        );
      } else if (mounted) {
        showThemedPillNotice(context, message, tone: ThemedNoticeTone.error);
      }
    } finally {
      if (mounted) {
        _updateContextState(() => _inlineMemoryBusyId = null);
      }
    }
  }

  Widget _buildInlineMemoryProposal(
    MemoryActionProposal proposal, {
    BuildContext? sheetContext,
  }) {
    final candidate = proposal.candidatePreview;
    final category = candidate['category']?.toString() ?? '';
    final content = candidate['content']?.toString() ?? '';
    final triggers = candidate['triggers']?.toString() ?? '';
    final existing = proposal.targetSnapshots;
    final hasExisting = existing.isNotEmpty;
    final busy = _inlineMemoryBusyId == proposal.id;
    final buttonDisabled = busy || widget.onInlineMemoryProposal == null;
    final proposalTextColor = _chatBackgroundBubbleTextColor();
    final proposalMutedColor = proposalTextColor.withValues(alpha: 0.68);

    return Container(
      key: ValueKey('inline-memory-proposal-${proposal.id}'),
      width: double.infinity,
      margin: const EdgeInsets.only(right: 8, top: 7),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        // Keep pending memory proposals on the same visual surface as the
        // user's bubble. This respects both the theme and the custom-image
        // bubble-opacity slider instead of becoming illegibly transparent.
        color: _chatBackgroundUserBubbleColor(),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: YanciTheme.accent.withValues(alpha: 0.24),
          width: 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 15,
                color: YanciTheme.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  hasExisting
                      ? L.pick(
                          en: 'The model suggests updating a memory',
                          zhTW: '模型建議更新一條記憶',
                          zhCN: '模型建议更新一条记忆',
                        )
                      : L.pick(
                          en: 'The model wants to remember this',
                          zhTW: '模型想記住這件事',
                          zhCN: '模型想记住这件事',
                        ),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: YanciTheme.accent,
                  ),
                ),
              ),
              if (busy)
                const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '[${category.isEmpty ? L.pick(en: 'Memory', zhTW: '記憶', zhCN: '记忆') : category}] $content',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: proposalTextColor,
            ),
          ),
          if (triggers.isNotEmpty)
            Text(
              '@$triggers',
              style: TextStyle(fontSize: 11, color: proposalMutedColor),
            ),
          if (hasExisting) ...[
            const SizedBox(height: 5),
            Text(
              L.pick(en: 'Current: ', zhTW: '目前記憶：', zhCN: '当前记忆：') +
                  (existing.first['content']?.toString() ?? ''),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.4,
                color: proposalMutedColor,
              ),
            ),
          ],
          const SizedBox(height: 7),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 5,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: buttonDisabled
                    ? null
                    : () => _runInlineMemoryProposal(
                        proposal,
                        'reject',
                        sheetContext: sheetContext,
                      ),
                style: TextButton.styleFrom(minimumSize: const Size(0, 40)),
                child: Text(
                  hasExisting
                      ? L.pick(en: 'Keep current', zhTW: '保留目前', zhCN: '保留当前')
                      : L.pick(en: 'Reject', zhTW: '拒絕', zhCN: '拒绝'),
                ),
              ),
              if (hasExisting && proposal.mergePreview.isNotEmpty)
                OutlinedButton(
                  onPressed: buttonDisabled
                      ? null
                      : () => _runInlineMemoryProposal(
                          proposal,
                          MemoryGuardService.createDecisionMerge,
                          sheetContext: sheetContext,
                        ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                  ),
                  child: Text(L.pick(en: 'Merge', zhTW: '合併', zhCN: '合并')),
                ),
              FilledButton.tonal(
                onPressed: buttonDisabled
                    ? null
                    : () => _runInlineMemoryProposal(
                        proposal,
                        MemoryGuardService.createDecisionUseNew,
                        sheetContext: sheetContext,
                      ),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                child: Text(
                  hasExisting
                      ? L.pick(en: 'Use new', zhTW: '使用新記憶', zhCN: '使用新记忆')
                      : L.pick(en: 'Save memory', zhTW: '保存記憶', zhCN: '保存记忆'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolLog(
    String log, {
    required Key containerKey,
    required String label,
    required IconData icon,
    required bool expanded,
    required VoidCallback? onTap,
    Widget? headerTrailing,
    Widget? trailing,
    bool inSheet = false,
    BuildContext? sheetContext,
  }) {
    final lines = log.split('\n');
    final done = lines.isNotEmpty && lines.last.trim() == 'Done';
    final bodyLines = done ? lines.sublist(0, lines.length - 1) : lines;
    // 已寫入記憶庫的條目抽成可點的行，其餘照舊當文字顯示。
    final savedLines = <RegExpMatch>[];
    final validLines = <String>[];
    for (final line in bodyLines) {
      final saved = MemoryActions.insertedLogLine.firstMatch(line.trim());
      if (saved != null) {
        savedLines.add(saved);
      } else if (line.trim().isNotEmpty) {
        validLines.add(line);
      }
    }
    if (validLines.isEmpty && savedLines.isEmpty) {
      return const SizedBox.shrink();
    }
    final activeContext = sheetContext ?? context;
    final bodyColor = _thinkingTreeBodyColor();
    final labelColor = _thinkingTreeLabelColor();
    final fontSize = inSheet ? 13.0 : 11.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(activeContext);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
      button: onTap != null,
      expanded: expanded,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          key: containerKey,
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: labelColor),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: fontSize,
                      color: labelColor,
                      fontFamily: YanciTheme.fontFamily,
                    ),
                  ),
                  if (headerTrailing != null) ...[
                    const SizedBox(width: 6),
                    headerTrailing,
                  ],
                  const SizedBox(width: 3),
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0,
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_right_rounded,
                      size: 15,
                      color: labelColor,
                    ),
                  ),
                ],
              ),
              if (expanded)
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 4, bottom: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final saved in savedLines)
                        _buildSavedMemoryLine(
                          saved,
                          fontSize,
                          bodyColor,
                          sheetContext: activeContext,
                        ),
                      if (validLines.isNotEmpty)
                        _buildThinkingMarkdown(
                          validLines.join('\n'),
                          key: const ValueKey('memory-markdown-content'),
                          inSheet: inSheet,
                        ),
                      if (done)
                        Text(
                          'Done ✓',
                          style: TextStyle(
                            fontSize: fontSize,
                            color: bodyColor,
                            height: 1.5,
                          ),
                        ),
                      if (trailing != null) ...[
                        const SizedBox(height: 4),
                        trailing,
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSavedMemoryLine(
    RegExpMatch saved,
    double fontSize,
    Color c, {
    BuildContext? sheetContext,
  }) {
    final memoryId = int.parse(saved.group(1)!);
    return Semantics(
      button: true,
      child: GestureDetector(
        key: ValueKey('saved-memory-line-$memoryId'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          final targetContext = sheetContext != null && sheetContext.mounted
              ? sheetContext
              : (mounted ? context : null);
          if (targetContext != null) {
            showSavedMemorySheet(
              targetContext,
              memoryId,
              backdrop: _thinkingSheetBackdrop(),
            );
          }
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  L.pick(en: 'Saved ', zhTW: '已記憶 ', zhCN: '已记忆 ') +
                      saved.group(2)!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: fontSize, color: c, height: 1.5),
                ),
              ),
              Icon(Icons.keyboard_arrow_right_rounded, size: 14, color: c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmotionBranch(
    String log,
    String emoLine, {
    bool inSheet = false,
  }) {
    final lines = log.split('\n');
    final done = lines.isNotEmpty && lines.last.trim() == 'Done';
    final bodyLines = done ? lines.sublist(0, lines.length - 1) : lines;
    final validLines = bodyLines.where((l) => l.trim().isNotEmpty).toList();
    final coord = emoLine
        .replaceFirst('情緒座標:', '')
        .replaceFirst('情緒座標：', '')
        .replaceFirst('情绪坐标:', '')
        .replaceFirst('情绪坐标：', '')
        .replaceFirst(
          RegExp(r'^Emotion coordinates\s*:\s*', caseSensitive: false),
          '',
        )
        .trim();
    if (validLines.isEmpty && coord.isEmpty) return const SizedBox.shrink();

    final labelColor = _thinkingTreeLabelColor();
    final bodyColor = _thinkingTreeBodyColor();
    final fontSize = inSheet ? 13.0 : 11.0;
    const label = 'Mood';
    return Semantics(
      container: true,
      label: [
        label,
        if (coord.isNotEmpty) coord,
        ...validLines,
        if (done) 'Done',
      ].join(', '),
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey('emotion-log-container'),
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.favorite_border_rounded,
                    size: 13,
                    color: labelColor,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: fontSize,
                      color: labelColor,
                      fontFamily: YanciTheme.fontFamily,
                    ),
                  ),
                  if (coord.isNotEmpty)
                    Container(
                      key: const ValueKey('emotion-coordinate-container'),
                      padding: const EdgeInsets.only(left: 7),
                      child: Text(
                        coord,
                        style: TextStyle(
                          fontSize: 10,
                          color: labelColor.withValues(alpha: 0.86),
                          fontFamily: YanciTheme.fontFamily,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
              if (validLines.isNotEmpty || done)
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 4, bottom: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ...validLines.map(
                        (line) => Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            line,
                            style: TextStyle(
                              fontSize: fontSize,
                              color: bodyColor,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                      if (done)
                        Text(
                          'Done ✓',
                          style: TextStyle(
                            fontSize: fontSize,
                            color: bodyColor,
                            height: 1.5,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContextTree({
    required String? thinking,
    required String memoryLog,
    required String emotionLog,
    required String emotionCoordinate,
  }) {
    if (thinking == null && widget.webSearchTrace != null) {
      return _buildThinkingTree(
        thinking: '',
        memoryLog: memoryLog,
        emotionLog: emotionLog,
        emotionCoordinate: emotionCoordinate,
      );
    }
    if (thinking == null) {
      if (memoryLog.isNotEmpty || widget.pendingMemoryActionCount > 0) {
        return _buildStandaloneMemory(
          memoryLog,
          emotionLog: emotionLog,
          emotionCoordinate: emotionCoordinate,
        );
      }
      return _buildStandaloneEmotion(emotionLog, emotionCoordinate);
    }

    return _buildThinkingTree(
      thinking: thinking,
      memoryLog: memoryLog,
      emotionLog: emotionLog,
      emotionCoordinate: emotionCoordinate,
    );
  }

  Widget _buildThinkingTree({
    required String thinking,
    required String memoryLog,
    required String emotionLog,
    required String emotionCoordinate,
  }) {
    if (!widget.captureMode && widget.thinkingExpandedOverride == null) {
      return _buildThinkingSheetLauncher();
    }

    final hasVisibleDetails =
        thinking.isNotEmpty ||
        widget.webSearchTrace != null ||
        memoryLog.isNotEmpty ||
        _inlineMemoryProposals.isNotEmpty ||
        emotionLog.isNotEmpty ||
        emotionCoordinate.isNotEmpty;
    final expanded = widget.thinkingExpandedOverride == true
        ? hasVisibleDetails
        : (widget.thinkingExpandedOverride ?? _thinkingExpanded) ||
              _inlineMemoryProposals.isNotEmpty;
    final labelColor = _thinkingTreeLabelColor();
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) || widget.captureMode;
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final onTap = widget.thinkingExpandedOverride == null
        ? () =>
              _updateContextState(() => _thinkingExpanded = !_thinkingExpanded)
        : null;
    final label = L.get('chat_thinking_tree');

    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: onTap != null,
            expanded: expanded,
            label: label,
            child: GestureDetector(
              key: const ValueKey('thinking-chain-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                key: const ValueKey('thinking-chain-container'),
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: labelColor,
                        fontFamily: YanciTheme.fontFamily,
                      ),
                    ),
                    if (widget.pendingMemoryActionCount > 0) ...[
                      const SizedBox(width: 6),
                      _buildPendingMemoryActionBadge()!,
                    ],
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      key: const ValueKey('thinking-tree-chevron'),
                      turns: expanded ? 0.25 : 0,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_right_rounded,
                        size: 16,
                        color: labelColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            _buildThinkingTreeBody(
              thinking: thinking,
              memoryLog: memoryLog,
              emotionLog: emotionLog,
              emotionCoordinate: emotionCoordinate,
            ),
        ],
      ),
    );
  }

  /// 只在一般顯示用（長截圖走展開的樹）；記憶與心情已收到氣泡底下，這裡只剩思考。
  Widget _buildThinkingSheetLauncher() {
    return KeyedSubtree(
      key: _thinkingLauncherKey,
      child: ThinkingSheetLauncher(
        color: _thinkingTreeLabelColor(),
        onTap: _showThinkingSheet,
      ),
    );
  }

  /// 自訂背景時面板的底跟著背景圖走；底色用角色氣泡色，思考字色就是照它算的。
  ThinkingSheetBackdrop? _thinkingSheetBackdrop() {
    final scope = _chatBackgroundScope;
    final preset = scope?.preset;
    if (widget.forceThemeBubbleColors ||
        scope == null ||
        !scope.hasCustomImage ||
        preset == null) {
      return null;
    }
    return (preset: preset, tint: _chatBackgroundAiBubbleColor());
  }

  Future<void> _showThinkingSheet() async {
    if (!mounted) return;
    await _thinkingSheet.show(
      context: context,
      titleColor: _thinkingTreeLabelColor(),
      backdrop: _thinkingSheetBackdrop(),
      contentBuilder: (sheetContext) =>
          _buildCurrentThinkingSheetBody(sheetContext: sheetContext),
    );
  }

  Widget _buildCurrentThinkingSheetBody({BuildContext? sheetContext}) {
    final (thinking, _) = _parseThinking(widget.text);
    return _buildThinkingTreeBody(
      thinking: widget.includeThinkingDetails ? (thinking ?? '') : '',
      memoryLog: '',
      emotionLog: '',
      emotionCoordinate: '',
      includeMemoryProposals: false,
      inSheet: true,
      sheetContext: sheetContext,
    );
  }

  /// 記憶與心情的詳情用同一個面板，只換標題和內容。
  Future<void> _showTailSheet(
    String title,
    WidgetBuilder contentBuilder,
  ) async {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    await _thinkingSheet.show(
      context: context,
      title: title,
      titleColor: _thinkingTreeLabelColor(),
      backdrop: _thinkingSheetBackdrop(),
      contentBuilder: contentBuilder,
    );
  }

  static final RegExp _moodHexRe = RegExp(r'#([0-9a-fA-F]{6})');

  /// 那輪的心情色：情緒紀錄裡 💗 那行的色碼；沒寫就用思考樹的字色。
  Color _moodColor(String emotionLog) {
    for (final line in emotionLog.split('\n').reversed) {
      if (!line.trimLeft().startsWith('💗')) continue;
      final hex = _moodHexRe.firstMatch(line)?.group(1);
      if (hex != null) return Color(int.parse('FF$hex', radix: 16));
    }
    return _thinkingTreeLabelColor();
  }

  /// 色點貼著這排的最左邊（不像其他工具圖示置中在 38 寬的熱區裡），
  /// 才能跟氣泡左緣／平鋪的第一個字對齊。
  Widget _buildMoodDot(String emotionLog, String emotionCoordinate) {
    final dotSize = 8 * _toolbarScale();
    return Tooltip(
      message: 'Mood',
      child: Semantics(
        button: true,
        label: 'Mood',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(
            _showTailSheet(
              'Mood',
              (_) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _buildEmotionBranch(
                  _contextLogParts().emotionLog,
                  _contextLogParts().emotionCoordinate,
                  inSheet: true,
                ),
              ),
            ),
          ),
          child: SizedBox(
            width: dotSize + 10,
            height: 44,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                key: const ValueKey('bubble-mood-dot'),
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  color: _moodColor(emotionLog),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMemoIcon(String memoryLog) {
    final pending = widget.pendingMemoryActionCount > 0;
    final iconColor =
        _chatBackgroundScope?.foreground?.secondary ??
        YanciTheme.textSecondary.withValues(alpha: 0.4);
    return _buildToolbarTapTarget(
      label: 'Memory',
      onTap: () {
        // 面板裡直接看全文，不用再點一次展開。
        _memLogExpanded = true;
        unawaited(
          _showTailSheet(
            'Memory',
            (sheetContext) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildMemoryLog(
                _contextLogParts().memoryLog,
                inSheet: true,
                sheetContext: sheetContext,
              ),
            ),
          ),
        );
      },
      child: _buildActionIconSlot(
        key: const ValueKey('bubble-action-memo'),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(
              Icons.auto_awesome_outlined,
              size: 16 * _toolbarGlyphScale(),
              color: iconColor,
            ),
            if (pending)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  key: const ValueKey('bubble-memo-pending-dot'),
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: Color(0xFFD86B72),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildThinkingTreeBody({
    required String thinking,
    required String memoryLog,
    required String emotionLog,
    required String emotionCoordinate,
    bool includeMemoryProposals = true,
    bool inSheet = false,
    BuildContext? sheetContext,
  }) {
    final hasContextDetails =
        memoryLog.isNotEmpty ||
        (includeMemoryProposals && _inlineMemoryProposals.isNotEmpty) ||
        emotionLog.isNotEmpty ||
        emotionCoordinate.isNotEmpty;
    final contextDetails = !hasContextDetails
        ? null
        : memoryLog.isNotEmpty ||
              (includeMemoryProposals && _inlineMemoryProposals.isNotEmpty)
        ? _buildMemoryLog(
            memoryLog,
            emotionLog: emotionLog,
            emotionCoordinate: emotionCoordinate,
            inSheet: inSheet,
            sheetContext: sheetContext,
          )
        : _buildEmotionBranch(emotionLog, emotionCoordinate, inSheet: inSheet);
    return ThinkingTreeBodyLayout(
      inSheet: inSheet,
      webSearch: widget.webSearchTrace == null
          ? null
          : WebSearchThinkingNode.completed(trace: widget.webSearchTrace!),
      contextDetails: contextDetails,
      thinkingContent: thinking.isEmpty
          ? null
          : _buildThinkingMarkdown(
              thinking,
              key: const ValueKey('thinking-chain-content'),
              inSheet: inSheet,
            ),
    );
  }

  Widget _buildStandaloneMemory(
    String log, {
    required String emotionLog,
    required String emotionCoordinate,
  }) {
    final lines = log.split('\n');
    final done = lines.isNotEmpty && lines.last.trim() == 'Done';
    final bodyLines = done ? lines.sublist(0, lines.length - 1) : lines;
    final validLines = bodyLines
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final bodyColor = _thinkingTreeBodyColor();

    return _buildStandaloneContextRoot(
      label: 'Memory',
      containerKey: const ValueKey('memory-root-container'),
      toggleKey: const ValueKey('memory-root-toggle'),
      bodyKey: const ValueKey('memory-root-body'),
      icon: Icons.auto_awesome_outlined,
      headerTrailing: _buildPendingMemoryActionBadge(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (validLines.isNotEmpty)
            _buildThinkingMarkdown(
              validLines.join('\n'),
              key: const ValueKey('memory-root-markdown-content'),
            ),
          for (final proposal in _inlineMemoryProposals)
            _buildInlineMemoryProposal(proposal),
          if (done)
            Text(
              'Done ✓',
              style: TextStyle(fontSize: 11, color: bodyColor, height: 1.5),
            ),
          if (validLines.isEmpty &&
              widget.pendingMemoryActionCount > 0 &&
              _inlineMemoryProposals.isEmpty)
            Text(
              L.pick(
                en: 'A memory change is waiting for your review.',
                zhTW: '有記憶變更正在等待你確認。',
              ),
              style: TextStyle(fontSize: 11, color: bodyColor, height: 1.5),
            ),
          if (emotionLog.isNotEmpty || emotionCoordinate.isNotEmpty) ...[
            const SizedBox(height: 4),
            _buildEmotionBranch(emotionLog, emotionCoordinate),
          ],
        ],
      ),
    );
  }

  Widget _buildStandaloneEmotion(String log, String emoLine) {
    final lines = log.split('\n');
    final done = lines.isNotEmpty && lines.last.trim() == 'Done';
    final bodyLines = done ? lines.sublist(0, lines.length - 1) : lines;
    final validLines = bodyLines
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final coord = emoLine
        .replaceFirst('情緒座標:', '')
        .replaceFirst('情緒座標：', '')
        .replaceFirst('情绪坐标:', '')
        .replaceFirst('情绪坐标：', '')
        .replaceFirst(
          RegExp(r'^Emotion coordinates\s*:\s*', caseSensitive: false),
          '',
        )
        .trim();
    final bodyColor = _thinkingTreeBodyColor();

    return _buildStandaloneContextRoot(
      label: 'Mood',
      subtitle: coord,
      containerKey: const ValueKey('emotion-root-container'),
      toggleKey: const ValueKey('emotion-root-toggle'),
      bodyKey: const ValueKey('emotion-root-body'),
      icon: Icons.favorite_border_rounded,
      expandable: validLines.isNotEmpty || done,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in validLines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                line,
                style: TextStyle(fontSize: 11, color: bodyColor, height: 1.5),
              ),
            ),
          if (done)
            Text(
              'Done ✓',
              style: TextStyle(fontSize: 11, color: bodyColor, height: 1.5),
            ),
        ],
      ),
    );
  }

  Widget _buildStandaloneContextRoot({
    required String label,
    required Key containerKey,
    required Key toggleKey,
    required Key bodyKey,
    required IconData icon,
    required Widget child,
    String subtitle = '',
    bool expandable = true,
    Widget? headerTrailing,
  }) {
    final forcedExpanded = widget.thinkingExpandedOverride == true;
    final expanded =
        expandable &&
        (forcedExpanded ||
            (widget.thinkingExpandedOverride ?? _thinkingExpanded));
    final canToggle =
        expandable &&
        !forcedExpanded &&
        widget.thinkingExpandedOverride == null;
    final labelColor = _thinkingTreeLabelColor();
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) || widget.captureMode;
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final onTap = canToggle
        ? () =>
              _updateContextState(() => _thinkingExpanded = !_thinkingExpanded)
        : null;
    final semanticLabel = subtitle.isEmpty ? label : '$label, $subtitle';

    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: onTap != null,
            expanded: expandable ? expanded : null,
            label: semanticLabel,
            child: GestureDetector(
              key: toggleKey,
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                key: containerKey,
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13, color: labelColor),
                    const SizedBox(width: 7),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: labelColor,
                        fontFamily: YanciTheme.fontFamily,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 7),
                          child: Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 10,
                              color: labelColor.withValues(alpha: 0.86),
                              fontFamily: YanciTheme.fontFamily,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    if (headerTrailing != null) ...[
                      const SizedBox(width: 6),
                      headerTrailing,
                    ],
                    if (expandable) ...[
                      const SizedBox(width: 3),
                      AnimatedRotation(
                        turns: expanded ? 0.25 : 0,
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_right_rounded,
                          size: 16,
                          color: labelColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Container(
              key: bodyKey,
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.only(left: 30, right: 8, bottom: 4),
              child: child,
            ),
        ],
      ),
    );
  }

  /// 書籤、朗讀比複製再大一些（15→21，作者依真機視覺調整）。
  static const double _kToolbarSideIconSize = 21;

  /// 朗讀的聲波線條比複製／書籤細，同尺寸看起來偏小，放大一點補回來。
  static const double _kTtsIconBoost = 1.15;

  /// 工具列 icon 跟旁邊時間文字（fontSize 10，吃系統字體縮放）同比例。
  /// 寫死 dp 的話，系統字體調小的手機上字縮了 icon 沒縮，看起來就巨大。
  /// 夾在 [0.75, 1.3]：太小點不中、太大擠爆一行；點擊槽固定 44 不跟著縮。
  static const double _kToolbarScaleMin = 0.75;
  static const double _kToolbarScaleMax = 1.3;
  double _toolbarScale() => (MediaQuery.textScalerOf(context).scale(10) / 10)
      .clamp(_kToolbarScaleMin, _kToolbarScaleMax);

  /// 工具列圖標的視覺大小。真機回饋將 1.2 縮小三分之一回到 0.8；
  /// 橫向操作槽與 44pt 高度、語意標籤維持不變，不犧牲點擊命中。
  static const double _kToolbarGlyphFactor = 0.8;

  double _toolbarGlyphScale() => _toolbarScale() * _kToolbarGlyphFactor;

  OverlayEntry? _cacheHitPopover;
  OverlayEntry? _replyInfoPopover;

  void _dismissCacheHitPopover() {
    _cacheHitPopover?.remove();
    _cacheHitPopover = null;
  }

  /// 點閃電：閃電正上方冒出一顆小提示，點任何空白處收起。
  void _showCacheHitPopover(BuildContext anchorContext) {
    HapticFeedback.selectionClick();
    _dismissCacheHitPopover();
    final overlay = Overlay.of(context, rootOverlay: true);
    final anchorBox = anchorContext.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (anchorBox == null ||
        overlayBox == null ||
        !anchorBox.hasSize ||
        !overlayBox.hasSize) {
      return;
    }
    final anchorTopCenter = anchorBox.localToGlobal(
      Offset(anchorBox.size.width / 2, 8),
      ancestor: overlayBox,
    );
    // 提示泡泡跟主題走（閃電本身仍用與主題色區隔的琥珀／青綠）。
    final accent = YanciTheme.accent;
    final entry = OverlayEntry(
      builder: (overlayContext) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('cache-hit-popover-barrier'),
              behavior: HitTestBehavior.opaque,
              onTap: _dismissCacheHitPopover,
            ),
          ),
          Positioned(
            left: anchorTopCenter.dx,
            top: anchorTopCenter.dy,
            child: FractionalTranslation(
              translation: const Offset(-0.5, -1),
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  key: const ValueKey('cache-hit-popover'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: YanciTheme.themedOverlaySurface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: YanciTheme.themedOverlayBorder,
                      width: 0.6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt_rounded, size: 12, color: accent),
                      const SizedBox(width: 3),
                      Text(
                        L.pick(en: 'Cache hit', zhTW: '已命中緩存', zhCN: '已命中缓存'),
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    _cacheHitPopover = entry;
    overlay.insert(entry);
  }

  void _dismissReplyInfoPopover() {
    _replyInfoPopover?.remove();
    _replyInfoPopover = null;
  }

  void _showReplyInfo(BuildContext anchorContext) {
    HapticFeedback.selectionClick();
    _dismissCacheHitPopover();
    _dismissReplyInfoPopover();
    final model = widget.replyModel.trim();
    final provider = ProviderModelCatalog.canonicalReplyProvider(
      savedProvider: widget.replyProvider,
      model: model,
    );
    final unknown = L.pick(en: 'Not recorded', zhTW: '未記錄', zhCN: '未记录');
    final hasCustomBg = _chatBackgroundScope?.hasCustomImage ?? false;
    final baseSurface = hasCustomBg
        ? _chatBackgroundAiBubbleColor().withValues(alpha: 1)
        : Color.lerp(
            YanciTheme.aiBubble.withValues(alpha: 1),
            YanciTheme.themedOverlaySurface.withValues(alpha: 1),
            0.45,
          )!;
    final isDarkCard =
        ThemeData.estimateBrightnessForColor(baseSurface) == Brightness.dark;
    final panelColor = baseSurface.withValues(alpha: isDarkCard ? 0.78 : 0.84);
    final panelBorderColor = Color.lerp(
      YanciTheme.themedOverlayBorder,
      Colors.white.withValues(alpha: isDarkCard ? 0.24 : 0.76),
      0.5,
    )!;
    final labelColor = hasCustomBg
        ? _chatBackgroundBubbleTextColor().withValues(alpha: 0.66)
        : YanciTheme.textSecondary;
    final valueColor = hasCustomBg
        ? _chatBackgroundBubbleTextColor()
        : YanciTheme.textPrimary;
    final overlay = Overlay.of(context, rootOverlay: true);
    final anchorBox = anchorContext.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (anchorBox == null ||
        overlayBox == null ||
        !anchorBox.hasSize ||
        !overlayBox.hasSize) {
      return;
    }
    final anchorTopRight = anchorBox.localToGlobal(
      Offset(anchorBox.size.width, 0),
      ancestor: overlayBox,
    );
    final safePadding = MediaQuery.paddingOf(overlay.context);
    final minTop = math.max(12.0, safePadding.top + 8.0);
    final minBottomMargin = math.max(12.0, safePadding.bottom + 8.0);
    final maxRight = math.max(12.0, overlayBox.size.width - 12.0);
    final panelWidth = math.min(
      320.0,
      math.max(120.0, overlayBox.size.width - 24.0),
    );
    final maxLeft = math.max(12.0, maxRight - panelWidth);
    final left = (anchorTopRight.dx - panelWidth)
        .clamp(12.0, maxLeft)
        .toDouble();

    final anchorBottom = anchorTopRight.dy + anchorBox.size.height;
    final spaceAbove = anchorTopRight.dy - 5.0 - minTop;
    final spaceBelow =
        (overlayBox.size.height - minBottomMargin) - (anchorBottom + 5.0);
    const preferredMinHeight = 140.0;
    final showBelow =
        spaceAbove < preferredMinHeight && spaceBelow > spaceAbove;

    final top = (anchorBottom + 5.0)
        .clamp(
          minTop,
          math.max(minTop, overlayBox.size.height - minBottomMargin - 72.0),
        )
        .toDouble();
    final bottom = (overlayBox.size.height - anchorTopRight.dy + 5.0)
        .clamp(
          minBottomMargin,
          math.max(minBottomMargin, overlayBox.size.height - minTop - 72.0),
        )
        .toDouble();
    final maxPanelHeight = math.max(
      72.0,
      showBelow
          ? overlayBox.size.height - minBottomMargin - top
          : overlayBox.size.height - minTop - bottom,
    );
    final entry = OverlayEntry(
      builder: (overlayContext) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('reply-info-popover-barrier'),
              behavior: HitTestBehavior.opaque,
              onTap: _dismissReplyInfoPopover,
            ),
          ),
          Positioned(
            left: left,
            top: showBelow ? top : null,
            bottom: showBelow ? null : bottom,
            width: panelWidth,
            child: Material(
              type: MaterialType.transparency,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.94, end: 1),
                duration: MediaQuery.disableAnimationsOf(overlayContext)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                builder: (context, scale, child) => Transform.scale(
                  scale: scale,
                  alignment: showBelow
                      ? Alignment.topRight
                      : Alignment.bottomRight,
                  child: Opacity(opacity: scale, child: child),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxPanelHeight),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(YanciTheme.radiusXl),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDarkCard ? 0.28 : 0.10,
                          ),
                          blurRadius: 22,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(YanciTheme.radiusXl),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                        child: Container(
                          key: const ValueKey('reply-info-sheet'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            color: panelColor,
                            borderRadius: BorderRadius.circular(
                              YanciTheme.radiusXl,
                            ),
                            border: Border.all(
                              color: panelBorderColor,
                              width: 0.9,
                            ),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (widget.toolbarInMenu) ...[
                                  _buildReplyMenuAction(
                                    icon: Icons.copy_rounded,
                                    label: L.get('chat_copy'),
                                    color: valueColor,
                                    onTap: () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: VoiceStripParser.readable(
                                            widget.toolbarText ?? widget.text,
                                          ),
                                        ),
                                      );
                                      showThemedPillNotice(
                                        context,
                                        L.get('chat_copied'),
                                        duration: const Duration(
                                          milliseconds: 800,
                                        ),
                                      );
                                    },
                                  ),
                                  _buildReplyMenuAction(
                                    icon: _isSaved
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_border_rounded,
                                    label: _isSaved
                                        ? L.pick(
                                            en: 'Remove bookmark',
                                            zhTW: '取消書籤',
                                            zhCN: '取消书签',
                                          )
                                        : L.pick(
                                            en: 'Bookmark',
                                            zhTW: '加入書籤',
                                            zhCN: '加入书签',
                                          ),
                                    color: valueColor,
                                    onTap: () => unawaited(_toggleSave()),
                                  ),
                                  _buildReplyMenuAction(
                                    icon: Icons.volume_up_rounded,
                                    label: L.pick(
                                      en: 'Read aloud',
                                      zhTW: '朗讀',
                                      zhCN: '朗读',
                                    ),
                                    color: valueColor,
                                    onTap: () => unawaited(
                                      _speakText(
                                        widget.toolbarText ?? widget.text,
                                      ),
                                    ),
                                  ),
                                  Divider(
                                    height: 20,
                                    thickness: 0.6,
                                    color: panelBorderColor,
                                  ),
                                ],
                                _buildReplyInfoRow(
                                  label: L.pick(
                                    en: 'Provider',
                                    zhTW: '渠道',
                                    zhCN: '渠道',
                                  ),
                                  value: provider.isEmpty
                                      ? unknown
                                      : provider == 'thinking_machines'
                                      ? 'Thinking Machines'
                                      : ProviderModelCatalog.label(provider),
                                  valueKey: const ValueKey(
                                    'reply-info-provider',
                                  ),
                                  labelColor: labelColor,
                                  valueColor: valueColor,
                                ),
                                const SizedBox(height: 12),
                                _buildReplyInfoRow(
                                  label: L.pick(
                                    en: 'Model',
                                    zhTW: '模型',
                                    zhCN: '模型',
                                  ),
                                  value: model.isEmpty ? unknown : model,
                                  valueKey: const ValueKey('reply-info-model'),
                                  labelColor: labelColor,
                                  valueColor: valueColor,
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
            ),
          ),
        ],
      ),
    );
    _replyInfoPopover = entry;
    overlay.insert(entry);
  }

  /// 「⋯」裡的一行動作（群聊氣泡模式把複製／收藏／朗讀收進來）；點完就關。
  Widget _buildReplyMenuAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        HapticFeedback.lightImpact();
        _dismissReplyInfoPopover();
        onTap();
      },
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Icon(icon, size: 18, color: color.withValues(alpha: 0.8)),
            const SizedBox(width: 12),
            Text(label, style: YanciTheme.bodyText.copyWith(color: color)),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyInfoRow({
    required String label,
    required String value,
    required Key valueKey,
    required Color labelColor,
    required Color valueColor,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 62,
          child: Text(
            label,
            style: YanciTheme.bodySmall.copyWith(color: labelColor),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            key: valueKey,
            maxLines: null,
            style: YanciTheme.bodyText.copyWith(
              fontSize: 13.5,
              color: valueColor,
            ),
            selectionControls: steadySelectionControls,
          ),
        ),
      ],
    );
  }

  Color _cacheHitColor() {
    final hue = HSLColor.fromColor(YanciTheme.accent).hue;
    if (hue >= 90 && hue <= 210) {
      return const Color(0xFFE8A735).withValues(alpha: 0.8); // 琥珀
    }
    return const Color(0xFF26A69A).withValues(alpha: 0.75); // teal
  }

  Widget _buildCopyIcon({Color? color}) {
    final c =
        color ??
        _chatBackgroundScope?.foreground?.secondary ??
        YanciTheme.textSecondary.withValues(alpha: 0.4);
    return _buildActionIconSlot(
      key: const ValueKey('bubble-action-copy'),
      child: BubbleActionGlyph(
        type: BubbleActionGlyphType.copy,
        color: c,
        size: BubbleActionGlyph.copySize * _toolbarGlyphScale(),
      ),
    );
  }

  Widget _buildBookmarkIcon({Color? color}) {
    final c =
        color ??
        _chatBackgroundScope?.foreground?.secondary ??
        YanciTheme.textSecondary.withValues(alpha: 0.4);
    return _buildActionIconSlot(
      key: const ValueKey('bubble-action-bookmark'),
      child: BubbleActionGlyph(
        type: BubbleActionGlyphType.bookmark,
        color: c,
        selected: _isSaved,
        size: _kToolbarSideIconSize * _toolbarGlyphScale(),
      ),
    );
  }

  Widget _buildActionIconSlot({required Key key, required Widget child}) {
    return SizedBox.square(
      key: key,
      dimension: 22 * _toolbarScale(),
      child: Center(child: child),
    );
  }

  Widget _buildToolbarTapTarget({
    required String label,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(width: 38, height: 44, child: Center(child: child)),
        ),
      ),
    );
  }

  /// 有圖時文字氣泡貼邊、按文字長短決定寬度；外層 Column 是 stretch，
  /// 不包的話短配文會被拉成跟縮略圖一樣寬。沒圖時維持原本行為。
  Widget _alignBesideImages({required bool hasImages, required Widget child}) {
    if (!hasImages) return child;
    return Align(
      alignment: widget.isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: child,
    );
  }

  Widget _buildAvatar() {
    return ChatAvatar(
      avatarPath: widget.avatarPath,
      isUser: widget.isUser,
      userPersonaId: widget.avatarPersonaId,
      characterId: widget.avatarCharacterId,
    );
  }
}

/// Three-dot waiting state shown only before the first streamed character.
/// The second dot is the geometric center of the bubble's content area.
class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator({this.startedAt});

  /// 沒給就從這顆指示器出現時算（舊行為）。
  final DateTime? startedAt;

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reduceMotion = false;

  /// 等待超過 [_showSecondsAfter] 秒才顯示秒數；每秒只更新那行小字。
  static const int _showSecondsAfter = 5;
  static const double _heartbeatWidthEm = 2.6;
  late final DateTime _start = widget.startedAt ?? DateTime.now();
  final ValueNotifier<int> _seconds = ValueNotifier<int>(0);
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat();
    // 捲回來重新掛上時直接顯示已經等了多久，不從 0 開始。
    _seconds.value = DateTime.now().difference(_start).inSeconds;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _seconds.value = DateTime.now().difference(_start).inSeconds;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion == reduceMotion) return;
    _reduceMotion = reduceMotion;
    if (reduceMotion) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _seconds.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = YanciTheme.bodyText;
    final fontSize = textStyle.fontSize ?? 15;
    final lineHeight = fontSize * (textStyle.height ?? 1.5);
    // 等待回覆用心跳線，和首頁是同一筆波形。
    final dots = SizedBox(
      width: fontSize * _heartbeatWidthEm,
      height: lineHeight,
      child: HeartbeatLine(
        color: YanciTheme.accent,
        progress: _reduceMotion ? null : _controller,
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        dots,
        ValueListenableBuilder<int>(
          valueListenable: _seconds,
          builder: (context, s, _) {
            final visible = s >= _showSecondsAfter;
            final label = s < 60
                ? '${s}s'
                : '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
            return AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: _reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              child: visible
                  ? Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        label,
                        key: const ValueKey('typing-indicator-elapsed'),
                        style: TextStyle(
                          fontSize: fontSize * 0.75,
                          height: 1,
                          color: YanciTheme.accent.withValues(alpha: 0.55),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            );
          },
        ),
      ],
    );
  }
}

class _MixedContent extends StatelessWidget {
  final String text;
  final String? characterId;
  final String? conversationId;
  final String? conversationTitle;
  final String? messageId;
  final bool isStreaming;
  final bool selectable;
  final Color? color;
  final BubbleBackdropColors? backdropColors;
  final ValueChanged<String>? onStamp;
  const _MixedContent({
    required this.text,
    this.characterId,
    this.conversationId,
    this.conversationTitle,
    this.messageId,
    this.isStreaming = false,
    this.selectable = false,
    this.color,
    this.backdropColors,
    this.onStamp,
  });

  @override
  Widget build(BuildContext context) {
    if (VoiceStripParser.containsVoiceTag(text)) {
      final voiceParts = VoiceStripParser.splitSegments(text);
      var voiceIdx = 0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final part in voiceParts)
            if (part.isVoice)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: VoiceStripBubble(
                  spokenText: part.text,
                  stripKey:
                      '${messageId ?? 'msg'}_v${voiceIdx++}_${part.text.hashCode}',
                  characterId: characterId,
                  conversationId: conversationId,
                  conversationTitle: conversationTitle,
                  isStreaming: isStreaming,
                  // 這條在氣泡裡面，愛心底下是氣泡不是背景圖。
                  colors: backdropColors == null
                      ? null
                      : (
                          backdrop: backdropColors!.backdrop,
                          surface: backdropColors!.surface,
                          text: backdropColors!.text,
                          onBackground: backdropColors!.text,
                        ),
                ),
              )
            else
              _MixedContent(
                text: part.text,
                characterId: characterId,
                conversationId: conversationId,
                conversationTitle: conversationTitle,
                messageId: messageId,
                isStreaming: isStreaming,
                selectable: selectable,
                color: color,
                backdropColors: backdropColors,
                onStamp: onStamp,
              ),
        ],
      );
    }
    final segments = StickerService.parseResponse(text);
    final hasStickers = segments.any((s) => s is StickerSegment);

    if (!hasStickers) {
      return _MarkdownBlock(
        text: text,
        selectable: selectable,
        color: color,
        backdropColors: backdropColors,
        onStamp: onStamp,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: segments.map((seg) {
        if (seg is TextSegment) {
          final t = seg.text.trim();
          if (t.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _MarkdownBlock(
              text: t,
              selectable: selectable,
              color: color,
              backdropColors: backdropColors,
              onStamp: onStamp,
            ),
          );
        } else if (seg is StickerSegment) {
          return StickerImage(
            stickerId: seg.stickerId,
            characterId: characterId,
          );
        }
        return const SizedBox.shrink();
      }).toList(),
    );
  }
}

class _MarkdownBlock extends StatelessWidget {
  final String text;
  final bool selectable;
  final Color? color;
  final BubbleBackdropColors? backdropColors;
  final ValueChanged<String>? onStamp;
  const _MarkdownBlock({
    required this.text,
    this.selectable = false,
    this.color,
    this.backdropColors,
    this.onStamp,
  });

  @override
  Widget build(BuildContext context) {
    final body = MarkdownBody(
      data: text,
      selectable: false,
      softLineBreak: true,
      onTapLink: (_, href, _) {
        if (href != null) {
          launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
        }
      },
      styleSheet: MarkdownStyleSheet(
        p: YanciTheme.bodyText.copyWith(color: color),
        strong: YanciTheme.bodyText.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
        em: YanciTheme.bodyText.copyWith(
          color: color,
          fontStyle: FontStyle.italic,
        ),
        code: TextStyle(
          fontFamily: 'monospace',
          fontSize: YanciTheme.bodyText.fontSize! * 0.9,
          color: YanciTheme.accent,
          backgroundColor: YanciTheme.isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.04),
        ),
        codeblockDecoration: BoxDecoration(
          color: YanciTheme.isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(8),
        ),
        codeblockPadding: const EdgeInsets.all(12),
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: YanciTheme.accent.withValues(alpha: 0.4),
              width: 3,
            ),
          ),
        ),
        blockquotePadding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
        blockquote: YanciTheme.bodyText.copyWith(
          color: color ?? YanciTheme.textSecondary,
          fontStyle: FontStyle.italic,
        ),
        listBullet: YanciTheme.bodyText.copyWith(color: color),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: YanciTheme.textSecondary.withValues(alpha: 0.15),
            ),
          ),
        ),
        a: YanciTheme.bodyText.copyWith(
          color: YanciTheme.accent,
          decoration: TextDecoration.underline,
          decorationColor: YanciTheme.accent.withValues(alpha: 0.3),
        ),
        pPadding: const EdgeInsets.only(bottom: 4),
        blockSpacing: 8,
      ).withCappedHeadings(YanciTheme.bodyText.copyWith(color: color)),
    );
    if (!selectable) return body;

    return BubbleSelectionArea(
      colors: backdropColors,
      onStamp: onStamp,
      child: body,
    );
  }
}
