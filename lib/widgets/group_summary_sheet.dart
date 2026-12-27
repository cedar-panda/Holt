import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/group_chat.dart';
import '../screens/home_screen.dart' show HomeNotesSheetViewport;
import '../services/locale_strings.dart';
import '../services/settings/memory_settings.dart';
import '../services/token_estimator.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'memory_summary_tab.dart';
import '../theme/holt_page_transitions.dart';

/// 群摘要面板：像日記一段段，收起時只露開頭兩行，點加號展開全文。
/// 群聊卡打開看整個群（[conversationId] 留空）；群聊頁打開只看這個窗口，
/// 並多出跟單聊一樣的窗口動作（手動摘要、長截圖、從這裡接續）。
/// 兩邊都能設這個群的自動摘要輪數、接續某個窗口開新窗。
Future<void> showGroupSummarySheet(
  BuildContext context, {
  required GroupChat group,
  String conversationId = '',
  ValueChanged<GroupChat>? onGroupChanged,
  VoidCallback? onManualSummary,
  VoidCallback? onLongScreenshot,
  VoidCallback? onContinueHere,
  AdaptiveSheetColors? colors,
  BackgroundPreset? preset,
}) {
  return showModalBottomSheet<void>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _GroupSummarySheet(
      group: group,
      conversationId: conversationId,
      parentContext: context,
      onGroupChanged: onGroupChanged,
      onManualSummary: onManualSummary,
      onLongScreenshot: onLongScreenshot,
      onContinueHere: onContinueHere,
      colors: colors ?? AdaptiveSheetColors(null),
      preset: preset,
    ),
  );
}

class _GroupSummarySheet extends StatefulWidget {
  const _GroupSummarySheet({
    required this.group,
    required this.conversationId,
    required this.parentContext,
    this.onGroupChanged,
    this.onManualSummary,
    this.onLongScreenshot,
    this.onContinueHere,
    required this.colors,
    this.preset,
  });

  final GroupChat group;
  final String conversationId;

  /// 開新窗口要用面板底下那頁的 context（面板會先關掉）。
  final BuildContext parentContext;
  final ValueChanged<GroupChat>? onGroupChanged;
  final VoidCallback? onManualSummary;
  final VoidCallback? onLongScreenshot;
  final VoidCallback? onContinueHere;

  /// 從群聊頁打開時跟著那個群的自訂背景；從群聊卡打開照主題。
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<_GroupSummarySheet> createState() => _GroupSummarySheetState();
}

class _GroupSummarySheetState extends State<_GroupSummarySheet> {
  List<GroupWindowSummary> _summaries = const <GroupWindowSummary>[];
  Map<String, String> _windowTitles = const <String, String>{};
  int? _expandedSummaryId;
  int? _editingSummaryId;
  final TextEditingController _editCtrl = TextEditingController();
  bool _loading = true;
  bool _autoSummaryOn = true;

  AdaptiveSheetColors get _colors => widget.colors;

