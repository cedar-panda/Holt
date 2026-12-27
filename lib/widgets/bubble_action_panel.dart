import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/background_foreground_service.dart';
import '../services/system_translation_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'even_selection_highlight.dart';
import 'gradient_background.dart';
import 'message_stamps.dart';
import 'selection_handles.dart';
import 'stamp_faces_sheet.dart';

/// 自訂聊天背景時跟著背景圖走的配色：[text] 對 [surface] 有足夠對比，
/// [onBackground] 給直接壓在背景圖上的圖示；[backdrop] 給浮層取背景圖切片。
typedef BubbleBackdropColors = ({
  BackgroundPreset? backdrop,
  Color surface,
  Color text,
  Color onBackground,
});

/// 氣泡長按選單與選字工具列共用的底：有自訂背景就用背景圖的模糊切片，
/// 沒有（[colors] 為 null）就用主題面板色。
class BubbleActionPanel extends StatelessWidget {
  const BubbleActionPanel({
    super.key,
    required this.colors,
    required this.child,
  });

  final BubbleBackdropColors? colors;
  final Widget child;

  /// 沒有自訂背景時用主題重點色，十四套主題各自有自己的樣子；
  /// 太淡的重點色會加深到讀得清楚。
  static Color textColor(BubbleBackdropColors? colors) =>
      colors?.text ??
      BackgroundForegroundService.emphasisOn(
        YanciTheme.themedOverlaySurface,
        seed: YanciTheme.accent,
        followSurface: false,
      );

  /// 貼貼那兩排的加號打開的編輯面板；回傳要拿去貼的顏文字。
  static Future<String?> editStampFaces(
    BuildContext context, {
    required bool emoji,
    required BubbleBackdropColors? colors,
  }) => showStampFacesSheet(
    context,
    emoji: emoji,
    preset: colors?.backdrop,
    colors: AdaptiveSheetColors(
      colors == null ? null : (surface: colors.surface, text: colors.text),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = this.colors;
    final backdrop = colors?.backdrop;
    return Material(
      color:
          colors?.surface.withValues(alpha: 1) ??
          YanciTheme.themedOverlaySurface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color:
              colors?.text.withValues(alpha: 0.14) ??
              YanciTheme.themedOverlayBorder,
          width: 0.6,
        ),
      ),
      child: Stack(
        children: [
          if (colors != null && backdrop != null)
            Positioned.fill(
              child: ChatBackdropBlur(preset: backdrop, tint: colors.surface),
            ),
          child,
        ],
      ),
    );
  }
}

/// 讓整塊 [BubbleActionPanel] 當成 [showMenu] 的唯一一項；
/// 裡面照樣放 [PopupMenuItem]，點了會自己關選單並回傳。
class BubbleMenuEntry extends PopupMenuEntry<String> {
  const BubbleMenuEntry({super.key, required this.child});

  final Widget child;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(String? value) => false;

  @override
  State<BubbleMenuEntry> createState() => _BubbleMenuEntryState();
}

class _BubbleMenuEntryState extends State<BubbleMenuEntry> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// 氣泡裡可以選字的範圍，工具列只有「複製｜全選｜翻譯」。
/// [onStamp] 有值時上面多一排貼貼：文字上的長按歸選字，否則文字氣泡貼不了。
class BubbleSelectionArea extends StatefulWidget {
  const BubbleSelectionArea({
    super.key,
    required this.child,
    this.colors,
    this.onStamp,
  });

  final Widget child;
  final BubbleBackdropColors? colors;
  final ValueChanged<String>? onStamp;

  @override
  State<BubbleSelectionArea> createState() => _BubbleSelectionAreaState();
}

class _BubbleSelectionAreaState extends State<BubbleSelectionArea> {
  static const double _screenMargin = 8;

  /// 讓開上下兩個光標的圓頭。
  static const double _gapAbove = 14;
  static const double _gapBelow = 26;

