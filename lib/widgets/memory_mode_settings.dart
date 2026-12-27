import 'dart:async';

import 'package:flutter/material.dart';

import '../memory/database.dart';
import '../models/context_mode.dart';
import '../services/locale_strings.dart';
import '../services/settings/context_mode_settings.dart';
import '../services/settings_manager.dart';
import '../services/static_token_estimator.dart';
import '../theme/app_theme.dart';
import 'character_quick_picker.dart';
import 'context_mode_pill.dart';
import 'help_switch_tile.dart';
import 'sidebar/sidebar_accordion.dart';
import 'sidebar/sidebar_behavior_settings.dart';
import 'spider_web_icon.dart';

enum _MemoryMode { classic, advanced }

/// 「記憶」頁最上面那一塊：選角色 → 選記憶模式 → 記憶細節。
/// 模式跟著角色走；細節裡的預算與寫入開關是所有角色共用的。
class MemoryModeSettings extends StatefulWidget {
  const MemoryModeSettings({super.key});

  @override
  State<MemoryModeSettings> createState() => _MemoryModeSettingsState();
}

class _MemoryModeSettingsState extends State<MemoryModeSettings> {
  static const EdgeInsets _inset = EdgeInsets.symmetric(horizontal: 18);

  List<Map<String, dynamic>> _characters = const <Map<String, dynamic>>[];
  int _selected = 0;

  /// RP 固定走經典記憶，日常的選擇原封不動留著。
  bool _lockedByRp = false;
  int _budget = MemorySettings.defaultMemBudgetTotal;
  bool _autoWrite = false;
  bool _autoAccept = true;
  bool _loaded = false;

  Map<String, dynamic>? get _character =>
      _characters.elementAtOrNull(_selected);

