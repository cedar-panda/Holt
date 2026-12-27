import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/background_preset.dart';
import '../models/message_extras.dart';
import '../services/api_adapter.dart' show VisibleModelOutput;
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../utils/thinking_blocks.dart';
import 'adaptive_sheet.dart';
import 'gradient_background.dart';
import 'managed_text_controllers.dart';
import 'pressable_scale.dart';
import 'scroll_edge_fade.dart';
import 'sidebar/holt_sidebar_shell.dart';
import 'voice_strip_bubble.dart';
import '../theme/holt_page_transitions.dart';

/// 歷史抽屜跟側邊欄同寬；左邊露出的那一條點了就關。首頁算背景模糊區塊時也要用左緣。
double historyDrawerPanelWidth(double screenWidth) =>
    screenWidth * HoltSidebarShell.widthRatio;

double historyDrawerLeftEdge(double screenWidth) =>
    screenWidth - historyDrawerPanelWidth(screenWidth);

/// 窗口超過這個數量才分「今天／這週／更早」，少的時候分段反而零碎。
const int _sectionThreshold = 8;

const double _panelRadius = 28;

/// 膠囊、搜尋框、分段標題、每列文字共用的左邊線（離面板左緣）。
const double _contentInset = 14;

/// 列表本身的左右留白；列裡的字再內縮 [_rowTextInset]，兩者加起來＝[_contentInset]。
const double _listInset = 8;
const double _rowTextInset = _contentInset - _listInset;
const double _actionWidth = 64;
const double _closeVelocity = 350;

/// 抽屜裡的一個窗口；單人與群聊都先轉成這個樣子。
class HistoryDrawerEntry {
  const HistoryDrawerEntry({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.preview = '',
    this.starred = false,
    this.leading,
    this.badge,
  });

  final String id;
  final String title;
  final String preview;
  final DateTime updatedAt;
  final bool starred;

  /// 群聊放疊起來的成員頭像；單人整個抽屜都是同一個角色，留空。
  final Widget? leading;

  /// 標題前的小標，例如日常／RP。
  final Widget? badge;
}

/// 從右邊滑進來的歷史抽屜。資料怎麼查、操作怎麼落庫由呼叫端決定，
/// 抽屜只管樣子、搜尋與確認框，單人和群聊共用。
/// [colors]＋[preset]：有自訂背景時的字色與底圖（取 preset 的 chat 那張）。
Future<void> showHistoryDrawer(
  BuildContext context, {
  required Future<List<HistoryDrawerEntry>> Function(String query) load,
  required Future<void> Function(HistoryDrawerEntry entry) onOpen,
  required Future<void> Function() onNew,
  required Future<void> Function(HistoryDrawerEntry entry, String title)
  onRename,
  required Future<void> Function(HistoryDrawerEntry entry) onToggleStar,
  required Future<void> Function(HistoryDrawerEntry entry) onDelete,
  required String emptyText,
  String? currentId,
  Widget Function(VoidCallback reload)? headerLeadingBuilder,
  AdaptiveSheetColors? colors,
  BackgroundPreset? preset,
}) async {
  final initial = await load('');
  if (!context.mounted) return;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'history',
    barrierColor: Colors.black.withValues(alpha: 0.28),
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 280),
    transitionBuilder: (_, anim, _, child) => SlideTransition(
      position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
          .animate(
            CurvedAnimation(
              parent: anim,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            ),
          ),
      child: child,
    ),
    pageBuilder: (_, _, _) => _HistoryDrawer(
      initial: initial,
      load: load,
      onOpen: onOpen,
      onNew: onNew,
      onRename: onRename,
      onToggleStar: onToggleStar,
      onDelete: onDelete,
      emptyText: emptyText,
      currentId: currentId,
      headerLeadingBuilder: headerLeadingBuilder,
      colors: colors ?? AdaptiveSheetColors(null),
      preset: preset,
    ),
  );
}

