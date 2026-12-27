import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lpinyin/lpinyin.dart';
import '../models/background_preset.dart';
import '../theme/app_theme.dart';
import 'glass_surface.dart';
import 'gradient_background.dart';
import 'kaomoji_panel.dart';
import '../services/system_translation_service.dart';
import '../services/locale_strings.dart';

import '../services/scratch_service.dart';
import 'managed_text_controllers.dart';
import 'shell_coin_icon.dart';
import 'selection_handles.dart';
import '../theme/holt_page_transitions.dart';

/// 發送按鈕樣式
/// 發送／停止鍵的點擊寬度：44 的按鈕框加上左側 4 的間距（原本是空白，點了沒反應）。
const double _sendHitGap = 4;
const double _sendHitWidth = 44 + _sendHitGap;

enum SendButtonStyle { leaf, paw, shell, custom }

SendButtonStyle sendButtonStyleFromName(String? value) {
  for (final style in SendButtonStyle.values) {
    if (style.name == value) return style;
  }
  return SendButtonStyle.leaf;
}

/// 加號工具盒目前顯示哪一頁；每次重新打開都回到 [home]。
enum _ActionPage { home, kaomoji, gifts }

/// 輸入欄組件 — ＋按鈕 + 毛玻璃輸入框 + 發送鍵
class InputBar extends StatefulWidget {
  final Function(String) onSend;
  final Function(String)? onImagePicked;
  final Function(List<String>)? onImagesPicked;
  final VoidCallback? onStickerTap;

  /// 刮刮卡禮物：回傳 scratcher = 'user'（我刮）或 'char'（TA刮）
  final Function(String scratcher)? onScratchGift;

  /// 商店送禮
  final VoidCallback? onShopGift;

  /// 背包（查看/送出物品）
  final VoidCallback? onBackpackTap;

  /// RP 劇情檔案快捷入口。日常窗口不提供此入口。
  final VoidCallback? onStoryArchiveTap;

  /// 日常窗口的語音通話入口。RP 窗口不提供此入口。
  final VoidCallback? onCallTap;

  /// 轉帳：回傳金額
  final Function(int amount)? onTransfer;
  final bool showTransfer;
  final bool showScratch;
  final bool showShop;
  final bool showBackpack;
  final String userPersonaId;

  /// 掛起的禮物名（非空時輸入框上方顯示 chip，隨下一條消息送出）
  final String? pendingGiftName;

  /// 取消掛起禮物（退回貝殼/物品）
  final VoidCallback? onCancelGift;

  /// 結婚證彩蛋：解鎖後選單才出現簽署書按鈕
  final bool showMarriageCert;
  final VoidCallback? onMarriageCert;

  /// 結婚證掛起中（chip 顯示，隨下一條消息送出）
  final bool marriageCertPending;
  final VoidCallback? onCancelMarriageCert;
  final bool hasPendingContent;

  /// 加號選單是否展開；由聊天頁持有，讓「點空白收起」能從外面關掉它。
  final ValueNotifier<bool>? drawerOpen;
  final SendButtonStyle sendStyle;
  final String sendCustomPath;
  final bool isGeneratingImage;
  final bool isGeneratingResponse;
  final bool isSendBlocked;
  final VoidCallback? onStopGeneration;
  final TextEditingController? externalController;
  final String? hintText;

  /// True when [hintText] comes from a character's custom/model whisper rather
  /// than the generic system placeholder.
  final bool isCustomOrModelWhisper;

  /// Opens the per-character whisper management sheet.
  final VoidCallback? onWhisperTap;

  /// 有值時「轉帳」改走呼叫端自己的流程（群聊要先選收款人）。
  final VoidCallback? onTransferTap;

  /// 有值時工具盒顯示「紅包」（群聊拼手氣紅包）。
  final VoidCallback? onLuckyPacketTap;

  /// 外面要主動叫出鍵盤時傳入（例如右滑引用），由呼叫端釋放。
  final FocusNode? focusNode;

  const InputBar({
    super.key,
    required this.onSend,
    this.onImagePicked,
    this.onImagesPicked,
    this.onStickerTap,
    this.onScratchGift,
    this.onShopGift,
    this.onBackpackTap,
    this.onStoryArchiveTap,
    this.onCallTap,
    this.onTransfer,
    this.showTransfer = true,
    this.showScratch = true,
    this.showShop = true,
    this.showBackpack = true,
    this.userPersonaId = 'default',
    this.pendingGiftName,
    this.onCancelGift,
    this.showMarriageCert = false,
    this.onMarriageCert,
    this.marriageCertPending = false,
    this.onCancelMarriageCert,
    this.hasPendingContent = false,
    this.drawerOpen,
    this.focusNode,
    this.sendStyle = SendButtonStyle.leaf,
    this.sendCustomPath = '',
    this.isGeneratingImage = false,
    this.isGeneratingResponse = false,
    this.isSendBlocked = false,
    this.onStopGeneration,
    this.externalController,
    this.hintText,
    this.isCustomOrModelWhisper = false,
    this.onWhisperTap,
    this.onTransferTap,
    this.onLuckyPacketTap,
  });

