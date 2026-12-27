import 'dart:async';
import 'package:flutter/material.dart';
import '../models/context_mode.dart';
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../services/settings_manager.dart';
import '../services/settings/context_mode_settings.dart';
import 'body_sense_screen.dart';
import '../services/body_sense_service.dart';
import '../services/static_token_estimator.dart';
import '../services/tool_feature_settings.dart';
import '../widgets/help_switch_tile.dart';
import '../widgets/context_mode_pill.dart';
import '../main.dart' show themeNotifier;
import '../widgets/feature_checklist.dart';
import '../widgets/memory_mode_settings.dart';
import '../widgets/section_title.dart';
import '../widgets/settings_page_scaffold.dart';
import '../widgets/holt_switch.dart';
import '../widgets/handwritten_thinking_prompt_sheet.dart';
import '../widgets/page_ink.dart';
import '../widgets/sidebar/sidebar_behavior_settings.dart';
import '../widgets/sidebar/sidebar_feature_settings.dart';
import '../widgets/sidebar/sidebar_model_settings.dart';
import '../services/ios_callkit_service.dart';
import '../services/ios_eventkit_service.dart';
import '../services/weather_sense_service.dart';
import '../theme/holt_page_transitions.dart';

/// 側邊欄每個子項各開一頁，共用這個殼（「App 設定」那幾頁是 SettingsScreen）。
/// 一個功能的開關、模型、細項放在同一頁，不按「開關類／模型類」拆開。
enum CostContextSection {
  contextStrategy,
  talk,
  memory,
  summary,
  interactions,
  writing,
  sensing,
  voice,
  presets,
  rp;

  String get title => switch (this) {
    CostContextSection.contextStrategy => L.pick(
      en: 'Context strategy',
      zhTW: '上下文策略',
      zhCN: '上下文策略',
    ),
    CostContextSection.talk => L.pick(
      en: 'How TA talks',
      zhTW: '說話方式',
      zhCN: '说话方式',
    ),
    CostContextSection.memory => L.pick(en: 'Memory', zhTW: '記憶', zhCN: '记忆'),
    CostContextSection.summary => L.pick(en: 'Summary', zhTW: '摘要', zhCN: '摘要'),
    CostContextSection.interactions => L.pick(
      en: 'Interactions',
      zhTW: '互動',
      zhCN: '互动',
    ),
    CostContextSection.writing => L.pick(
      en: 'Written for you',
      zhTW: '寫給你的',
      zhCN: '写给你的',
    ),
    CostContextSection.sensing => L.pick(
      en: 'Sensing you',
      zhTW: '感知到你',
      zhCN: '感知到你',
    ),
    CostContextSection.voice => L.pick(en: 'Voice', zhTW: '聲音', zhCN: '声音'),
    CostContextSection.presets => L.pick(
      en: 'Presets & switches',
      zhTW: '預設開關',
      zhCN: '预设开关',
    ),
    CostContextSection.rp => L.pick(
      en: 'RP settings',
      zhTW: 'RP 設定',
      zhCN: 'RP 设置',
    ),
  };
}

class CostContextScreen extends StatelessWidget {
  const CostContextScreen({super.key, required this.section});

  final CostContextSection section;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
    title: section.title,
    child: CostContextSectionBody(section: section),
  );
}

/// 一個子項的內容本體，不含頁面外殼：可以自成一頁，也可以在側邊欄直接展開。
class CostContextSectionBody extends StatefulWidget {
  const CostContextSectionBody({super.key, required this.section});

  final CostContextSection section;

  @override
  State<CostContextSectionBody> createState() => _CostContextSectionBodyState();
}

class _CostContextSectionBodyState extends State<CostContextSectionBody> {
  bool _globalRpEnabled = false;
  bool _signatureEnabled = true;
  bool _settingsLoaded = false;
  bool _conciseMode = false;
  bool _freeformMode = false;
  int _freeformMaxLines = 8;
  static const int _freeformMinLines = 2;
  static const int _freeformMaxLinesLimit = 30;
  bool _splitReply = false;
  bool _splitNatural = true;
  bool _splitAdaptive = false;
  ThinkingDisplay _thinkingDisplay = ThinkingDisplay.off;
  bool _timelineEnabled = true;
  bool _freeDiaryEnabled = false;
  bool _selfNotesEnabled = true;
  ToolFeatureState _toolFeatures = const ToolFeatureState();
  List<FeatureModulePreset> _featurePresets = const <FeatureModulePreset>[];
  String _activeFeaturePresetId = '';
  Future<void> _featureWrites = Future<void>.value();
  int _featureSerial = 0;