/// 相對時間：剛剛／今天 14:03／昨天／12月3日；不是今年才寫年份。
String historyRelativeTime(DateTime time, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(time);
  if (!diff.isNegative && diff.inMinutes < 1) {
    return L.pick(en: 'Just now', zhTW: '剛剛', zhCN: '刚刚');
  }
  String two(int v) => v.toString().padLeft(2, '0');
  final day = DateTime(time.year, time.month, time.day);
  final today = DateTime(current.year, current.month, current.day);
  if (day == today) {
    final hm = '${two(time.hour)}:${two(time.minute)}';
    return L.pick(en: 'Today $hm', zhTW: '今天 $hm', zhCN: '今天 $hm');
  }
  if (day == DateTime(current.year, current.month, current.day - 1)) {
    return L.pick(en: 'Yesterday', zhTW: '昨天', zhCN: '昨天');
  }
  const months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final en = '${months[time.month - 1]} ${time.day}';
  final zh = '${time.month}月${time.day}日';
  if (time.year == current.year) return L.pick(en: en, zhTW: zh, zhCN: zh);
  return L.pick(
    en: '$en, ${time.year}',
    zhTW: '${time.year}年$zh',
    zhCN: '${time.year}年$zh',
  );
}

/// 預覽用的單行文字：剝掉協議標籤、壓成一行。
String historyPreviewText(String raw) {
  if (raw.startsWith(MessageStamp.userEventPrefix)) {
    return L.pick(en: '[Stamp]', zhTW: '[貼貼]', zhCN: '[贴贴]');
  }
  // Keep complete voice wrappers until their spoken content is localized.
  var body = VisibleModelOutput.reply(
    collapseRepeatedThinking(MessageStamp.strip(raw)),
    thinkingEnabled: false,
  ).trim();
  final voiceLabel = L.pick(en: '[Voice]', zhTW: '[語音]', zhCN: '[语音]');
  body = body
      .replaceAllMapped(
        RegExp(r'<voice\b[^>]*>([\s\S]*?)</voice\s*>', caseSensitive: false),
        (m) =>
            '$voiceLabel ${VoiceStripParser.visibleSpokenText(m.group(1) ?? '')}'
                .trim(),
      )
      .replaceAll(RegExp(r'</?voice\b[^>]*>', caseSensitive: false), '');
  body = VisibleModelOutput.finalOnly(body);
  if (body.isEmpty) return MessageStamp.facesIn(raw).join(' ');
  return body
      .replaceAll(RegExp(r'\|\|\|'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

enum _Section { starred, today, week, earlier, others }

class _HistoryDrawer extends StatefulWidget {
  const _HistoryDrawer({
    required this.initial,
    required this.load,
    required this.onOpen,
    required this.onNew,
    required this.onRename,
    required this.onToggleStar,
    required this.onDelete,
    required this.emptyText,
    required this.currentId,
    required this.headerLeadingBuilder,
    required this.colors,
    required this.preset,
  });

  final List<HistoryDrawerEntry> initial;
  final Future<List<HistoryDrawerEntry>> Function(String query) load;
  final Future<void> Function(HistoryDrawerEntry entry) onOpen;
  final Future<void> Function() onNew;
  final Future<void> Function(HistoryDrawerEntry entry, String title) onRename;
  final Future<void> Function(HistoryDrawerEntry entry) onToggleStar;
  final Future<void> Function(HistoryDrawerEntry entry) onDelete;
  final String emptyText;
  final String? currentId;
  final Widget Function(VoidCallback reload)? headerLeadingBuilder;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<_HistoryDrawer> createState() => _HistoryDrawerState();
}

class _HistoryDrawerState extends State<_HistoryDrawer>
    with SingleTickerProviderStateMixin {
  /// 作者定案：自訂背景＋高模糊。底色只蓋到字讀得清楚，圖的顏色要看得出來。
  static const double _tintAlpha = 0.58;

  AdaptiveSheetColors get _colors => widget.colors;

  /// 主題底上次要的字可以淡；壓在圖上再淡就讀不到，直接用算好的次要色。
  Color _faded(double alpha) =>
      _colors.palette?.secondary ??
      YanciTheme.textSecondary.withValues(alpha: alpha);

  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _listCtrl = ScrollController();

  /// 往右拖關抽屜時的位移（0～1，乘上面板寬）。
  late final AnimationController _drag = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late List<HistoryDrawerEntry> _entries = widget.initial;

  /// 搜尋世代號：每字一查是 async 的，慢的舊查詢後到不能把新結果蓋回去。
  int _generation = 0;
  String? _openRowId;
  double _panelWidth = 1;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _listCtrl.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    final items = await widget.load(_searchCtrl.text.trim());
    if (!mounted || gen != _generation) return;
    setState(() {
      _entries = items;
      if (!items.any((e) => e.id == _openRowId)) _openRowId = null;
    });
  }

  void _close() => Navigator.of(context).maybePop();

  // ── 往右拖關閉 ──

  void _onDragUpdate(double dx) {
    _drag.value = (_drag.value + dx / _panelWidth).clamp(0.0, 1.0);
  }

  void _onDragEnd(double velocity) {
    if (velocity > _closeVelocity || _drag.value > 0.3) {
      _close();
    } else {
      _drag.animateTo(0, curve: Curves.easeOutCubic);
    }
  }

  // ── 操作 ──

  Future<void> _open(HistoryDrawerEntry entry) async {
    Navigator.of(context).pop();
    await widget.onOpen(entry);
  }

  Future<void> _new() async {
    Navigator.of(context).pop();
    await widget.onNew();
  }

  Future<void> _rename(HistoryDrawerEntry entry) async {
    setState(() => _openRowId = null);
    final title = await showHoltDialog<String>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[entry.title],
        builder: (ctx, controllers) => AdaptiveDialog(
          colors: _colors,
          preset: widget.preset,
          title: L.get('history_edit_title'),
          content: TextField(
            controller: controllers.single,
            autofocus: true,
            style: _colors.on(YanciTheme.bodyText),
            cursorColor: _colors.palette?.primary,
            decoration: _colors.field(
              hintText: L.pick(
                en: 'Enter a title…',
                zhTW: '輸入標題……',
                zhCN: '输入标题……',
              ),
            ),
          ),
          actions: [
            AdaptiveDialogAction(
              color: _colors.primary,
              label: L.get('cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
            AdaptiveDialogAction(
              color: _colors.accent,
              label: L.get('confirm_ok'),
              strong: true,
              onTap: () {
                final text = controllers.single.text.trim();
                if (text.isNotEmpty) Navigator.pop(ctx, text);
              },
            ),
          ],
        ),
      ),
    );
    if (title == null || title == entry.title) return;
    await widget.onRename(entry, title);
    await _reload();
  }

  Future<void> _toggleStar(HistoryDrawerEntry entry) async {
    setState(() => _openRowId = null);
    await widget.onToggleStar(entry);
    await _reload();
  }

  Future<void> _delete(HistoryDrawerEntry entry) async {
    final confirm = await showAdaptiveConfirm(
      context: context,
      colors: _colors,
      preset: widget.preset,
      message: L.pick(
        en: 'Delete this conversation?',
        zhTW: '確認刪除這段對話？',
        zhCN: '确认删除这段对话？',
      ),
      cancelLabel: L.get('cancel'),
      confirmLabel: L.get('confirm_delete'),
      destructive: true,
    );
    if (!confirm) return;
    await widget.onDelete(entry);
    await _reload();
  }

  Future<void> _showActionSheet(HistoryDrawerEntry entry) async {
    HapticFeedback.mediumImpact();
    setState(() => _openRowId = null);
    final action = await showAdaptiveSheet<_RowAction>(
      context: context,
      builder: (ctx) => AdaptiveSheetFrame(
        colors: _colors,
        preset: widget.preset,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 14),
              decoration: BoxDecoration(
                color: _colors.secondary.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YanciTheme.bodySmall.copyWith(
                  color: _colors.palette?.secondary,
                ),
              ),
            ),
            for (final action in _RowAction.values)
              ListTile(
                leading: Icon(
                  action.icon(entry),
                  color: action.color(_colors, menu: true),
                ),
                title: Text(
                  action.label(entry),
                  style: YanciTheme.bodyText.copyWith(
                    color: action == _RowAction.delete
                        ? action.color(_colors, menu: true)
                        : _colors.primary,
                  ),
                ),
                onTap: () => Navigator.pop(ctx, action),
              ),
          ],
        ),
      ),
    );
    if (action != null) await _run(action, entry);
  }

  Future<void> _run(_RowAction action, HistoryDrawerEntry entry) =>
      switch (action) {
        _RowAction.rename => _rename(entry),
        _RowAction.star => _toggleStar(entry),
        _RowAction.delete => _delete(entry),
      };

  // ── 版面 ──

  _Section _sectionOf(HistoryDrawerEntry entry, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(
      entry.updatedAt.year,
      entry.updatedAt.month,
      entry.updatedAt.day,
    );
    if (!day.isBefore(today)) return _Section.today;
    if (today.difference(day).inDays < 7) return _Section.week;
    return _Section.earlier;
  }

  String _sectionLabel(_Section section) => switch (section) {
    _Section.starred => L.pick(en: 'Starred', zhTW: '星標', zhCN: '星标'),
    _Section.today => L.pick(en: 'Today', zhTW: '今天', zhCN: '今天'),
    _Section.week => L.pick(en: 'This week', zhTW: '這週', zhCN: '这周'),
    _Section.earlier => L.pick(en: 'Earlier', zhTW: '更早', zhCN: '更早'),
    _Section.others => L.pick(en: 'Others', zhTW: '其他', zhCN: '其他'),
  };

  /// 標題與列交錯的扁平清單：星標區（有才出現）＋其他；窗口多才按時間分段。
  List<Object> _flatten() {
    final now = DateTime.now();
    final starred = _entries.where((e) => e.starred).toList();
    final rest = _entries.where((e) => !e.starred).toList();
    final items = <Object>[];
    if (starred.isNotEmpty) {
      items
        ..add(_Section.starred)
        ..addAll(starred);
    }
    if (rest.length > _sectionThreshold) {
      _Section? last;
      for (final entry in rest) {
        final section = _sectionOf(entry, now);
        if (section != last) items.add(section);
        last = section;
        items.add(entry);
      }
    } else if (rest.isNotEmpty) {
      if (starred.isNotEmpty) items.add(_Section.others);
      items.addAll(rest);
    }
    return items;
  }

  /// 不放標題；篩選膠囊靠左、跟搜尋框左緣對齊，右邊是新窗口。
  Widget _buildHeader() {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          if (widget.headerLeadingBuilder != null)
            widget.headerLeadingBuilder!(() => unawaited(_reload())),
          const Spacer(),
          IconButton(
            tooltip: L.pick(en: 'New window', zhTW: '新窗口', zhCN: '新窗口'),
            onPressed: () => unawaited(_new()),
            icon: Icon(
              Icons.add_comment_outlined,
              size: 21,
              color: _colors.accent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color:
            _colors.palette?.primary.withValues(alpha: 0.08) ??
            (YanciTheme.isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.grey.withValues(alpha: 0.08)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: TextField(
        controller: _searchCtrl,
        cursorColor: _colors.palette?.primary,
        // 字跟放大鏡同一條中線：不靠上下 padding 硬推，交給垂直置中。
        textAlignVertical: TextAlignVertical.center,
        style: YanciTheme.bodySmall.copyWith(
          color: _colors.primary,
          height: 1.2,
        ),
        decoration: InputDecoration(
          hintText: L.pick(en: 'Search…', zhTW: '搜索……', zhCN: '搜索……'),
          hintStyle: YanciTheme.bodySmall.copyWith(
            color: _faded(0.45),
            height: 1.2,
          ),
          prefixIcon: Icon(Icons.search_rounded, size: 18, color: _faded(0.5)),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 38,
            minHeight: 38,
          ),
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
        ),
        onChanged: (_) => unawaited(_reload()),
      ),
    );
  }

  Widget _buildSectionLabel(_Section section) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(_rowTextInset, 14, _rowTextInset, 4),
      child: Text(
        _sectionLabel(section),
        style: YanciTheme.bodySmall.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: _faded(0.7),
        ),
      ),
    );
  }

  /// 一列三行：日常／RP＋標題（標題獨佔一行才看得全）、日期（＋在聊中）、最後一句。
  Widget _buildRow(HistoryDrawerEntry entry) {
    final isCurrent = entry.id == widget.currentId;
    final secondary = _faded(0.6);
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _rowTextInset,
        vertical: 10,
      ),
      child: Row(
        children: [
          if (entry.leading != null) ...[
            entry.leading!,
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (entry.badge != null) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: entry.badge!,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: YanciTheme.bodyText.copyWith(
                          fontSize: 14 * YanciTheme.fontScale,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _colors.primary,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      historyRelativeTime(entry.updatedAt),
                      style: YanciTheme.bodySmall.copyWith(
                        fontSize: 11 * YanciTheme.fontScale,
                        color: secondary,
                      ),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(width: 6),
                      Container(
                        key: const ValueKey('history-row-current-tag'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: _colors.accent.withValues(
                            alpha: YanciTheme.isDark ? 0.22 : 0.16,
                          ),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _colors.accent.withValues(
                              alpha: YanciTheme.isDark ? 0.45 : 0.34,
                            ),
                            width: 0.6,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5.5,
                              height: 5.5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _colors.accent,
                                boxShadow: [
                                  BoxShadow(
                                    color: _colors.accent.withValues(
                                      alpha: 0.55,
                                    ),
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              L.pick(en: 'Chatting', zhTW: '在聊中', zhCN: '在聊中'),
                              style: YanciTheme.bodySmall.copyWith(
                                fontSize: 10 * YanciTheme.fontScale,
                                fontWeight: FontWeight.w600,
                                color: _colors.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                if (entry.preview.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    entry.preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 12 * YanciTheme.fontScale,
                      color: _faded(0.62),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: _SwipeActionRow(
        key: ValueKey<String>('history-row-${entry.id}'),
        open: _openRowId == entry.id,
        onOpenChanged: (open) =>
            setState(() => _openRowId = open ? entry.id : null),
        onPassRightDrag: _onDragUpdate,
        onPassRightDragEnd: _onDragEnd,
        actions: [
          for (final action in _RowAction.values)
            _SwipeAction(
              icon: action.icon(entry),
              label: action.label(entry),
              color: action.color(_colors, menu: false),
              onTap: () => unawaited(_run(action, entry)),
            ),
        ],
        // 「在聊中」給予柔和的 Holt 主題色底框與細邊，一眼就能辨識最近聊的窗口。
        child: PressableScale(
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: Ink(
              decoration: isCurrent
                  ? BoxDecoration(
                      color: _colors.accent.withValues(
                        alpha: YanciTheme.isDark ? 0.14 : 0.09,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _colors.accent.withValues(
                          alpha: YanciTheme.isDark ? 0.36 : 0.26,
                        ),
                        width: 0.8,
                      ),
                    )
                  : null,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  if (_openRowId != null) {
                    setState(() => _openRowId = null);
                    return;
                  }
                  unawaited(_open(entry));
                },
                onLongPress: () => unawaited(_showActionSheet(entry)),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Holt 風格的左右漸隱細線，區隔相鄰的歷史窗口。
  Widget _buildHoltDivider() {
    final color = _colors.secondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _rowTextInset),
      child: Container(
        height: 0.8,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: <Color>[
              color.withValues(alpha: 0),
              color.withValues(alpha: YanciTheme.isDark ? 0.24 : 0.20),
              color.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }

  /// 抽屜永遠貼右邊、左緣固定，模糊區塊直接用這個位置算；
  /// 滑入途中去量位置會是錯的。
  Widget _buildBackground(Size size) {
    final preset = widget.preset;
    final surface = _colors.surface;
    if (preset == null || surface == null) {
      return ColoredBox(color: YanciTheme.surfacePanel);
    }
    return ColoredBox(
      color: surface,
      child: BakedCardRegionBlur(
        file: File(preset.chatPath),
        scale: preset.chatScale,
        offsetX: preset.chatOffsetX,
        offsetY: preset.chatOffsetY,
        blur: panelBackgroundBlur,
        viewportSize: size,
        regionOffset: Offset(historyDrawerLeftEdge(size.width), 0),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        overlayColor: surface.withValues(alpha: _tintAlpha),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    _panelWidth = historyDrawerPanelWidth(size.width);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final items = _flatten();
    const radius = BorderRadius.only(
      topLeft: Radius.circular(_panelRadius),
      bottomLeft: Radius.circular(_panelRadius),
    );

    final panel = Material(
      type: MaterialType.transparency,
      textStyle: _colors
          .on(YanciTheme.bodyText)
          .copyWith(decoration: TextDecoration.none),
      child: SafeArea(
        left: false,
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(_contentInset, 6, 6, 0),
              child: _buildHeader(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _contentInset,
                14,
                _contentInset,
                4,
              ),
              child: _buildSearch(),
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          widget.emptyText,
                          textAlign: TextAlign.center,
                          style: YanciTheme.bodySmall.copyWith(
                            color: _faded(0.6),
                          ),
                        ),
                      ),
                    )
                  : ScrollEdgeFade(
                      // 跟聊天頁上方一樣：捲上去的列在頂端淡出，不硬切。
                      controller: _listCtrl,
                      topExtent: 36,
                      blurSigma: 0,
                      child: ListView.builder(
                        controller: _listCtrl,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.fromLTRB(
                          _listInset,
                          0,
                          _listInset,
                          MediaQuery.paddingOf(context).bottom + keyboard + 12,
                        ),
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final item = items[i];
                          if (item is _Section) return _buildSectionLabel(item);
                          final entry = item as HistoryDrawerEntry;
                          final nextItem = i + 1 < items.length
                              ? items[i + 1]
                              : null;
                          final showDivider =
                              nextItem is HistoryDrawerEntry &&
                              entry.id != widget.currentId &&
                              nextItem.id != widget.currentId;
                          if (!showDivider) return _buildRow(entry);
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [_buildRow(entry), _buildHoltDivider()],
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );

    return Align(
      alignment: Alignment.centerRight,
      child: AnimatedBuilder(
        animation: _drag,
        builder: (context, child) => Transform.translate(
          offset: Offset(_panelWidth * _drag.value, 0),
          child: child,
        ),
        child: GestureDetector(
          // 標題列、搜尋框附近、空白處往右撥就關；列上的往右撥由列轉交過來。
          onHorizontalDragUpdate: (d) => _onDragUpdate(d.primaryDelta ?? 0),
          onHorizontalDragEnd: (d) => _onDragEnd(d.primaryVelocity ?? 0),
          child: SizedBox(
            width: _panelWidth,
            height: size.height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: YanciTheme.isDark ? 0.4 : 0.14,
                    ),
                    blurRadius: 28,
                    offset: const Offset(-4, 0),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildBackground(size),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border(
                          left: BorderSide(
                            color:
                                _colors.palette?.primary.withValues(
                                  alpha: 0.16,
                                ) ??
                                YanciTheme.glassBorder,
                            width: 0.6,
                          ),
                        ),
                      ),
                    ),
                    panel,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _RowAction {
  rename,
  star,
  delete;

  IconData icon(HistoryDrawerEntry entry) => switch (this) {
    _RowAction.rename => Icons.edit_outlined,
    _RowAction.star =>
      entry.starred ? Icons.star_rounded : Icons.star_border_rounded,
    _RowAction.delete => Icons.delete_outline_rounded,
  };

  String label(HistoryDrawerEntry entry) => switch (this) {
    _RowAction.rename => L.pick(en: 'Rename', zhTW: '改名', zhCN: '改名'),
    _RowAction.star =>
      entry.starred
          ? L.pick(en: 'Unstar', zhTW: '取消星標', zhCN: '取消星标')
          : L.pick(en: 'Star', zhTW: '星標', zhCN: '星标'),
    _RowAction.delete => L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
  };

  /// 滑出鍵用淡一點的色（底色再疊 16% 同色）；長按選單裡是實色圖示。
  Color color(AdaptiveSheetColors colors, {required bool menu}) =>
      switch (this) {
        _RowAction.rename =>
          menu ? colors.secondary : colors.secondary.withValues(alpha: 0.55),
        _RowAction.star => colors.accent.withValues(alpha: menu ? 1.0 : 0.85),
        _RowAction.delete => colors.danger.withValues(alpha: menu ? 1 : 0.85),
      };
}

class _SwipeAction {
  const _SwipeAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

/// 往左滑露出操作鍵；同一時間只開一列（由抽屜記住哪列開著）。
/// 收合時往右撥不是給這一列的，轉交給抽屜去關抽屜。
class _SwipeActionRow extends StatefulWidget {
  const _SwipeActionRow({
    super.key,
    required this.open,
    required this.onOpenChanged,
    required this.onPassRightDrag,
    required this.onPassRightDragEnd,
    required this.actions,
    required this.child,
  });

  final bool open;
  final ValueChanged<bool> onOpenChanged;
  final ValueChanged<double> onPassRightDrag;
  final ValueChanged<double> onPassRightDragEnd;
  final List<_SwipeAction> actions;
  final Widget child;

  @override
  State<_SwipeActionRow> createState() => _SwipeActionRowState();
}

class _SwipeActionRowState extends State<_SwipeActionRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: widget.open ? 1 : 0,
  );

  /// 這一次拖動是不是轉交給抽屜的（開始時收合、又往右）。
  bool? _passing;

  double get _actionsWidth => _actionWidth * widget.actions.length;

  @override
  void didUpdateWidget(covariant _SwipeActionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open && _passing == null) {
      _ctrl.animateTo(widget.open ? 1 : 0, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onUpdate(DragUpdateDetails d) {
    final dx = d.primaryDelta ?? 0;
    _passing ??= _ctrl.value == 0 && dx > 0;
    if (_passing!) {
      widget.onPassRightDrag(dx);
      return;
    }
    _ctrl.value = (_ctrl.value - dx / _actionsWidth).clamp(0.0, 1.0);
  }

  void _onEnd(DragEndDetails d) {
    final passing = _passing ?? false;
    _passing = null;
    final v = d.primaryVelocity ?? 0;
    if (passing) {
      widget.onPassRightDragEnd(v);
      return;
    }
    final open = v < -300 || (v <= 300 && _ctrl.value > 0.5);
    _ctrl.animateTo(open ? 1 : 0, curve: Curves.easeOutCubic);
    if (open != widget.open) {
      if (open) HapticFeedback.selectionClick();
      widget.onOpenChanged(open);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      onHorizontalDragCancel: () => _passing = null,
      child: AnimatedBuilder(
        animation: _ctrl,
        child: widget.child,
        builder: (context, child) {
          final reveal = _actionsWidth * _ctrl.value;
          return Stack(
            children: [
              if (reveal > 0)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: reveal,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.centerRight,
                          minWidth: _actionsWidth,
                          maxWidth: _actionsWidth,
                          child: Row(
                            children: [
                              for (final action in widget.actions)
                                _buildAction(action),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.translate(offset: Offset(-reveal, 0), child: child),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAction(_SwipeAction action) {
    return Semantics(
      button: true,
      label: action.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.lightImpact();
          action.onTap();
        },
        child: SizedBox(
          width: _actionWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: action.color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(action.icon, size: 18, color: action.color),
                  const SizedBox(height: 2),
                  Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 10.5,
                      color: action.color,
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
}
