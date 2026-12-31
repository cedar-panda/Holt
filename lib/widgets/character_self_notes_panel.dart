import 'dart:async';

import 'package:flutter/material.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/character_self_note.dart';
import '../services/locale_strings.dart';
import '../services/settings/memory_settings.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'page_ink.dart';
import 'themed_notice.dart';
import '../utils/latest_request_gate.dart';
import 'paper_grain.dart';
import 'holt_switch.dart';
import '../theme/holt_page_transitions.dart';

/// A quiet window into the character's self notes.
/// The authoritative text remains on the character row. Deletion only updates
/// that local row; conversation-level static snapshots remain untouched.
class CharacterSelfNotesPanel extends StatefulWidget {
  final String characterId;
  final bool embedded;
  final bool initiallyCollapsed;

  /// 角色頁底下鋪著的自訂背景，點開的清單沿用；null＝主題。
  final BackgroundPreset? background;

  const CharacterSelfNotesPanel({
    super.key,
    required this.characterId,
    this.embedded = false,
    this.initiallyCollapsed = false,
    this.background,
  });

  @override
  State<CharacterSelfNotesPanel> createState() =>
      _CharacterSelfNotesPanelState();
}

class _CharacterSelfNotesPanelState extends State<CharacterSelfNotesPanel> {
  PageInkColors get ink => PageInk.of(context);

  final LatestRequestGate _loadGate = LatestRequestGate();
  final ValueNotifier<int> _sheetRevision = ValueNotifier(0);
  List<String> _notes = const [];
  List<CharacterSelfNote> _records = const [];
  bool _loading = true;
  bool _longTermEnabled = false;
  int _injectionLimit = 12;
  late bool _collapsed;

  /// 清單與它後面彈的每一層共用；打開清單時算好。
  AdaptiveSheetColors _sheetColors = AdaptiveSheetColors(null);
  BackgroundPreset? _sheetPreset;

  @override
  void initState() {
    super.initState();
    _collapsed = widget.initiallyCollapsed;
    DatabaseHelper.selfNoteChanges.addListener(_onSelfNoteChanged);
    _load();
  }

  void _onSelfNoteChanged() {
    if (DatabaseHelper.selfNoteChanges.value?.characterId ==
        widget.characterId) {
      unawaited(_load(showLoading: false));
    }
  }