  /// 摘要模型換過就加一：同頁的摘要觸發換 key 重讀。
  int _modelRevision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSettings());
  }

  Future<void> _loadSettings() async {
    final results = await Future.wait<Object>(<Future<Object>>[
      ContextModeSettings.getGlobalRpEnabled(),
      CharacterSignatureSettings.isEnabled(),
      ToolFeatureSettings.load(),
      ApiSettings.getConciseMode(),
      ApiSettings.getFreeformMode(),
      MemorySettings.getSplitReply(),
      MemorySettings.getTimelineEnabled(),
      MemorySettings.getSelfNotesEnabled(),
      ToolFeatureSettings.loadPresets(),
      ToolFeatureSettings.getActivePresetId(),
      MemorySettings.getSplitReplyNatural(),
      MemorySettings.getSplitReplyAdaptive(),
      MemorySettings.getFreeDiaryEnabled(),
      ApiSettings.getThinkingDisplay(),
      // 保持最後一項：下面用 results.last 取。
      ApiSettings.getFreeformMaxLines(),
    ]);
    if (!mounted) return;
    setState(() {
      _globalRpEnabled = results[0] as bool;
      _signatureEnabled = results[1] as bool;
      _toolFeatures = results[2] as ToolFeatureState;
      _conciseMode = results[3] as bool;
      _freeformMode = results[4] as bool;
      _freeformMaxLines = (results.last as int).clamp(
        _freeformMinLines,
        _freeformMaxLinesLimit,
      );
      _splitReply = results[5] as bool;
      _timelineEnabled = results[6] as bool;
      _selfNotesEnabled = results[7] as bool;
      _featurePresets = results[8] as List<FeatureModulePreset>;
      _activeFeaturePresetId = results[9] as String;
      _splitNatural = results[10] as bool;
      _splitAdaptive = results[11] as bool;
      _freeDiaryEnabled = results[12] as bool;
      _thinkingDisplay = results[13] as ThinkingDisplay;
      _settingsLoaded = true;
    });
  }

  /// 全域：套用到所有角色（清掉各角色的窗口選擇）。進出手寫會動 control 層，提示重建緩存。
  Future<void> _setThinkingDisplay(ThinkingDisplay display) async {
    final previous = _thinkingDisplay;
    if (previous == display) return;
    setState(() => _thinkingDisplay = display);
    await ApiSettings.setThinkingDisplay(display);
    final touchesHandwritten =
        previous == ThinkingDisplay.handwritten ||
        display == ThinkingDisplay.handwritten;
    if (touchesHandwritten) await _noticeThinkingCacheRebuild();
  }

  Future<void> _editSharedHandwrittenPrompt() async {
    final changed = await showHandwrittenThinkingPromptSheet(context);
    if (changed) await _noticeThinkingCacheRebuild();
  }

  Future<void> _noticeThinkingCacheRebuild() async {
    if (!await MemorySettings.getEnablePromptCaching() || !mounted) return;
    showThemedPillNotice(
      context,
      L.pick(
        en: 'Thinking changed. The next reply will rebuild the cache.',
        zhTW: '思考鏈設定已變更，下一次回覆將中斷目前緩存並重新建立。',
        zhCN: '思考链设置已变更，下一次回复将中断当前缓存并重新建立。',
      ),
    );
  }

  Widget _buildThinkingDisplaySetting() {
    String label(ThinkingDisplay display) => switch (display) {
      ThinkingDisplay.off => L.pick(en: 'Off', zhTW: '關', zhCN: '关'),
      ThinkingDisplay.model => L.pick(en: 'Model', zhTW: '模型', zhCN: '模型'),
      ThinkingDisplay.handwritten => L.pick(
        en: 'Handwritten',
        zhTW: '手寫',
        zhCN: '手写',
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            L.pick(en: 'Thinking', zhTW: '思考鏈', zhCN: '思考链'),
            style: YanciTheme.bodyText.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            L.pick(
              en: 'Off hides thinking, Model shows the model\'s own reasoning, Handwritten has the character write an inner monologue (extra output tokens). Changing it here applies to every character; a chat window can still pick its own afterwards.',
              zhTW:
                  '關＝不顯示；模型＝顯示模型自己的思考；手寫＝角色用自己的口吻寫心聲（額外消耗輸出 tokens）。在這裡改會套用到所有角色；之後窗口裡還能各自再選。',
              zhCN:
                  '关＝不显示；模型＝显示模型自己的思考；手写＝角色用自己的口吻写心声（额外消耗输出 tokens）。在这里改会套用到所有角色；之后窗口里还能各自再选。',
            ),
            style: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary.withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 10),
          SegmentedPill<ThinkingDisplay>(
            key: const ValueKey('settings-thinking-display'),
            values: ThinkingDisplay.values,
            selected: _thinkingDisplay,
            labelOf: label,
            onChanged: _settingsLoaded
                ? (value) => unawaited(_setThinkingDisplay(value))
                : (_) {},
          ),
          _buildNavigationTile(
            icon: Icons.edit_note_rounded,
            title: L.pick(
              en: 'Shared handwritten prompt',
              zhTW: '通用手寫 prompt',
              zhCN: '通用手写 prompt',
            ),
            description: L.pick(
              en: 'Used by characters that have not written their own.',
              zhTW: '沒自己改過的角色都用這份。',
              zhCN: '没自己改过的角色都用这份。',
            ),
            onTap: () => unawaited(_editSharedHandwrittenPrompt()),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleConciseMode(bool value) async {
    setState(() {
      _conciseMode = value;
      if (value) _freeformMode = false;
    });
    await ApiSettings.saveConciseMode(value);
    if (value) await ApiSettings.saveFreeformMode(false);
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleFreeformMode(bool value) async {
    setState(() {
      _freeformMode = value;
      if (value) _conciseMode = false;
    });
    await ApiSettings.saveFreeformMode(value);
    if (value) await ApiSettings.saveConciseMode(false);
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleSplitNatural(bool value) async {
    setState(() => _splitNatural = value);
    await MemorySettings.saveSplitReplyNatural(value);
  }

  Future<void> _ensureBubbleModeForSplit() async {
    if (!YanciTheme.aiBubbleFlat) return;
    YanciTheme.aiBubbleFlat = false;
    await ThemeSettings.saveAiBubbleFlat(false);
    themeNotifier.value++;
    if (mounted) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Switched to bubble mode for multi-bubble replies',
          zhTW: '已自動切換為氣泡模式以支援多氣泡回覆',
          zhCN: '已自动切换为气泡模式以支持多气泡回复',
        ),
      );
    }
  }

  /// 自適應多氣泡與多氣泡回覆互斥；規則在靜態 control 層，會打斷緩存一次。
  Future<void> _toggleSplitAdaptive(bool value) async {
    setState(() {
      _splitAdaptive = value;
      if (value) _splitReply = false;
    });
    await MemorySettings.saveSplitReplyAdaptive(value);
    if (value) {
      await MemorySettings.saveSplitReply(false);
      await _ensureBubbleModeForSplit();
    }
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleSplitReply(bool value) async {
    final adaptiveWasOn = _splitAdaptive;
    setState(() {
      _splitReply = value;
      if (value) _splitAdaptive = false;
    });
    await MemorySettings.saveSplitReply(value);
    if (value && adaptiveWasOn) {
      await MemorySettings.saveSplitReplyAdaptive(false);
    }
    if (value && YanciTheme.aiBubbleFlat) {
      YanciTheme.aiBubbleFlat = false;
      await ThemeSettings.saveAiBubbleFlat(false);
      themeNotifier.value++;
      if (mounted) {
        showThemedPillNotice(
          context,
          L.pick(
            en: 'Switched to bubble mode for multi-bubble replies',
            zhTW: '已自動切換為氣泡模式以支援多氣泡回覆',
            zhCN: '已自动切换为气泡模式以支持多气泡回复',
          ),
        );
      }
    }
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleTimeline(bool value) async {
    setState(() => _timelineEnabled = value);
    await MemorySettings.saveTimelineEnabled(value);
  }

  Future<void> _toggleFreeDiary(bool value) async {
    setState(() => _freeDiaryEnabled = value);
    await MemorySettings.saveFreeDiaryEnabled(value);
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleSelfNotes(bool value) async {
    setState(() => _selfNotesEnabled = value);
    await MemorySettings.saveSelfNotesEnabled(value);
    if (mounted) StaticTokenEstimator.showAfterToggle(context);
  }

  Future<void> _toggleSignature(bool value) async {
    setState(() => _signatureEnabled = value);
    await CharacterSignatureSettings.setEnabled(value);
  }

  /// 排隊寫：連點時後一次接在前一次之後，不會互相蓋掉。
  void _writeFeatures(Future<ToolFeatureState> Function() write) {
    final before = _toolFeatures;
    final serial = ++_featureSerial;
    // 上一次失敗已經自己報過，不該擋住這一次。
    _featureWrites = _featureWrites.onError((_, _) {}).then((_) async {
      final saved = await write();
      final activeId = await ToolFeatureSettings.getActivePresetId();
      if (!mounted) return;
      _noticeFeatureChange(before, saved);
      if (serial != _featureSerial) return;
      setState(() {
        _toolFeatures = saved;
        _activeFeaturePresetId = activeId;
      });
    });
  }

  /// 只把這次點的那一項套到最新存檔上：同一頁的搜尋、天氣等由別的元件存，
  /// 直接寫回整份 [_toolFeatures] 會把它們剛改的值蓋掉。
  void _saveFeatures(FeatureUpdate update) {
    _writeFeatures(
      () async => ToolFeatureSettings.saveState(
        update(await ToolFeatureSettings.load()),
        askPermission: true,
      ),
    );
    setState(() => _toolFeatures = update(_toolFeatures));
  }

  void _noticeFeatureChange(ToolFeatureState before, ToolFeatureState after) {
    final memoryStopped = before.memoryEnabled && !after.memoryEnabled;
    final emotionStopped = before.emotionEnabled && !after.emotionEnabled;
    if (!memoryStopped && !emotionStopped) {
      unawaited(StaticTokenEstimator.showAfterToggle(context));
      return;
    }
    showThemedPillNotice(
      context,
      <String>[
        if (memoryStopped)
          L.pick(
            en: 'TA will stop noting new things. Existing memories stay.',
            zhTW: 'TA 不會再記新的事，以前的都還在。',
            zhCN: 'TA 不会再记新的事，以前的都还在。',
          ),
        if (emotionStopped)
          L.pick(
            en: 'TA\'s mood will stay where it is now.',
            zhTW: 'TA 的心情會停在現在這裡。',
            zhCN: 'TA 的心情会停在现在这里。',
          ),
      ].join('\n'),
      duration: const Duration(seconds: 4),
    );
  }

  void _toggleFeaturePreset(FeatureModulePreset preset) {
    _writeFeatures(() async {
      final active = await ToolFeatureSettings.getActivePresetId();
      return ToolFeatureSettings.activatePreset(
        active == preset.id ? null : preset,
      );
    });
  }

  Future<void> _deleteFeaturePreset(FeatureModulePreset preset) async {
    await ToolFeatureSettings.deletePreset(preset.id);
    final presets = await ToolFeatureSettings.loadPresets();
    final activeId = await ToolFeatureSettings.getActivePresetId();
    if (!mounted) return;
    setState(() {
      _featurePresets = presets;
      _activeFeaturePresetId = activeId;
    });
  }

  Future<void> _openFeaturePresetEditor() async {
    final nameController = TextEditingController();
    var draft = _toolFeatures;
    var applyToRp = false;
    final saved = await showHoltDialog<FeatureModulePreset>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          return AlertDialog(
            backgroundColor: YanciTheme.surfacePanel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(YanciTheme.radiusSheet),
            ),
            title: Text(
              L.pick(en: 'New feature set', zhTW: '新增功能組合', zhCN: '新增功能组合'),
              style: YanciTheme.headingMedium,
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    TextField(
                      controller: nameController,
                      autofocus: true,
                      maxLength: 20,
                      decoration: YanciTheme.themedInputDecoration(
                        hintText: L.pick(
                          en: 'e.g. RP only',
                          zhTW: '例如：RP 專用',
                          zhCN: '例如：RP 专用',
                        ),
                      ),
                    ),
                    HoltSwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        L.pick(
                          en: 'Use automatically in RP mode',
                          zhTW: '在 RP 模式自動套用',
                          zhCN: '在 RP 模式自动应用',
                        ),
                        style: YanciTheme.bodyText,
                      ),
                      value: applyToRp,
                      onChanged: (value) =>
                          setDialogState(() => applyToRp = value),
                    ),
                    if (applyToRp)
                      HoltSwitchListTile(
                        key: const ValueKey('preset-rp-daily-tools'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          L.pick(
                            en: 'Daily-life tools in RP',
                            zhTW: 'RP 中使用日常工具',
                            zhCN: 'RP 中使用日常工具',
                          ),
                          style: YanciTheme.bodyText,
                        ),
                        value: draft.rpDailyLifeToolsEnabled,
                        onChanged: (value) => setDialogState(
                          () => draft = draft.copyWith(
                            rpDailyLifeToolsEnabled: value,
                          ),
                        ),
                      ),
                    FeatureChecklist(
                      state: draft,
                      forRp: applyToRp,
                      onChanged: (update) =>
                          setDialogState(() => draft = update(draft)),
                    ),
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
              ),
              TextButton(
                onPressed: () {
                  final name = nameController.text.trim();
                  if (name.isEmpty) return;
                  Navigator.pop(
                    dialogContext,
                    FeatureModulePreset(
                      id: DateTime.now().microsecondsSinceEpoch.toString(),
                      name: name,
                      state: draft,
                      applyToRp: applyToRp,
                    ),
                  );
                },
                child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
              ),
            ],
          );
        },
      ),
    );
    nameController.dispose();
    if (saved == null) return;
    await ToolFeatureSettings.savePreset(saved);
    final presets = await ToolFeatureSettings.loadPresets();
    if (!mounted) return;
    setState(() => _featurePresets = presets);
  }

  Widget _buildFeaturePresetSection() {
    return Column(
      children: <Widget>[
        for (final preset in <FeatureModulePreset>[
          FeatureModulePreset.memoryOnly,
          ..._featurePresets,
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              identical(preset, FeatureModulePreset.memoryOnly)
                  ? L.pick(en: 'Memory only', zhTW: '只留記憶', zhCN: '只留记忆')
                  : preset.name,
              style: YanciTheme.bodyText,
            ),
            subtitle: identical(preset, FeatureModulePreset.memoryOnly)
                ? Text(
                    L.pick(
                      en: 'Keeps memory and emotion; everything else stops. Turn off to go back.',
                      zhTW: '記憶和情緒座標照常，其他先停。關掉就回到原本的勾選。',
                      zhCN: '记忆和情绪坐标照常，其他先停。关掉就回到原本的勾选。',
                    ),
                    style: YanciTheme.bodySmall.copyWith(
                      color: YanciTheme.textSecondary.withValues(alpha: 0.72),
                    ),
                  )
                : preset.applyToRp
                ? Text(
                    L.pick(en: 'Auto in RP', zhTW: 'RP 自動套用', zhCN: 'RP 自动应用'),
                    style: YanciTheme.bodySmall.copyWith(
                      color: YanciTheme.accent,
                    ),
                  )
                : null,
            // Flutter's Cupertino adaptive switch can paint once with an
            // uninitialised pressed-thumb extension when this selectable row
            // rebuilds during the release animation. Use the Material painter
            // here: the control still follows the active theme and avoids the
            // iOS framework crash in _SwitchPainter.paint.
            // RP 自動套用的組合由系統在 RP 窗口自動生效，手動開關沒有意義
            // （開／關都不影響 RP），所以不顯示開關，只放一個自動標記。
            leading: preset.applyToRp
                ? SizedBox(
                    key: ValueKey<String>('feature-preset-auto-${preset.id}'),
                    width: 48,
                    child: Icon(
                      Icons.auto_mode_rounded,
                      size: 20,
                      color: YanciTheme.accent.withValues(alpha: 0.8),
                    ),
                  )
                : HoltSwitch(
                    key: ValueKey<String>('feature-preset-toggle-${preset.id}'),
                    value: _activeFeaturePresetId == preset.id,
                    activeThumbColor: YanciTheme.accent,
                    onChanged: _settingsLoaded
                        ? (_) => _toggleFeaturePreset(preset)
                        : null,
                  ),
            trailing: identical(preset, FeatureModulePreset.memoryOnly)
                ? null
                : IconButton(
                    tooltip: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                    onPressed: () => unawaited(_deleteFeaturePreset(preset)),
                    icon: const Icon(Icons.delete_outline_rounded, size: 19),
                  ),
          ),
      ],
    );
  }

  Widget _signatureSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Character signature', zhTW: '角色個性簽名', zhCN: '角色个性签名'),
      description: L.pick(
        en: 'Generate one opening and one closing signature per window.',
        zhTW: '每個窗口最多生成開頭與結束各一條，關閉後不再消費。',
        zhCN: '每个窗口最多生成开头与结束各一条，关闭后不再消费。',
      ),
      value: _signatureEnabled,
      onChanged: (value) => unawaited(_toggleSignature(value)),
    );
  }

  Widget _emotionSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Emotion coordinates', zhTW: '情緒座標', zhCN: '情绪坐标'),
      description: L.pick(
        en: 'Inject emotion rules and the current emotional state.',
        zhTW: '注入情緒規則與當前情緒狀態。',
        zhCN: '注入情绪规则与当前情绪状态。',
      ),
      value: _toolFeatures.emotionEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(emotionEnabled: value)),
    );
  }

  Widget _drawSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Draw', zhTW: '畫畫', zhCN: '画画'),
      description: L.pick(
        en: 'Allow the model to generate images.',
        zhTW: '允許模型生成圖片。',
        zhCN: '允许模型生成图片。',
      ),
      value: _toolFeatures.imageGenerationEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(imageGenerationEnabled: value)),
    );
  }

  Widget _shellSwitch() {
    return HelpSwitchTile(
      title: L.pick(
        en: 'Shell Economy Interactions',
        zhTW: '貝殼虛擬幣互動',
        zhCN: '贝壳虚拟币互动',
      ),
      description: L.pick(
        en: 'Show shell balance and allow shop, backpack, scratch-card and transfer interactions.',
        zhTW: '顯示貝殼餘額，並開啟商店、背包、刮刮卡與轉帳互動。',
        zhCN: '显示贝壳余额，并开启商店、背包、刮刮卡与转账互动。',
      ),
      value: _toolFeatures.shellEconomyEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(shellEconomyEnabled: value)),
    );
  }

  Widget _diarySwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Diary', zhTW: '日記', zhCN: '日记'),
      description: L.pick(
        en: 'Allow one optional character diary entry per day in Daily mode.',
        zhTW: '允許角色在日常模式下每天選擇寫一份日記。',
        zhCN: '允许角色在日常模式下每天选择写一份日记。',
      ),
      value: _toolFeatures.diaryEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(diaryEnabled: value)),
    );
  }

  Widget _stickerUseSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Send stickers', zhTW: '傳表情', zhCN: '发表情'),
      description: L.pick(
        en: 'Let the character send stickers from its library.',
        zhTW: '讓角色從自己的表情庫傳表情給你。',
        zhCN: '让角色从自己的表情库发表情给你。',
      ),
      value: _toolFeatures.stickersEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(stickersEnabled: value)),
    );
  }

  Widget _voiceStripSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Voice strips', zhTW: '語音條', zhCN: '语音条'),
      description: L.pick(
        en: 'Let the character reply with voice messages. Needs a voice model.',
        zhTW: '讓角色用語音訊息回你，需要先設定聲音模型。',
        zhCN: '让角色用语音消息回你，需要先设置声音模型。',
      ),
      value: _toolFeatures.voiceStripEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(voiceStripEnabled: value)),
    );
  }

  Widget _greetingSwitch() {
    return HelpSwitchTile(
      title: L.pick(
        en: 'Model-generated home greeting',
        zhTW: '模型輸出問候語',
        zhCN: '模型输出问候语',
      ),
      description: L.pick(
        en: 'Allow the model to leave one short homepage greeting through the hidden <home> marker.',
        zhTW: '允許模型透過隱藏的 <home> 標記在首頁留下短問候語。',
        zhCN: '允许模型通过隐藏的 <home> 标记在首页留下短问候语。',
      ),
      value: _toolFeatures.modelGreetingEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(modelGreetingEnabled: value)),
    );
  }

  Widget _emailSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Write email', zhTW: '撰寫郵件', zhCN: '撰写邮件'),
      description: L.pick(
        en: 'Allow the model to prepare email drafts through the app tool.',
        zhTW: '允許模型使用 App 工具整理並建立郵件草稿。',
        zhCN: '允许模型使用 App 工具整理并建立邮件草稿。',
      ),
      value: _toolFeatures.emailDraftEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(emailDraftEnabled: value)),
    );
  }

  Widget _rpDailyToolsSwitch() {
    return HelpSwitchTile(
      title: L.pick(
        en: 'Daily-life tools in RP',
        zhTW: 'RP 中使用日常工具',
        zhCN: 'RP 中使用日常工具',
      ),
      description: L.pick(
        en: 'RP is a parallel world. When off, shells, shop, transfers, scratch cards, home notes, email drafts, X posts and marriage prompts are not sent in RP windows.',
        zhTW: 'RP 是平行時空。關閉時，RP 窗口不會注入貝殼、商店、轉帳、刮刮卡、首頁便箋、郵件草稿、X 發文與婚姻提示。',
        zhCN: 'RP 是平行时空。关闭时，RP 窗口不会注入贝壳、商店、转账、刮刮卡、首页便笺、邮件草稿、X 发文与婚姻提示。',
      ),
      value: _toolFeatures.rpDailyLifeToolsEnabled,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(rpDailyLifeToolsEnabled: value)),
    );
  }

  Future<void> _setGlobalRp(bool enabled) async {
    await ContextModeSettings.setGlobalRpEnabled(enabled);
    if (!mounted) return;
    setState(() => _globalRpEnabled = enabled);

    final activeCharacterId = await UserSettings.getActiveCharacterId();
    final mode = enabled || activeCharacterId.isEmpty
        ? ContextMode.rp
        : await ContextModeSettings.effectiveMode(activeCharacterId);
    final differs =
        activeCharacterId.isNotEmpty &&
        await ContextModeSettings.latestWindowDiffers(activeCharacterId, mode);
    if (!mounted) return;

    final base = enabled
        ? L.pick(
            en: 'RP mode is on. This changes every character to RP state.',
            zhTW: '已打開RP模式，請注意這會使角色都更改為RP狀態',
            zhCN: '已打开RP模式，请注意这会使角色都更改为RP状态',
          )
        : L.pick(
            en: 'RP mode is off. Back to daily mode.',
            zhTW: '已關閉RP模式，回歸日常狀態',
            zhCN: '已关闭RP模式，回归日常状态',
          );
    final next = !differs
        ? ''
        : enabled
        ? L.pick(
            en: ' Open a new window to begin RP.',
            zhTW: ' 請開啟新窗口進行RP',
            zhCN: ' 请开启新窗口进行RP',
          )
        : L.pick(
            en: ' Open a new window to return to your daily life.',
            zhTW: ' 請開啟新窗口開始你們的日常',
            zhCN: ' 请开启新窗口开始你们的日常',
          );
    showContextModeNotice(context, '$base$next');
  }

  Widget _buildNavigationTile({
    Key? key,
    required IconData icon,
    required String title,
    required String description,
    required VoidCallback onTap,
  }) {
    final ink = PageInk.of(context);
    return ListTile(
      key: key,
      contentPadding: EdgeInsets.zero,
      minTileHeight: 56,
      leading: Icon(icon, color: ink.accent),
      title: Text(
        title,
        style: ink.on(YanciTheme.bodyText).copyWith(fontSize: 14),
      ),
      subtitle: Text(
        description,
        style: YanciTheme.bodySmall.copyWith(
          color: ink.faint(ink.secondary, 0.72),
        ),
      ),
      trailing: Icon(Icons.chevron_right_rounded, color: ink.secondary),
      onTap: onTap,
    );
  }

  /// 不畫框，只用淡線隔開。手風琴與導航列自帶左右留白，原生開關列用 [_inset]
  /// 對齊。
  Widget _rows(List<Widget> rows) {
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < rows.length; index++) ...[
            if (index > 0) const SettingsDivider(),
            rows[index],
          ],
        ],
      ),
    );
  }

  /// 讓小標題的字與 [_inset] 的列左緣對齊（SectionTitle 自帶 4）。
  Widget _title(String title) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: SectionTitle(title),
  );

  Widget _inset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: child,
  );

  /// 自由發揮的建議行數（以前只有預設 8 行、沒有地方改）。
  Widget _buildFreeformLinesStepper() {
    Widget stepButton(IconData icon, int delta, String label) {
      final next = _freeformMaxLines + delta;
      final enabled =
          next >= _freeformMinLines && next <= _freeformMaxLinesLimit;
      return IconButton(
        tooltip: label,
        onPressed: enabled
            ? () {
                setState(() => _freeformMaxLines = next);
                unawaited(ApiSettings.saveFreeformMaxLines(next));
              }
            : null,
        icon: Icon(icon, size: 18),
        color: YanciTheme.accent,
        disabledColor: YanciTheme.textSecondary.withValues(alpha: 0.3),
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      );
    }

    return Padding(
      key: const ValueKey('freeform-max-lines'),
      padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              L.get('settings_freeform_lines'),
              style: YanciTheme.bodySmall.copyWith(
                color: YanciTheme.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ),
          stepButton(
            Icons.remove_rounded,
            -1,
            L.pick(en: 'Fewer lines', zhTW: '減少行數', zhCN: '减少行数'),
          ),
          SizedBox(
            width: 28,
            child: Text(
              '$_freeformMaxLines',
              textAlign: TextAlign.center,
              style: YanciTheme.bodyText.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          stepButton(
            Icons.add_rounded,
            1,
            L.pick(en: 'More lines', zhTW: '增加行數', zhCN: '增加行数'),
          ),
        ],
      ),
    );
  }

  /// 說話方式：精簡／建議行數／分氣泡／思考鏈。
  Widget _buildBehavior() {
    return Column(
      children: [
        HelpSwitchTile(
          title: L.get('settings_concise'),
          description: L.get('settings_concise_desc'),
          value: _conciseMode,
          enabled: _settingsLoaded,
          onChanged: (value) => unawaited(_toggleConciseMode(value)),
        ),
        const SettingsDivider(indent: 0),
        HelpSwitchTile(
          title: L.get('settings_freeform'),
          description: L.get('settings_freeform_desc'),
          value: _freeformMode,
          enabled: _settingsLoaded,
          onChanged: (value) => unawaited(_toggleFreeformMode(value)),
        ),
        if (_freeformMode) _buildFreeformLinesStepper(),
        const SettingsDivider(indent: 0),
        HelpSwitchTile(
          title: L.get('settings_split'),
          description: L.get('settings_split_desc'),
          value: _splitReply,
          enabled: _settingsLoaded,
          onChanged: (value) => unawaited(_toggleSplitReply(value)),
        ),
        if (_splitReply)
          Padding(
            key: const ValueKey('split-natural'),
            padding: const EdgeInsets.only(left: 14),
            child: HelpSwitchTile(
              title: L.get('settings_split_natural'),
              description: L.get('settings_split_natural_desc'),
              value: _splitNatural,
              enabled: _settingsLoaded,
              onChanged: (value) => unawaited(_toggleSplitNatural(value)),
            ),
          ),
        const SettingsDivider(indent: 0),
        HelpSwitchTile(
          key: const ValueKey('split-adaptive'),
          title: L.get('settings_split_adaptive'),
          description: L.get('settings_split_adaptive_desc'),
          value: _splitAdaptive,
          enabled: _settingsLoaded,
          onChanged: (value) => unawaited(_toggleSplitAdaptive(value)),
        ),
        const SettingsDivider(indent: 0),
        _buildThinkingDisplaySetting(),
      ],
    );
  }

  Widget _globalRpSwitch() {
    return KeyedSubtree(
      key: const Key('global_rp_mode_switch'),
      child: HelpSwitchTile(
        title: L.pick(en: 'Global RP mode', zhTW: '全域 RP 模式', zhCN: '全局 RP 模式'),
        description: L.pick(
          en: 'Only new windows change. Existing windows keep their original mode.',
          zhTW: '只影響新窗口；既有窗口保持建立時的模式。',
          zhCN: '只影响新窗口；已有窗口保持创建时的模式。',
        ),
        value: _globalRpEnabled,
        onChanged: (value) => unawaited(_setGlobalRp(value)),
      ),
    );
  }

  Widget _bioClockSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Bio Clock', zhTW: '生物鐘', zhCN: '生物钟'),
      description: L.pick(
        en: _globalRpEnabled
            ? 'Daily mode only; it does not apply to RP. Uses neutral time-of-day and routine cues.'
            : 'Use neutral time-of-day and routine cues in Daily mode.',
        zhTW: _globalRpEnabled
            ? '日常模式專用（RP 不生效）；注入中性時段與作息提示。'
            : '只在日常模式注入中性時段與作息提示。',
        zhCN: _globalRpEnabled
            ? '日常模式专用（RP 不生效）；注入中性时段与作息提示。'
            : '只在日常模式注入中性时段与作息提示。',
      ),
      value: _toolFeatures.bioclockEnabled,
      enabled: _settingsLoaded,
      onChanged: (value) =>
          _saveFeatures((f) => f.copyWith(bioclockEnabled: value)),
    );
  }

  Widget _bodySenseTile() {
    return _buildNavigationTile(
      icon: Icons.favorite_border_rounded,
      title: L.pick(en: 'Body sense', zhTW: '身體感知', zhCN: '身体感知'),
      description: L.pick(
        en: 'Daily mode only. Let characters feel your watch: heart rate, sleep, steps.',
        zhTW: '日常模式專用；讓角色感覺到你手錶上的心跳、睡眠和步數。',
        zhCN: '日常模式专用；让角色感觉到你手表上的心跳、睡眠和步数。',
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const BodySenseScreen())),
    );
  }

  Widget _timelineSwitch() {
    return HelpSwitchTile(
      title: L.pick(en: 'Timeline', zhTW: '時間線', zhCN: '时间线'),
      description: L.pick(
        en: 'Show and inject character timeline context.',
        zhTW: '顯示並注入角色時間線內容。',
        zhCN: '显示并注入角色时间线内容。',
      ),
      value: _timelineEnabled,
      enabled: _settingsLoaded,
      onChanged: (value) => unawaited(_toggleTimeline(value)),
    );
  }

  Widget _freeDiarySwitch() {
    return HelpSwitchTile(
      key: const ValueKey('free-diary-switch'),
      title: L.pick(en: 'Free Diary', zhTW: '自由日記', zhCN: '自由日记'),
      description: L.pick(
        en: !_toolFeatures.diaryEnabled
            ? 'Enable Diary first.'
            : 'Keep diary.write available as a static tool. This replaces the random evening diary prompt.',
        zhTW: !_toolFeatures.diaryEnabled
            ? '需先開啟「日記」。'
            : '將 diary.write 作為靜態工具常駐，並取代晚間隨機日記提示。',
        zhCN: !_toolFeatures.diaryEnabled
            ? '需先开启“日记”。'
            : '将 diary.write 作为静态工具常驻，并取代晚间随机日记提示。',
      ),
      value: _freeDiaryEnabled,
      enabled: _settingsLoaded && _toolFeatures.diaryEnabled,
      onChanged: (value) => unawaited(_toggleFreeDiary(value)),
    );
  }

  Widget _selfNotesSwitch() {
    return HelpSwitchTile(
      title: L.pick(
        en: 'Secretly remembering you',
        zhTW: '偷偷記住你',
        zhCN: '偷偷记住你',
      ),
      description: L.pick(
        en: _globalRpEnabled
            ? 'Daily mode only; it does not apply to RP. Keeps the quiet self-notes panel and prompt.'
            : 'Keep the quiet self-notes panel and prompt.',
        zhTW: _globalRpEnabled
            ? '日常模式專用（RP 不生效）；保留安靜的自我註記面板與提示。'
            : '保留安靜的自我註記面板與提示。',
        zhCN: _globalRpEnabled
            ? '日常模式专用（RP 不生效）；保留安静的自我注记面板与提示。'
            : '保留安静的自我注记面板与提示。',
      ),
      value: _selfNotesEnabled,
      enabled: _settingsLoaded,
      onChanged: (value) => unawaited(_toggleSelfNotes(value)),
    );
  }

  void _refreshModelDependents() => setState(() => _modelRevision++);

  Widget _modelPart(SidebarModelPart part) => SidebarModelSettings(
    key: ValueKey(part),
    part: part,
    onChanged: _refreshModelDependents,
  );

  Widget _behaviorPart(SidebarBehaviorSection section) =>
      SidebarBehaviorSettings(
        key: ValueKey((section, _modelRevision)),
        section: section,
      );

  Widget _featurePart(SidebarFeatureSection section) =>
      SidebarFeatureSettings(key: ValueKey(section), section: section);

  List<Widget> _buildSection() => switch (widget.section) {
    CostContextSection.contextStrategy => [
      _rows([_behaviorPart(SidebarBehaviorSection.cost)]),
    ],
    CostContextSection.talk => [
      _rows([_inset(_buildBehavior()), _inset(_emotionSwitch())]),
    ],
    CostContextSection.memory => [
      _rows([
        const MemoryModeSettings(),
        _modelPart(SidebarModelPart.embedding),
        _inset(_timelineSwitch()),
        _inset(_selfNotesSwitch()),
      ]),
    ],
    CostContextSection.summary => [
      _rows([
        _modelPart(SidebarModelPart.summary),
        _behaviorPart(SidebarBehaviorSection.summary),
      ]),
    ],
    CostContextSection.interactions => [
      _title(L.pick(en: 'Draw', zhTW: '畫畫', zhCN: '画画')),
      _rows([_inset(_drawSwitch()), _modelPart(SidebarModelPart.image)]),
      _title(L.pick(en: 'Diary', zhTW: '日記', zhCN: '日记')),
      _rows([_inset(_diarySwitch()), _inset(_freeDiarySwitch())]),
      _title(L.pick(en: 'Stickers', zhTW: '表情', zhCN: '表情')),
      _rows([
        _inset(_stickerUseSwitch()),
        _featurePart(SidebarFeatureSection.stickerCollect),
        _modelPart(SidebarModelPart.sticker),
      ]),
      _title(L.pick(en: 'Search', zhTW: '搜尋', zhCN: '搜索')),
      _rows([
        _behaviorPart(SidebarBehaviorSection.webSearch),
        _modelPart(SidebarModelPart.search),
      ]),
      _title(L.pick(en: 'Shells', zhTW: '貝殼', zhCN: '贝壳')),
      _rows([_inset(_shellSwitch())]),
      if (IosEventKitService.isSupported || IosCallKitService.isSupported) ...[
        _title(L.pick(en: 'On your phone', zhTW: '用到手機的', zhCN: '用到手机的')),
        _rows([_featurePart(SidebarFeatureSection.phone)]),
      ],
    ],
    CostContextSection.writing => [
      _rows([
        _inset(_signatureSwitch()),
        _inset(_greetingSwitch()),
        _inset(_emailSwitch()),
      ]),
    ],
    CostContextSection.sensing => [
      _rows([
        _inset(_bioClockSwitch()),
        if (BodySenseService.isSupported) _inset(_bodySenseTile()),
        if (WeatherSenseService.isSupported)
          _featurePart(SidebarFeatureSection.weather),
      ]),
    ],
    CostContextSection.voice => [
      _rows([
        _modelPart(SidebarModelPart.voice),
        _inset(_voiceStripSwitch()),
        _featurePart(SidebarFeatureSection.voicePreload),
      ]),
    ],
    CostContextSection.presets => [
      _rows([
        _inset(_buildFeaturePresetSection()),
        _inset(
          _buildNavigationTile(
            key: const ValueKey('add-feature-module-preset'),
            icon: Icons.add_rounded,
            title: L.pick(en: 'Save a preset', zhTW: '存成預設', zhCN: '存成预设'),
            description: L.pick(
              en: 'Pick a set of switches, then apply it with one tap.',
              zhTW: '把一組開關存起來，之後一鍵套用。',
              zhCN: '把一组开关存起来，之后一键套用。',
            ),
            onTap: () => unawaited(_openFeaturePresetEditor()),
          ),
        ),
        _inset(
          FeatureChecklist(
            state: _toolFeatures,
            onChanged: _settingsLoaded ? _saveFeatures : null,
          ),
        ),
      ]),
    ],
    CostContextSection.rp => [
      _rows([
        _inset(_globalRpSwitch()),
        _inset(_rpDailyToolsSwitch()),
        _behaviorPart(SidebarBehaviorSection.worldbook),
      ]),
      _title(L.pick(en: 'RP summary', zhTW: 'RP 摘要', zhCN: 'RP 摘要')),
      _rows([_modelPart(SidebarModelPart.rpSummary)]),
    ],
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _buildSection(),
  );
}
