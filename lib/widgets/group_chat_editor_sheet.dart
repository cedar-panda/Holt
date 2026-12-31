import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import '../screens/rp_worldbook_screen.dart';
import '../services/background_preset_service.dart';
import '../services/group_chat_engine.dart';
import '../services/locale_strings.dart';
import '../services/settings_manager.dart';
import '../services/user_persona_service.dart';
import '../theme/app_theme.dart';
import '../utils/character_display_name.dart';
import 'adaptive_sheet.dart';
import 'background_size_guard.dart';
import 'chat_backdrop.dart';
import 'context_mode_pill.dart' show SegmentedPill;
import 'gradient_background.dart' show ChatBackgroundPresetScope;
import 'help_switch_tile.dart';
import 'scroll_edge_fade.dart';
import '../theme/holt_page_transitions.dart';

/// [colors]＋[preset]：從有自訂背景的頁面打開時跟著那張背景；不給就照主題。
/// 新建或編輯多模型群聊表單（限制 2～5 名 AI 角色，支援每名角色獨立綁定模型與群內名字）。
Future<GroupChat?> showGroupChatEditorSheet(
  BuildContext context, {
  GroupChat? existing,
  String? activeConversationId,
  required List<Map<String, dynamic>> characters,
  AdaptiveSheetColors? colors,
  BackgroundPreset? preset,
}) {
  return showModalBottomSheet<GroupChat>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // 系統的拖曳關閉會直接 pop、不經過 PopScope，未保存就擋不住；
    // 面板自己接手拖曳，見 _onDragEnd。
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _GroupChatEditorSheet(
      existing: existing,
      activeConversationId: activeConversationId,
      characters: characters,
      colors: colors ?? AdaptiveSheetColors(null),
      preset: preset,
    ),
  );
}

enum _GroupEditorTab { basic, members, rules }

class _ModelChoice {
  const _ModelChoice({
    required this.provider,
    required this.model,
    required this.label,
    required this.subtitle,
  });

  final String provider;
  final String model;
  final String label;
  final String subtitle;
}

class _GroupChatEditorSheet extends StatefulWidget {
  const _GroupChatEditorSheet({
    required this.existing,
    required this.activeConversationId,
    required this.characters,
    required this.colors,
    required this.preset,
  });

  final GroupChat? existing;
  final String? activeConversationId;
  final List<Map<String, dynamic>> characters;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<_GroupChatEditorSheet> createState() => _GroupChatEditorSheetState();
}

class _GroupChatEditorSheetState extends State<_GroupChatEditorSheet> {
  late AdaptiveSheetColors _colors = widget.colors;
  late BackgroundPreset? _preset = widget.preset;
  TextStyle get _small =>
      YanciTheme.bodySmall.copyWith(color: _colors.palette?.secondary);
  Color get _border =>
      _colors.palette?.primary.withValues(alpha: 0.18) ??
      YanciTheme.glassBorder;
  Color get _danger =>
      _colors.palette == null ? Colors.redAccent : _colors.danger;

  /// 規則頁的選項：壓在自訂背景上時不用主題的實色底。
  Widget _choiceChip({
    required Widget label,
    required bool selected,
    required ValueChanged<bool> onSelected,
  }) {
    final palette = _colors.palette;
    return ChoiceChip(
      label: label,
      selected: selected,
      selectedColor: _colors.accent.withValues(alpha: 0.22),
      backgroundColor: palette?.primary.withValues(alpha: 0.06),
      checkmarkColor: palette?.primary,
      labelStyle: palette == null
          ? null
          : _small.copyWith(color: _colors.primary),
      side: palette == null ? null : BorderSide(color: _border, width: 0.7),
      onSelected: onSelected,
    );
  }

  late final TextEditingController _nameCtrl;
  late final TextEditingController _topicCtrl;

  /// user 自己的群暱稱，與「角色可以改我的群暱稱」。
  late final TextEditingController _userNickCtrl;
  bool _allowCharUserNick = true;
  final List<String> _selectedIds = <String>[];
  final Map<String, ({String provider, String model})> _memberRoutes =
      <String, ({String provider, String model})>{};
  final Map<String, TextEditingController> _nicknameCtrls =
      <String, TextEditingController>{};
  final Map<String, SoloMemoryAccessMode> _memberSoloMemoryModes =
      <String, SoloMemoryAccessMode>{};
  final Map<String, GroupTalkativeness> _memberTalkativeness =
      <String, GroupTalkativeness>{};
  final Map<String, GroupContextMode> _memberContextModes =
      <String, GroupContextMode>{};
  final Map<String, bool> _memberUseGroupWorldbook = <String, bool>{};
  ContextMode _chatMode = ContextMode.daily;

  /// 目前展開編輯的成員（一次只展開一位，畫面不會被撐得太長）。
  String? _expandedId;

  /// 沒指定模型時跟這位角色 1v1 的模型；這裡存它的短名，卡片上直接寫出來。
  final Map<String, String> _soloModelLabels = <String, String>{};

  /// 模型清單在哪位成員卡上展開；點設定窗裡別處就收起。
  String? _modelListOpenFor;

  /// 正在原地改群暱稱的成員。
  String? _editingNickId;

  /// 打開了說明的列（`成員ID:列名`）。
  final Set<String> _openHelps = <String>{};

  /// 「加入成員」候選角色預設收起，角色多時不會把設定撐滿。
  bool _addableExpanded = false;
  bool _memberHelpOpen = false;
  int _maxAutoResponders = 2;
  bool _sharedCacheLane = false;
  bool _showModelBadge = true;
  int _summaryInterval = 0;
  int _globalSummaryInterval = 0;
  _GroupEditorTab _activeTab = _GroupEditorTab.basic;
  bool _saving = false;