  @override
  void didUpdateWidget(covariant CharacterSelfNotesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) _load();
  }

  @override
  void dispose() {
    DatabaseHelper.selfNoteChanges.removeListener(_onSelfNoteChanged);
    _loadGate.invalidate();
    _sheetRevision.dispose();
    super.dispose();
  }

  Future<void> _load({bool showLoading = true}) async {
    final generation = _loadGate.begin();
    final characterId = widget.characterId;
    if (mounted && showLoading) setState(() => _loading = true);
    final results = await Future.wait<Object>(<Future<Object>>[
      DatabaseHelper.getSelfNoteRecords(characterId),
      MemorySettings.getSelfNotesLongTermEnabled(),
      MemorySettings.getSelfNotesInjectionLimit(),
    ]);
    if (!mounted ||
        characterId != widget.characterId ||
        !_loadGate.isCurrent(generation)) {
      return;
    }
    setState(() {
      _records = results[0] as List<CharacterSelfNote>;
      _notes = _records.map((item) => item.content).toList(growable: false);
      _longTermEnabled = results[1] as bool;
      _injectionLimit = results[2] as int;
      _loading = false;
    });
    _sheetRevision.value++;
  }

  String get _title =>
      L.pick(en: 'Secretly remembering you', zhTW: '偷偷記住你', zhCN: '偷偷记住你');

  Future<void> _deleteNoteAt(int index, BuildContext sheetContext) async {
    if (index < 0 || index >= _notes.length) return;
    final note = _notes[index];
    final confirmed = await showAdaptiveConfirm(
      context: sheetContext,
      colors: _sheetColors,
      preset: _sheetPreset,
      title: L.pick(
        en: 'Delete this self-note?',
        zhTW: '刪除這條自我註記？',
        zhCN: '删除这条自我注记？',
      ),
      message: L.pick(
        en: 'This cannot be undone. It will stop being injected into new prompts; the current static cache will not be changed.',
        zhTW: '刪除後不可復原。它會從之後的新注入內容中移除，但不會改寫目前的靜態 cache。',
        zhCN: '删除后不可恢复。它会从之后的新注入内容中移除，但不会改写当前的静态 cache。',
      ),
      confirmLabel: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final deleted = await DatabaseHelper.deleteSelfNote(
      widget.characterId,
      note,
    );
    if (!mounted || !deleted) return;
    await _load();
    if (_notes.isEmpty && sheetContext.mounted) {
      Navigator.of(sheetContext).pop();
    }
  }

  Future<void> _toggleLock(int index, BuildContext sheetContext) async {
    if (index < 0 || index >= _records.length) return;
    final note = _records[index];
    final updated = await DatabaseHelper.setSelfNoteLocked(
      note.id,
      !note.locked,
    );
    if (!mounted || !sheetContext.mounted) return;
    if (!updated) {
      showThemedPillNotice(
        sheetContext,
        L.pick(
          en: 'Up to 10 self-notes can be locked.',
          zhTW: '最多可鎖定 10 條自我註記。',
          zhCN: '最多可锁定 10 条自我注记。',
        ),
      );
      return;
    }
    setState(() {
      _records = [
        for (final record in _records)
          if (record.id == note.id)
            record.copyWith(locked: !note.locked)
          else
            record,
      ];
    });
    _sheetRevision.value++;
  }

  Future<void> _showSource(
    CharacterSelfNote note,
    BuildContext sheetContext,
  ) async {
    final messages = <String>[];
    for (final id in note.sourceMessageIds) {
      final message = await DatabaseHelper.getMessageById(id);
      if (message == null || message.text.trim().isEmpty) continue;
      messages.add(
        '${message.isUser ? 'User' : 'Char'} · ${message.createdAt.toLocal()}\n${message.text.trim()}',
      );
    }
    if (!sheetContext.mounted) return;
    await showHoltDialog<void>(
      context: sheetContext,
      builder: (context) => AdaptiveDialog(
        colors: _sheetColors,
        preset: _sheetPreset,
        title: L.pick(en: 'Source conversation', zhTW: '來源對話', zhCN: '来源对话'),
        content: Text(
          <String>[
            if (note.modelId.isNotEmpty)
              '${note.provider.isEmpty ? '' : '${note.provider} · '}${note.modelId}',
            if (messages.isNotEmpty) ...messages,
            if (messages.isEmpty)
              L.pick(
                en: 'The original message is unavailable for this legacy note.',
                zhTW: '這是舊版註記，沒有可追溯的原始消息。',
                zhCN: '这是旧版注记，没有可追溯的原始消息。',
              ),
          ].join('\n\n'),
          style: _sheetColors.on(YanciTheme.bodyText).copyWith(height: 1.55),
        ),
        actions: [
          AdaptiveDialogAction(
            color: _sheetColors.primary,
            label: L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭'),
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Color get _notePaperColor => Color.alphaBlend(
    YanciTheme.accentLight.withValues(alpha: YanciTheme.isDark ? 0.10 : 0.07),
    YanciTheme.surfacePanel,
  );

  Color get _notePaperBorder =>
      (YanciTheme.isDark ? YanciTheme.accentLight : YanciTheme.accent)
          .withValues(alpha: YanciTheme.isDark ? 0.28 : 0.20);

  Widget _buildTitleRow(bool hasNotes, {bool showChevron = false}) {
    return Row(
      children: [
        Text(
          _title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: ink.faint(ink.primary, 0.7),
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        const Spacer(),
        if (hasNotes)
          Text(
            '${_notes.length}',
            style: TextStyle(
              fontSize: 10,
              color: ink.faint(ink.secondary, 0.38),
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
        if (showChevron) ...[
          const SizedBox(width: 5),
          AnimatedRotation(
            turns: _collapsed ? 0 : .5,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: ink.faint(ink.accent, .55),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _showAll() async {
    final backdrop = await homeSheetBackdrop(widget.background);
    if (!mounted) return;
    final colors = _sheetColors = backdrop?.colors ?? AdaptiveSheetColors(null);
    _sheetPreset = backdrop?.preset;
    await showAdaptiveSheet<void>(
      context: context,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _sheetRevision,
        builder: (context, _, child) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.52,
          minChildSize: 0.32,
          maxChildSize: 0.82,
          builder: (context, controller) => AdaptiveSheetFrame(
            colors: colors,
            preset: _sheetPreset,
            themed: (child) => Material(
              color: YanciTheme.surfacePanel,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(22),
              ),
              child: PaperGrain(
                isDark: YanciTheme.isDark,
                child: SafeArea(top: false, child: child),
              ),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 3,
                  decoration: BoxDecoration(
                    color: colors.secondary.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _title,
                          style: colors.on(YanciTheme.headingMedium),
                        ),
                      ),
                      IconButton(
                        tooltip: L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭'),
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(
                          Icons.close_rounded,
                          color: colors.palette?.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              L.pick(
                                en: 'Keep long-term history',
                                zhTW: '長期保存自我註記',
                                zhCN: '长期保存自我注记',
                              ),
                              style: YanciTheme.bodySmall.copyWith(
                                color: colors.palette?.secondary,
                              ),
                            ),
                          ),
                          HoltSwitch(
                            value: _longTermEnabled,
                            onChanged: (value) async {
                              await MemorySettings.saveSelfNotesLongTermEnabled(
                                value,
                              );
                              if (!mounted) return;
                              setState(() => _longTermEnabled = value);
                              _sheetRevision.value++;
                            },
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              L.pick(
                                en: 'Static injection count',
                                zhTW: '靜態注入條數',
                                zhCN: '静态注入条数',
                              ),
                              style: YanciTheme.bodySmall.copyWith(
                                color: colors.palette?.secondary,
                              ),
                            ),
                          ),
                          DropdownButton<int>(
                            value: _injectionLimit,
                            underline: const SizedBox(),
                            borderRadius: BorderRadius.circular(16),
                            dropdownColor: colors.surface,
                            iconEnabledColor: colors.palette?.secondary,
                            style: colors.on(YanciTheme.bodyText),
                            items: List<DropdownMenuItem<int>>.generate(
                              12,
                              (index) => DropdownMenuItem<int>(
                                value: index + 1,
                                child: Text('${index + 1}'),
                              ),
                            ),
                            onChanged: (value) async {
                              if (value == null) return;
                              await MemorySettings.saveSelfNotesInjectionLimit(
                                value,
                              );
                              if (!mounted) return;
                              setState(() => _injectionLimit = value);
                              _sheetRevision.value++;
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    controller: controller,
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
                    itemCount: _notes.length,
                    separatorBuilder: (_, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(
                        height: 1,
                        child: CustomPaint(
                          painter: _HandRuledNotePainter(
                            color: colors.accent.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                    ),
                    itemBuilder: (context, index) => Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            '　　${_notes[index]}',
                            style: YanciTheme.bodyText.copyWith(
                              height: 1.65,
                              color:
                                  colors.palette?.primary ??
                                  YanciTheme.characterResourceLabel,
                            ),
                          ),
                        ),
                        if (_records[index].sourceMessageIds.isNotEmpty ||
                            _records[index].modelId.isNotEmpty)
                          IconButton(
                            tooltip: L.pick(
                              en: 'View source',
                              zhTW: '查看來源',
                              zhCN: '查看来源',
                            ),
                            onPressed: () =>
                                _showSource(_records[index], context),
                            icon: const Icon(Icons.history_rounded),
                            iconSize: 18,
                            color: colors.secondary.withValues(alpha: 0.48),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 44,
                            ),
                          ),
                        IconButton(
                          key: ValueKey(
                            'character-self-note-lock-${_records[index].id}',
                          ),
                          tooltip: _records[index].locked
                              ? L.pick(
                                  en: 'Unlock self-note',
                                  zhTW: '取消鎖定',
                                  zhCN: '取消锁定',
                                )
                              : L.pick(
                                  en: 'Lock self-note',
                                  zhTW: '鎖定註記',
                                  zhCN: '锁定注记',
                                ),
                          onPressed: () => _toggleLock(index, context),
                          icon: Icon(
                            _records[index].locked
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                          ),
                          iconSize: 17,
                          color: _records[index].locked
                              ? colors.accent
                              : colors.secondary.withValues(alpha: 0.42),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 44,
                          ),
                        ),
                        IconButton(
                          tooltip: L.pick(
                            en: 'Delete self-note',
                            zhTW: '刪除自我註記',
                            zhCN: '删除自我注记',
                          ),
                          onPressed: () => _deleteNoteAt(index, context),
                          icon: const Icon(Icons.delete_outline_rounded),
                          iconSize: 18,
                          color: colors.secondary.withValues(alpha: 0.48),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasNotes = _notes.isNotEmpty;
    final preview = hasNotes
        ? _notes.last
        : L.pick(
            en: 'Nothing has been quietly noted yet',
            zhTW: '還沒有偷偷記下的事',
            zhCN: '还没有偷偷记下的事',
          );
    return Padding(
      padding: widget.embedded
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Semantics(
        container: true,
        button: true,
        label: '$_title，$preview',
        child: GestureDetector(
          key: const ValueKey('character-self-notes-panel'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.initiallyCollapsed
              ? () => setState(() => _collapsed = !_collapsed)
              : _showAll,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!widget.embedded)
                  _buildTitleRow(
                    hasNotes,
                    showChevron: widget.initiallyCollapsed,
                  ),
                if (!widget.embedded) const SizedBox(height: 4),
                if (widget.embedded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 5, 0, 2),
                    child: _buildTitleRow(
                      hasNotes,
                      showChevron: widget.initiallyCollapsed,
                    ),
                  ),
                if (!_collapsed)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _showAll,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: widget.embedded ? 58 : 36,
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.embedded
                              ? Colors.transparent
                              : _notePaperColor,
                          border: widget.embedded
                              ? null
                              : Border.all(color: _notePaperBorder, width: 0.6),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CustomPaint(
                              painter: _HandRuledNotePainter(
                                color: ink.accent.withValues(
                                  alpha: YanciTheme.isDark ? 0.14 : 0.10,
                                ),
                                lineCount: 2,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(0, 2, 4, 3),
                                child: _loading
                                    ? Align(
                                        alignment: Alignment.topLeft,
                                        child: Text(
                                          '　　……',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            height: 1.55,
                                            color: ink.faint(ink.label, 0.72),
                                            fontFamily: YanciTheme.fontFamily,
                                          ),
                                        ),
                                      )
                                    : Align(
                                        alignment: Alignment.topLeft,
                                        child: Text(
                                          '　　$preview',
                                          key: const ValueKey(
                                            'character-self-notes-preview',
                                          ),
                                          maxLines: 4,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            height: 1.55,
                                            color: ink.label.withValues(
                                              alpha: hasNotes ? 1.0 : 0.58,
                                            ),
                                            fontFamily: YanciTheme.fontFamily,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _HandRuledNotePainter extends CustomPainter {
  final Color color;
  final int lineCount;

  const _HandRuledNotePainter({required this.color, this.lineCount = 1});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.75
      ..strokeCap = StrokeCap.round;
    final spacing = size.height / lineCount;
    for (var line = 0; line < lineCount; line++) {
      final baseline = lineCount == 1
          ? size.height / 2
          : spacing * (line + 1) - 2;
      var x = 0.0;
      var dash = 0;
      while (x < size.width) {
        final length = switch (dash % 3) {
          0 => 8.0,
          1 => 11.0,
          _ => 6.0,
        };
        final wobble = switch (dash % 4) {
          0 => -0.25,
          1 => 0.15,
          2 => 0.3,
          _ => -0.1,
        };
        final end = (x + length).clamp(0.0, size.width);
        canvas.drawLine(
          Offset(x, baseline + wobble),
          Offset(end, baseline - wobble),
          paint,
        );
        x = end + 4.5;
        dash++;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HandRuledNotePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.lineCount != lineCount;
}
