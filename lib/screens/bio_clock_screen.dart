import 'dart:async';

import 'package:flutter/material.dart';

import '../services/bio_clock_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../widgets/gradient_background.dart';
import '../widgets/holt_switch.dart';
import '../theme/holt_page_transitions.dart';

class BioClockScreen extends StatefulWidget {
  const BioClockScreen({super.key, required this.characterId});

  final String characterId;

  @override
  State<BioClockScreen> createState() => _BioClockScreenState();
}

class _BioClockScreenState extends State<BioClockScreen> {
  List<ClockHabit> _habits = const <ClockHabit>[];
  int? _manualSleepMinutes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final habits = await BioClockService.listHabits(widget.characterId);
    final manualSleep = await BioClockService.manualSleepMinutes(
      widget.characterId,
    );
    if (!mounted) return;
    setState(() {
      _habits = habits;
      _manualSleepMinutes = manualSleep;
      _loading = false;
    });
  }

  String _time(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  String _dateTime(DateTime? value) {
    if (value == null) return L.pick(en: 'Not yet', zhTW: '尚未', zhCN: '尚未');
    return '${value.month}/${value.day} '
        '${value.hour.toString().padLeft(2, '0')}:'
        '${value.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _setSleepEnabled(bool enabled) async {
    if (!enabled) {
      await BioClockService.setManualSleepTime(widget.characterId);
      await _reload();
      return;
    }
    await _pickSleepTime();
  }

  Future<void> _pickSleepTime() async {
    final current = _manualSleepMinutes ?? 23 * 60;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      helpText: L.pick(
        en: 'Explicit sleep schedule',
        zhTW: '明確設定睡眠時間',
        zhCN: '明确设置睡眠时间',
      ),
    );
    if (picked == null) return;
    await BioClockService.setManualSleepTime(
      widget.characterId,
      hour: picked.hour,
      minute: picked.minute,
    );
    await _reload();
  }

  Future<void> _editHabit([ClockHabit? habit]) async {
    final initial = habit == null
        ? const TimeOfDay(hour: 12, minute: 0)
        : TimeOfDay(hour: habit.hour, minute: habit.minute);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: L.pick(en: 'Routine time', zhTW: '作息時間', zhCN: '作息时间'),
    );
    if (picked == null || !mounted) return;

    final contentController = TextEditingController(text: habit?.content ?? '');
    final keywordController = TextEditingController(
      text: habit?.keywords.join('，') ?? '',
    );
    final submitted = await showHoltDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          habit == null
              ? L.pick(en: 'Add routine', zhTW: '新增作息', zhCN: '新增作息')
              : L.pick(en: 'Edit routine', zhTW: '編輯作息', zhCN: '编辑作息'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: contentController,
              autofocus: true,
              decoration: InputDecoration(
                labelText: L.pick(en: 'Routine', zhTW: '活動內容', zhCN: '活动内容'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keywordController,
              decoration: InputDecoration(
                labelText: L.pick(
                  en: 'Keywords (comma separated)',
                  zhTW: '關鍵詞（逗號分隔）',
                  zhCN: '关键词（逗号分隔）',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
          ),
        ],
      ),
    );
    final content = contentController.text.trim();
    final keywords = keywordController.text
        .split(RegExp(r'[,，]'))
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList();
    contentController.dispose();
    keywordController.dispose();
    if (submitted != true || content.isEmpty) return;
    if (keywords.isEmpty) keywords.add(content);

    if (habit == null) {
      await BioClockService.addHabit(
        widget.characterId,
        hour: picked.hour,
        minute: picked.minute,
        content: content,
        keywords: keywords,
        source: 'manual',
      );
    } else {
      await BioClockService.updateHabit(
        widget.characterId,
        habit.id,
        hour: picked.hour,
        minute: picked.minute,
        content: content,
        keywords: keywords,
      );
    }
    await _reload();
  }

  Future<void> _deleteHabit(ClockHabit habit) async {
    final confirmed = await showHoltDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          L.pick(en: 'Delete routine?', zhTW: '刪除這條作息？', zhCN: '删除这条作息？'),
        ),
        content: Text(habit.content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await BioClockService.deleteHabit(widget.characterId, habit.id);
    await _reload();
  }

  Widget _card({required Widget child}) => Container(
    decoration: BoxDecoration(
      color: YanciTheme.glassInputBg,
      borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
      border: Border.all(color: YanciTheme.glassBorder, width: 0.5),
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          L.pick(en: 'Daily rhythm', zhTW: '生活節律', zhCN: '生活节律'),
          style: YanciTheme.bodyText.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: GradientBackground(
        child: SafeArea(
          child: _loading
              ? Center(
                  child: CircularProgressIndicator(color: YanciTheme.accent),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                  children: [
                    _card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              L.pick(
                                en: 'Their own routine',
                                zhTW: 'TA 自己的作息',
                                zhCN: 'TA 自己的作息',
                              ),
                              style: YanciTheme.bodyText.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              L.pick(
                                en: 'As you chat, they note the things they regularly do. You can add some for them too. Within two hours of that time, it may come to mind while you talk.',
                                zhTW:
                                    '聊天時，TA 會把自己固定會做的事記下來，你也可以幫 TA 加。聊天時間在那前後兩小時內，TA 可能會想起這件事。',
                                zhCN:
                                    '聊天时，TA 会把自己固定会做的事记下来，你也可以帮 TA 加。聊天时间在那前后两小时内，TA 可能会想起这件事。',
                              ),
                              style: YanciTheme.bodySmall.copyWith(
                                height: 1.55,
                                color: YanciTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _card(
                      child: Column(
                        children: [
                          HoltSwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            title: Text(
                              L.pick(
                                en: 'Explicit sleep schedule',
                                zhTW: '明確睡眠時間',
                                zhCN: '明确睡眠时间',
                              ),
                              style: YanciTheme.bodyText.copyWith(fontSize: 14),
                            ),
                            subtitle: Text(
                              _manualSleepMinutes == null
                                  ? L.pick(
                                      en: 'Off. No sleep or health state will be inferred.',
                                      zhTW: '未設定；不會推測睡眠或健康狀態。',
                                      zhCN: '未设置；不会推测睡眠或健康状态。',
                                    )
                                  : L.pick(
                                      en: '${_time(_manualSleepMinutes!)} · used instead of sleep routines they noted',
                                      zhTW:
                                          '${_time(_manualSleepMinutes!)} · 以這個為準，不看 TA 自己記的睡眠作息',
                                      zhCN:
                                          '${_time(_manualSleepMinutes!)} · 以这个为准，不看 TA 自己记的睡眠作息',
                                    ),
                              style: YanciTheme.bodySmall.copyWith(
                                color: YanciTheme.textSecondary,
                              ),
                            ),
                            value: _manualSleepMinutes != null,
                            onChanged: _setSleepEnabled,
                          ),
                          if (_manualSleepMinutes != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: TextButton.icon(
                                  onPressed: _pickSleepTime,
                                  icon: const Icon(
                                    Icons.schedule_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    L.pick(
                                      en: 'Change time',
                                      zhTW: '修改時間',
                                      zhCN: '修改时间',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            L.pick(
                              en: 'Routines (${_habits.length}/${BioClockService.kMaxHabits})',
                              zhTW:
                                  '已記錄作息（${_habits.length}/${BioClockService.kMaxHabits}）',
                              zhCN:
                                  '已记录作息（${_habits.length}/${BioClockService.kMaxHabits}）',
                            ),
                            style: YanciTheme.bodyText.copyWith(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: L.pick(en: 'Add', zhTW: '新增', zhCN: '新增'),
                          onPressed:
                              _habits.length >= BioClockService.kMaxHabits
                              ? null
                              : _editHabit,
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_habits.isEmpty)
                      _card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            L.pick(
                              en: 'No routines yet. They will note their own as you chat, or tap + to add some.',
                              zhTW: '還沒有作息。聊天時 TA 會慢慢記下自己的，你也可以按＋先加。',
                              zhCN: '还没有作息。聊天时 TA 会慢慢记下自己的，你也可以按＋先加。',
                            ),
                            style: YanciTheme.bodySmall.copyWith(
                              color: YanciTheme.textSecondary,
                            ),
                          ),
                        ),
                      )
                    else
                      ..._habits.map(
                        (habit) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.fromLTRB(
                                16,
                                4,
                                8,
                                4,
                              ),
                              leading: SizedBox(
                                width: 48,
                                child: Text(
                                  _time(habit.totalMinutes),
                                  style: YanciTheme.bodyText.copyWith(
                                    color: habit.paused
                                        ? YanciTheme.textSecondary
                                        : YanciTheme.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              title: Text(
                                habit.content,
                                style: YanciTheme.bodyText.copyWith(
                                  fontSize: 14,
                                  color: habit.paused
                                      ? YanciTheme.textSecondary
                                      : YanciTheme.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '${habit.source == 'manual' ? L.pick(en: 'Added by you', zhTW: '你加的', zhCN: '你加的') : L.pick(en: 'Noted by them', zhTW: 'TA 記的', zhCN: 'TA 记的')} · '
                                '${habit.keywords.join('、')} · '
                                '${L.pick(en: 'last came to mind', zhTW: '上次想起', zhCN: '上次想起')} ${_dateTime(habit.lastTriggeredAt)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: YanciTheme.bodySmall.copyWith(
                                  color: YanciTheme.textSecondary,
                                ),
                              ),
                              trailing: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  HoltSwitch(
                                    value: !habit.paused,
                                    activeThumbColor: YanciTheme.accent,
                                    onChanged: (enabled) async {
                                      await BioClockService.setHabitPaused(
                                        widget.characterId,
                                        habit.id,
                                        !enabled,
                                      );
                                      await _reload();
                                    },
                                  ),
                                  PopupMenuButton<String>(
                                    onSelected: (value) {
                                      if (value == 'edit') {
                                        unawaited(_editHabit(habit));
                                      } else if (value == 'delete') {
                                        unawaited(_deleteHabit(habit));
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text(
                                          L.pick(
                                            en: 'Edit',
                                            zhTW: '編輯',
                                            zhCN: '编辑',
                                          ),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text(
                                          L.pick(
                                            en: 'Delete',
                                            zhTW: '刪除',
                                            zhCN: '删除',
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
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
