import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/context_mode.dart';
import '../../services/context_compressor.dart';
import '../../services/locale_strings.dart';
import '../../services/model_cost_policy.dart';
import '../../services/settings_manager.dart';
import '../../services/token_estimator.dart';
import '../../theme/app_theme.dart';
import '../api_advanced_settings.dart' show KeepAliveGuard;
import 'sidebar_accordion.dart';
import '../settings_page_scaffold.dart';
import 'sidebar_visual_tokens.dart';
import '../help_switch_tile.dart';
import '../holt_switch.dart';
import '../../theme/holt_page_transitions.dart';

/// 設定頁按主題擺放同一個元件的不同區塊。摘要的開關與觸發條數分屬兩種
/// 上下文策略，[summary] 只顯示目前策略用得到的那一組。
enum SidebarBehaviorSection { cost, summary, webSearch, worldbook }

class SidebarBehaviorSettings extends StatefulWidget {
  const SidebarBehaviorSettings({super.key, required this.section});

  final SidebarBehaviorSection section;

  @override
  State<SidebarBehaviorSettings> createState() =>
      _SidebarBehaviorSettingsState();
}

class _SidebarBehaviorSettingsState extends State<SidebarBehaviorSettings> {
  SidebarInk get ink => SidebarInk.of(context);

  final TextEditingController _worldbookIntervalController =
      TextEditingController(text: '4');
  bool? _worldbookEnabled;
  bool? _webSearchEnabled;
  bool? _contextLimitEnabled;
  int _contextMessageLimit = 20;
  bool _contextSummaryEnabled = false;
  int _contextSummaryTrigger = 18;
  bool? _cacheEnabled;
  bool _cacheSummaryEnabled = false;
  int _cacheSummaryTrigger = MemorySettings.defaultCacheSummaryTriggerMessages;
  bool _hasSummaryModel = false;
  KeepAliveGuard? _keepAliveGuard;
  int _keepAliveHours = 2;
  int _quietStartHour = 23;
  int _quietEndHour = 7;
  int _webSearchDailyProviderLaunchCap =
      WebSearchSettings.defaultDailyProviderLaunchCap;
  int _webSearchMaxResults = WebSearchSettings.defaultMaxResults;

  @override
  void initState() {
    super.initState();
    L.localeNotifier.addListener(_handleLocaleChanged);
    unawaited(_load());
  }