  @override
  State<InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<InputBar> with TickerProviderStateMixin {
  late TextEditingController _controller;
  late final FocusNode _focusNode = widget.focusNode ?? FocusNode();
  bool _ownsController = false;
  final ImagePicker _picker = ImagePicker();
  bool _drawerOpen = false;
  _ActionPage _actionPage = _ActionPage.home;
  bool _pickingImages = false;

  // ═══ 輸入容器圓角：單行 100% 滿圓藥丸 → 多行圓潤膠囊 ═══
  static const double _singleLineHeight = 50;
  static const double _pillRadius = 25;
  static const double _multilineRadius = 24;
  final GlobalKey _surfaceKey = GlobalKey();
  double _surfaceRadius = _pillRadius;

  /// 容器高度動畫（AnimatedSize 200ms）結束後再量一次的計時器。
  Timer? _radiusSettleTimer;
  static const Duration _radiusSettleDelay = Duration(milliseconds: 260);

  // ═══ 葉子動效 ═══
  late AnimationController _swayCtrl; // 待機搖擺
  late AnimationController _sendCtrl; // 發送飛出
  late Animation<double> _swayAnim;
  late Animation<double> _sendRotation;
  late Animation<double> _sendScale;
  late Animation<double> _sendOpacity;
  late Animation<Offset> _sendOffset;

  @override
  void initState() {
    super.initState();
    if (widget.externalController != null) {
      _controller = widget.externalController!;
      _ownsController = false;
    } else {
      _controller = TextEditingController();
      _ownsController = true;
    }
    _controller.addListener(_scheduleRadiusSync);
    widget.drawerOpen?.addListener(_onExternalDrawerChanged);
    _focusNode.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSurfaceRadius());
    // 待機姿態：停在中點（0°）。不再持續循環——repeat() 會每個 vsync
    // 重建按鈕並令輸入框的 BackdropFilter 重算，閒置時也耗電。
    _swayCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..value = 0.5;
    _swayAnim = Tween(
      begin: -0.06,
      end: 0.06,
    ).animate(CurvedAnimation(parent: _swayCtrl, curve: Curves.easeInOut));

    // 發送動效：一次性
    _sendCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    // 旋轉：飛出轉 1.2 rad，回程繼續同方向轉滿一整圈（2π）落地——
    // 落地角度 = 0，和待機搖擺無縫銜接。
    // 舊版只轉到 1.2 就停，動畫結束瞬間跳回搖擺角，就是那個「復位卡頓」。
    _sendRotation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 0.0,
          end: 1.2,
        ).chain(CurveTween(curve: Curves.easeIn)),
        weight: 45,
      ),
      TweenSequenceItem(tween: Tween(begin: 1.2, end: 1.2), weight: 15),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.2,
          end: 6.28318530718, // 2π
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 40,
      ),
    ]).animate(_sendCtrl);
    // 落地瞬間把搖擺相位歸中（中點 = 0°），徹底消掉接縫的小跳變
    _sendCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _swayCtrl.value = 0.5;
      }
    });
    // 縮小後彈回
    _sendScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeIn)),
        weight: 45,
      ),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.0), weight: 15),
      TweenSequenceItem(
        tween: Tween(
          begin: 0.0,
          end: 1.1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 25,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.1,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 15,
      ),
    ]).animate(_sendCtrl);
    // 淡出後淡入
    _sendOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 45),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.0), weight: 15),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 40),
    ]).animate(_sendCtrl);
    // 位移飛出
    _sendOffset = TweenSequence<Offset>([
      TweenSequenceItem(
        tween: Tween(
          begin: Offset.zero,
          end: const Offset(20, -25),
        ).chain(CurveTween(curve: Curves.easeIn)),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween(begin: const Offset(20, -25), end: const Offset(0, 8)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: const Offset(0, 8),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 35,
      ),
    ]).animate(_sendCtrl);
  }

  @override
  void didUpdateWidget(covariant InputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 待發圖片、引用等外部內容也會改變輸入容器高度。
    _scheduleRadiusSync();
    if (!identical(oldWidget.drawerOpen, widget.drawerOpen)) {
      oldWidget.drawerOpen?.removeListener(_onExternalDrawerChanged);
      widget.drawerOpen?.addListener(_onExternalDrawerChanged);
    }
    if (identical(oldWidget.externalController, widget.externalController)) {
      return;
    }

    _controller.removeListener(_scheduleRadiusSync);
    if (_ownsController) _controller.dispose();
    if (widget.externalController != null) {
      _controller = widget.externalController!;
      _ownsController = false;
    } else {
      _controller = TextEditingController();
      _ownsController = true;
    }
    _controller.addListener(_scheduleRadiusSync);
    _scheduleRadiusSync();
  }

  Widget _buildInputContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final items = List<ContextMenuButtonItem>.of(
      editableTextState.contextMenuButtonItems,
    );
    final selection = _controller.selection;
    if (selection.isValid && !selection.isCollapsed) {
      final start = math.min(selection.start, selection.end);
      final end = math.max(selection.start, selection.end);
      final selected = _controller.text.substring(start, end);
      if (selected.isNotEmpty) {
        final toTrad = ChineseHelper.convertToTraditionalChinese(selected);
        final toSimp = ChineseHelper.convertToSimplifiedChinese(selected);
        void replaceSelection(String replacement) {
          final text = _controller.text;
          final nextText = text.replaceRange(start, end, replacement);
          _controller.value = TextEditingValue(
            text: nextText,
            selection: TextSelection(
              baseOffset: start,
              extentOffset: start + replacement.length,
            ),
          );
          editableTextState.hideToolbar();
        }

        if (toTrad != selected) {
          items.add(
            ContextMenuButtonItem(
              label: L.pick(en: 'To Traditional', zhTW: '轉繁體', zhCN: '转繁体'),
              onPressed: () => replaceSelection(toTrad),
            ),
          );
        }
        if (toSimp != selected) {
          items.add(
            ContextMenuButtonItem(
              label: L.pick(en: 'To Simplified', zhTW: '轉簡體', zhCN: '转简体'),
              onPressed: () => replaceSelection(toSimp),
            ),
          );
        }
        if (SystemTranslationService.isSupported &&
            selected.trim().isNotEmpty) {
          items.add(
            ContextMenuButtonItem(
              label: L.pick(en: 'Translate', zhTW: '翻譯', zhCN: '翻译'),
              onPressed: () {
                final textToTranslate = selected.trim();
                editableTextState.hideToolbar();
                unawaited(
                  SystemTranslationService.present(context, textToTranslate),
                );
              },
            ),
          );
        }
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  void dispose() {
    _radiusSettleTimer?.cancel();
    _controller.removeListener(_scheduleRadiusSync);
    if (_ownsController) _controller.dispose();
    widget.drawerOpen?.removeListener(_onExternalDrawerChanged);
    _focusNode.removeListener(_onFocusChanged);
    if (widget.focusNode == null) _focusNode.dispose();
    _swayCtrl.dispose();
    _sendCtrl.dispose();
    super.dispose();
  }

  void _handleSend() {
    if (_pickingImages || widget.isSendBlocked) return;
    final text = _controller.text.trim();
    if (text.isEmpty && !widget.hasPendingContent) return;
    HapticFeedback.lightImpact();
    _sendCtrl.forward(from: 0.0);
    _setDrawerOpen(false);
    widget.onSend(text);
    // Let the send callback commit its first UI frame before the IME hide
    // animation starts; doing both synchronously causes a frame spike.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.unfocus();
    });
  }

  Color _sendLineColor(bool isActive) => isActive
      ? (YanciTheme.accent.computeLuminance() > 0.179
            ? Colors.black
            : Colors.white)
      : YanciTheme.accent;

  Widget _themedSendAsset({
    required String assetPath,
    required Key key,
    required bool isActive,
  }) => ColorFiltered(
    colorFilter: ColorFilter.mode(_sendLineColor(isActive), BlendMode.modulate),
    child: Image.asset(
      assetPath,
      key: key,
      width: 24,
      height: 24,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.none,
    ),
  );

  Widget _leafSendImage({required bool isActive}) => _themedSendAsset(
    assetPath: 'assets/images/send_maple_leaf.png',
    key: const ValueKey('send-button-image-leaf'),
    isActive: isActive,
  );

  Widget _buildSendImage({required bool isActive}) {
    switch (widget.sendStyle) {
      case SendButtonStyle.leaf:
        return _leafSendImage(isActive: isActive);
      case SendButtonStyle.paw:
        return _themedSendAsset(
          assetPath: 'assets/images/send_paw.png',
          key: const ValueKey('send-button-image-paw'),
          isActive: isActive,
        );
      case SendButtonStyle.shell:
        return _themedSendAsset(
          assetPath: 'assets/images/send_paper_boat.png',
          key: const ValueKey('send-button-image-shell'),
          isActive: isActive,
        );
      case SendButtonStyle.custom:
        final path = widget.sendCustomPath.trim();
        if (path.isEmpty || !File(path).existsSync()) {
          return _leafSendImage(isActive: isActive);
        }
        return ColorFiltered(
          colorFilter: ColorFilter.mode(
            _sendLineColor(isActive),
            BlendMode.modulate,
          ),
          child: Image.file(
            File(path),
            key: const ValueKey('send-button-image-custom'),
            width: 24,
            height: 24,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.none,
            errorBuilder: (_, _, _) => _leafSendImage(isActive: isActive),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final chatScope = ChatBackgroundPresetScope.of(context);
    final adaptive = chatScope?.adaptiveColors;
    final hasCustomChatImage = adaptive != null;
    final palette = chatScope?.palette;
    final inputBarBg = chatScope == null
        ? YanciTheme.chatBackgroundInputBarBg
        : adaptive?.surface ?? YanciTheme.glassInputBg;
    final inputBarBorder = chatScope == null
        ? YanciTheme.chatBackgroundInputBarBorder
        : hasCustomChatImage
        ? palette?.inputBarBorder ?? YanciTheme.glassBorder
        : YanciTheme.glassBorder;
    final inputBarText = chatScope == null
        ? YanciTheme.chatBackgroundInputBarText
        : adaptive?.text ?? YanciTheme.textPrimary;
    // iOS renders the native keyboard outside Flutter's paint tree, so it
    // cannot literally reuse the background bitmap. Match the keyboard's
    // light/dark material to the bound image's dominant tone instead of the
    // selected theme; the translucent keyboard then continues the custom
    // background rather than snapping back to the theme appearance.
    final keyboardAppearance = hasCustomChatImage
        ? ((chatScope?.foreground?.dominant ?? inputBarBg).computeLuminance() <
                  0.42
              ? Brightness.dark
              : Brightness.light)
        : (YanciTheme.isDark ? Brightness.dark : Brightness.light);
    // 有自訂背景就用背景圖自己的模糊切片當底，不用系統玻璃：玻璃會透出後面
    // 滑過的訊息，字色卻是照背景圖算的，兩邊對不上。
    final backdrop = hasCustomChatImage ? chatScope!.preset : null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final composerBottomPadding = bottomPad > 24
        ? bottomPad - 6
        : bottomPad > 0
        ? math.max(12.0, bottomPad)
        : 6.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(8, 6, 8, composerBottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ═══ 掛起禮物 chip：隨下一條消息送出，× 取消退回 ═══
          if (widget.pendingGiftName != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: YanciTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: YanciTheme.accent.withValues(alpha: 0.3),
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.card_giftcard_rounded,
                        size: 15,
                        color: YanciTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          L.pick(
                            en: '${widget.pendingGiftName} (sent with message)',
                            zhTW: '${widget.pendingGiftName}（隨消息送出）',
                            zhCN: '${widget.pendingGiftName}（随消息发送）',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: YanciTheme.textPrimary,
                            fontFamily: YanciTheme.fontFamily,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: L.pick(
                          en: 'Cancel gift',
                          zhTW: '取消禮物',
                          zhCN: '取消礼物',
                        ),
                        onPressed: widget.onCancelGift,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 15,
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // ═══ 掛起結婚證 chip：隨下一條消息送出 ═══
          // Cache rebuild is an implementation detail and requires no user
          // decision here; exposing it during the ceremony breaks immersion.
          if (widget.marriageCertPending)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 8, right: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: YanciTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: YanciTheme.accent.withValues(alpha: 0.3),
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.history_edu_rounded,
                        size: 15,
                        color: YanciTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          L.pick(
                            en: 'Marriage certificate (sent with message)',
                            zhTW: '結婚證書（隨消息送出）',
                            zhCN: '结婚证书（随消息送出）',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: YanciTheme.textPrimary,
                            fontFamily: YanciTheme.fontFamily,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: L.pick(
                          en: 'Cancel certificate',
                          zhTW: '取消結婚證書',
                          zhCN: '取消结婚证书',
                        ),
                        onPressed: widget.onCancelMarriageCert,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 15,
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // ═══ 打字／聚焦時上浮的角色悄悄話眉標（方案 B，可直點管理，觸控 >= 44pt）═══
          AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[_controller, _focusNode]),
            builder: (context, _) {
              final rawWhisper = widget.hintText?.trim() ?? '';
              final showEyebrow =
                  rawWhisper.isNotEmpty &&
                  widget.isCustomOrModelWhisper &&
                  (_focusNode.hasFocus || _controller.text.isNotEmpty);
              final isDarkEyebrow = keyboardAppearance == Brightness.dark;
              final eyebrowBg = backdrop != null
                  ? Colors.transparent
                  : isDarkEyebrow
                  ? Colors.black.withValues(alpha: 0.36)
                  : Colors.white.withValues(alpha: 0.68);
              final eyebrowBorder = YanciTheme.accent.withValues(
                alpha: isDarkEyebrow ? 0.30 : 0.24,
              );
              final eyebrowTextColor = hasCustomChatImage
                  ? inputBarText.withValues(alpha: 0.9)
                  : YanciTheme.textPrimary.withValues(alpha: 0.86);
              return ClipRect(
                child: AnimatedSize(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: showEyebrow
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 5),
                          child: Semantics(
                            button: widget.onWhisperTap != null,
                            label: rawWhisper,
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: const ValueKey('composer-whisper-eyebrow'),
                                borderRadius: BorderRadius.circular(
                                  _pillRadius,
                                ),
                                onTap: widget.onWhisperTap == null
                                    ? null
                                    : _handleWhisperTap,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                  ),
                                  child: _onBackdrop(
                                    backdrop: backdrop,
                                    tint: inputBarBg,
                                    radius: _pillRadius,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: eyebrowBg,
                                        borderRadius: BorderRadius.circular(
                                          _pillRadius,
                                        ),
                                        border: Border.all(
                                          color: eyebrowBorder,
                                          width: 0.7,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.auto_awesome_rounded,
                                            size: 13,
                                            color: YanciTheme.accent.withValues(
                                              alpha: 0.85,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: ExcludeSemantics(
                                              child: Text(
                                                rawWhisper,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: YanciTheme.bodySmall
                                                    .copyWith(
                                                      fontSize:
                                                          (11.5 *
                                                                  YanciTheme
                                                                      .fontScale)
                                                              .clamp(
                                                                10.5,
                                                                13.0,
                                                              ),
                                                      height: 1.3,
                                                      color: eyebrowTextColor,
                                                    ),
                                              ),
                                            ),
                                          ),
                                          if (widget.onWhisperTap != null) ...[
                                            const SizedBox(width: 6),
                                            Icon(
                                              Icons.tune_rounded,
                                              size: 14,
                                              color: eyebrowTextColor
                                                  .withValues(alpha: 0.52),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),
              );
            },
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // ═══ 統一輸入容器（＋ + 輸入框 + 發送鍵）═══
              Expanded(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: _surfaceRadius),
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  builder: (context, radius, _) {
                    final isDarkGlass = keyboardAppearance == Brightness.dark;
                    final useNativeGlass =
                        backdrop == null &&
                        !GlassSurface.lowPower.value &&
                        GlassSurface.canUseNativeIosGlass;
                    final glassFillColor = backdrop != null
                        ? Colors.transparent
                        : GlassSurface.lowPower.value
                        ? inputBarBg.withValues(
                            alpha: math.max(inputBarBg.a, 0.86),
                          )
                        : useNativeGlass
                        ? inputBarBg.withValues(
                            alpha: math.min(
                              inputBarBg.a,
                              isDarkGlass ? 0.24 : 0.22,
                            ),
                          )
                        : inputBarBg.withValues(
                            alpha: isDarkGlass ? 0.46 : 0.52,
                          );
                    final rimColor = Color.lerp(
                      inputBarBorder,
                      Colors.white.withValues(alpha: isDarkGlass ? 0.16 : 0.44),
                      0.35,
                    )!;
                    final surfaceBody = AnimatedSize(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.bottomCenter,
                      child: KeyedSubtree(
                        key: const ValueKey('input_bar_surface'),
                        child: Container(
                          key: _surfaceKey,
                          constraints: const BoxConstraints(
                            minHeight: _singleLineHeight,
                          ),
                          padding: const EdgeInsets.fromLTRB(6, 1.8, 6, 2.8),
                          decoration: BoxDecoration(
                            color: glassFillColor,
                            borderRadius: BorderRadius.circular(radius),
                            border: Border.all(color: rimColor, width: 0.7),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // ＋ 按鈕：在輸入框下方展開雙層玻璃工具盒。
                              Align(
                                alignment: Alignment.bottomCenter,
                                child: Semantics(
                                  button: true,
                                  expanded: _drawerOpen,
                                  label: L.pick(
                                    en: 'Open add actions',
                                    zhTW: '打開添加工具',
                                    zhCN: '打开添加工具',
                                  ),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: IconButton(
                                      key: const ValueKey(
                                        'input_bar_add_button',
                                      ),
                                      tooltip: L.pick(
                                        en: 'Add content',
                                        zhTW: '添加內容',
                                        zhCN: '添加内容',
                                      ),
                                      onPressed: _toggleActionPanel,
                                      padding: EdgeInsets.zero,
                                      icon: Transform.translate(
                                        offset: const Offset(0, -1.5),
                                        child: AnimatedRotation(
                                          turns: _drawerOpen ? 0.125 : 0,
                                          duration: reduceMotion
                                              ? Duration.zero
                                              : const Duration(
                                                  milliseconds: 220,
                                                ),
                                          child: Icon(
                                            Icons.add_rounded,
                                            size: 22,
                                            color: inputBarText.withValues(
                                              alpha: _drawerOpen ? 0.82 : 0.64,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              // 輸入框
                              Expanded(
                                child: AnimatedBuilder(
                                  animation: Listenable.merge(<Listenable>[
                                    _controller,
                                    _focusNode,
                                  ]),
                                  builder: (context, _) {
                                    final whisper =
                                        widget.hintText?.trim() ?? '';
                                    final hasWhisper = whisper.isNotEmpty;
                                    final hasText = _controller.text.isNotEmpty;
                                    final floatedToEyebrow =
                                        hasWhisper &&
                                        widget.isCustomOrModelWhisper &&
                                        (_focusNode.hasFocus || hasText);
                                    if (!hasWhisper) {
                                      return ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 44,
                                        ),
                                        child: TextField(
                                          key: const ValueKey(
                                            'input_bar_text_field',
                                          ),
                                          controller: _controller,
                                          focusNode: _focusNode,
                                          selectionControls:
                                              steadySelectionControls,
                                          contextMenuBuilder:
                                              _buildInputContextMenu,
                                          keyboardAppearance:
                                              keyboardAppearance,
                                          minLines: 1,
                                          maxLines: 4,
                                          textAlignVertical:
                                              TextAlignVertical.center,
                                          style: YanciTheme.bodyText.copyWith(
                                            color: inputBarText,
                                          ),
                                          decoration: InputDecoration(
                                            hintText: L.get('input_hint'),
                                            hintMaxLines: 1,
                                            hintStyle: YanciTheme.bodyText
                                                .copyWith(
                                                  color: inputBarText
                                                      .withValues(alpha: 0.44),
                                                ),
                                            border: InputBorder.none,
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  vertical: 8,
                                                ),
                                          ),
                                          textInputAction:
                                              TextInputAction.newline,
                                        ),
                                      );
                                    }
                                    return AnimatedSize(
                                      duration: reduceMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 140),
                                      curve: Curves.easeOutCubic,
                                      alignment: Alignment.bottomCenter,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 44,
                                        ),
                                        child: Stack(
                                          alignment: Alignment.centerLeft,
                                          children: [
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child: AnimatedOpacity(
                                                  key: const ValueKey(
                                                    'composer-whisper',
                                                  ),
                                                  opacity:
                                                      (hasText ||
                                                          floatedToEyebrow)
                                                      ? 0
                                                      : 1,
                                                  duration: reduceMotion
                                                      ? Duration.zero
                                                      : const Duration(
                                                          milliseconds: 110,
                                                        ),
                                                  child: Semantics(
                                                    label:
                                                        (hasText ||
                                                            floatedToEyebrow)
                                                        ? null
                                                        : whisper,
                                                    child: LayoutBuilder(
                                                      builder: (ctx, box) {
                                                        final singleSize =
                                                            (14.0 *
                                                                    YanciTheme
                                                                        .fontScale)
                                                                .clamp(
                                                                  12.5,
                                                                  15.0,
                                                                );
                                                        final twoLineSize =
                                                            (11.5 *
                                                                    YanciTheme
                                                                        .fontScale)
                                                                .clamp(
                                                                  10.5,
                                                                  12.5,
                                                                );
                                                        final singleStyle = YanciTheme
                                                            .bodyText
                                                            .copyWith(
                                                              fontSize:
                                                                  singleSize,
                                                              height: 1.28,
                                                              color: inputBarText
                                                                  .withValues(
                                                                    alpha: 0.46,
                                                                  ),
                                                            );
                                                        final needsTwoLines =
                                                            _whisperNeedsTwoLines(
                                                              ctx,
                                                              whisper,
                                                              singleStyle,
                                                              box.maxWidth,
                                                            );
                                                        return Align(
                                                          alignment: Alignment
                                                              .centerLeft,
                                                          child: ExcludeSemantics(
                                                            child: Text(
                                                              whisper,
                                                              maxLines:
                                                                  needsTwoLines
                                                                  ? 2
                                                                  : 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style:
                                                                  needsTwoLines
                                                                  ? singleStyle.copyWith(
                                                                      fontSize:
                                                                          twoLineSize,
                                                                      height:
                                                                          1.22,
                                                                    )
                                                                  : singleStyle,
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            TextField(
                                              key: const ValueKey(
                                                'input_bar_text_field',
                                              ),
                                              controller: _controller,
                                              focusNode: _focusNode,
                                              selectionControls:
                                                  steadySelectionControls,
                                              contextMenuBuilder:
                                                  _buildInputContextMenu,
                                              keyboardAppearance:
                                                  keyboardAppearance,
                                              minLines: 1,
                                              maxLines: 4,
                                              textAlignVertical:
                                                  TextAlignVertical.center,
                                              style: YanciTheme.bodyText
                                                  .copyWith(
                                                    color: inputBarText,
                                                  ),
                                              decoration: InputDecoration(
                                                hintText: floatedToEyebrow
                                                    ? L.get('input_hint')
                                                    : null,
                                                hintMaxLines: 1,
                                                hintStyle: YanciTheme.bodyText
                                                    .copyWith(
                                                      color: inputBarText
                                                          .withValues(
                                                            alpha: 0.38,
                                                          ),
                                                    ),
                                                border: InputBorder.none,
                                                isDense: true,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 8,
                                                    ),
                                              ),
                                              textInputAction:
                                                  TextInputAction.newline,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // 發送鍵 / 停止鍵：熱區 = 左側 4 的間距 + 44 方框，整塊都能點。
                              // 圓只有 38，點擊判定若只認圓本身，手指稍偏就落空。
                              if (widget.isGeneratingImage ||
                                  widget.isGeneratingResponse)
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: GestureDetector(
                                    key: const ValueKey(
                                      'input_bar_stop_button',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: widget.onStopGeneration,
                                    child: SizedBox(
                                      width: _sendHitWidth,
                                      height: 44,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          left: _sendHitGap,
                                        ),
                                        child: Center(
                                          child: Transform.translate(
                                            offset: const Offset(0, -1.5),
                                            child: Container(
                                              width: 38,
                                              height: 38,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: YanciTheme.accent
                                                      .withValues(alpha: 0.75),
                                                  width: 1.5,
                                                ),
                                              ),
                                              child: Center(
                                                child: Container(
                                                  width: 12,
                                                  height: 12,
                                                  decoration: BoxDecoration(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          2,
                                                        ),
                                                    border: Border.all(
                                                      color: YanciTheme.accent
                                                          .withValues(
                                                            alpha: 0.75,
                                                          ),
                                                      width: 1.5,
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
                                )
                              else
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: AnimatedBuilder(
                                    animation: Listenable.merge([
                                      _controller,
                                      _swayCtrl,
                                      _sendCtrl,
                                    ]),
                                    builder: (_, _) {
                                      final hasText = _controller.text
                                          .trim()
                                          .isNotEmpty;
                                      final isSending = _sendCtrl.isAnimating;
                                      final showBtn =
                                          (hasText ||
                                              widget.hasPendingContent) &&
                                          !_pickingImages &&
                                          !widget.isSendBlocked;
                                      return GestureDetector(
                                        key: const ValueKey(
                                          'input_bar_send_button',
                                        ),
                                        behavior: HitTestBehavior.opaque,
                                        onTap: showBtn ? _handleSend : null,
                                        child: SizedBox(
                                          width: _sendHitWidth,
                                          height: 44,
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              left: _sendHitGap,
                                            ),
                                            child: Center(
                                              child: Transform.translate(
                                                offset: const Offset(0, -1.5),
                                                child: AnimatedOpacity(
                                                  opacity: showBtn ? 1.0 : 0.45,
                                                  duration: const Duration(
                                                    milliseconds: 200,
                                                  ),
                                                  child: Transform.translate(
                                                    offset: isSending
                                                        ? _sendOffset.value
                                                        : Offset.zero,
                                                    child: Opacity(
                                                      opacity: isSending
                                                          ? _sendOpacity.value
                                                          : 1.0,
                                                      child: Transform.rotate(
                                                        angle: isSending
                                                            ? _sendRotation
                                                                  .value
                                                            : _swayAnim.value,
                                                        child: Transform.scale(
                                                          scale: isSending
                                                              ? _sendScale.value
                                                              : 1.0,
                                                          child: Container(
                                                            width: 38,
                                                            height: 38,
                                                            decoration: BoxDecoration(
                                                              color: YanciTheme
                                                                  .accent
                                                                  .withValues(
                                                                    alpha:
                                                                        showBtn
                                                                        ? 0.88
                                                                        : 0.32,
                                                                  ),
                                                              shape: BoxShape
                                                                  .circle,
                                                              boxShadow: showBtn
                                                                  ? [
                                                                      BoxShadow(
                                                                        color: YanciTheme
                                                                            .accent
                                                                            .withValues(
                                                                              alpha: 0.24,
                                                                            ),
                                                                        blurRadius:
                                                                            8,
                                                                        offset:
                                                                            const Offset(
                                                                              0,
                                                                              2,
                                                                            ),
                                                                      ),
                                                                    ]
                                                                  : null,
                                                            ),
                                                            child: Center(
                                                              child:
                                                                  _buildSendImage(
                                                                    isActive:
                                                                        showBtn,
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
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(radius),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDarkGlass ? 0.28 : 0.08,
                            ),
                            blurRadius: 18,
                            spreadRadius: 0.5,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: backdrop != null
                            ? _onBackdrop(
                                backdrop: backdrop,
                                tint: inputBarBg,
                                radius: radius,
                                child: surfaceBody,
                              )
                            : useNativeGlass
                            ? Stack(
                                fit: StackFit.passthrough,
                                children: [
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: UiKitView(
                                        viewType:
                                            'com.yanci.holt/native_glass_view',
                                        hitTestBehavior:
                                            PlatformViewHitTestBehavior
                                                .transparent,
                                        creationParams: <String, Object>{
                                          'isDark': isDarkGlass,
                                          'cornerRadius': radius,
                                        },
                                        creationParamsCodec:
                                            const StandardMessageCodec(),
                                      ),
                                    ),
                                  ),
                                  surfaceBody,
                                ],
                              )
                            : BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 26,
                                  sigmaY: 26,
                                ),
                                child: surfaceBody,
                              ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          // ＋ 展開盒：固定在輸入框下方，輸入列在上、工具盒在下。
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _drawerOpen
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _buildActionPanel(
                        foreground: inputBarText,
                        accent: hasCustomChatImage
                            ? Color.lerp(inputBarText, inputBarBg, 0.16)!
                            : YanciTheme.accent,
                      ),
                    )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ),
        ],
      ),
    );
  }

  Widget _onBackdrop({
    required BackgroundPreset? backdrop,
    required Color tint,
    required double radius,
    required Widget child,
  }) {
    if (backdrop == null) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: ChatBackdropBlur(preset: backdrop, tint: tint),
          ),
          child,
        ],
      ),
    );
  }

  void _scheduleRadiusSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSurfaceRadius());
    // 文字一變就量，量到的常是 AnimatedSize 還在伸縮途中的高度：縮回單行時
    // 若剛好量到中途（例如 90），圓角就停在半方不圓，之後也不會再量。
    // 高度動畫結束後補量一次，確保最後落在正確的圓角。
    _radiusSettleTimer?.cancel();
    _radiusSettleTimer = Timer(_radiusSettleDelay, _syncSurfaceRadius);
  }

  /// 依容器目標高度連續決定圓角：單行（<= 56pt）永遠是完整左右半圓藥丸。
  void _syncSurfaceRadius() {
    if (!mounted) return;
    final box = _surfaceKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final h = box.size.height;
    final double next;
    if (h <= 56.0) {
      next = h / 2.0;
    } else {
      final t = ((h - 56.0) / 36.0).clamp(0.0, 1.0);
      next = 28.0 + (_multilineRadius - 28.0) * t;
    }
    if ((next - _surfaceRadius).abs() < 0.4) return;
    setState(() => _surfaceRadius = next);
  }

  void _toggleActionPanel() {
    HapticFeedback.selectionClick();
    _focusNode.unfocus();
    _setDrawerOpen(!_drawerOpen);
  }

  void _setDrawerOpen(bool open) {
    if (_drawerOpen == open) return;
    setState(() {
      _drawerOpen = open;
      _actionPage = _ActionPage.home;
    });
    widget.drawerOpen?.value = open;
  }

  void _onExternalDrawerChanged() {
    final open = widget.drawerOpen?.value ?? false;
    if (mounted && open != _drawerOpen) {
      setState(() {
        _drawerOpen = open;
        _actionPage = _ActionPage.home;
      });
    }
  }

  void _insertAtCaret(String text) {
    final value = _controller.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _controller.value = TextEditingValue(
      text: value.text.replaceRange(selection.start, selection.end, text),
      selection: TextSelection.collapsed(offset: selection.start + text.length),
    );
  }

  bool _whisperNeedsTwoLines(
    BuildContext context,
    String whisper,
    TextStyle singleLineStyle,
    double maxWidth,
  ) {
    if (whisper.contains('\n')) return true;
    if (!maxWidth.isFinite || maxWidth <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(text: whisper, style: singleLineStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxWidth);
    final exceeded = painter.didExceedMaxLines;
    painter.dispose();
    return exceeded;
  }

  void _handleWhisperTap() {
    HapticFeedback.selectionClick();
    _focusNode.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    if (_drawerOpen) _setDrawerOpen(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onWhisperTap?.call();
    });
  }

  /// 開始打字就收起加號選單，並同步刷新悄悄話上浮眉標狀態。
  void _onFocusChanged() {
    if (_focusNode.hasFocus && _drawerOpen) {
      _setDrawerOpen(false);
    } else if (mounted) {
      setState(() {});
    }
    _scheduleRadiusSync();
  }

  Widget _buildActionPanel({required Color foreground, required Color accent}) {
    Widget action({
      Key? actionKey,
      IconData? iconData,
      String? assetPath,
      required String label,
      required VoidCallback onTap,
      bool wide = false,
    }) => _drawerAction(
      actionKey: actionKey,
      iconData: iconData,
      assetPath: assetPath,
      label: label,
      onTap: onTap,
      wide: wide,
      foreground: foreground,
      accent: accent,
    );

    final gifts = <Widget>[
      if (widget.onLuckyPacketTap != null)
        action(
          iconData: Icons.redeem_outlined,
          label: L.pick(en: 'Red packet', zhTW: '紅包', zhCN: '红包'),
          onTap: () => _runPanelAction(() => widget.onLuckyPacketTap?.call()),
        ),
      if (widget.showScratch)
        action(
          iconData: Icons.local_activity_outlined,
          label: L.pick(en: 'Scratch card', zhTW: '刮刮卡', zhCN: '刮刮卡'),
          onTap: () => _runPanelAction(_showScratchGiftPicker),
        ),
      if (widget.showShop)
        action(
          iconData: Icons.storefront_outlined,
          label: L.pick(en: 'Gift shop', zhTW: '禮物商店', zhCN: '礼物商店'),
          onTap: () => _runPanelAction(() => widget.onShopGift?.call()),
        ),
      if (widget.showBackpack)
        action(
          iconData: Icons.backpack_outlined,
          label: L.pick(en: 'Backpack', zhTW: '背包', zhCN: '背包'),
          onTap: () => _runPanelAction(() => widget.onBackpackTap?.call()),
        ),
      if (widget.onWhisperTap != null)
        action(
          actionKey: const ValueKey('input_bar_whisper_action'),
          iconData: Icons.mark_chat_unread_outlined,
          label: L.pick(en: 'Whisper', zhTW: '悄悄話', zhCN: '悄悄话'),
          onTap: _handleWhisperTap,
        ),
      if (widget.showMarriageCert)
        action(
          iconData: Icons.history_edu_outlined,
          label: L.pick(en: 'Marriage letter', zhTW: '簽署書', zhCN: '签署书'),
          onTap: () => _runPanelAction(() => widget.onMarriageCert?.call()),
        ),
    ];
    final giftsLabel = L.pick(en: 'Little gifts', zhTW: '心意', zhCN: '心意');
    final common = <Widget>[
      action(
        iconData: Icons.image_outlined,
        label: L.pick(en: 'Photo', zhTW: '圖片', zhCN: '图片'),
        onTap: () => _runPanelAction(_pickImageFromGallery),
      ),
      action(
        iconData: Icons.emoji_emotions_outlined,
        label: L.pick(en: 'Sticker', zhTW: '表情包', zhCN: '表情包'),
        onTap: () => _runPanelAction(() => widget.onStickerTap?.call()),
      ),
      if (widget.onCallTap != null)
        action(
          iconData: Icons.call_outlined,
          label: L.pick(en: 'Call', zhTW: '打電話', zhCN: '打电话'),
          onTap: () => _runPanelAction(() => widget.onCallTap?.call()),
        ),
      if (widget.showTransfer)
        action(
          assetPath: 'assets/images/shell_coin.png',
          label: L.pick(en: 'Transfer', zhTW: '轉帳', zhCN: '转账'),
          onTap: () =>
              _runPanelAction(widget.onTransferTap ?? _showTransferDialog),
        ),
      // 只有一樣時（群聊只有紅包）直接放外面，不必多點一層。
      if (gifts.length == 1)
        gifts.single
      else if (gifts.isNotEmpty)
        action(
          actionKey: const ValueKey('input_bar_gifts_action'),
          iconData: Icons.favorite_border_rounded,
          label: giftsLabel,
          onTap: () => setState(() => _actionPage = _ActionPage.gifts),
        ),
    ];

    return Semantics(
      container: true,
      label: L.pick(en: 'Message add actions', zhTW: '消息添加工具', zhCN: '消息添加工具'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gap = 4.0;
            Widget grid(List<Widget> actions) {
              const columns = 3;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: 9,
                children: [
                  for (final item in actions)
                    SizedBox(width: width, child: item),
                ],
              );
            }

            if (_actionPage == _ActionPage.gifts) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ComposerPanelHeader(
                    title: giftsLabel,
                    color: foreground,
                    onBack: () =>
                        setState(() => _actionPage = _ActionPage.home),
                  ),
                  grid(gifts),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KaomojiPanel(
                  expanded: _actionPage == _ActionPage.kaomoji,
                  onExpandedChanged: (expanded) => setState(
                    () => _actionPage = expanded
                        ? _ActionPage.kaomoji
                        : _ActionPage.home,
                  ),
                  onPick: _insertAtCaret,
                  foreground: foreground,
                  accent: accent,
                ),
                if (_actionPage == _ActionPage.home) ...[
                  const SizedBox(height: 18),
                  grid(common),
                  if (widget.onStoryArchiveTap != null)
                    SizedBox(
                      width: constraints.maxWidth / 2,
                      child: action(
                        iconData: Icons.menu_book_outlined,
                        label: L.pick(
                          en: 'Story archive',
                          zhTW: '劇情檔案',
                          zhCN: '剧情档案',
                        ),
                        onTap: () => _runPanelAction(
                          () => widget.onStoryArchiveTap?.call(),
                        ),
                        wide: true,
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _drawerAction({
    Key? actionKey,
    IconData? iconData,
    String? assetPath,
    required String label,
    required VoidCallback onTap,
    bool wide = false,
    required Color foreground,
    required Color accent,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: actionKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(17),
          splashColor: accent.withValues(alpha: 0.08),
          highlightColor: accent.withValues(alpha: 0.04),
          child: Container(
            constraints: const BoxConstraints(minHeight: 66),
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 14 : 8,
              vertical: 9,
            ),
            child: Flex(
              direction: wide ? Axis.horizontal : Axis.vertical,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 28,
                  height: 28,
                  child: iconData != null
                      ? Icon(iconData, size: 25, color: accent)
                      : assetPath == ShellCoinIcon.assetPath
                      ? ShellCoinIcon(size: 25, color: accent)
                      : Image.asset(
                          assetPath!,
                          width: 25,
                          height: 25,
                          filterQuality: FilterQuality.none,
                        ),
                ),
                SizedBox(width: wide ? 9 : 0, height: wide ? 0 : 5),
                if (wide)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontFamily: YanciTheme.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: foreground,
                      fontFamily: YanciTheme.fontFamily,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _runPanelAction(VoidCallback action) {
    _setDrawerOpen(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  Future<void> _pickImageFromGallery() async {
    if (mounted) setState(() => _pickingImages = true);
    try {
      final files = await _picker.pickMultiImage(
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 70,
      );
      if (files.isEmpty) return;
      final paths = files.map((file) => file.path).toSet().take(9).toList();
      if (widget.onImagesPicked != null) {
        widget.onImagesPicked!(paths);
      } else if (paths.isNotEmpty) {
        widget.onImagePicked?.call(paths.first);
      }
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  void _showScratchGiftPicker() {
    showHoltDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YanciTheme.radiusSheet),
          side: BorderSide(color: YanciTheme.glassBorder, width: 0.5),
        ),
        backgroundColor: YanciTheme.surfacePanel,
        title: Row(
          children: [
            ShellCoinIcon(size: 20),
            const SizedBox(width: 8),
            Text(
              L.pick(en: 'Buy Scratch Card', zhTW: '買刮刮卡'),
              style: TextStyle(
                fontSize: 16,
                fontFamily: YanciTheme.fontFamily,
                color: YanciTheme.textPrimary,
              ),
            ),
          ],
        ),
        content: Text(
          L.pick(
            en: 'Costs 30 coins from your balance.\nWho gets to scratch it?',
            zhTW: '從你的餘額扣 30 貝\n誰來刮？',
          ),
          style: TextStyle(
            fontSize: 14,
            fontFamily: YanciTheme.fontFamily,
            color: YanciTheme.textSecondary,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              L.get('cancel'),
              style: TextStyle(
                color: YanciTheme.textSecondary,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onScratchGift?.call('user');
            },
            child: Text(
              L.pick(en: 'I scratch', zhTW: '我來刮'),
              style: TextStyle(
                color: YanciTheme.accent,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onScratchGift?.call('char');
            },
            child: Text(
              L.pick(en: 'Let them scratch', zhTW: '讓TA刮'),
              style: TextStyle(
                color: YanciTheme.accent,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showTransferDialog() {
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => ManagedTextControllers(
        initialValues: const <String>[''],
        builder: (ctx, controllers) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: YanciTheme.surfacePanel,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(YanciTheme.radiusSheet),
              ),
              border: Border(
                top: BorderSide(color: YanciTheme.glassBorder, width: 0.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: YanciTheme.textSecondary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: YanciTheme.glassInputBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: YanciTheme.accent.withValues(alpha: 0.2),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            ShellCoinIcon(size: 18),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: controllers.single,
                                keyboardType: TextInputType.number,
                                autofocus: true,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontFamily: YanciTheme.fontFamily,
                                  color: YanciTheme.textPrimary,
                                  fontWeight: FontWeight.bold,
                                ),
                                decoration: InputDecoration(
                                  hintText: '0',
                                  hintStyle: TextStyle(
                                    fontSize: 16,
                                    color: YanciTheme.textSecondary.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: () {
                        final amount =
                            int.tryParse(controllers.single.text.trim()) ?? 0;
                        Navigator.pop(ctx);
                        if (amount > 0) {
                          widget.onTransfer?.call(amount);
                        }
                      },
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [YanciTheme.accent, YanciTheme.accentLight],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: YanciTheme.accent.withValues(alpha: 0.3),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            color:
                                ThemeData.estimateBrightnessForColor(
                                      YanciTheme.accent,
                                    ) ==
                                    Brightness.dark
                                ? Colors.white
                                : Colors.black87,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: FutureBuilder<int>(
                    future: ScratchService.getUserCoins(widget.userPersonaId),
                    builder: (ctx, snap) {
                      final coins = snap.data ?? 0;
                      return Text(
                        L.pick(en: 'Balance: $coins', zhTW: '目前餘額：$coins 貝'),
                        style: TextStyle(
                          fontSize: 12,
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.6,
                          ),
                          fontFamily: YanciTheme.fontFamily,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 加號選單展開時，蓋在訊息列表上的透明觸控層：
/// 第一下觸碰只負責收起選單，不會同時點到訊息、圖片或連結。
class ComposerDrawerDismissLayer extends StatelessWidget {
  final ValueNotifier<bool> open;
  final Widget child;

  const ComposerDrawerDismissLayer({
    super.key,
    required this.open,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        ValueListenableBuilder<bool>(
          valueListenable: open,
          builder: (context, isOpen, _) {
            if (!isOpen) return const SizedBox.shrink();
            return Positioned.fill(
              child: GestureDetector(
                key: const ValueKey<String>('composer-drawer-dismiss-layer'),
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => open.value = false,
                onVerticalDragStart: (_) => open.value = false,
              ),
            );
          },
        ),
      ],
    );
  }
}