  String _selectedText = '';

  @override
  Widget build(BuildContext context) {
    // 有自訂背景用背景算出來的字色，沒有就跟重點色。
    final ink = widget.colors?.text ?? YanciTheme.accent;
    return SelectionInk(
      ink: ink,
      child: SelectionArea(
        selectionControls: steadySelectionControls,
        onSelectionChanged: (content) =>
            _selectedText = content?.plainText ?? '',
        contextMenuBuilder: _buildToolbar,
        child: SelectionInk.highlight(ink: ink, child: widget.child),
      ),
    );
  }

  void _dismiss(SelectableRegionState region) {
    region.hideToolbar();
    region.clearSelection();
  }

  Future<void> _editStamps(bool emoji) async {
    final face = await BubbleActionPanel.editStampFaces(
      context,
      emoji: emoji,
      colors: widget.colors,
    );
    if (face != null && mounted) widget.onStamp?.call(face);
  }

  Widget _buildToolbar(BuildContext context, SelectableRegionState region) {
    final onStamp = widget.onStamp;
    final ink = BubbleActionPanel.textColor(widget.colors);
    final actions = <(String, VoidCallback?)>[
      for (final item in region.contextMenuButtonItems)
        if (item.type == ContextMenuButtonType.copy)
          (L.get('chat_copy'), item.onPressed)
        else if (item.type == ContextMenuButtonType.selectAll)
          (L.pick(en: 'Select all', zhTW: '全選', zhCN: '全选'), item.onPressed),
      if (SystemTranslationService.isSupported &&
          _selectedText.trim().isNotEmpty)
        (
          L.pick(en: 'Translate', zhTW: '翻譯', zhCN: '翻译'),
          () {
            final text = _selectedText.trim();
            _dismiss(region);
            unawaited(SystemTranslationService.present(this.context, text));
          },
        ),
    ];
    final anchors = region.contextMenuAnchors;
    final padding = MediaQuery.paddingOf(context);
    final margin = EdgeInsets.fromLTRB(
      _screenMargin,
      padding.top + _screenMargin,
      _screenMargin,
      math.max(padding.bottom, MediaQuery.viewInsetsOf(context).bottom) +
          _screenMargin,
    );
    final origin = margin.topLeft;
    return Padding(
      padding: margin,
      child: CustomSingleChildLayout(
        delegate: _OnScreenToolbarLayout(
          anchorAbove:
              anchors.primaryAnchor - origin - const Offset(0, _gapAbove),
          anchorBelow:
              (anchors.secondaryAnchor ?? anchors.primaryAnchor) -
              origin +
              const Offset(0, _gapBelow),
        ),
        child: BubbleActionPanel(
          colors: widget.colors,
          child: SizedBox(
            width: StampPickRow.width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onStamp != null) ...[
                  StampPickRow(
                    ink: ink,
                    onPick: (face) {
                      _dismiss(region);
                      onStamp(face);
                    },
                    onEdit: (emoji) {
                      // 工具列浮在最上層，不收掉會蓋住編輯面板。
                      _dismiss(region);
                      unawaited(_editStamps(emoji));
                    },
                  ),
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    color: ink.withValues(alpha: 0.12),
                  ),
                ],
                Row(
                  children: [
                    for (final (label, onPressed) in actions)
                      Expanded(
                        child: InkWell(
                          onTap: onPressed,
                          child: SizedBox(
                            height: 44,
                            child: Center(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: ink,
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 整段全選時上下都沒空位，原本的算法會把工具列放到螢幕外。
class _OnScreenToolbarLayout extends TextSelectionToolbarLayoutDelegate {
  _OnScreenToolbarLayout({
    required super.anchorAbove,
    required super.anchorBelow,
  });

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final position = super.getPositionForChild(size, childSize);
    final lowest = math.max(0.0, size.height - childSize.height);
    return Offset(position.dx, position.dy.clamp(0.0, lowest));
  }
}