  _MemoryMode get _mode =>
      !_lockedByRp && _character?['is_spider_web_enabled'] == 1
      ? _MemoryMode.advanced
      : _MemoryMode.classic;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final budget = await MemorySettings.getMemBudgetTotal();
    final autoWrite = await MemorySettings.getMemoryWriteEnabled();
    final autoAccept = await MemorySettings.getMemoryAutoAcceptModel();
    var characters = const <Map<String, dynamic>>[];
    try {
      characters = await DatabaseHelper.getCharacters();
    } catch (_) {
      // 讀不到角色就只少了模式選擇，同一塊的其他設定照常能改。
    }
    final activeId = await UserSettings.getActiveCharacterId();
    final active = characters.indexWhere((c) => c['id'] == activeId);
    final selected = active < 0 ? 0 : active;
    final locked = characters.isNotEmpty && await _usesRp(characters[selected]);
    if (!mounted) return;
    setState(() {
      _budget = budget;
      _autoWrite = autoWrite;
      _autoAccept = autoAccept;
      _characters = characters;
      _selected = selected;
      _lockedByRp = locked;
      _loaded = true;
    });
  }

  Future<bool> _usesRp(Map<String, dynamic> character) async =>
      await ContextModeSettings.effectiveMode(character['id'] as String) ==
      ContextMode.rp;

  Future<void> _pickCharacter() async {
    final index = await showCharacterQuickPicker(
      context,
      characters: _characters,
      selectedIndex: _selected,
      allowCreate: false,
    );
    if (index == null) return;
    final locked = await _usesRp(_characters[index]);
    if (!mounted) return;
    setState(() {
      _selected = index;
      _lockedByRp = locked;
    });
  }

  Future<void> _setMode(_MemoryMode mode) async {
    final value = mode == _MemoryMode.advanced ? 1 : 0;
    final character = _character!;
    setState(() {
      _characters = List.of(_characters)
        ..[_selected] = {...character, 'is_spider_web_enabled': value};
    });
    await DatabaseHelper.updateCharacter(character['id'] as String, {
      'is_spider_web_enabled': value,
    });
    if (mounted) unawaited(StaticTokenEstimator.showAfterToggle(context));
  }

  Future<void> _setAutoWrite(bool value) async {
    setState(() => _autoWrite = value);
    await MemorySettings.saveMemoryWriteEnabled(value);
    if (mounted) unawaited(StaticTokenEstimator.showAfterToggle(context));
  }

  Future<void> _setAutoAccept(bool value) async {
    setState(() => _autoAccept = value);
    // 不影響任何提示詞內容，所以不需要靜態 token 提示。
    await MemorySettings.saveMemoryAutoAcceptModel(value);
  }

  TextStyle get _noteStyle => YanciTheme.bodySmall.copyWith(
    color: YanciTheme.textSecondary.withValues(alpha: 0.72),
    fontSize: 11.5,
    height: 1.45,
  );

  /// 「對 小禾 ▾ 生效的記憶模式」，點名字換角色。
  Widget _buildCharacterLine() {
    final name = _character!['name']?.toString().trim() ?? '';
    final style = YanciTheme.bodySmall.copyWith(
      color: YanciTheme.textSecondary,
      fontSize: 13,
    );
    return Row(
      children: [
        Text(
          L.pick(en: 'Applies to', zhTW: '對', zhCN: '对'),
          style: style,
        ),
        Flexible(
          child: InkWell(
            key: const ValueKey('memory-mode-character'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => unawaited(_pickCharacter()),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      name.isEmpty
                          ? L.pick(
                              en: 'Untitled character',
                              zhTW: '未命名角色',
                              zhCN: '未命名角色',
                            )
                          : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(
                        color: YanciTheme.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 17,
                    color: YanciTheme.accent,
                  ),
                ],
              ),
            ),
          ),
        ),
        Text(
          L.pick(en: '', zhTW: '生效的記憶模式', zhCN: '生效的记忆模式'),
          style: style,
        ),
      ],
    );
  }

  String _modeNote() {
    if (_lockedByRp) {
      return L.pick(
        en: 'RP mode uses classic memory. Your daily memory choice is preserved.',
        zhTW: 'RP 模式自動使用經典記憶；日常模式的記憶選擇會保留。',
        zhCN: 'RP 模式自动使用经典记忆；日常模式的记忆选择会保留。',
      );
    }
    return switch (_mode) {
      _MemoryMode.classic => L.pick(
        en: 'Brings up a memory when you mention something related. Memories are not linked to each other.',
        zhTW: '聊到相關的事就帶出那條記憶，記憶之間各自獨立。',
        zhCN: '聊到相关的事就带出那条记忆，记忆之间各自独立。',
      ),
      _MemoryMode.advanced => L.pick(
        en: 'Related memories link together. Ones left alone fade over time but are never lost.',
        zhTW: '相關的記憶會互相牽起來；久沒提的會慢慢變淡，但不會消失。',
        zhCN: '相关的记忆会互相牵起来；久没提的会慢慢变淡，但不会消失。',
      ),
    };
  }

  Widget _buildMode() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildCharacterLine(),
      const SizedBox(height: 4),
      SegmentedPill<_MemoryMode>(
        key: const ValueKey('memory-mode-pill'),
        height: 54,
        values: _MemoryMode.values,
        selected: _mode,
        labelOf: (mode) => switch (mode) {
          _MemoryMode.classic => L.pick(
            en: 'Classic',
            zhTW: '經典記憶',
            zhCN: '经典记忆',
          ),
          _MemoryMode.advanced => L.pick(
            en: 'Advanced (rec.)',
            zhTW: '進階記憶 (推薦)',
            zhCN: '进阶记忆 (推荐)',
          ),
        },
        onChanged: _lockedByRp ? null : (mode) => unawaited(_setMode(mode)),
      ),
      const SizedBox(height: 10),
      Text(_modeNote(), style: _noteStyle),
    ],
  );

  Widget _autoAcceptSwitch() => HelpSwitchTile(
    title: L.pick(
      en: 'Save without confirmation',
      zhTW: '新記憶免確認',
      zhCN: '新记忆免确认',
    ),
    description: L.pick(
      en: 'Shared by all characters. Brand-new memories are saved directly; possible duplicates, deletions and merges still wait for you.',
      zhTW: '所有角色共用。全新的記憶直接寫入；疑似重複、刪除與合併仍等你確認。',
      zhCN: '所有角色共用。全新的记忆直接写入；疑似重复、删除与合并仍等你确认。',
    ),
    value: _autoAccept,
    onChanged: (value) => unawaited(_setAutoAccept(value)),
  );

  /// 經典記憶才有的幾項；進階記憶只剩免確認，直接攤在外面。
  Widget _buildClassicDetails() => SidebarAccordionSection(
    id: 'memory_details',
    relationGroup: 'memory_details',
    initiallyExpanded: true,
    title: Text(L.pick(en: 'Details', zhTW: '記憶細節', zhCN: '记忆细节')),
    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              L.pick(en: 'Injection budget', zhTW: '注入預算', zhCN: '注入预算'),
              style: YanciTheme.bodyText.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          CommittedCountField(
            key: const ValueKey('memory-budget-field'),
            value: _budget,
            min: MemorySettings.minMemBudgetTotal,
            max: MemorySettings.maxMemBudgetTotal,
            suffix: ' tokens',
            width: 128,
            fontSize: 13,
            onCommit: (value) async {
              await MemorySettings.saveMemBudgetTotal(value);
              if (mounted) setState(() => _budget = value);
            },
          ),
        ],
      ),
      Text(
        L.pick(
          en: 'Shared by every character using classic memory.',
          zhTW: '用經典記憶的角色共用這個數字。',
          zhCN: '用经典记忆的角色共用这个数字。',
        ),
        style: _noteStyle,
      ),
      HelpSwitchTile(
        title: L.pick(en: 'Write memories', zhTW: '自動寫入記憶', zhCN: '自动写入记忆'),
        description: L.pick(
          en: 'Shared by every character using classic memory. Whether TA may note new things at all.',
          zhTW: '用經典記憶的角色共用。要不要讓 TA 自己記新的事。',
          zhCN: '用经典记忆的角色共用。要不要让 TA 自己记新的事。',
        ),
        value: _autoWrite,
        onChanged: (value) => unawaited(_setAutoWrite(value)),
      ),
      // 關掉寫入就沒有新記憶可確認，不留一個沒作用的開關。
      if (_autoWrite) _autoAcceptSwitch(),
    ],
  );

  @override
  Widget build(BuildContext context) {
    // 先留大致的高度，讀完不會把下面的項目整個往下推。
    if (!_loaded) return const SizedBox(height: 260);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: _inset,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SpiderWebIcon(color: YanciTheme.accent),
                  const SizedBox(width: 10),
                  Text(
                    L.pick(en: 'Memory mode', zhTW: '記憶模式', zhCN: '记忆模式'),
                    style: YanciTheme.bodyText.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              if (_character == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    L.pick(
                      en: 'Create a character first to choose a memory mode.',
                      zhTW: '先建立角色，才能選記憶模式。',
                      zhCN: '先建立角色，才能选记忆模式。',
                    ),
                    style: _noteStyle,
                  ),
                )
              else
                _buildMode(),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (_mode == _MemoryMode.classic)
          _buildClassicDetails()
        else
          Padding(padding: _inset, child: _autoAcceptSwitch()),
      ],
    );
  }
}
