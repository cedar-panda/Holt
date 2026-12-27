import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../models/message.dart';
import '../services/background_foreground_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'gradient_background.dart';

typedef ContinuationChoice = ({
  RpChapterContinuationSource source,

  /// true＝讓角色先說；false＝等使用者先開口。
  bool characterFirst,
});

/// 「繼續這段對話／篇章」的面板：選要接哪個窗口、看最近原文與摘要、選誰先說。
///
/// 面板在另一個路由裡，拿不到聊天頁的背景範圍，由聊天頁把 [preset] 和
/// [adaptiveColors] 帶過來；沒有自訂背景時兩個都不用，照主題色。
Future<ContinuationChoice?> showContinuationSheet({
  required BuildContext context,
  required bool isRp,
  required List<RpChapterContinuationSource> sources,
  required Widget Function(Message message) messageBuilder,
  BackgroundPreset? preset,
  ChatBubblePalette? bubblePalette,
  ChatAdaptiveColors? adaptiveColors,
}) => showAdaptiveSheet<ContinuationChoice>(
  context: context,
  builder: (_) => ContinuationSheet(
    isRp: isRp,
    sources: sources,
    messageBuilder: messageBuilder,
    preset: preset,
    bubblePalette: bubblePalette,
    adaptiveColors: adaptiveColors,
  ),
);

class ContinuationSheet extends StatefulWidget {
  const ContinuationSheet({
    super.key,
    required this.isRp,
    required this.sources,
    required this.messageBuilder,
    this.preset,
    this.bubblePalette,
    this.adaptiveColors,
  });

  final bool isRp;
  final List<RpChapterContinuationSource> sources;
  /// 把一則舊訊息畫成聊天氣泡；頭像、拆段這些設定都在聊天頁手上。
  final Widget Function(Message message) messageBuilder;
  final BackgroundPreset? preset;
  final ChatBubblePalette? bubblePalette;
  final ChatAdaptiveColors? adaptiveColors;

  static String windowTitle(RpChapterContinuationSource source) {
    final title = source.conversation.title?.trim() ?? '';
    return title.isEmpty
        ? L.pick(en: 'Untitled window', zhTW: '未命名窗口', zhCN: '未命名窗口')
        : title;
  }

  @override
  State<ContinuationSheet> createState() => _ContinuationSheetState();
}

class _ContinuationSheetState extends State<ContinuationSheet> {
  static const double _heightFactor = 0.82;

  late RpChapterContinuationSource _selected = widget.sources.first;
  bool _choosing = false;

  late final AdaptiveSheetColors _colors = AdaptiveSheetColors(
    widget.adaptiveColors,
  );

  Color get _primary => _colors.primary;
  Color get _secondary => _colors.secondary;
  Color get _accent => _colors.accent;