  bool get _singleWindow => widget.conversationId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final summaries = _singleWindow
        ? (await DatabaseGroupChatsExtension.getGroupWindowSummaries(
            widget.conversationId,
          )).reversed.toList(growable: false)
        : await DatabaseGroupChatsExtension.getGroupWindowSummariesForGroup(
            widget.group.id,
          );
    final windows = _singleWindow
        ? const <GroupConversation>[]
        : await DatabaseGroupChatsExtension.getGroupConversations(
            widget.group.id,
          );
    final cacheOn = await MemorySettings.getCacheWindowSummaryEnabled();
    final contextOn = await MemorySettings.getContextWindowSummaryEnabled();
    final autoOn = cacheOn || contextOn;
    if (!mounted) return;
    setState(() {
      _summaries = summaries;
      _windowTitles = <String, String>{
        for (final w in windows) w.id: w.title.trim(),
      };
      _autoSummaryOn = autoOn;
      _loading = false;
    });
  }

  Future<void> _saveEdit(GroupWindowSummary summary) async {
    final id = summary.id;
    final newContent = _editCtrl.text.trim();
    if (id == null || newContent.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await DatabaseGroupChatsExtension.updateGroupWindowSummaryContent(
      id,
      newContent,
    );
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    setState(() => _editingSummaryId = null);
    await _load();
  }

  Future<void> _deleteSummary(GroupWindowSummary summary) async {
    final id = summary.id;
    if (id == null) return;
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: _colors,
      preset: widget.preset,
      title: L.pick(en: 'Delete Summary', zhTW: '刪除摘要', zhCN: '删除摘要'),
      message: L.pick(
        en: 'This summary will be permanently deleted.',
        zhTW: '此摘要將被永久刪除。',
        zhCN: '此摘要将被永久删除。',
      ),
      confirmLabel: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await DatabaseGroupChatsExtension.updateGroupWindowSummaryContent(id, '');
    if (!mounted) return;
    if (_expandedSummaryId == id) _expandedSummaryId = null;
    if (_editingSummaryId == id) _editingSummaryId = null;
    await _load();
  }

  Future<void> _showFullSummary({
    required String content,
    required String dateLabel,
  }) {
    final readable = MemorySummaryTab.formatForReading(content);
    return showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.74,
          minChildSize: 0.48,
          maxChildSize: 0.94,
          builder: (_, scrollController) {
            return AdaptiveSheetFrame(
              colors: _colors,
              preset: widget.preset,
              themed: (child) => DecoratedBox(
                decoration: BoxDecoration(
                  color: YanciTheme.surfacePanel,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(YanciTheme.radiusLg),
                  ),
                ),
                child: child,
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _colors.secondary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                L.pick(
                                  en: 'Full summary',
                                  zhTW: '摘要全文',
                                  zhCN: '摘要全文',
                                ),
                                style: YanciTheme.headingMedium.copyWith(
                                  fontSize: 17,
                                  color: _colors.palette?.primary,
                                ),
                              ),
                              if (dateLabel.isNotEmpty)
                                Text(
                                  dateLabel,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontFamily: 'monospace',
                                    color: _colors.secondary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭'),
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(
                            Icons.close_rounded,
                            color: _colors.secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: _colors.secondary.withValues(alpha: 0.08),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(22, 20, 22, 36),
                      child: MarkdownBody(
                        key: const ValueKey('group-summary-markdown-reader'),
                        data: readable,
                        selectable: true,
                        softLineBreak: true,
                        styleSheet: _summaryMarkdownStyle(
                          fontSize: 14,
                          lineHeight: 1.75,
                          spacious: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// 選一個聊過的窗口，接著它開新窗（帶它最後兩段摘要＋最後幾句）。
  String _timelineDateLabel(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')} / '
      '${t.day.toString().padLeft(2, '0')}  '
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  Widget _buildEntry(GroupWindowSummary summary, int index) {
    final id = summary.id ?? -index - 1;
    final content = summary.content.trim();
    final isExpanded = _expandedSummaryId == id;
    final isEditing = _editingSummaryId == id;
    final needsFullReader =
        content.characters.length > 120 || '\n'.allMatches(content).length >= 4;
    final windowTitle = _windowTitles[summary.conversationId] ?? '';
    final dateStr = _timelineDateLabel(summary.createdAt);
    final metaTail = <String>[
      if (!_singleWindow && windowTitle.isNotEmpty) windowTitle,
      L.pick(
        en: '${summary.messageCount} msgs',
        zhTW: '${summary.messageCount} 條',
        zhCN: '${summary.messageCount} 条',
      ),
    ].join(' · ');

    final isFirst = index == 0;
    final isLast = index == _summaries.length - 1;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (_summaries.length > 1)
          Positioned(
            left: 1.5,
            top: isFirst ? 20 : 0,
            bottom: isLast ? null : 0,
            height: isLast ? 20 : null,
            child: ExcludeSemantics(
              child: Container(
                width: 1,
                color: _colors.secondary.withValues(alpha: 0.1),
              ),
            ),
          ),
        Positioned(
          left: 0,
          top: 18,
          child: ExcludeSemantics(
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _colors.accent.withValues(alpha: 0.58),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 8, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    dateStr,
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      letterSpacing: 0.15,
                      color: _colors.secondary.withValues(alpha: 0.5),
                    ),
                  ),
                  if (metaTail.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        metaTail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: _colors.secondary.withValues(alpha: 0.48),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 9),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isEditing
                    ? null
                    : () {
                        setState(() {
                          _expandedSummaryId = isExpanded ? null : id;
                          if (!isExpanded) _editingSummaryId = null;
                        });
                      },
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: isEditing
                      ? TextField(
                          controller: _editCtrl,
                          maxLines: null,
                          style: YanciTheme.bodyText.copyWith(
                            fontSize: 13,
                            color: _colors.palette?.primary,
                          ),
                          cursorColor: _colors.palette?.primary,
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText: L.pick(
                              en: 'Edit summary...',
                              zhTW: '編輯摘要...',
                              zhCN: '编辑摘要...',
                            ),
                            hintStyle: TextStyle(
                              color: _colors.secondary.withValues(alpha: 0.3),
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _buildSummaryMarkdown(
                            content,
                            maxHeight: needsFullReader
                                ? (isExpanded ? 220 : 108)
                                : null,
                          ),
                        ),
                ),
              ),
              if (isExpanded) ...[
                if (!isEditing && needsFullReader)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const ValueKey('group-summary-full-reader-button'),
                      onPressed: () => _showFullSummary(
                        content: content,
                        dateLabel: dateStr,
                      ),
                      icon: const Icon(Icons.menu_book_outlined, size: 15),
                      label: Text(
                        L.pick(en: 'Read all', zhTW: '閱讀全文', zhCN: '阅读全文'),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: _colors.accent.withValues(alpha: 0.8),
                        minimumSize: const Size(44, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _actionIcon(
                      icon: isEditing
                          ? Icons.check_rounded
                          : Icons.edit_outlined,
                      tooltip: L.pick(
                        en: isEditing ? 'Save' : 'Edit',
                        zhTW: isEditing ? '保存' : '編輯',
                        zhCN: isEditing ? '保存' : '编辑',
                      ),
                      onTap: () {
                        if (isEditing) {
                          unawaited(_saveEdit(summary));
                        } else {
                          _editCtrl.text = content;
                          setState(() => _editingSummaryId = id);
                        }
                      },
                    ),
                    const SizedBox(width: 16),
                    _actionIcon(
                      icon: Icons.delete_outline_rounded,
                      tooltip: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                      color: Colors.red.withValues(alpha: 0.6),
                      onTap: () => unawaited(_deleteSummary(summary)),
                    ),
                    const Spacer(),
                    Text(
                      '≈${TokenEstimator.estimate(content)}t',
                      style: TextStyle(
                        fontSize: 10,
                        color: _colors.secondary.withValues(alpha: 0.3),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryMarkdown(String content, {double? maxHeight}) {
    final body = MarkdownBody(
      key: const ValueKey('group-summary-markdown-preview'),
      data: MemorySummaryTab.formatForReading(content),
      selectable: false,
      softLineBreak: true,
      styleSheet: _summaryMarkdownStyle(
        fontSize: 14,
        lineHeight: 1.48,
        spacious: false,
      ),
    );
    if (maxHeight == null) return body;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0, 0.82, 1],
      ).createShader(bounds),
      child: ClipRect(
        child: SizedBox(
          height: maxHeight,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minHeight: 0,
            maxHeight: double.infinity,
            child: body,
          ),
        ),
      ),
    );
  }

  MarkdownStyleSheet _summaryMarkdownStyle({
    required double fontSize,
    required double lineHeight,
    required bool spacious,
  }) {
    final body = YanciTheme.bodyText.copyWith(
      color: _colors.palette?.primary,
      fontSize: fontSize,
      height: lineHeight,
    );
    final heading = YanciTheme.bodyText.copyWith(
      fontSize: fontSize + (spacious ? 1.5 : 0.5),
      height: lineHeight,
      fontWeight: FontWeight.w600,
      color: _colors.primary,
    );
    return MarkdownStyleSheet(
      p: body,
      strong: body.copyWith(
        fontWeight: FontWeight.w600,
        color: _colors.primary,
      ),
      em: body.copyWith(fontStyle: FontStyle.italic),
      h1: heading,
      h2: heading,
      h3: heading,
      h4: heading,
      h5: heading,
      h6: heading,
      listBullet: body.copyWith(color: _colors.accent),
      blockSpacing: spacious ? 13 : 7,
      listIndent: spacious ? 22 : 18,
      code: body.copyWith(
        fontFamily: 'monospace',
        fontSize: fontSize - 1,
        color: _colors.accent,
        backgroundColor: _colors.accent.withValues(alpha: 0.06),
      ),
      blockquote: body.copyWith(color: _colors.secondary),
      blockquotePadding: const EdgeInsets.only(left: 12, top: 3, bottom: 3),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: _colors.accent.withValues(alpha: 0.35),
            width: 2,
          ),
        ),
      ),
      codeblockPadding: const EdgeInsets.all(10),
      codeblockDecoration: BoxDecoration(
        color: _colors.accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: _colors.secondary.withValues(alpha: 0.12)),
        ),
      ),
    );
  }

  Widget _actionIcon({
    required IconData icon,
    required String tooltip,
    Color? color,
    required VoidCallback onTap,
  }) {
    final c = color ?? _colors.secondary.withValues(alpha: 0.45);
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      iconSize: 18,
      color: c,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      icon: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hint = YanciTheme.bodySmall.copyWith(color: _colors.secondary);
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
                Icon(Icons.summarize_outlined, size: 20, color: _colors.accent),
                const SizedBox(width: 8),
                Text(
                  L.pick(en: 'Group summaries', zhTW: '群摘要', zhCN: '群摘要'),
                  style: YanciTheme.headingMedium.copyWith(
                    fontSize: 16.5,
                    color: _colors.palette?.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              L.pick(
                en: 'Written every few messages; once old messages are trimmed, their summary takes their place at the front. Tap an entry to expand or edit.',
                zhTW: '聊滿幾條寫一段；舊訊息被截掉後，它放在歷史最前面接住那段。點條目可展開、閱讀全文或編輯。',
                zhCN: '聊满几条写一段；旧消息被截掉后，它放在历史最前面接住那段。点条目可展开、阅读全文或编辑。',
              ),
              style: hint,
            ),
            if (!_loading &&
                !_autoSummaryOn &&
                widget.group.summaryInterval <= 0) ...[
              const SizedBox(height: 8),
              Text(
                L.pick(
                  en: 'Auto summary is off: messages trimmed from now on leave no summary, so they are forgotten (especially in cache mode). Existing summaries are still used.',
                  zhTW: '自動摘要關著：之後被截掉的歷史不會留下摘要，角色會忘記那段（緩存模式尤其如此）。已寫的照樣會用。',
                  zhCN: '自动摘要关着：之后被截掉的历史不会留下摘要，角色会忘记那段（缓存模式尤其如此）。已写的照样会用。',
                ),
                style: hint.copyWith(color: Colors.orangeAccent),
              ),
            ],
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: _colors.secondary.withValues(alpha: 0.08),
            ),
            const SizedBox(height: 6),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_summaries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    L.pick(
                      en: 'No summaries yet.\nThey appear after the set number of messages, or a manual summary.',
                      zhTW: '還沒有摘要。\n聊滿設定的條數、或手動摘要後才會出現。',
                      zhCN: '还没有摘要。\n聊满设定的条数、或手动摘要后才会出现。',
                    ),
                    textAlign: TextAlign.center,
                    style: hint.copyWith(
                      color: _colors.secondary.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              )
            else
              for (var i = 0; i < _summaries.length; i++)
                _buildEntry(_summaries[i], i),
          ],
        ),
      ),
    );
  }
}