  void _handleLocaleChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    switch (widget.section) {
      case SidebarBehaviorSection.cost:
      case SidebarBehaviorSection.summary:
        await _loadCost();
      case SidebarBehaviorSection.webSearch:
        await _loadWebSearch();
      case SidebarBehaviorSection.worldbook:
        await _loadWorldbook();
    }
  }

  Future<void> _loadCost() async {
    final results = await Future.wait<Object>([
      MemorySettings.getContextLimitEnabled(),
      MemorySettings.getContextMessageLimit(),
      MemorySettings.getContextWindowSummaryEnabled(),
      MemorySettings.getContextSummaryTriggerMessages(),
      MemorySettings.getEnablePromptCaching(),
      MemorySettings.getCacheWindowSummaryEnabled(),
      MemorySettings.getCacheSummaryTriggerMessages(),
      MemorySettings.getSummaryModel(),
      _loadKeepAliveGuard(),
      MemorySettings.getKeepAliveDurationHours(),
      MemorySettings.getQuietStartHour(),
      MemorySettings.getQuietEndHour(),
    ]);
    if (!mounted) return;
    setState(() {
      _contextLimitEnabled = results[0] as bool;
      _contextMessageLimit = results[1] as int;
      _contextSummaryEnabled = results[2] as bool;
      _contextSummaryTrigger = results[3] as int;
      _cacheEnabled = results[4] as bool;
      _cacheSummaryEnabled = results[5] as bool;
      _cacheSummaryTrigger = results[6] as int;
      _hasSummaryModel = (results[7] as String).trim().isNotEmpty;
      _keepAliveGuard = results[8] as KeepAliveGuard;
      _keepAliveHours = results[9] as int;
      _quietStartHour = results[10] as int;
      _quietEndHour = results[11] as int;
    });
  }

  Future<void> _loadWebSearch() async {
    final results = await Future.wait<Object>([
      WebSearchSettings.getEnabled(),
      WebSearchSettings.getDailyProviderLaunchCap(),
      WebSearchSettings.getMaxResults(),
    ]);
    if (!mounted) return;
    setState(() {
      _webSearchEnabled = results[0] as bool;
      _webSearchDailyProviderLaunchCap = results[1] as int;
      _webSearchMaxResults = results[2] as int;
    });
  }

  Future<void> _loadWorldbook() async {
    final results = await Future.wait<Object>([
      MemorySettings.getRpWorldbookAutoWriteEnabled(),
      MemorySettings.getRpWorldbookSummaryInterval(),
    ]);
    if (!mounted) return;
    setState(() {
      _worldbookEnabled = results[0] as bool;
      _worldbookIntervalController.text = '${results[1] as int}';
    });
  }

  Future<void> _refreshKeepAliveGuard() async {
    final guard = await _loadKeepAliveGuard();
    if (!mounted) return;
    setState(() => _keepAliveGuard = guard);
  }

  @override
  void dispose() {
    L.localeNotifier.removeListener(_handleLocaleChanged);
    _worldbookIntervalController.dispose();
    super.dispose();
  }

  Widget _compactSwitch({
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Transform.scale(
      scale: HelpSwitchTile.switchScale,
      child: HoltSwitch(value: value, onChanged: onChanged),
    );
  }

  Future<void> _showHelp({required String title, required String body}) {
    return showHoltDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(L.pick(en: 'Got it', zhTW: '知道了', zhCN: '知道了')),
          ),
        ],
      ),
    );
  }

  Widget _helpButton({required String title, required String body}) {
    return IconButton(
      tooltip: L.pick(en: 'About $title', zhTW: '關於$title', zhCN: '关于$title'),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      onPressed: () => unawaited(_showHelp(title: title, body: body)),
      icon: Icon(
        Icons.help_outline_rounded,
        size: 17,
        color: ink.secondary.withValues(alpha: 0.76),
      ),
    );
  }

  Widget _headerActions({
    required String title,
    required String help,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _helpButton(title: title, body: help),
        _compactSwitch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _inlineSwitchRow({
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Expanded(child: Text(title)),
        trailing ?? const SizedBox.shrink(),
        _compactSwitch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _hourPicker({
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: YanciTheme.bodySmall.copyWith(
            color: ink.itemSubtitle,
            fontSize: 10.5,
          ),
        ),
        const SizedBox(width: 4),
        DropdownButton<int>(
          value: value.clamp(0, 23),
          underline: const SizedBox.shrink(),
          // 彈出的選單底色要跟字色同一套。
          dropdownColor: ink.palette?.dominant,
          iconEnabledColor: ink.palette?.secondary,
          style: YanciTheme.bodySmall.copyWith(
            color: ink.secondary,
            fontSize: 11.5,
          ),
          items: List<DropdownMenuItem<int>>.generate(
            24,
            (hour) => DropdownMenuItem<int>(
              value: hour,
              child: Text('${hour.toString().padLeft(2, '0')}:00'),
            ),
          ),
          onChanged: (hour) {
            if (hour != null) onChanged(hour);
          },
        ),
      ],
    );
  }

  /// 數字設定：標題＋方框輸入。拉條在側邊欄裡一滑就誤觸，改成打字。
  Widget _compactNumberSetting({
    required String title,
    required int value,
    required int min,
    required int max,
    required String suffix,
    required Future<void> Function(int value) onCommit,
  }) {
    return Row(
      children: [
        Expanded(child: Text(title)),
        CommittedCountField(
          value: value,
          min: min,
          max: max,
          suffix: suffix,
          width: 104,
          fontSize: 12,
          onCommit: onCommit,
        ),
      ],
    );
  }

  Widget _buildWorldbook() {
    // UI_SLOT: sidebar_worldbook_auto
    final title = L.pick(
      en: 'Auto-organize worldbook',
      zhTW: '世界書自動整理',
      zhCN: '世界书自动整理',
    );
    return SidebarAccordionSection(
      id: 'worldbook_auto',
      relationGroup: 'memory_behavior',
      title: Text(title),
      initiallyExpanded: _worldbookEnabled ?? false,
      showChevron: _worldbookEnabled ?? false,
      isActive: _worldbookEnabled ?? false,
      trailing: _headerActions(
        title: title,
        help: L.pick(
          en: 'After the configured number of RP summaries, Holt uses the summary model in a separate pass to maintain durable world settings. It shares the summary model with daily summaries (Talk & memory › Summary).',
          zhTW:
              '累積指定數量的 RP 摘要後，Holt 會以獨立模型請求整理耐久世界設定。和日常摘要共用同一個「摘要模型」（交流與記憶 › 摘要）。',
          zhCN:
              '累积指定数量的 RP 摘要后，Holt 会以独立模型请求整理耐久世界设定。和日常摘要共用同一个「摘要模型」（交流与记忆 › 摘要）。',
        ),
        value: _worldbookEnabled ?? false,
        onChanged: _worldbookEnabled == null
            ? null
            : (value) {
                setState(() => _worldbookEnabled = value);
                unawaited(
                  MemorySettings.saveRpWorldbookAutoWriteEnabled(value),
                );
              },
      ),
      children: [
        // 世界書沒有自己的模型；換摘要模型會同時影響它，所以直接寫在這裡。
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            L.pick(
              en: 'Uses the same summary model as daily summaries.',
              zhTW: '和日常摘要共用「摘要模型」。',
              zhCN: '和日常摘要共用「摘要模型」。',
            ),
            style: YanciTheme.bodySmall.copyWith(
              fontSize: 11.5,
              color: ink.secondary,
            ),
          ),
        ),
        if (_worldbookEnabled ?? true)
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  L.pick(
                    en: 'Organization interval',
                    zhTW: '整理間隔',
                    zhCN: '整理间隔',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: ink.secondary,
                  ),
                ),
              ),
              CommittedCountField(
                value: int.tryParse(_worldbookIntervalController.text) ?? 4,
                suffix: L.pick(
                  en: ' RP summaries',
                  zhTW: ' 個 RP 摘要',
                  zhCN: ' 个 RP 摘要',
                ),
                width: 128,
                fontSize: 12,
                onCommit: (value) async {
                  await MemorySettings.saveRpWorldbookSummaryInterval(value);
                  if (!mounted) return;
                  setState(() => _worldbookIntervalController.text = '$value');
                },
              ),
            ],
          ),
      ],
    );
  }

  Future<KeepAliveGuard> _loadKeepAliveGuard() async {
    final cacheOn = await MemorySettings.getEnablePromptCaching();
    final enabled = await MemorySettings.getKeepAliveEnabled();
    final provider = await ApiSettings.getApiProvider();
    final model = await ApiSettings.getModelForProvider(provider);
    return KeepAliveGuard(
      cacheOn: cacheOn,
      supports: TokenEstimator.supportsCloseWindowKeepAlive(
        provider: provider,
        model: model,
      ),
      enabled: enabled,
    );
  }

  Future<void> _showCustomSummaryRules() async {
    var selectedMode = ContextMode.daily;
    final dailyController = TextEditingController(
      text: await MemorySettings.getSummaryCustomRules(contextMode: 'daily'),
    );
    final rpController = TextEditingController(
      text: await MemorySettings.getSummaryCustomRules(contextMode: 'rp'),
    );
    if (!mounted) {
      dailyController.dispose();
      rpController.dispose();
      return;
    }
    await showHoltDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final controller = selectedMode == ContextMode.rp
              ? rpController
              : dailyController;
          final baseTokens = TokenEstimator.estimate(
            ContextCompressor.compressionPromptForMode(selectedMode),
          );
          final customTokens = TokenEstimator.estimate(controller.text);
          return AlertDialog(
            title: Text(
              L.pick(
                en: 'Custom summary preferences',
                zhTW: '自定義摘要偏好',
                zhCN: '自定义摘要偏好',
              ),
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<ContextMode>(
                    segments: [
                      ButtonSegment(
                        value: ContextMode.daily,
                        label: Text(
                          L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
                        ),
                      ),
                      const ButtonSegment(
                        value: ContextMode.rp,
                        label: Text('RP'),
                      ),
                    ],
                    selected: {selectedMode},
                    onSelectionChanged: (selection) =>
                        setDialogState(() => selectedMode = selection.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: ValueKey<String>(
                      'sidebar_summary_rules_${selectedMode.storageValue}',
                    ),
                    controller: controller,
                    minLines: 5,
                    maxLines: 10,
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      L.pick(
                        en: 'Built-in prompt ≈ $baseTokens tokens · Custom ≈ $customTokens tokens',
                        zhTW:
                            '內建 Prompt 約 $baseTokens tokens · 自定義約 $customTokens tokens',
                        zhCN:
                            '内置 Prompt 约 $baseTokens tokens · 自定义约 $customTokens tokens',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        color: ink.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(L.get('cancel')),
              ),
              TextButton(
                onPressed: () async {
                  await MemorySettings.saveSummaryCustomRules(
                    contextMode: 'daily',
                    value: dailyController.text,
                  );
                  await MemorySettings.saveSummaryCustomRules(
                    contextMode: 'rp',
                    value: rpController.text,
                  );
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                },
                child: Text(L.get('save')),
              ),
            ],
          );
        },
      ),
    );
    dailyController.dispose();
    rpController.dispose();
  }

  Widget _countField({
    required int value,
    required String suffix,
    required Future<void> Function(int) onChanged,
  }) {
    return CommittedCountField(
      value: value,
      suffix: suffix,
      onCommit: onChanged,
    );
  }

  String get _contextStrategy {
    if (_cacheEnabled == true) return 'cache';
    if (_contextLimitEnabled == true) return 'limit';
    return 'automatic';
  }

  String _contextStrategyLabel(String strategy) => switch (strategy) {
    'cache' => L.pick(en: 'Prefer cache', zhTW: '優先緩存', zhCN: '优先缓存'),
    'limit' => L.pick(en: 'Limit content', zhTW: '限制內容量', zhCN: '限制内容量'),
    _ => L.pick(en: 'Standard', zhTW: '標準', zhCN: '标准'),
  };

  Future<void> _setContextStrategy(String strategy) async {
    if (_contextLimitEnabled == null || _cacheEnabled == null) return;
    setState(() {
      _contextLimitEnabled = strategy == 'limit';
      _cacheEnabled = strategy == 'cache';
      _contextSummaryEnabled = strategy == 'limit' && _hasSummaryModel;
      _cacheSummaryEnabled = strategy == 'cache' && _hasSummaryModel;
    });

    switch (strategy) {
      case 'limit':
        await ModelCostPolicy.setContextLimitEnabled(true);
      case 'cache':
        await ModelCostPolicy.setPromptCachingEnabled(true);
      default:
        await ModelCostPolicy.setContextLimitEnabled(false);
        await ModelCostPolicy.setPromptCachingEnabled(false);
    }
    await _refreshKeepAliveGuard();
  }

  Widget _buildContextStrategy() {
    final current = _contextStrategy;
    final enabled = _contextLimitEnabled != null && _cacheEnabled != null;
    final choices = <(String, String, String, IconData)>[
      (
        'automatic',
        _contextStrategyLabel('automatic'),
        L.pick(
          en: 'Send the normal window without extra limits.',
          zhTW: '按一般窗口發送，不額外限制內容量。',
          zhCN: '按一般窗口发送，不额外限制内容量。',
        ),
        Icons.auto_awesome_outlined,
      ),
      (
        'cache',
        _contextStrategyLabel('cache'),
        L.pick(
          en: 'Keep the stable prefix and reduce repeated input cost.',
          zhTW: '維持穩定前綴，優先降低重複輸入成本。',
          zhCN: '维持稳定前缀，优先降低重复输入成本。',
        ),
        Icons.savings_outlined,
      ),
      (
        'limit',
        _contextStrategyLabel('limit'),
        L.pick(
          en: 'Only send the latest configured number of messages.',
          zhTW: '只發送最近指定條數的消息。',
          zhCN: '只发送最近指定条数的消息。',
        ),
        Icons.filter_alt_outlined,
      ),
    ];

    final details = switch (current) {
      'cache' when MemorySettings.keepAliveAvailable => _buildCacheSettings(),
      'limit' => _buildContextLimit(),
      _ => const SizedBox.shrink(key: ValueKey('context-details-standard')),
    };

    return SidebarAccordionSection(
      key: const ValueKey('sidebar-context-strategy'),
      id: 'context_strategy',
      relationGroup: 'cost_behavior',
      childrenPadding: const EdgeInsets.symmetric(horizontal: 14),
      children: [
        for (final choice in choices)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: InkWell(
              key: ValueKey('sidebar-context-strategy-${choice.$1}'),
              borderRadius: BorderRadius.circular(12),
              onTap: enabled
                  ? () => unawaited(_setContextStrategy(choice.$1))
                  : null,
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  // 透出自訂背景時不畫底和框，選中的看圖示和圓點。
                  color: ink.palette != null
                      ? null
                      : current == choice.$1
                      ? YanciTheme.accent.withValues(alpha: 0.11)
                      : ink.secondary.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: ink.palette != null
                      ? null
                      : Border.all(
                          color: current == choice.$1
                              ? YanciTheme.accent.withValues(alpha: 0.42)
                              : ink.secondary.withValues(alpha: 0.1),
                          width: 0.7,
                        ),
                ),
                child: Row(
                  children: [
                    Icon(
                      choice.$4,
                      size: 17,
                      color: current == choice.$1
                          ? ink.palette?.primary ?? YanciTheme.accent
                          : ink.itemSubtitle,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            choice.$2,
                            style: YanciTheme.bodySmall.copyWith(
                              color: ink.itemTitle,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            choice.$3,
                            style: YanciTheme.bodySmall.copyWith(
                              color: ink.itemSubtitle,
                              fontSize: 10.5,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      current == choice.$1
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 17,
                      color: current == choice.$1
                          ? ink.palette?.primary ?? YanciTheme.accent
                          : ink.itemSubtitle.withValues(alpha: 0.66),
                    ),
                  ],
                ),
              ),
            ),
          ),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: details,
        ),
      ],
    );
  }

  Widget _buildContextLimit() {
    // UI_SLOT: sidebar_context_limit
    final title = L.pick(
      en: 'Context send limit',
      zhTW: '上下文發送限制',
      zhCN: '上下文发送限制',
    );
    return Column(
      key: const ValueKey('context-limit-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsDivider(indent: 0),
        Row(
          children: [
            Expanded(
              child: Text(
                L.pick(en: 'Messages sent', zhTW: '上下文發送條數', zhCN: '上下文发送条数'),
              ),
            ),
            _helpButton(
              title: title,
              body: L.pick(
                en: 'Only the latest configured number of messages is sent. It is mutually exclusive with prompt caching.',
                zhTW: '只發送最近指定條數的消息，並與緩存命中互斥。',
                zhCN: '只发送最近指定条数的消息，并与缓存命中互斥。',
              ),
            ),
            _countField(
              value: _contextMessageLimit,
              suffix: L.pick(en: '', zhTW: '條', zhCN: '条'),
              onChanged: (value) async {
                await MemorySettings.saveContextMessageLimit(value);
                if (mounted) {
                  setState(() => _contextMessageLimit = value);
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCacheSettings() {
    // UI_SLOT: sidebar_cache_settings
    final keepAlive = _keepAliveGuard;
    return Column(
      key: const ValueKey('cache-settings-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsDivider(indent: 0),
        _inlineSwitchRow(
          title: L.pick(en: 'Automatic renewal', zhTW: '自動延續', zhCN: '自动延续'),
          value: keepAlive?.enabled ?? false,
          onChanged: (keepAlive?.canEnable ?? false)
              ? (value) async {
                  await MemorySettings.saveKeepAliveEnabled(value);
                  await _refreshKeepAliveGuard();
                }
              : null,
          trailing: (keepAlive?.enabled ?? false)
              ? DropdownButton<int>(
                  value: _keepAliveHours.clamp(1, 12),
                  underline: const SizedBox.shrink(),
                  dropdownColor: ink.palette?.dominant,
                  iconEnabledColor: ink.palette?.secondary,
                  style: ink.palette == null
                      ? null
                      : YanciTheme.bodySmall.copyWith(color: ink.primary),
                  items: const [1, 2, 4, 6, 8, 12]
                      .map(
                        (hours) => DropdownMenuItem<int>(
                          value: hours,
                          child: Text('${hours}h'),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (hours) async {
                    if (hours == null) return;
                    setState(() => _keepAliveHours = hours);
                    await MemorySettings.saveKeepAliveDurationHours(hours);
                  },
                )
              : null,
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            L.pick(
              en: 'The cache expires after an hour without use. When on, Holt sends a small request about every 50 minutes after you leave a window to keep it alive, for up to the hours chosen. Each one costs a little.',
              zhTW:
                  '緩存一小時沒用到就會失效。開著的話，你離開窗口後，大約每 50 分鐘發一次小請求把它續上，最多續到你選的時數。每次都會花一點費用。',
              zhCN:
                  '缓存一小时没用到就会失效。开着的话，你离开窗口后，大约每 50 分钟发一次小请求把它续上，最多续到你选的时数。每次都会花一点费用。',
            ),
            style: YanciTheme.bodySmall.copyWith(
              color: ink.itemSubtitle,
              fontSize: 10.5,
              height: 1.4,
            ),
          ),
        ),
        if (keepAlive?.enabled ?? false)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L.pick(
                  en: 'Quiet hours (no renewal requests)',
                  zhTW: '安靜時段（不發延續請求）',
                  zhCN: '安静时段（不发延续请求）',
                ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  _hourPicker(
                    label: L.pick(en: 'From', zhTW: '從', zhCN: '从'),
                    value: _quietStartHour,
                    onChanged: (hour) {
                      setState(() => _quietStartHour = hour);
                      unawaited(MemorySettings.saveQuietStartHour(hour));
                    },
                  ),
                  Text(
                    '→',
                    style: TextStyle(
                      color: ink.secondary.withValues(alpha: 0.52),
                    ),
                  ),
                  _hourPicker(
                    label: L.pick(en: 'To', zhTW: '至', zhCN: '至'),
                    value: _quietEndHour,
                    onChanged: (hour) {
                      setState(() => _quietEndHour = hour);
                      unawaited(MemorySettings.saveQuietEndHour(hour));
                    },
                  ),
                ],
              ),
            ],
          ),
        if (!(keepAlive?.canEnable ?? false) && keepAlive != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(keepAlive.hintText()),
          ),
      ],
    );
  }

  Widget _buildSummaryTrigger() {
    final strategy = _contextStrategy;
    final cache = strategy == 'cache';
    final enabled =
        _hasSummaryModel &&
        (cache ? _cacheSummaryEnabled : _contextSummaryEnabled);
    return SidebarAccordionSection(
      key: const ValueKey('sidebar-summary-trigger'),
      id: 'summary_trigger',
      initiallyExpanded: true,
      relationGroup: 'memory_models',
      title: Text(
        L.pick(en: 'Trigger & preferences', zhTW: '觸發與偏好', zhCN: '触发与偏好'),
      ),
      subtitle: Text(_contextStrategyLabel(strategy)),
      children: [
        if (strategy == 'automatic')
          Text(
            L.pick(
              en: 'A dedicated summary is available with Prefer cache or Limit content (Talk & memory › Context strategy).',
              zhTW: '「優先緩存」或「限制內容量」才有專用摘要，可到「交流與記憶」的「上下文策略」切換。',
              zhCN: '「优先缓存」或「限制内容量」才有专用摘要，可到「交流与记忆」的「上下文策略」切换。',
            ),
          )
        else
          _inlineSwitchRow(
            title: L.pick(en: 'Dedicated summary', zhTW: '專用摘要', zhCN: '专用摘要'),
            value: enabled,
            onChanged: !_hasSummaryModel
                ? null
                : (value) async {
                    setState(() {
                      if (cache) {
                        _cacheSummaryEnabled = value;
                      } else {
                        _contextSummaryEnabled = value;
                      }
                    });
                    if (cache) {
                      await MemorySettings.saveCacheWindowSummaryEnabled(value);
                    } else {
                      await MemorySettings.saveContextWindowSummaryEnabled(
                        value,
                      );
                    }
                  },
          ),
        if (strategy != 'automatic' && !_hasSummaryModel)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              L.pick(
                en: 'Choose a summary model first.',
                zhTW: '請先選擇摘要模型。',
                zhCN: '请先选择摘要模型。',
              ),
            ),
          ),
        if (strategy != 'automatic' && enabled)
          Row(
            children: [
              Expanded(
                child: Text(
                  L.pick(en: 'Summary trigger', zhTW: '摘要觸發上限', zhCN: '摘要触发上限'),
                ),
              ),
              _countField(
                value: cache ? _cacheSummaryTrigger : _contextSummaryTrigger,
                suffix: L.pick(en: '', zhTW: '條', zhCN: '条'),
                onChanged: (value) async {
                  if (cache) {
                    await MemorySettings.saveCacheSummaryTriggerMessages(value);
                  } else {
                    await MemorySettings.saveContextSummaryTriggerMessages(
                      value,
                    );
                  }
                  if (!mounted) return;
                  setState(() {
                    if (cache) {
                      _cacheSummaryTrigger = value;
                    } else {
                      _contextSummaryTrigger = value;
                    }
                  });
                },
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: ink.palette?.primary),
            onPressed: _showCustomSummaryRules,
            child: Text(
              L.pick(
                en: 'Custom summary preferences',
                zhTW: '自定義摘要偏好',
                zhCN: '自定义摘要偏好',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWebSearch() {
    // UI_SLOT: sidebar_web_search
    final title = L.pick(en: 'Web search', zhTW: '網路搜尋', zhCN: '网络搜索');
    return SidebarAccordionSection(
      id: 'web_search',
      relationGroup: 'web_search',
      title: Text(title),
      initiallyExpanded: _webSearchEnabled ?? false,
      showChevron: _webSearchEnabled ?? false,
      isActive: _webSearchEnabled ?? false,
      trailing: _headerActions(
        title: title,
        help: L.pick(
          en: 'Allows supported providers to retrieve current public web information.',
          zhTW: '允許支援的來源取得即時公開網路資訊。',
          zhCN: '允许支持的来源取得实时公开网络信息。',
        ),
        value: _webSearchEnabled ?? false,
        onChanged: _webSearchEnabled == null || !webSearchLiveFeatureEnabled
            ? null
            : (value) {
                setState(() => _webSearchEnabled = value);
                unawaited(WebSearchSettings.saveEnabled(value));
              },
      ),
      children: [
        if (_webSearchEnabled ?? false) ...[
          _compactNumberSetting(
            title: L.pick(
              en: 'Web pages per search',
              zhTW: '每次搜尋網頁數',
              zhCN: '每次搜索网页数',
            ),
            value: _webSearchMaxResults,
            min: WebSearchSettings.minMaxResults,
            max: WebSearchSettings.maxMaxResults,
            suffix: L.pick(en: ' pages', zhTW: ' 頁', zhCN: ' 页'),
            onCommit: (value) async {
              await WebSearchSettings.saveMaxResults(value);
              if (mounted) setState(() => _webSearchMaxResults = value);
            },
          ),
          _compactNumberSetting(
            title: L.pick(
              en: 'Daily provider-launch cap',
              zhTW: '每日供應商啟動上限',
              zhCN: '每日供应商启动上限',
            ),
            value: _webSearchDailyProviderLaunchCap,
            min: WebSearchSettings.minDailyProviderLaunchCap,
            max: WebSearchSettings.maxDailyProviderLaunchCap,
            suffix: L.pick(en: ' / day', zhTW: ' 次／日', zhCN: ' 次／日'),
            onCommit: (value) async {
              await WebSearchSettings.saveDailyProviderLaunchCap(value);
              if (mounted) {
                setState(() => _webSearchDailyProviderLaunchCap = value);
              }
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (widget.section) {
      SidebarBehaviorSection.cost => _buildContextStrategy(),
      SidebarBehaviorSection.summary => _buildSummaryTrigger(),
      SidebarBehaviorSection.worldbook => _buildWorldbook(),
      SidebarBehaviorSection.webSearch => _buildWebSearch(),
    };
  }
}

/// Commits a numeric setting once when editing ends. Saving every keystroke
/// made values such as "18" race through "1" and "18", so an older async
/// write could win and leave the summary cadence apparently random.
class CommittedCountField extends StatefulWidget {
  const CommittedCountField({
    super.key,
    required this.value,
    required this.suffix,
    required this.onCommit,
    this.width = 88,
    this.fontSize,
    this.min,
    this.max,
  });

  final int value;
  final String suffix;
  final Future<void> Function(int value) onCommit;
  final double width;
  final double? fontSize;

  /// 有範圍的設定：送出前夾進範圍，框內數字也改成實際存下的值。
  final int? min;
  final int? max;

  @override
  State<CommittedCountField> createState() => _CommittedCountFieldState();
}

class _CommittedCountFieldState extends State<CommittedCountField> {
  SidebarInk get ink => SidebarInk.of(context);

  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _saving = false;
  int? _lastCommitted;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.value}');
    _lastCommitted = widget.value;
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  void _handleFocusChange() {
    if (!_focusNode.hasFocus) unawaited(_commit());
  }

  @override
  void didUpdateWidget(covariant CommittedCountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && oldWidget.value != widget.value) {
      _controller.text = '${widget.value}';
      _lastCommitted = widget.value;
    }
  }

  Future<void> _commit() async {
    if (_saving) return;
    final typed = int.tryParse(_controller.text.trim());
    if (typed == null) {
      _controller.text = '${widget.value}';
      return;
    }
    final value = typed.clamp(widget.min ?? typed, widget.max ?? typed);
    if (value != typed) _controller.text = '$value';
    if (value == _lastCommitted) return;
    _saving = true;
    try {
      await widget.onCommit(value);
      _lastCommitted = value;
    } finally {
      if (mounted) _saving = false;
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      child: TextFormField(
        controller: _controller,
        focusNode: _focusNode,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        textAlign: TextAlign.center,
        style: YanciTheme.bodyText.copyWith(
          fontSize: widget.fontSize,
          color: ink.palette?.primary,
        ),
        onTapOutside: (_) {
          FocusManager.instance.primaryFocus?.unfocus();
          unawaited(_commit());
        },
        onFieldSubmitted: (_) {
          FocusManager.instance.primaryFocus?.unfocus();
          unawaited(_commit());
        },
        decoration: InputDecoration(
          isDense: true,
          suffixText: widget.suffix,
          suffixStyle: ink.palette == null
              ? null
              : TextStyle(color: ink.secondary),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          // 細方框：一眼看得出可以點進去打字。
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: ink.cardBorder, width: 0.7),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: ink.accent, width: 1),
          ),
        ),
      ),
    );
  }
}