  /// 打開時的內容；跟現在不同就是還沒保存。
  late final String _savedSnapshot;
  double _dragOffset = 0;
  bool _dragging = false;
  GroupBackgroundConfig _groupBgConfig = const GroupBackgroundConfig.global();
  List<BackgroundPreset> _workshopPresets = const <BackgroundPreset>[];
  bool? _groupThinkingOverride;
  List<_ModelChoice> _modelChoices = const <_ModelChoice>[];

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _topicCtrl = TextEditingController(text: existing?.topic ?? '');
    _userNickCtrl = TextEditingController(text: existing?.userNickname ?? '');
    _allowCharUserNick = existing?.allowCharUserNick ?? true;
    _maxAutoResponders = existing?.maxAutoResponders ?? 2;
    _sharedCacheLane = existing?.sharedCacheLane ?? false;
    _showModelBadge = existing?.showModelBadge ?? true;
    _summaryInterval = existing?.summaryInterval ?? 0;
    _chatMode = existing?.chatMode ?? ContextMode.daily;
    if (existing != null) {
      for (final m in existing.members) {
        if (!_selectedIds.contains(m.characterId)) {
          _selectedIds.add(m.characterId);
          _memberRoutes[m.characterId] = (provider: m.provider, model: m.model);
          _nicknameCtrls[m.characterId] = TextEditingController(
            text: m.groupNickname,
          );
          _memberSoloMemoryModes[m.characterId] = m.soloMemoryMode;
          _memberTalkativeness[m.characterId] = m.talkativeness;
          _memberContextModes[m.characterId] = m.contextMode;
          _memberUseGroupWorldbook[m.characterId] = m.useGroupWorldbook;
        }
      }
    }
    _savedSnapshot = _snapshot();
    _loadModelChoices();
    _loadSoloModelLabels();
    _loadSummaryInterval();
    _loadGroupBackground();
    if (_followsGroupBackground) {
      BackgroundPresetService.revision.addListener(_refreshBackdrop);
    }
  }

  /// 從群聊窗口打開才跟群背景；首頁、角色頁打開的底是首頁那張，換群背景不影響。
  bool get _followsGroupBackground =>
      widget.existing != null && widget.activeConversationId != null;

  Future<void> _refreshBackdrop() async {
    final backdrop = await ChatBackdrop.forGroup(widget.existing!.id);
    if (!mounted) return;
    setState(() {
      _preset = backdrop.preset;
      _colors = AdaptiveSheetColors(
        ChatBackgroundPresetScope.adaptiveColorsFor(
          backdrop.preset,
          backdrop.palette,
        ),
      );
    });
  }

  Future<void> _loadGroupBackground() async {
    final presets = await BackgroundPresetService.loadAll();
    final existingId = widget.existing?.id;
    final config = existingId == null
        ? const GroupBackgroundConfig.global()
        : await BackgroundPresetService.getGroupBackgroundConfig(existingId);
    final thinkingOverride = existingId == null
        ? null
        : await GroupChatEngine.getGroupThinkingOverride(existingId);
    if (!mounted) return;
    setState(() {
      _workshopPresets = presets;
      _groupBgConfig = config;
      _groupThinkingOverride = thinkingOverride;
    });
  }

  String _previewPathForGroupBg() {
    switch (_groupBgConfig.mode) {
      case GroupBackgroundMode.global:
        return '';
      case GroupBackgroundMode.image:
        return _groupBgConfig.imagePath;
      case GroupBackgroundMode.slot:
        final slot = _groupBgConfig.slot;
        if (slot == null) return '';
        final match = _workshopPresets.where((p) => p.slot == slot).firstOrNull;
        if (match == null) return '';
        return match.hasChatImage ? match.chatPath : match.homePath;
    }
  }

  String _labelForGroupBg() {
    switch (_groupBgConfig.mode) {
      case GroupBackgroundMode.global:
        return L.pick(
          en: 'No image, theme color',
          zhTW: '不用圖，主題底色',
          zhCN: '不用图，主题底色',
        );
      case GroupBackgroundMode.slot:
        return L.pick(
          en: 'Theme Workshop · Preset ${_groupBgConfig.slot}',
          zhTW: '主題工坊 · 背景方案 ${_groupBgConfig.slot}',
          zhCN: '主题工坊 · 背景方案 ${_groupBgConfig.slot}',
        );
      case GroupBackgroundMode.image:
        return L.pick(
          en: 'Custom group wallpaper',
          zhTW: '專屬相簿背景圖',
          zhCN: '专属相册背景图',
        );
    }
  }

  Future<void> _openGroupBackgroundPicker() async {
    final availableSlots = _workshopPresets
        .where((p) => p.hasChatImage || p.hasHomeImage)
        .toList(growable: false);
    final existingId = widget.existing?.id;

    await showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AdaptiveSheetFrame(
        colors: _colors,
        preset: _preset,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _colors.secondary.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                L.pick(
                  en: 'Group chat wallpaper',
                  zhTW: '群聊背景圖',
                  zhCN: '群聊背景图',
                ),
                style: _colors.on(YanciTheme.headingMedium),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.format_color_fill_rounded,
                  color: _groupBgConfig.mode == GroupBackgroundMode.global
                      ? _colors.accent
                      : _colors.secondary,
                ),
                title: Text(
                  L.pick(
                    en: 'No image, theme color (default)',
                    zhTW: '不用圖，主題底色（預設）',
                    zhCN: '不用图，主题底色（默认）',
                  ),
                  style: _colors.on(YanciTheme.bodyText),
                ),
                trailing: _groupBgConfig.mode == GroupBackgroundMode.global
                    ? Icon(Icons.check_rounded, color: _colors.accent)
                    : null,
                onTap: () async {
                  if (existingId != null) {
                    await BackgroundPresetService.setGroupBackgroundGlobal(
                      existingId,
                    );
                  }
                  if (mounted) {
                    setState(
                      () =>
                          _groupBgConfig = const GroupBackgroundConfig.global(),
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
              if (availableSlots.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  L.pick(
                    en: 'Theme Workshop presets',
                    zhTW: '套用主題工坊背景槽',
                    zhCN: '套用主题工坊背景槽',
                  ),
                  style: _small.copyWith(color: _colors.secondary),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 76,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: availableSlots.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (_, i) {
                      final preset = availableSlots[i];
                      final imgPath = preset.hasChatImage
                          ? preset.chatPath
                          : preset.homePath;
                      final selected =
                          _groupBgConfig.mode == GroupBackgroundMode.slot &&
                          _groupBgConfig.slot == preset.slot;
                      return GestureDetector(
                        onTap: () async {
                          if (existingId != null) {
                            await BackgroundPresetService.setGroupBackgroundSlot(
                              existingId,
                              preset.slot,
                            );
                          }
                          if (mounted) {
                            setState(
                              () => _groupBgConfig = GroupBackgroundConfig.slot(
                                preset.slot,
                              ),
                            );
                          }
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: Container(
                          width: 60,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected ? _colors.accent : _border,
                              width: selected ? 2 : 0.8,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(
                                  File(imgPath),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: YanciTheme.glassInputBg,
                                    child: const Icon(
                                      Icons.wallpaper_outlined,
                                      size: 18,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.55,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '${preset.slot}',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: _groupBgConfig.mode == GroupBackgroundMode.image
                      ? _colors.accent
                      : _colors.secondary,
                ),
                title: Text(
                  L.pick(
                    en: 'Choose from Photos',
                    zhTW: '從相簿選一張專屬背景圖',
                    zhCN: '从相册选一张专属背景图',
                  ),
                  style: _colors.on(YanciTheme.bodyText),
                ),
                trailing: _groupBgConfig.mode == GroupBackgroundMode.image
                    ? Icon(Icons.check_rounded, color: _colors.accent)
                    : null,
                onTap: () async {
                  final picked = await ImagePicker().pickImage(
                    source: ImageSource.gallery,
                  );
                  if (picked == null || !ctx.mounted) return;
                  if (!await checkBackgroundSize(ctx, picked.path)) return;
                  var savedPath = picked.path;
                  if (existingId != null) {
                    final persisted =
                        await BackgroundPresetService.setGroupBackgroundImage(
                          existingId,
                          picked.path,
                        );
                    if (persisted != null) savedPath = persisted;
                  }
                  if (mounted) {
                    setState(
                      () => _groupBgConfig = GroupBackgroundConfig.image(
                        savedPath,
                      ),
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _loadSummaryInterval() async {
    final cacheOn = await MemorySettings.getCacheWindowSummaryEnabled();
    final contextOn = await MemorySettings.getContextWindowSummaryEnabled();
    final global = cacheOn
        ? await MemorySettings.getCacheSummaryTriggerMessages()
        : contextOn
        ? await MemorySettings.getContextSummaryTriggerMessages()
        : 0;
    if (mounted) setState(() => _globalSummaryInterval = global);
  }

  Future<void> _loadSoloModelLabels() async {
    final globalModel = await ApiSettings.getModel();
    final labels = <String, String>{};
    for (final c in widget.characters) {
      final id = c['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      // 跟 GroupChatEngine.resolveMemberRoute 同一套：1v1 的來源不能用就退回全域。
      final solo = await ApiSettings.getCharacterModelSnapshot(id);
      final model =
          solo != null &&
              await ApiSettings.hasUsableProviderConfiguration(solo.provider)
          ? solo.modelId
          : globalModel;
      labels[id] = GroupChatEngine.shortModelLabel(model);
    }
    if (mounted) setState(() => _soloModelLabels.addAll(labels));
  }

  @override
  void dispose() {
    if (_followsGroupBackground) {
      BackgroundPresetService.revision.removeListener(_refreshBackdrop);
    }
    _nameCtrl.dispose();
    _topicCtrl.dispose();
    _userNickCtrl.dispose();
    for (final ctrl in _nicknameCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _loadModelChoices() async {
    final choices = <_ModelChoice>[
      _ModelChoice(
        provider: '',
        model: '',
        // 顯示時換成「預設：這位 1v1 用的模型」，見 _defaultChoiceLabel。
        label: '',
        subtitle: L.pick(
          en: 'Same model as your 1v1 chat with them',
          zhTW: '跟你們 1v1 單聊用同一個模型',
          zhCN: '跟你们 1v1 单聊用同一个模型',
        ),
      ),
    ];
    final seen = <String>{'::'};

    void addChoice(String provider, String model, String subtitle) {
      final p = provider.trim();
      final m = model.trim();
      if (m.isEmpty) return;
      final key = '$p::$m';
      if (!seen.add(key)) return;
      choices.add(
        _ModelChoice(
          provider: p,
          model: m,
          label: GroupChatEngine.shortModelLabel(m),
          subtitle: subtitle,
        ),
      );
    }

    try {
      final starred = await ApiSettings.getStarredModels();
      for (final modelId in starred) {
        final provider = await ApiSettings.resolveStarredModelProvider(modelId);
        addChoice(
          provider,
          modelId,
          provider.isEmpty ? modelId : '$provider · $modelId',
        );
      }
      final currentProvider = await ApiSettings.getApiProvider();
      final currentModel = await ApiSettings.getModel();
      addChoice(currentProvider, currentModel, '$currentProvider（目前預設）');

      const knownProviders = <String>[
        'claude',
        'gemini',
        'deepseek',
        'xai',
        'openrouter',
        'aihubmix',
        'openai_compatible',
        'vertex_ai',
        'qwen',
      ];
      for (final p in knownProviders) {
        final m = await ApiSettings.getModelForProvider(p);
        if (m.trim().isNotEmpty) {
          addChoice(p, m, '$p · $m');
        }
      }
    } catch (error) {
      debugPrint('群聊模型清單讀取失敗: $error');
    }

    if (mounted) {
      setState(() => _modelChoices = choices);
    }
  }

  void _toggleCharacter(String charId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(charId)) {
        _selectedIds.remove(charId);
        if (_expandedId == charId) _expandedId = null;
      } else {
        if (_selectedIds.length >= GroupChat.maxMembers) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                L.pick(
                  en: 'A group chat can have up to ${GroupChat.maxMembers} characters.',
                  zhTW: '群聊最多只能加入 ${GroupChat.maxMembers} 個角色喔',
                  zhCN: '群聊最多只能加入 ${GroupChat.maxMembers} 个角色哦',
                ),
              ),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
          return;
        }
        _selectedIds.add(charId);
        _memberRoutes.putIfAbsent(charId, () => (provider: '', model: ''));
        _nicknameCtrls.putIfAbsent(charId, TextEditingController.new);
        _memberSoloMemoryModes.putIfAbsent(
          charId,
          () => SoloMemoryAccessMode.discreet,
        );
        _memberTalkativeness.putIfAbsent(
          charId,
          () => GroupTalkativeness.normal,
        );
        _memberContextModes.putIfAbsent(charId, () => GroupContextMode.auto);
        // 剛加入的人直接展開，馬上就能設定。
        _expandedId = charId;
      }
      if (_maxAutoResponders > _selectedIds.length && _selectedIds.isNotEmpty) {
        _maxAutoResponders = _selectedIds.length;
      }
    });
  }

  String _soloMemoryLabel(SoloMemoryAccessMode mode) => switch (mode) {
    SoloMemoryAccessMode.isolated => L.pick(
      en: 'Isolated',
      zhTW: '隔離',
      zhCN: '隔离',
    ),
    SoloMemoryAccessMode.discreet => L.pick(
      en: 'Discreet',
      zhTW: '默契',
      zhCN: '默契',
    ),
    SoloMemoryAccessMode.full => L.pick(en: 'Full', zhTW: '全開', zhCN: '全开'),
  };

  String get _soloMemoryHelp => L.pick(
    en: 'Isolated: never reads your 1v1 memories in this group. Discreet: knows your private story but won\'t spill it in front of others. Full: may bring up your 1v1 memories freely.',
    zhTW:
        '隔離：群裡完全不讀你們 1v1 的記憶。默契：心裡知道你們的事，但在群裡不會說漏嘴。全開：可以在群裡自然提起、主動 cue 你們私下的事。',
    zhCN:
        '隔离：群里完全不读你们 1v1 的记忆。默契：心里知道你们的事，但在群里不会说漏嘴。全开：可以在群里自然提起、主动 cue 你们私下的事。',
  );

  String get _talkativenessHelp => L.pick(
    en: 'Who chimes in more often when nobody is @mentioned: chatty members speak up more, quiet ones rarely cut in. Anyone who is @mentioned always replies.',
    zhTW: '沒人被 @ 時誰比較常主動接話；話多的更常開口、安靜的很少插話；被 @ 到的人不管設哪個都會回。',
    zhCN: '没人被 @ 时谁比较常主动接话；话多的更常开口、安静的很少插话；被 @ 到的人不管设哪个都会回。',
  );

  String get _historyHelp => L.pick(
    en: 'Cache: remembers more and costs less, but the model must support it. Limit: only the latest ${GroupChatEngine.windowHistoryCount} messages, short memory. Auto: picks by whether the model can cache.',
    zhTW:
        '緩存＝記得多、省錢，但要模型支援；限制＝只看最近 ${GroupChatEngine.windowHistoryCount} 條，記性短；自動＝看模型能不能緩存自己選。',
    zhCN:
        '缓存＝记得多、省钱，但要模型支持；限制＝只看最近 ${GroupChatEngine.windowHistoryCount} 条，记性短；自动＝看模型能不能缓存自己选。',
  );

  String _talkativenessLabel(GroupTalkativeness value) => switch (value) {
    GroupTalkativeness.quiet => L.pick(en: 'Quiet', zhTW: '安靜', zhCN: '安静'),
    GroupTalkativeness.normal => L.pick(en: 'Normal', zhTW: '普通', zhCN: '普通'),
    GroupTalkativeness.chatty => L.pick(en: 'Chatty', zhTW: '話多', zhCN: '话多'),
  };

  String _contextModeLabel(GroupContextMode mode) => switch (mode) {
    GroupContextMode.auto => L.pick(en: 'Auto', zhTW: '自動', zhCN: '自动'),
    GroupContextMode.cache => L.pick(en: 'Cache', zhTW: '緩存', zhCN: '缓存'),
    GroupContextMode.window => L.pick(en: 'Limit', zhTW: '限制', zhCN: '限制'),
  };

  /// 按「完成」才會寫入的東西。既有群聊的背景與思考顯示是選了就存，不算在內。
  String _snapshot() => <Object?>[
    _nameCtrl.text.trim(),
    _topicCtrl.text.trim(),
    _userNickCtrl.text.trim(),
    _allowCharUserNick,
    _maxAutoResponders,
    _sharedCacheLane,
    _showModelBadge,
    _summaryInterval,
    _chatMode,
    for (final id in _selectedIds) ...[
      id,
      _memberRoutes[id],
      _nicknameCtrls[id]?.text.trim(),
      _memberSoloMemoryModes[id],
      _memberTalkativeness[id],
      _memberContextModes[id],
      _memberUseGroupWorldbook[id],
    ],
    if (widget.existing == null) ...[
      _groupBgConfig.mode,
      _groupBgConfig.slot,
      _groupBgConfig.imagePath,
      _groupThinkingOverride,
    ],
  ].join('\n');

  /// 點旁邊、返回鍵、往下拖都走這裡：有改動先問，沒有就直接關。
  Future<void> _requestClose() async {
    if (_saving) return;
    if (_snapshot() == _savedSnapshot) {
      Navigator.pop(context);
      return;
    }
    setState(() => _dragOffset = 0);
    final save = await showAdaptiveChoice(
      context: context,
      colors: _colors,
      preset: _preset,
      title: L.pick(en: 'Not saved yet', zhTW: '還沒保存', zhCN: '还没保存'),
      message: L.pick(
        en: 'Your changes will be lost if you leave now. Tap outside to keep editing.',
        zhTW: '現在離開，剛剛改的就沒了。點旁邊可以繼續編輯。',
        zhCN: '现在离开，刚刚改的就没了。点旁边可以继续编辑。',
      ),
      cancelKey: const ValueKey('group-editor-discard'),
      confirmKey: const ValueKey('group-editor-save'),
      cancelLabel: L.pick(en: 'Discard', zhTW: '不保存', zhCN: '不保存'),
      confirmLabel: L.pick(en: 'Save', zhTW: '保存', zhCN: '保存'),
    );
    if (!mounted || save == null) return;
    if (save) {
      await _save();
    } else {
      Navigator.pop(context);
    }
  }

  void _onDragUpdate(DragUpdateDetails details) => setState(() {
    _dragging = true;
    _dragOffset = (_dragOffset + details.delta.dy).clamp(0, double.infinity);
  });

  void _onDragEnd(DragEndDetails details) {
    final close =
        !_saving &&
        (_dragOffset > 140 || details.velocity.pixelsPerSecond.dy > 700);
    setState(() {
      _dragging = false;
      if (!close) _dragOffset = 0;
    });
    if (close) unawaited(_requestClose());
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_selectedIds.length < GroupChat.minMembers) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Please pick at least ${GroupChat.minMembers} characters.',
              zhTW: '請至少選擇 ${GroupChat.minMembers} 個角色來建立群聊',
              zhCN: '请至少选择 ${GroupChat.minMembers} 个角色来创建群聊',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final charById = <String, Map<String, dynamic>>{
        for (final c in widget.characters) (c['id']?.toString() ?? ''): c,
      };
      var name = _nameCtrl.text.trim();
      if (name.isEmpty) {
        final names = _selectedIds
            .map((id) => characterCardDisplayName(charById[id] ?? const {}))
            .where((n) => n.trim().isNotEmpty)
            .take(3)
            .toList();
        name = names.isEmpty ? '群聊' : names.join('、');
      }
      final existing = widget.existing;
      final groupId = existing?.id ?? '';
      final members = <GroupChatMember>[
        for (var i = 0; i < _selectedIds.length; i++)
          GroupChatMember(
            groupId: groupId,
            characterId: _selectedIds[i],
            provider: _memberRoutes[_selectedIds[i]]?.provider ?? '',
            model: _memberRoutes[_selectedIds[i]]?.model ?? '',
            groupNickname: (_nicknameCtrls[_selectedIds[i]]?.text ?? '').trim(),
            soloMemoryMode:
                _memberSoloMemoryModes[_selectedIds[i]] ??
                SoloMemoryAccessMode.discreet,
            talkativeness:
                _memberTalkativeness[_selectedIds[i]] ??
                GroupTalkativeness.normal,
            contextMode:
                _memberContextModes[_selectedIds[i]] ?? GroupContextMode.auto,
            useGroupWorldbook:
                _memberUseGroupWorldbook[_selectedIds[i]] ?? false,
            sortOrder: i,
          ),
      ];
      final saved = existing == null
          ? await DatabaseGroupChatsExtension.createGroupChat(
              name: name,
              topic: _topicCtrl.text.trim(),
              members: members,
              maxAutoResponders: _maxAutoResponders,
              sharedCacheLane: _sharedCacheLane,
              chatMode: _chatMode,
              showModelBadge: _showModelBadge,
            )
          : await DatabaseGroupChatsExtension.updateGroupChat(
              groupId: existing.id,
              name: name,
              topic: _topicCtrl.text.trim(),
              members: members,
              maxAutoResponders: _maxAutoResponders,
              sharedCacheLane: _sharedCacheLane,
              chatMode: _chatMode,
              showModelBadge: _showModelBadge,
            );

      final savedWithUserNick = saved == null
          ? null
          : await DatabaseGroupChatsExtension.updateGroupChatSettings(
              groupId: saved.id,
              userNickname: _userNickCtrl.text,
              allowCharUserNick: _allowCharUserNick,
              summaryInterval: _summaryInterval,
            );
      // 若是編輯既有群聊且修改了群名或某成員的群內名字，寫入群聊事件讓所有角色知曉！
      if (existing != null && saved != null) {
        final persona = await UserPersonaService.selectedPersona();
        final userLabel = persona.displayName.trim().isEmpty
            ? L.pick(en: 'User', zhTW: '你', zhCN: '你')
            : persona.displayName.trim();
        if (existing.name.trim() != saved.name.trim()) {
          await DatabaseGroupChatsExtension.appendGroupRoomEvent(
            groupId: saved.id,
            conversationId: widget.activeConversationId,
            actorName: userLabel,
            eventKind: GroupMessage.eventGroupRename,
            text: L.pick(
              en: '$userLabel renamed the group from "${existing.name}" to "${saved.name}"',
              zhTW: '$userLabel 將群聊名稱從「${existing.name}」改為「${saved.name}」',
              zhCN: '$userLabel 将群聊名称从「${existing.name}」改为「${saved.name}」',
            ),
          );
        }
        final nextUserNick = savedWithUserNick?.userNickname.trim() ?? '';
        if (nextUserNick != existing.userNickname.trim()) {
          await DatabaseGroupChatsExtension.appendGroupRoomEvent(
            groupId: saved.id,
            conversationId: widget.activeConversationId,
            actorName: userLabel,
            eventKind: GroupMessage.eventUserNick,
            text: nextUserNick.isEmpty
                ? L.pick(
                    en: '$userLabel cleared their group nickname',
                    zhTW: '$userLabel 清除了自己的群暱稱',
                    zhCN: '$userLabel 清除了自己的群昵称',
                  )
                : L.pick(
                    en: '$userLabel changed their group nickname to "$nextUserNick"',
                    zhTW: '$userLabel 將自己的群暱稱改為「$nextUserNick」',
                    zhCN: '$userLabel 将自己的群昵称改为「$nextUserNick」',
                  ),
          );
        }
        final oldNickById = <String, String>{
          for (final m in existing.members)
            m.characterId: m.groupNickname.trim(),
        };
        for (final m in saved.members) {
          final prevNick = oldNickById[m.characterId] ?? '';
          final nextNick = m.groupNickname.trim();
          if (prevNick != nextNick) {
            final baseName = characterCardDisplayName(
              charById[m.characterId] ?? const {},
              fallbackName: '角色',
            );
            final eventText = nextNick.isEmpty
                ? L.pick(
                    en: '$userLabel cleared $baseName\'s group nickname (restored to "$baseName")',
                    zhTW: '$userLabel 清除了 $baseName 的群暱稱（恢復為「$baseName」）',
                    zhCN: '$userLabel 清除了 $baseName 的群昵称（恢复为「$baseName」）',
                  )
                : L.pick(
                    en: '$userLabel changed $baseName\'s group nickname to "$nextNick"',
                    zhTW: '$userLabel 將 $baseName 的群暱稱改為「$nextNick」',
                    zhCN: '$userLabel 将 $baseName 的群昵称改为「$nextNick」',
                  );
            await DatabaseGroupChatsExtension.appendGroupRoomEvent(
              groupId: saved.id,
              conversationId: widget.activeConversationId,
              actorName: userLabel,
              eventKind: GroupMessage.eventMemberNick,
              text: eventText,
            );
          }
        }
      }

      final finalGroup = savedWithUserNick ?? saved;
      // 新建群聊時把剛剛在表單裡選好的背景寫入持久化。
      if (widget.existing == null && finalGroup != null) {
        if (_groupBgConfig.mode == GroupBackgroundMode.slot &&
            _groupBgConfig.slot != null) {
          await BackgroundPresetService.setGroupBackgroundSlot(
            finalGroup.id,
            _groupBgConfig.slot!,
          );
        } else if (_groupBgConfig.mode == GroupBackgroundMode.image &&
            _groupBgConfig.imagePath.isNotEmpty) {
          await BackgroundPresetService.setGroupBackgroundImage(
            finalGroup.id,
            _groupBgConfig.imagePath,
          );
        }
        if (_groupThinkingOverride != null) {
          await GroupChatEngine.setGroupThinkingOverride(
            finalGroup.id,
            _groupThinkingOverride,
          );
        }
      }
      if (mounted) Navigator.pop(context, finalGroup);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: _colors,
      preset: _preset,
      title: L.pick(en: 'Delete group chat?', zhTW: '刪除這個群聊？', zhCN: '删除这个群聊？'),
      message: L.pick(
        en: 'All windows, messages, group memories and summaries in "${existing.name}" will be removed. Individual characters and solo chats are untouched.',
        zhTW: '「${existing.name}」內的所有群聊窗口、訊息、群記憶與群摘要都會被刪除，但各角色本身與單聊紀錄不受影響。',
        zhCN: '「${existing.name}」内的所有群聊窗口、消息、群记忆与群摘要都会被删除，但各角色本身与单聊记录不受影响。',
      ),
      cancelLabel: L.get('cancel'),
      confirmLabel: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await DatabaseGroupChatsExtension.deleteGroupChat(existing.id);
    if (mounted) Navigator.pop(context, null);
  }

  Widget _avatar(Map<String, dynamic> row, String name, double radius) {
    final avatarPath = (row['avatar_path']?.toString() ?? '').trim();
    final hasAvatar = avatarPath.isNotEmpty && File(avatarPath).existsSync();
    return CircleAvatar(
      radius: radius,
      backgroundColor: _colors.accent.withValues(alpha: 0.16),
      backgroundImage: hasAvatar ? FileImage(File(avatarPath)) : null,
      child: hasAvatar
          ? null
          : Text(
              name.isNotEmpty ? name.characters.first : '?',
              style: _small.copyWith(
                color: _colors.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }

  /// 一段「標籤 (?)＋撐滿的長膠囊」，1v1 記憶／健談度／歷史／世界書共用。
  Widget _optionBlock<T>({
    required String helpKey,
    required String label,
    required String help,
    required List<T> values,
    required T selected,
    required String Function(T value) labelOf,
    required ValueChanged<T> onSelected,
  }) {
    final helpOpen = _openHelps.contains(helpKey);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: _small.copyWith(color: _colors.secondary)),
              HelpQuestionButton(
                tooltip: help,
                highlighted: helpOpen,
                onPressed: () => setState(() {
                  if (!_openHelps.remove(helpKey)) _openHelps.add(helpKey);
                }),
              ),
            ],
          ),
          if (helpOpen)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                help,
                style: _small.copyWith(
                  fontSize: 11.5,
                  height: 1.45,
                  color: _colors.secondary,
                ),
              ),
            ),
          SegmentedPill<T>(
            values: values,
            selected: selected,
            labelOf: labelOf,
            palette: _colors.palette,
            onChanged: onSelected,
          ),
        ],
      ),
    );
  }

  Widget _choicePill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (selected) return;
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 34, minWidth: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? _colors.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: selected
                  ? _colors.accent.withValues(alpha: 0.55)
                  : _border,
              width: 0.7,
            ),
          ),
          child: Text(
            label,
            style: _small.copyWith(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? _colors.accent : _colors.primary,
            ),
          ),
        ),
      ),
    );
  }

  String _defaultChoiceLabel(String id) {
    final solo = _soloModelLabels[id] ?? '';
    return L.pick(en: 'Default: $solo', zhTW: '預設：$solo', zhCN: '默认：$solo');
  }

  /// 寫出實際模型：指定了就是那個，沒指定就是這位 1v1 用的。
  String _currentModelLabel(String id) {
    final route = _memberRoutes[id] ?? (provider: '', model: '');
    return route.model.isEmpty
        ? _defaultChoiceLabel(id)
        : GroupChatEngine.shortModelLabel(route.model);
  }

  /// 模型小藥丸：點了在下面展開清單；點設定窗裡別處收起。
  Widget _buildModelPicker(String id) {
    final open = _modelListOpenFor == id;
    final current = _memberRoutes[id] ?? (provider: '', model: '');
    return TapRegion(
      onTapOutside: open
          ? (_) => setState(() => _modelListOpenFor = null)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: GestureDetector(
              key: ValueKey<String>('member-model-pill-$id'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _modelListOpenFor = open ? null : id);
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: _colors.accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: _colors.accent.withValues(alpha: 0.35),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.memory_rounded, size: 14, color: _colors.accent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        _currentModelLabel(id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _small.copyWith(
                          fontSize: 12,
                          color: _colors.accent,
                        ),
                      ),
                    ),
                    Icon(
                      open
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 16,
                      color: _colors.accent,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            Container(
              margin: const EdgeInsets.only(top: 6),
              constraints: const BoxConstraints(maxHeight: 240),
              decoration: BoxDecoration(
                color:
                    _colors.palette?.primary.withValues(alpha: 0.06) ??
                    YanciTheme.surfacePanel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _border, width: 0.6),
              ),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final item in _modelChoices)
                    ListTile(
                      dense: true,
                      title: Text(
                        item.model.isEmpty
                            ? _defaultChoiceLabel(id)
                            : item.label,
                        style: _colors
                            .on(YanciTheme.bodyText)
                            .copyWith(
                              fontWeight:
                                  item.provider == current.provider &&
                                      item.model == current.model
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                      ),
                      subtitle: Text(
                        item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _small.copyWith(color: _colors.secondary),
                      ),
                      trailing:
                          item.provider == current.provider &&
                              item.model == current.model
                          ? Icon(
                              Icons.check_rounded,
                              color: _colors.accent,
                              size: 18,
                            )
                          : null,
                      onTap: () => setState(() {
                        _memberRoutes[id] = (
                          provider: item.provider,
                          model: item.model,
                        );
                        _modelListOpenFor = null;
                      }),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 名字那行：有群暱稱就寫群暱稱（本名另起一行灰字），點鉛筆原地改，點別處就收。
  Widget _buildNameLine(
    String id,
    String name,
    TextEditingController nickCtrl, {
    required bool expanded,
  }) {
    if (_editingNickId == id) {
      return TapRegion(
        onTapOutside: (_) => setState(() => _editingNickId = null),
        child: TextField(
          key: ValueKey<String>('member-nick-field-$id'),
          controller: nickCtrl,
          autofocus: true,
          maxLength: 18,
          autocorrect: false,
          enableSuggestions: false,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => setState(() => _editingNickId = null),
          style: _colors
              .on(YanciTheme.bodyText)
              .copyWith(color: _colors.primary),
          decoration: _colors
              .field(
                hintText: L.pick(
                  en: 'Group nickname (empty = real name)',
                  zhTW: '群暱稱（留空用本名）',
                  zhCN: '群昵称（留空用本名）',
                ),
              )
              .copyWith(
                counterText: '',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
        ),
      );
    }
    final nick = nickCtrl.text.trim();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            nick.isEmpty ? name : nick,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _sectionStyle,
          ),
        ),
        if (expanded)
          IconButton(
            key: ValueKey<String>('member-nick-edit-$id'),
            tooltip: L.pick(
              en: 'Edit group nickname',
              zhTW: '改群暱稱',
              zhCN: '改群昵称',
            ),
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: () => setState(() => _editingNickId = id),
            icon: Icon(Icons.edit_outlined, size: 15, color: _colors.secondary),
          ),
      ],
    );
  }

  Future<void> _confirmRemoveMember(String id, String name) async {
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: _colors,
      preset: _preset,
      title: L.pick(
        en: 'Remove $name from the group?',
        zhTW: '把 $name 移出群聊？',
        zhCN: '把 $name 移出群聊？',
      ),
      message: L.pick(
        en: 'Takes effect when you tap Done. Past messages and group memories stay.',
        zhTW: '按「完成」後生效；之前的訊息和群記憶都會留著。',
        zhCN: '按「完成」后生效；之前的消息和群记忆都会留着。',
      ),
      cancelLabel: L.get('cancel'),
      confirmLabel: L.pick(en: 'Remove', zhTW: '移出', zhCN: '移出'),
      destructive: true,
    );
    if (confirmed && mounted) _toggleCharacter(id);
  }

  /// 已選成員：收合時一行簡要（目前模型 · 1v1 · 健談度），點開才顯示可調的項目。
  Widget _buildMemberCard(Map<String, dynamic> row, String id) {
    final name = characterCardDisplayName(row, fallbackName: '角色');
    final expanded = _expandedId == id;
    final nickCtrl = _nicknameCtrls.putIfAbsent(id, TextEditingController.new);
    final soloMode =
        _memberSoloMemoryModes[id] ?? SoloMemoryAccessMode.discreet;
    final talk = _memberTalkativeness[id] ?? GroupTalkativeness.normal;
    final contextMode = _memberContextModes[id] ?? GroupContextMode.auto;
    final nick = nickCtrl.text.trim();
    final summary = [
      _currentModelLabel(id),
      '1v1 ${_soloMemoryLabel(soloMode)}',
      _talkativenessLabel(talk),
    ].join(' · ');
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final secondaryStyle = _small.copyWith(
      fontSize: 11.5,
      color: _colors.secondary,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: _colors.accent.withValues(alpha: expanded ? 0.08 : 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _colors.accent.withValues(alpha: expanded ? 0.45 : 0.22),
          width: 0.8,
        ),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              HapticFeedback.selectionClick();
              FocusScope.of(context).unfocus();
              setState(() {
                _expandedId = expanded ? null : id;
                _modelListOpenFor = null;
                _editingNickId = null;
              });
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _avatar(row, name, 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildNameLine(id, name, nickCtrl, expanded: expanded),
                        if (expanded && nick.isNotEmpty)
                          Text(
                            L.pick(
                              en: 'Real name: $name',
                              zhTW: '本名：$name',
                              zhCN: '本名：$name',
                            ),
                            style: secondaryStyle,
                          ),
                        const SizedBox(height: 4),
                        if (expanded)
                          _buildModelPicker(id)
                        else
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: secondaryStyle,
                          ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.expand_more_rounded,
                      color: _colors.secondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !expanded
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _optionBlock<SoloMemoryAccessMode>(
                            helpKey: '$id:solo',
                            label: L.pick(
                              en: '1v1 memory',
                              zhTW: '1v1 記憶',
                              zhCN: '1v1 记忆',
                            ),
                            help: _soloMemoryHelp,
                            values: SoloMemoryAccessMode.values,
                            selected: soloMode,
                            labelOf: _soloMemoryLabel,
                            onSelected: (v) =>
                                setState(() => _memberSoloMemoryModes[id] = v),
                          ),
                          _optionBlock<GroupTalkativeness>(
                            helpKey: '$id:talk',
                            label: L.pick(
                              en: 'Talkativeness',
                              zhTW: '健談度',
                              zhCN: '健谈度',
                            ),
                            help: _talkativenessHelp,
                            values: GroupTalkativeness.values,
                            selected: talk,
                            labelOf: _talkativenessLabel,
                            onSelected: (v) =>
                                setState(() => _memberTalkativeness[id] = v),
                          ),
                          _optionBlock<GroupContextMode>(
                            helpKey: '$id:history',
                            label: L.pick(
                              en: 'History',
                              zhTW: '歷史',
                              zhCN: '历史',
                            ),
                            help: _historyHelp,
                            values: GroupContextMode.values,
                            selected: contextMode,
                            labelOf: _contextModeLabel,
                            onSelected: (v) =>
                                setState(() => _memberContextModes[id] = v),
                          ),
                          if (_chatMode == ContextMode.rp)
                            _optionBlock<bool>(
                              helpKey: '$id:worldbook',
                              label: L.pick(
                                en: 'Worldbook',
                                zhTW: '世界書',
                                zhCN: '世界书',
                              ),
                              help: L.pick(
                                en: 'Group book: this member reads the group worldbook; their own stays untouched.',
                                zhTW: '選群世界書：這位改讀群的那本，自己原本那本保留，隨時切回。',
                                zhCN: '选群世界书：这位改读群的那本，自己原本那本保留，随时切回。',
                              ),
                              values: const <bool>[false, true],
                              selected: _memberUseGroupWorldbook[id] ?? false,
                              labelOf: (useGroup) => useGroup
                                  ? L.pick(
                                      en: 'Group book',
                                      zhTW: '群世界書',
                                      zhCN: '群世界书',
                                    )
                                  : L.pick(
                                      en: 'Window\'s',
                                      zhTW: '跟窗口',
                                      zhCN: '跟窗口',
                                    ),
                              onSelected: (v) => setState(
                                () => _memberUseGroupWorldbook[id] = v,
                              ),
                            ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                foregroundColor: _danger,
                              ),
                              onPressed: () => _confirmRemoveMember(
                                id,
                                nick.isEmpty ? name : nick,
                              ),
                              icon: const Icon(
                                Icons.person_remove_alt_1_outlined,
                                size: 16,
                              ),
                              label: Text(
                                L.pick(
                                  en: 'Remove from group',
                                  zhTW: '移除群聊',
                                  zhCN: '移除群聊',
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
    );
  }

  /// 還沒加入的角色：頭像膠囊，點一下加入。
  Widget _buildAddableChip(Map<String, dynamic> row, String id) {
    final name = characterCardDisplayName(row, fallbackName: '角色');
    final full = _selectedIds.length >= GroupChat.maxMembers;
    return Semantics(
      button: true,
      label: L.pick(en: 'Add $name', zhTW: '加入 $name', zhCN: '加入 $name'),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleCharacter(id),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Opacity(
              opacity: full ? 0.45 : 1,
              child: Container(
                height: 36,
                padding: const EdgeInsets.only(left: 4, right: 12),
                decoration: BoxDecoration(
                  color:
                      _colors.palette?.primary.withValues(alpha: 0.07) ??
                      YanciTheme.glassWhite.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: _border, width: 0.6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _avatar(row, name, 14),
                    const SizedBox(width: 6),
                    Text(name, style: _small.copyWith(color: _colors.primary)),
                    const SizedBox(width: 4),
                    Icon(Icons.add_rounded, size: 15, color: _colors.accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 建群時選日常或 RP，放在最上面。改了模式，群聊頁會開新窗口，舊窗口保留。
  List<Widget> _buildModeSection() {
    final existing = widget.existing;
    final changed = existing != null && existing.chatMode != _chatMode;
    return [
      Row(
        children: [
          Text(
            L.pick(en: 'Mode', zhTW: '模式', zhCN: '模式'),
            style: _sectionStyle,
          ),
          const SizedBox(width: 12),
          for (final mode in ContextMode.values) ...[
            _choicePill(
              label: mode == ContextMode.rp
                  ? 'RP'
                  : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
              selected: _chatMode == mode,
              onTap: () => setState(() => _chatMode = mode),
            ),
            const SizedBox(width: 8),
          ],
          const Spacer(),
          if (existing != null && _chatMode == ContextMode.rp)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: _colors.palette?.primary,
              ),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RpWorldbookScreen(
                    characterId: existing.worldbookOwnerId,
                    continuityId: GroupChat.worldbookContinuityId,
                  ),
                ),
              ),
              icon: const Icon(Icons.menu_book_rounded, size: 16),
              label: Text(L.pick(en: 'Group book', zhTW: '群世界書', zhCN: '群世界书')),
            ),
        ],
      ),
      if (changed)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            L.pick(
              en: 'Changing the mode opens a new window; old windows stay as they are.',
              zhTW: '改了模式會開新窗口，舊窗口保留。',
              zhCN: '改了模式会开新窗口，旧窗口保留。',
            ),
            style: _small.copyWith(color: _colors.accent),
          ),
        ),
    ];
  }

  /// 段落標題與成員名：跟大標題一樣最多放大兩格，且比大標題（18）小一號。
  TextStyle get _sectionStyle => _colors
      .on(YanciTheme.bodyText)
      .copyWith(
        fontSize: 15 * YanciTheme.titleScale,
        fontWeight: FontWeight.w600,
      );

  List<Widget> _buildMemberSection() {
    final rowById = <String, Map<String, dynamic>>{
      for (final c in widget.characters) (c['id']?.toString() ?? ''): c,
    };
    final addable = widget.characters
        .where((c) => !_selectedIds.contains(c['id']?.toString() ?? ''))
        .toList(growable: false);
    final memberHelp = L.pick(
      en: 'Tap a member to set their model, group nickname, memory, talkativeness and history.',
      zhTW: '點成員展開，設定模型、群暱稱、記憶、健談度與歷史送法；各走各的緩存軌道。',
      zhCN: '点成员展开，设置模型、群昵称、记忆、健谈度与历史送法；各走各的缓存轨道。',
    );
    return [
      Row(
        children: [
          Flexible(
            child: Text(
              L.pick(
                en: 'Members (${_selectedIds.length}/${GroupChat.maxMembers})',
                zhTW:
                    '成員（${_selectedIds.length} / ${GroupChat.maxMembers}，至少 ${GroupChat.minMembers} 位）',
                zhCN:
                    '成员（${_selectedIds.length} / ${GroupChat.maxMembers}，至少 ${GroupChat.minMembers} 位）',
              ),
              style: _sectionStyle,
            ),
          ),
          HelpQuestionButton(
            tooltip: memberHelp,
            highlighted: true,
            onPressed: () => setState(() => _memberHelpOpen = !_memberHelpOpen),
          ),
        ],
      ),
      if (_memberHelpOpen)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(memberHelp, style: _small.copyWith(height: 1.45)),
        ),
      for (final id in _selectedIds)
        if (rowById[id] != null) _buildMemberCard(rowById[id]!, id),
      if (addable.isNotEmpty) ...[
        const SizedBox(height: 4),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _addableExpanded = !_addableExpanded);
          },
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L.pick(
                      en: 'Add members (${addable.length})',
                      zhTW: '加入成員（${addable.length}）',
                      zhCN: '加入成员（${addable.length}）',
                    ),
                    style: _small.copyWith(
                      color: _colors.secondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  _addableExpanded
                      ? L.pick(en: 'Collapse', zhTW: '收起', zhCN: '收起')
                      : L.pick(en: 'Expand', zhTW: '展開', zhCN: '展开'),
                  style: _small.copyWith(color: _colors.accent),
                ),
                Icon(
                  _addableExpanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                  color: _colors.accent,
                ),
              ],
            ),
          ),
        ),
        if (_addableExpanded)
          Wrap(
            spacing: 8,
            children: [
              for (final c in addable)
                _buildAddableChip(c, c['id']?.toString() ?? ''),
            ],
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxResponderCap = _selectedIds.isEmpty
        ? GroupChat.maxMembers
        : _selectedIds.length;
    final sheet = Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: AdaptiveSheetFrame(
          colors: _colors,
          preset: _preset,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: _colors.secondary.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.existing == null
                            ? L.pick(
                                en: 'New Multi-Model Group',
                                zhTW: '新建多模型群聊',
                                zhCN: '新建多模型群聊',
                              )
                            : L.pick(
                                en: 'Edit Group Chat',
                                zhTW: '編輯群聊設定',
                                zhCN: '编辑群聊设置',
                              ),
                        style: _colors.on(YanciTheme.headingMedium),
                      ),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: YanciTheme.accent,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      onPressed: _saving ? null : _save,
                      child: Text(L.pick(en: 'Save', zhTW: '完成', zhCN: '完成')),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: _colors.secondary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _border, width: 0.5),
                  ),
                  child: Row(
                    children: [
                      _buildEditorTabPill(
                        _GroupEditorTab.basic,
                        L.pick(en: 'Basic', zhTW: '基本', zhCN: '基本'),
                      ),
                      _buildEditorTabPill(
                        _GroupEditorTab.members,
                        L.pick(
                          en: 'Members (${_selectedIds.length})',
                          zhTW: '成員 (${_selectedIds.length})',
                          zhCN: '成员 (${_selectedIds.length})',
                        ),
                      ),
                      _buildEditorTabPill(
                        _GroupEditorTab.rules,
                        L.pick(en: 'Rules', zhTW: '規則', zhCN: '规则'),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: EdgeFade(
                  axis: Axis.vertical,
                  extent: 40,
                  child: SingleChildScrollView(
                    // 上緣要容得下輸入框浮起來的標籤，否則「群聊名稱」會被捲動區裁掉半截。
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: switch (_activeTab) {
                        _GroupEditorTab.basic => _buildBasicTab(),
                        _GroupEditorTab.members => _buildMemberSection(),
                        _GroupEditorTab.rules => _buildRulesTab(
                          maxResponderCap,
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PopScope(
      // 上拉面板沒有 iOS 右滑返回，一律先攔下來由 _requestClose 決定。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: GestureDetector(
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        child: AnimatedContainer(
          duration: _dragging || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, _dragOffset, 0),
          child: sheet,
        ),
      ),
    );
  }

  Widget _buildEditorTabPill(_GroupEditorTab tab, String label) {
    final selected = _activeTab == tab;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_activeTab == tab) return;
          HapticFeedback.selectionClick();
          setState(() => _activeTab = tab);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: !selected
                ? Colors.transparent
                : _colors.palette?.primary.withValues(alpha: 0.14) ??
                      YanciTheme.surfacePanel,
            borderRadius: BorderRadius.circular(11),
            border: selected
                ? Border.all(
                    color: _colors.accent.withValues(alpha: 0.28),
                    width: 0.6,
                  )
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: _small.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? _colors.accent : _colors.secondary,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBasicTab() {
    return [
      ..._buildModeSection(),
      const SizedBox(height: 16),
      TextField(
        controller: _nameCtrl,
        style: _colors.on(YanciTheme.bodyText),
        cursorColor: _colors.palette?.primary,
        autocorrect: false,
        enableSuggestions: false,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        decoration: _colors.field(
          labelText: L.pick(en: 'Group Name', zhTW: '群聊名稱', zhCN: '群聊名称'),
          hintText: L.pick(
            en: 'e.g. Late-night Hotpot',
            zhTW: '例如：深夜火鍋局（留空會用成員名字自動命名）',
            zhCN: '例如：深夜火锅局（留空会用成员名字自动命名）',
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _topicCtrl,
        style: _colors.on(YanciTheme.bodyText),
        cursorColor: _colors.palette?.primary,
        maxLines: 2,
        decoration: _colors.field(
          labelText: L.pick(
            en: 'Room Context / Topic (optional)',
            zhTW: '群聊背景／主題（選填）',
            zhCN: '群聊背景／主题（选填）',
          ),
          hintText: L.pick(
            en: 'Shared scene or vibe for everyone in this group',
            zhTW: '例如：週末晚上在客廳邊吃火鍋邊聊天',
            zhCN: '例如：周末晚上在客厅边吃火锅边聊天',
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _userNickCtrl,
        style: _colors.on(YanciTheme.bodyText),
        cursorColor: _colors.palette?.primary,
        maxLength: 16,
        decoration: _colors.field(
          labelText: L.pick(
            en: 'My group nickname (optional)',
            zhTW: '我的群暱稱（選填）',
            zhCN: '我的群昵称（选填）',
          ),
          hintText: L.pick(
            en: 'Blank uses your persona name',
            zhTW: '留空用目前身分的名字',
            zhCN: '留空用当前身份的名字',
          ),
        ),
      ),
      HelpSwitchTile(
        title: L.pick(
          en: 'Members can rename me',
          zhTW: '角色可以改我的群暱稱',
          zhCN: '角色可以改我的群昵称',
        ),
        description: L.pick(
          en: 'Members may give you a group nickname when the mood fits (teasing, a pet name). Turn it off to keep yours fixed.',
          zhTW: '氣氛到了角色會幫你取群暱稱（起鬨、取外號）。關掉就固定用你自己設的。',
          zhCN: '气氛到了角色会帮你取群昵称（起哄、取外号）。关掉就固定用你自己设的。',
        ),
        value: _allowCharUserNick,
        onChanged: (value) => setState(() => _allowCharUserNick = value),
      ),
      const SizedBox(height: 12),
      _buildGroupBackgroundRow(),
    ];
  }

  Widget _buildGroupBackgroundRow() {
    final previewPath = _previewPathForGroupBg();
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _openGroupBackgroundPicker,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color:
              _colors.palette?.primary.withValues(alpha: 0.06) ??
              YanciTheme.themedCardBackground(),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _colors.palette == null
                ? YanciTheme.themedCardBorder()
                : _border,
            width: 0.6,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 38,
                height: 38,
                child: previewPath.isNotEmpty && File(previewPath).existsSync()
                    ? Image.file(File(previewPath), fit: BoxFit.cover)
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: _colors.accent.withValues(alpha: 0.12),
                        ),
                        child: Icon(
                          Icons.wallpaper_outlined,
                          size: 18,
                          color: _colors.accent,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L.pick(
                      en: 'Chat wallpaper',
                      zhTW: '聊天室背景圖',
                      zhCN: '聊天室背景图',
                    ),
                    style: _colors
                        .on(YanciTheme.bodyText)
                        .copyWith(fontSize: 13.5, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _labelForGroupBg(),
                    style: _small.copyWith(
                      fontSize: 11.5,
                      color: _colors.secondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: _colors.secondary.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRulesTab(int maxResponderCap) {
    const step = 5;
    const maxInterval = 200;
    final following = _summaryInterval <= 0;
    final shown = following ? _globalSummaryInterval : _summaryInterval;
    return [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L.pick(
                    en: 'Auto summary every',
                    zhTW: '每幾條自動摘要',
                    zhCN: '每几条自动摘要',
                  ),
                  style: _sectionStyle,
                ),
                const SizedBox(height: 2),
                Text(
                  following
                      ? L.pick(
                          en: 'Following the sidebar setting',
                          zhTW: '跟隨側邊欄設定',
                          zhCN: '跟随侧边栏设置',
                        )
                      : L.pick(
                          en: 'This group only · all its windows',
                          zhTW: '這個群自己的 · 所有窗口一起用',
                          zhCN: '这个群自己的 · 所有窗口一起用',
                        ),
                  style: _small.copyWith(color: _colors.secondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: L.pick(en: 'Fewer', zhTW: '少一點', zhCN: '少一点'),
            color: _colors.palette?.primary,
            disabledColor: _colors.palette?.primary.withValues(alpha: 0.35),
            onPressed: shown <= step
                ? null
                : () => setState(
                    () =>
                        _summaryInterval = (shown - step).clamp(0, maxInterval),
                  ),
            icon: const Icon(Icons.remove_rounded, size: 18),
          ),
          Text(
            shown <= 0
                ? L.pick(en: 'Off', zhTW: '關', zhCN: '关')
                : L.pick(en: '$shown', zhTW: '$shown 條', zhCN: '$shown 条'),
            style: _colors
                .on(YanciTheme.bodyText)
                .copyWith(
                  color: following ? _colors.secondary : _colors.accent,
                ),
          ),
          IconButton(
            tooltip: L.pick(en: 'More', zhTW: '多一點', zhCN: '多一点'),
            color: _colors.palette?.primary,
            disabledColor: _colors.palette?.primary.withValues(alpha: 0.35),
            onPressed: shown >= maxInterval
                ? null
                : () => setState(
                    () => _summaryInterval = (shown <= 0 ? 20 : shown + step)
                        .clamp(0, maxInterval),
                  ),
            icon: const Icon(Icons.add_rounded, size: 18),
          ),
          if (!following)
            IconButton(
              tooltip: L.pick(
                en: 'Follow the sidebar again',
                zhTW: '改回跟隨側邊欄',
                zhCN: '改回跟随侧边栏',
              ),
              color: _colors.palette?.primary,
              onPressed: () => setState(() => _summaryInterval = 0),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
            ),
        ],
      ),
      const SizedBox(height: 16),
      Text(
        L.pick(
          en: 'Max members who chime in on their own (when nobody is @mentioned)',
          zhTW: '每輪最多主動接話人數（沒人被 @ 時，按健談度決定誰開口）',
          zhCN: '每轮最多主动接话人数（没人被 @ 时，按健谈度决定谁开口）',
        ),
        style: _sectionStyle,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (var count = 1; count <= maxResponderCap; count++)
            _choiceChip(
              label: Text(
                count == maxResponderCap && count >= 2
                    ? L.pick(
                        en: 'All ($count)',
                        zhTW: '全員 ($count)',
                        zhCN: '全员 ($count)',
                      )
                    : L.pick(en: '$count', zhTW: '$count 人', zhCN: '$count 人'),
              ),
              selected: _maxAutoResponders == count,
              onSelected: (_) => setState(() => _maxAutoResponders = count),
            ),
        ],
      ),
      const SizedBox(height: 14),
      HelpSwitchTile(
        title: L.pick(
          en: 'Share cache between same-model members',
          zhTW: '同模型共用緩存',
          zhCN: '同模型共用缓存',
        ),
        description: L.pick(
          en: 'Members on the same provider and model (and using cache) share one cache, so quiet members stay warm and fewer tokens are rewritten. Trade-off: everyone sees the same neutral history, so voices may blur a little. Turning it on or off rebuilds the cache once.',
          zhTW:
              '來源和模型都一樣、而且走緩存的成員合用一份緩存：潛水的人不會冷掉，別人說的話也不用每人各寫一遍。代價是大家看同一份中立的紀錄，角色口吻可能稍微變淡。開或關都會重建一次緩存。',
          zhCN:
              '来源和模型都一样、而且走缓存的成员合用一份缓存：潜水的人不会冷掉，别人说的话也不用每人各写一遍。代价是大家看同一份中立的记录，角色口吻可能稍微变淡。开或关都会重建一次缓存。',
        ),
        value: _sharedCacheLane,
        onChanged: (value) => setState(() => _sharedCacheLane = value),
      ),
      HelpSwitchTile(
        title: L.pick(en: 'Show model names', zhTW: '顯示模型型號', zhCN: '显示模型型号'),
        description: L.pick(
          en: 'Shows which model each member runs on beside their name. Turn it off for a cleaner chat.',
          zhTW: '在每位成員名字旁標出用的是哪個模型。關掉畫面更乾淨。',
          zhCN: '在每位成员名字旁标出用的是哪个模型。关掉画面更干净。',
        ),
        value: _showModelBadge,
        onChanged: (value) => setState(() => _showModelBadge = value),
      ),
      const SizedBox(height: 14),
      Text(
        L.pick(en: 'Group thinking chain', zhTW: '群聊思考鏈', zhCN: '群聊思考链'),
        style: _colors
            .on(YanciTheme.bodyText)
            .copyWith(fontWeight: FontWeight.w500),
      ),
      const SizedBox(height: 4),
      Text(
        L.pick(
          en: 'Override thinking for this group only; Default follows member 1v1 or global settings.',
          zhTW: '可針對這個群聊單獨開啟或關閉思考鏈；「跟隨預設」沿用成員 1v1 或全域思考設定。',
          zhCN: '可针对这个群聊单独开启或关闭思考链；“跟随默认”沿用成员 1v1 或全局思考设置。',
        ),
        style: _small.copyWith(fontSize: 12, color: _colors.secondary),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final option in <(bool?, String)>[
            (null, L.pick(en: 'Default', zhTW: '跟隨預設', zhCN: '跟随默认')),
            (true, L.pick(en: 'On', zhTW: '開啟', zhCN: '开启')),
            (false, L.pick(en: 'Off', zhTW: '關閉', zhCN: '关闭')),
          ])
            _choiceChip(
              label: Text(option.$2),
              selected: _groupThinkingOverride == option.$1,
              onSelected: (_) async {
                setState(() => _groupThinkingOverride = option.$1);
                final existingId = widget.existing?.id;
                if (existingId != null) {
                  await GroupChatEngine.setGroupThinkingOverride(
                    existingId,
                    option.$1,
                  );
                }
              },
            ),
        ],
      ),
      if (widget.existing != null) ...[
        const SizedBox(height: 18),
        Center(
          child: TextButton(
            key: const ValueKey('group-delete-button'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              foregroundColor: _danger,
            ),
            onPressed: _confirmDelete,
            child: Text(
              L.pick(
                en: 'Delete this group chat',
                zhTW: '刪除這個群聊',
                zhCN: '删除这个群聊',
              ),
            ),
          ),
        ),
      ],
    ];
  }
}
