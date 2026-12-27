import 'package:flutter/material.dart';

import '../memory/database.dart';
import '../models/memory.dart';
import '../services/background_foreground_service.dart';
import '../services/locale_strings.dart';
import '../services/memory_trigger_policy.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'gradient_background.dart';
import 'themed_notice.dart';
import 'thinking_detail_sheet.dart';
import '../theme/holt_page_transitions.dart';

/// 從氣泡 Memory 分支點開一條已寫入的記憶：看全文、改寫、刪除。
/// 讀寫都直接落在記憶庫，刪除走積灰小盒子（可恢復）。
/// [backdrop] 跟外層 Memory 面板用同一份，兩層底色才會一致；null 照主題。
Future<void> showSavedMemorySheet(
  BuildContext context,
  int memoryId, {
  ThinkingSheetBackdrop? backdrop,
}) {
  return showModalBottomSheet<void>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _SavedMemorySheet(memoryId: memoryId, backdrop: backdrop),
  );
}

class _SavedMemorySheet extends StatefulWidget {
  const _SavedMemorySheet({required this.memoryId, this.backdrop});

  final int memoryId;
  final ThinkingSheetBackdrop? backdrop;

  @override
  State<_SavedMemorySheet> createState() => _SavedMemorySheetState();
}

class _SavedMemorySheetState extends State<_SavedMemorySheet> {
  final _controller = TextEditingController();
  final _triggersController = TextEditingController();
  Memory? _memory;
  bool _loading = true;
  bool _busy = false;

  late final ChatAdaptiveColors? _background = switch (widget.backdrop) {
    null => null,
    final backdrop => (
      surface: backdrop.tint,
      text: BackgroundForegroundService.forColor(
        backdrop.tint.withValues(alpha: 1),
      ).primary,
    ),
  };
  late final AdaptiveSheetColors _colors = AdaptiveSheetColors(_background);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    _triggersController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final memory = await DatabaseHelper.getActiveMemory(widget.memoryId);
    if (!mounted) return;
    setState(() {
      _memory = memory;
      _controller.text = memory?.content ?? '';
      _triggersController.text = memory?.triggers ?? '';
      _loading = false;
    });
  }

  Future<void> _finish(Future<bool> Function() action, String doneText) async {
    setState(() => _busy = true);
    final ok = await action();
    if (!mounted) return;
    // 先掛提示再關面板：提示要用還沒卸載的 context 找根 Overlay。
    showThemedPillNotice(
      context,
      ok
          ? doneText
          : L.pick(
              en: 'This memory is no longer in the library',
              zhTW: '這條記憶已不在記憶庫',
              zhCN: '这条记忆已不在记忆库',
            ),
      tone: ok ? ThemedNoticeTone.neutral : ThemedNoticeTone.error,
      colors: _background,
    );
    Navigator.of(context).pop();
  }

  void _save() {
    final content = _controller.text.trim();
    if (content.isEmpty) return;
    final rawTriggers = _triggersController.text.trim();
    final triggers = MemoryTriggerPolicy.normalize(
      rawTriggers,
      content: content,
    );
    if (rawTriggers.isNotEmpty && triggers.isEmpty) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Use a more specific trigger (at least 2 CJK characters or 3 letters)',
          zhTW: '請使用更具體的觸發詞（中文至少 2 字，英文至少 3 字）',
          zhCN: '请使用更具体的触发词（中文至少 2 字，英文至少 3 字）',
        ),
        tone: ThemedNoticeTone.error,
        colors: _background,
      );
      return;
    }
    _triggersController.text = triggers;
    _finish(
      () => DatabaseHelper.updateMemoryContentAndTriggers(
        widget.memoryId,
        content: content,
        triggers: triggers,
      ),
      L.pick(
        en: 'Memory and triggers updated',
        zhTW: '記憶與觸發詞已更新',
        zhCN: '记忆与触发词已更新',
      ),
    );
  }

  void _delete() {
    final memory = _memory;
    if (memory == null) return;
    _finish(
      () => DatabaseHelper.deleteMemory(
        widget.memoryId,
        characterId: memory.characterId,
      ),
      L.pick(en: 'Moved to the dusty box', zhTW: '已移到積灰小盒子', zhCN: '已移到积灰小盒子'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final memory = _memory;
    final colors = _colors;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final hint = TextStyle(fontSize: 12, color: colors.secondary);
    return AdaptiveSheetFrame(
      colors: colors,
      preset: widget.backdrop?.preset,
      // 沒有自訂背景：原本的浮動卡片，鍵盤升起時整張跟著上移。
      themed: (child) => Container(
        margin: EdgeInsets.fromLTRB(12, 12, 12, 12 + keyboard),
        decoration: BoxDecoration(
          color: YanciTheme.overlaySurface,
          borderRadius: BorderRadius.circular(YanciTheme.radiusInput),
          border: Border.all(color: YanciTheme.glassBorder, width: 0.5),
        ),
        child: SafeArea(top: false, child: child),
      ),
      child: SingleChildScrollView(
        // 有自訂背景時底要一直貼齊螢幕底，圖才對得上，所以只推內容。
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + (widget.backdrop == null ? 0 : keyboard),
        ),
        child: _loading
            ? const SizedBox(
                height: 72,
                child: Center(child: CircularProgressIndicator()),
              )
            : memory == null
            ? Text(
                L.pick(
                  en: 'This memory is no longer in the library.',
                  zhTW: '這條記憶已不在記憶庫（可能已刪除或合併）。',
                  zhCN: '这条记忆已不在记忆库（可能已删除或合并）。',
                ),
                style: TextStyle(fontSize: 14, color: colors.secondary),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '[${memory.category}]'
                    '${memory.triggers.isEmpty ? '' : '  @${memory.triggers}'}',
                    style: hint,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('saved-memory-content-field'),
                    controller: _controller,
                    minLines: 2,
                    maxLines: 8,
                    enabled: !_busy,
                    cursorColor: colors.accent,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: colors.primary,
                    ),
                    decoration: colors.field(),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const ValueKey('saved-memory-triggers-field'),
                    controller: _triggersController,
                    enabled: !_busy,
                    cursorColor: colors.accent,
                    style: TextStyle(fontSize: 14, color: colors.primary),
                    decoration: colors
                        .field(
                          labelText: L.pick(
                            en: 'Triggers (comma separated)',
                            zhTW: '觸發詞（以逗號分隔）',
                            zhCN: '触发词（以逗号分隔）',
                          ),
                        )
                        .copyWith(
                          helperText: L.pick(
                            en: 'Short triggers are expanded from the memory text when possible.',
                            zhTW: '過短詞會依記憶正文補全；無法補全時不會保存。',
                            zhCN: '过短词会依记忆正文补全；无法补全时不会保存。',
                          ),
                          helperMaxLines: 2,
                          helperStyle: hint,
                        ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _action(
                        L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                        colors.danger,
                        _delete,
                      ),
                      const Spacer(),
                      _action(
                        L.pick(en: 'Save', zhTW: '保存', zhCN: '保存'),
                        colors.accent,
                        _save,
                        strong: true,
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _action(
    String label,
    Color color,
    VoidCallback onTap, {
    bool strong = false,
  }) => SheetPill(
    color: color,
    strong: strong,
    onTap: _busy ? null : onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      child: Text(label, style: TextStyle(fontSize: 14, color: color)),
    ),
  );
}