  Duration get _switchDuration => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 220);

  static String _time(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    return '${value.year}/${two(value.month)}/${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }

  void _finish({required bool characterFirst}) => Navigator.pop(context, (
    source: _selected,
    characterFirst: characterFirst,
  ));

  Widget _windowPill(
    RpChapterContinuationSource source, {
    Key? key,
    required VoidCallback? onTap,
    bool strong = false,
    Widget? trailing,
  }) => SheetPill(
    key: key,
    color: _accent,
    onTap: onTap,
    strong: strong,
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              ContinuationSheet.windowTitle(source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodyText.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: _primary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _time(source.lastMessageAt),
            style: YanciTheme.bodySmall.copyWith(
              fontSize: 11,
              color: _secondary,
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing],
        ],
      ),
    ),
  );

  Widget _buildHeader() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 12, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            widget.isRp
                ? L.pick(
                    en: 'Continue this chapter',
                    zhTW: '繼續這一篇章',
                    zhCN: '继续这一篇章',
                  )
                : L.pick(
                    en: 'Continue this conversation',
                    zhTW: '繼續這段對話',
                    zhCN: '继续这段对话',
                  ),
            style: YanciTheme.headingMedium.copyWith(color: _primary),
          ),
        ),
        IconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => Navigator.pop(context),
          icon: Icon(Icons.close_rounded, color: _secondary),
        ),
      ],
    ),
  );

  Widget _buildWindowField() {
    final canChoose = widget.sources.length > 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Semantics(
        button: canChoose,
        expanded: canChoose ? _choosing : null,
        label: L.pick(en: 'Continue from', zhTW: '續接窗口', zhCN: '续接窗口'),
        child: _windowPill(
          _selected,
          key: const ValueKey('continuation-window-pill'),
          onTap: canChoose
              ? () => setState(() => _choosing = !_choosing)
              : null,
          trailing: canChoose
              ? AnimatedRotation(
                  turns: _choosing ? 0.5 : 0,
                  duration: _switchDuration,
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: _secondary,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  Widget _buildWindowList() => ListView(
    key: const ValueKey('continuation-window-list'),
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
    children: [
      for (final source in widget.sources)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _windowPill(
            source,
            strong: source.conversation.id == _selected.conversation.id,
            onTap: () => setState(() {
              _selected = source;
              _choosing = false;
            }),
          ),
        ),
    ],
  );

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
    child: Text(
      text,
      style: YanciTheme.bodyText.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: _secondary,
      ),
    ),
  );

  Widget _buildPreview() {
    final summaries = _selected.summaries;
    return ListView(
      key: ValueKey('continuation-preview-${_selected.conversation.id}'),
      // 氣泡自己留左右邊距，這裡不再加。
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 16),
      children: [
        _sectionTitle(
          L.pick(
            en: 'Latest two messages',
            zhTW: '最近兩條原文',
            zhCN: '最近两条原文',
          ),
        ),
        for (final message in _selected.messages)
          widget.messageBuilder(message),
        const SizedBox(height: 12),
        _sectionTitle(
          L.pick(
            en: 'Latest two summaries',
            zhTW: '最後兩條摘要',
            zhCN: '最后两条摘要',
          ),
        ),
        if (summaries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              L.pick(
                en: 'No summary has been recorded for this window yet',
                zhTW: '這個窗口尚未記錄摘要',
                zhCN: '这个窗口尚未记录摘要',
              ),
              style: YanciTheme.bodySmall.copyWith(color: _secondary),
            ),
          )
        else
          for (final (index, summary) in summaries.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Text(
                '${index + 1}. $summary',
                style: YanciTheme.bodySmall.copyWith(
                  height: 1.5,
                  color: _primary,
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildStartButton({
    required Key key,
    required String title,
    required String caption,
    required bool characterFirst,
  }) => Expanded(
    child: SheetPill(
      key: key,
      color: _accent,
      strong: characterFirst,
      onTap: () => _finish(characterFirst: characterFirst),
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: YanciTheme.bodyText.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: characterFirst ? _accent : _primary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodySmall.copyWith(
                fontSize: 10.5,
                color: _secondary,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildActions() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
    child: Row(
      children: [
        _buildStartButton(
          key: const ValueKey('continuation-user-first-action'),
          title: L.pick(
            en: 'I’ll speak first',
            zhTW: '我先開口',
            zhCN: '我先开口',
          ),
          caption: L.pick(
            en: 'Wait for my message',
            zhTW: '等我發出第一句',
            zhCN: '等我发出第一句',
          ),
          characterFirst: false,
        ),
        const SizedBox(width: 10),
        _buildStartButton(
          key: const ValueKey('continuation-character-first-action'),
          title: L.pick(
            en: 'Let TA speak first',
            zhTW: '讓 TA 先說',
            zhCN: '让 TA 先说',
          ),
          caption: L.pick(
            en: 'Continue from the last scene',
            zhTW: '接著上一段開口',
            zhCN: '接着上一段开口',
          ),
          characterFirst: true,
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: _heightFactor,
    child: AdaptiveSheetFrame(
      colors: _colors,
      preset: widget.preset,
      // 氣泡靠這個範圍知道自己疊在哪張背景上。
      child: ChatBackgroundPresetScope(
        preset: widget.preset,
        palette: widget.bubblePalette,
        foreground: _colors.palette,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            _buildWindowField(),
            const SizedBox(height: 10),
            Expanded(
              child: AnimatedSwitcher(
                duration: _switchDuration,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: _choosing ? _buildWindowList() : _buildPreview(),
              ),
            ),
            _buildActions(),
          ],
        ),
      ),
    ),
  );
}
