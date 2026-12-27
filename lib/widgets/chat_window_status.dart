import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/chat_window_stats_service.dart';
import '../services/locale_strings.dart';
import '../services/reasoning_effort.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'chat_model_picker.dart';
import 'dissolve_out.dart';
import 'help_switch_tile.dart';
import '../theme/holt_page_transitions.dart';

double _slowTriplePulse(double value) => math.sin(value * math.pi * 3).abs();

class ChatHeaderModelAttention extends StatefulWidget {
  const ChatHeaderModelAttention({
    super.key,
    required this.child,
    required this.accentColor,
    this.playAttention = false,
    this.onAttentionComplete,
  });

  final Widget child;
  final Color accentColor;
  final bool playAttention;
  final VoidCallback? onAttentionComplete;

  @override
  State<ChatHeaderModelAttention> createState() =>
      _ChatHeaderModelAttentionState();
}

class _ChatHeaderModelAttentionState extends State<ChatHeaderModelAttention>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 3000),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            widget.onAttentionComplete?.call();
          }
        });
    WidgetsBinding.instance.addPostFrameCallback((_) => _startIfNeeded());
  }

  @override
  void didUpdateWidget(covariant ChatHeaderModelAttention oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.playAttention && widget.playAttention) _startIfNeeded();
  }

  void _startIfNeeded() {
    if (!mounted || !widget.playAttention) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onAttentionComplete?.call();
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final pulse = widget.playAttention
            ? _slowTriplePulse(_controller.value)
            : 0.0;
        return Opacity(
          opacity: 0.82 + pulse * 0.18,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              boxShadow: pulse <= 0
                  ? const <BoxShadow>[]
                  : <BoxShadow>[
                      BoxShadow(
                        color: widget.accentColor.withValues(
                          alpha: 0.13 * pulse,
                        ),
                        blurRadius: 10 * pulse,
                        spreadRadius: 0.8 * pulse,
                      ),
                    ],
            ),
            child: child,
          ),
        );
      },
    );
  }
}

/// 頂欄狀態鍵的光學下移量（見 [ChatWindowStatusButton]）。實機看還偏就只調這裡。
const double _statusIconOpticalDrop = 1.5;

class ChatWindowStatusButton extends StatefulWidget {
  const ChatWindowStatusButton({
    super.key,
    required this.color,
    required this.accentColor,
    required this.onPressed,
    this.playAttention = false,
    this.onAttentionComplete,
  });

  final Color color;
  final Color accentColor;
  final VoidCallback onPressed;
  final bool playAttention;
  final VoidCallback? onAttentionComplete;

  @override
  State<ChatWindowStatusButton> createState() => _ChatWindowStatusButtonState();
}

class _ChatWindowStatusButtonState extends State<ChatWindowStatusButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 3000),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            widget.onAttentionComplete?.call();
          }
        });
    WidgetsBinding.instance.addPostFrameCallback((_) => _startIfNeeded());
  }

  @override
  void didUpdateWidget(covariant ChatWindowStatusButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.playAttention && widget.playAttention) {
      _startIfNeeded();
    }
  }

  void _startIfNeeded() {
    if (!mounted || !widget.playAttention) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onAttentionComplete?.call();
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: L.pick(
        en: 'Window model and activity',
        zhTW: '窗口模型與活動',
        zhCN: '窗口模型与活动',
      ),
      child: Tooltip(
        message: L.pick(
          en: 'Window model and activity',
          zhTW: '窗口模型與活動',
          zhCN: '窗口模型与活动',
        ),
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: SizedBox.square(
            dimension: 44,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                final pulse = widget.playAttention
                    ? _slowTriplePulse(_controller.value)
                    : 0.0;
                return Transform.scale(
                  scale: 1 + pulse * 0.055,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: pulse <= 0
                          ? const <BoxShadow>[]
                          : <BoxShadow>[
                              BoxShadow(
                                color: widget.accentColor.withValues(
                                  alpha: 0.16 * pulse,
                                ),
                                blurRadius: 11 * pulse,
                                spreadRadius: 1.5 * pulse,
                              ),
                            ],
                    ),
                    // Cupertino 圖示字形在框裡偏上，左邊返回鍵是 Material 圖示；
                    // 往下補一點，兩顆看起來才在同一條線上。
                    child: Transform.translate(
                      offset: const Offset(0, _statusIconOpticalDrop),
                      child: Icon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 20,
                        color: Color.lerp(
                          widget.color,
                          widget.accentColor,
                          pulse * 0.7,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class ChatWindowStatusSheet extends StatefulWidget {
  const ChatWindowStatusSheet({
    super.key,
    required this.modelName,
    required this.liveTokenCount,
    required this.initialSnapshot,
    required this.loadSnapshot,
    required this.modelEntries,
    required this.currentModelId,
    required this.currentProvider,
    required this.initialReasoningEffort,
    this.initialThinkingDisplay = ThinkingDisplay.off,
    required this.onReasoningEffortChanged,
    this.onThinkingDisplayChanged = _noopThinkingChange,
    this.onEditHandwrittenPrompt,
    required this.onModelSelected,
    required this.onUnavailableProviderSelected,
    required this.onLongScreenshot,
    required this.longScreenshotBusy,
    this.onContinueHere,
    this.groupMemoryIsolated = false,
    this.onGroupMemoryIsolatedChanged,
    this.weatherSenseEnabled = false,
    this.onWeatherSenseChanged,
    this.unhurried = true,
    this.onUnhurriedChanged,
    required this.onEditMemory,
    required this.onArchiveMemory,
    this.colors,
    this.preset,
  });

  final String modelName;
  final int liveTokenCount;
  final ChatWindowStatsSnapshot initialSnapshot;
  final Future<ChatWindowStatsSnapshot> Function() loadSnapshot;
  final List<ChatModelPickerEntry> modelEntries;
  final String currentModelId;
  final String currentProvider;
  final String initialReasoningEffort;
  final ThinkingDisplay initialThinkingDisplay;
  final Future<void> Function(String effort, String provider)
  onReasoningEffortChanged;
  final Future<void> Function(ThinkingDisplay display, String provider)
  onThinkingDisplayChanged;
  static Future<void> _noopThinkingChange(ThinkingDisplay _, String _) async {}
  final VoidCallback? onEditHandwrittenPrompt;
  final Future<void> Function(ChatModelPickerEntry entry) onModelSelected;
  final ValueChanged<ChatModelPickerEntry> onUnavailableProviderSelected;
  final VoidCallback onLongScreenshot;
  final bool longScreenshotBusy;

  /// 「繼續在這聊」；null＝不提供（RP、空窗口）。
  final VoidCallback? onContinueHere;

  /// 「隔離群消息」：開著就不在這個窗口召回群記憶。null＝不提供（RP）。
  final bool groupMemoryIsolated;
  final ValueChanged<bool>? onGroupMemoryIsolatedChanged;

  /// 「天氣感知（隱藏地區）」：單角色開關，跟窗口內快取走。null＝不提供（RP 或非 iOS）。
  final bool weatherSenseEnabled;
  final ValueChanged<bool>? onWeatherSenseChanged;

  /// 「不催你」：單角色開關。null＝不提供（RP 不帶現實時間）。
  final bool unhurried;
  final ValueChanged<bool>? onUnhurriedChanged;
  final Future<void> Function(
    ChatWindowMemoryRecord memory,
    String content,
    String triggers,
  )
  onEditMemory;
  final Future<bool> Function(ChatWindowMemoryRecord memory) onArchiveMemory;

  /// 有自訂聊天背景時的字色與底圖；不給就照主題。
  final AdaptiveSheetColors? colors;
  final BackgroundPreset? preset;

  @override
  State<ChatWindowStatusSheet> createState() => _ChatWindowStatusSheetState();
}

class _ChatWindowStatusSheetState extends State<ChatWindowStatusSheet> {
  late final AdaptiveSheetColors _colors =
      widget.colors ?? AdaptiveSheetColors(null);
  late ChatWindowStatsSnapshot _snapshot = widget.initialSnapshot;
  late String _modelId = widget.currentModelId;
  late String _provider = widget.currentProvider;
  late String _modelName = widget.modelName;
  late String _reasoningEffort = ReasoningEffort.normalize(
    widget.initialReasoningEffort,
  );
  late ThinkingDisplay _thinkingDisplay = widget.initialThinkingDisplay;
  late bool _groupMemoryIsolated = widget.groupMemoryIsolated;
  late bool _weatherSenseEnabled = widget.weatherSenseEnabled;
  late bool _unhurried = widget.unhurried;
  bool _modelExpanded = false;

  int get _displayTokens =>
      math.max(widget.liveTokenCount, _snapshot.recordedTokens);

  // 強度跟思考鏈顯示無關，這裡只標強度。
  String get _reasoningLabel => switch (_reasoningEffort) {
    ReasoningEffort.low => L.pick(en: 'Low', zhTW: '低', zhCN: '低'),
    ReasoningEffort.medium => L.pick(en: 'Medium', zhTW: '中', zhCN: '中'),
    ReasoningEffort.high => L.pick(en: 'High', zhTW: '高', zhCN: '高'),
    _ => L.pick(en: 'Auto', zhTW: '自動', zhCN: '自动'),
  };

  Future<void> _changeReasoningEffort(String effort) async {
    await widget.onReasoningEffortChanged(effort, _provider);
    if (mounted) {
      setState(() => _reasoningEffort = ReasoningEffort.normalize(effort));
    }
  }

  Future<void> _changeThinkingDisplay(ThinkingDisplay display) async {
    await widget.onThinkingDisplayChanged(display, _provider);
    if (mounted) setState(() => _thinkingDisplay = display);
  }

  Future<void> _selectModel(ChatModelPickerEntry entry) async {
    await widget.onModelSelected(entry);
    if (!mounted) return;
    setState(() {
      _modelId = entry.id;
      _provider = entry.provider;
      _modelName = entry.label;
    });
  }

  Future<void> _openMemories() async {
    await showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChatWindowMemorySheet(
        initialMemories: _snapshot.memories,
        onEditMemory: widget.onEditMemory,
        onArchiveMemory: widget.onArchiveMemory,
        colors: _colors,
        preset: widget.preset,
      ),
    );
    final refreshed = await widget.loadSnapshot();
    if (mounted) setState(() => _snapshot = refreshed);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.9;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: _StatusSheetFrame(
        colors: _colors,
        preset: widget.preset,
        themed: (child) => Material(
          color: Colors.transparent,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: YanciTheme.themedOverlaySurface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border(
                top: BorderSide(
                  color: YanciTheme.themedOverlayBorder,
                  width: 0.6,
                ),
              ),
            ),
            child: child,
          ),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: _colors.secondary.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 15),
              InkWell(
                key: const ValueKey('chat-window-model-toggle'),
                borderRadius: BorderRadius.circular(14),
                onTap: widget.modelEntries.isEmpty
                    ? null
                    : () => setState(() => _modelExpanded = !_modelExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          _modelName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YanciTheme.bodyText.copyWith(
                            color: _colors.palette?.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Container(
                        constraints: const BoxConstraints(minWidth: 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _colors.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _reasoningLabel,
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _colors.accent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnimatedRotation(
                        turns: _modelExpanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: _colors.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedCrossFade(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  firstCurve: Curves.easeOutCubic,
                  secondCurve: Curves.easeOutCubic,
                  sizeCurve: Curves.easeOutCubic,
                  crossFadeState: _modelExpanded
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  firstChild: const SizedBox(width: double.infinity),
                  secondChild: SizedBox(
                    width: double.infinity,
                    // 思考鏈三選一比舊開關高一截；選手寫再多一行 prompt 入口。
                    height: math
                        .min(
                          440,
                          184 +
                              (_thinkingDisplay == ThinkingDisplay.handwritten
                                  ? 34
                                  : 0) +
                              widget.modelEntries.length * 68,
                        )
                        .toDouble(),
                    child: ChatModelPickerPanel(
                      entries: widget.modelEntries,
                      currentModelId: _modelId,
                      currentProvider: _provider,
                      initialReasoningEffort: _reasoningEffort,
                      initialThinkingDisplay: _thinkingDisplay,
                      accentColor: _colors.accent,
                      backgroundPalette: _colors.palette,
                      embedded: true,
                      onReasoningEffortChanged: _changeReasoningEffort,
                      onThinkingDisplayChanged: _changeThinkingDisplay,
                      onEditHandwrittenPrompt: widget.onEditHandwrittenPrompt,
                      onModelSelected: _selectModel,
                      onUnavailableProviderSelected:
                          widget.onUnavailableProviderSelected,
                    ),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  if (widget.onContinueHere != null) ...[
                    Expanded(
                      child: _WindowAction(
                        key: const ValueKey('chat-window-continue-here'),
                        icon: Icons.auto_stories_outlined,
                        label: L.pick(
                          en: 'Keep chatting here',
                          zhTW: '繼續在這聊',
                          zhCN: '继续在这聊',
                        ),
                        colors: _colors,
                        onTap: widget.onContinueHere,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 22,
                      color: _colors.secondary.withValues(alpha: 0.2),
                    ),
                  ],
                  Expanded(
                    child: _WindowAction(
                      key: const ValueKey('chat-window-long-screenshot'),
                      icon: Icons.panorama_vertical_outlined,
                      label: L.pick(
                        en: 'Long screenshot',
                        zhTW: '長截圖',
                        zhCN: '长截图',
                      ),
                      colors: _colors,
                      busy: widget.longScreenshotBusy,
                      onTap: widget.onLongScreenshot,
                    ),
                  ),
                ],
              ),
              InkWell(
                key: const ValueKey('chat-window-memories'),
                borderRadius: BorderRadius.circular(14),
                onTap: _openMemories,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          L.pick(
                            en: 'Memories ${_snapshot.memories.length}',
                            zhTW: '記憶 ${_snapshot.memories.length}',
                            zhCN: '记忆 ${_snapshot.memories.length}',
                          ),
                          style: YanciTheme.bodyText.copyWith(
                            color: _colors.palette?.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_forward,
                        size: 14,
                        color: _colors.secondary.withValues(alpha: 0.48),
                      ),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  <String>[
                    '${_formatCount(_displayTokens)} tokens',
                    L.pick(
                      en: '${_snapshot.summaryCount} summaries',
                      zhTW: '摘要 ${_snapshot.summaryCount}',
                      zhCN: '摘要 ${_snapshot.summaryCount}',
                    ),
                    L.pick(
                      en: '${_snapshot.worldbookCount} worldbook',
                      zhTW: '世界書 ${_snapshot.worldbookCount}',
                      zhCN: '世界书 ${_snapshot.worldbookCount}',
                    ),
                    if (_snapshot.cacheReportingAvailable)
                      L.pick(
                        en: '${_snapshot.cacheHitCount} cache hits',
                        zhTW: '快取命中 ${_snapshot.cacheHitCount}',
                        zhCN: '缓存命中 ${_snapshot.cacheHitCount}',
                      ),
                  ].join(' · '),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: _colors.secondary.withValues(alpha: 0.72),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (widget.onGroupMemoryIsolatedChanged != null)
                HelpSwitchTile(
                  palette: _colors.palette,
                  title: L.pick(
                    en: 'Isolate group chats',
                    zhTW: '隔離群消息',
                    zhCN: '隔离群消息',
                  ),
                  description: L.pick(
                    en: 'Off (default): this window may recall group-chat memories when you bring up a group or someone you were in a group with. On: this window only uses your 1v1 memories.',
                    zhTW:
                        '關（預設）＝使用全部記憶：聊到群或一起待過群的人時，會想起群裡的事。開＝這個窗口只用你們 1v1 的記憶。',
                    zhCN:
                        '关（默认）＝使用全部记忆：聊到群或一起待过群的人时，会想起群里的事。开＝这个窗口只用你们 1v1 的记忆。',
                  ),
                  value: _groupMemoryIsolated,
                  onChanged: (value) {
                    setState(() => _groupMemoryIsolated = value);
                    widget.onGroupMemoryIsolatedChanged!(value);
                  },
                ),
              if (widget.onWeatherSenseChanged != null)
                HelpSwitchTile(
                  palette: _colors.palette,
                  title: L.pick(
                    en: 'Weather sense (location hidden)',
                    zhTW: '天氣感知（隱藏地區）',
                    zhCN: '天气感知（隐藏地区）',
                  ),
                  description: L.pick(
                    en: 'Off by default. Reads local sensory weather once per window (no city, coordinates, or IP sent to the model).',
                    zhTW: '預設關閉，僅對這個角色生效。開窗時讀取一次純體感天氣（不傳送城市、座標或 IP，不破緩存）。',
                    zhCN: '默认关闭，仅对这个角色生效。开窗时读取一次纯体感天气（不传送城市、坐标或 IP，不破缓存）。',
                  ),
                  value: _weatherSenseEnabled,
                  onChanged: (value) {
                    setState(() => _weatherSenseEnabled = value);
                    widget.onWeatherSenseChanged!(value);
                  },
                ),
              if (widget.onUnhurriedChanged != null)
                HelpSwitchTile(
                  palette: _colors.palette,
                  key: const ValueKey('window-unhurried'),
                  title: L.pick(en: 'No nagging', zhTW: '不催你', zhCN: '不催你'),
                  description: L.pick(
                    en: 'On by default, for this character only. After “going to shower” they keep a rough sense of how long it takes and will not keep asking. If you ask to be reminded, they still will. Does not break the cache.',
                    zhTW:
                        '預設開啟，僅對這個角色生效。你說去洗澡，角色心裡會估要多久，不會一直問。你請 TA 提醒的，照樣會提醒。不破緩存。',
                    zhCN:
                        '默认开启，仅对这个角色生效。你说去洗澡，角色心里会估要多久，不会一直问。你请 TA 提醒的，照样会提醒。不破缓存。',
                  ),
                  value: _unhurried,
                  onChanged: (value) {
                    setState(() => _unhurried = value);
                    widget.onUnhurriedChanged!(value);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 這個檔的三塊面板共用。底部安全區由各面板自己留，內容才能捲到最底。
class _StatusSheetFrame extends StatelessWidget {
  const _StatusSheetFrame({
    required this.colors,
    required this.preset,
    required this.themed,
    required this.child,
  });

  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;
  final Widget Function(Widget child) themed;
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.removePadding(
    context: context,
    removeBottom: true,
    child: AdaptiveSheetFrame(
      colors: colors,
      preset: preset,
      themed: themed,
      child: child,
    ),
  );
}

class _WindowAction extends StatelessWidget {
  const _WindowAction({
    super.key,
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final AdaptiveSheetColors colors;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: busy ? null : onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          SizedBox.square(
            dimension: 19,
            child: busy
                ? CircularProgressIndicator(
                    strokeWidth: 1.7,
                    color: colors.accent,
                  )
                : Icon(icon, size: 19, color: colors.accent),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodyText.copyWith(
                fontWeight: FontWeight.w500,
                color: busy
                    ? colors.secondary.withValues(alpha: 0.45)
                    : colors.primary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class ChatWindowMemorySheet extends StatefulWidget {
  const ChatWindowMemorySheet({
    super.key,
    required this.initialMemories,
    required this.onEditMemory,
    required this.onArchiveMemory,
    required this.colors,
    this.preset,
  });

  final List<ChatWindowMemoryRecord> initialMemories;
  final Future<void> Function(
    ChatWindowMemoryRecord memory,
    String content,
    String triggers,
  )
  onEditMemory;
  final Future<bool> Function(ChatWindowMemoryRecord memory) onArchiveMemory;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<ChatWindowMemorySheet> createState() => _ChatWindowMemorySheetState();
}

class _ChatWindowMemorySheetState extends State<ChatWindowMemorySheet> {
  late final List<ChatWindowMemoryRecord> _memories =
      List<ChatWindowMemoryRecord>.of(widget.initialMemories);
  int? _busyId;
  int? _dissolvingId;

  Future<void> _edit(ChatWindowMemoryRecord memory) async {
    try {
      final result = await showModalBottomSheet<(String, String)>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _ChatWindowMemoryEditSheet(
          initialContent: memory.content,
          initialTriggers: memory.triggers,
          colors: widget.colors,
          preset: widget.preset,
        ),
      );
      if (result == null || result.$1.trim().isEmpty || !mounted) return;
      setState(() => _busyId = memory.id);
      await widget.onEditMemory(memory, result.$1, result.$2);
      final index = _memories.indexWhere((item) => item.id == memory.id);
      if (index >= 0 && mounted) {
        setState(() {
          _memories[index] = ChatWindowMemoryRecord(
            id: memory.id,
            category: memory.category,
            content: result.$1.trim(),
            triggers: result.$2.trim(),
            isPermanent: memory.isPermanent,
            createdAt: memory.createdAt,
          );
          _busyId = null;
        });
      }
    } finally {
      if (mounted && _busyId == memory.id) setState(() => _busyId = null);
    }
  }

  Future<void> _archive(ChatWindowMemoryRecord memory) async {
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: widget.colors,
      preset: widget.preset,
      title: L.pick(
        en: 'Move to the dusty box?',
        zhTW: '移至積灰的小盒子？',
        zhCN: '移至积灰的小盒子？',
      ),
      message: memory.isPermanent
          ? L.pick(
              en: 'This is a permanent memory. It will leave active recall but can still be restored.',
              zhTW: '這是一條永久記憶。移出活躍召回後仍可從積灰的小盒子恢復。',
              zhCN: '这是一条永久记忆。移出活跃召回后仍可从积灰的小盒子恢复。',
            )
          : L.pick(
              en: 'It will leave active recall and can be restored later.',
              zhTW: '它會離開活躍召回，之後仍可恢復。',
              zhCN: '它会离开活跃召回，之后仍可恢复。',
            ),
      confirmLabel: L.pick(en: 'Move', zhTW: '移出', zhCN: '移出'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyId = memory.id);
    final archived = await widget.onArchiveMemory(memory);
    if (!mounted) return;
    setState(() {
      if (archived) _dissolvingId = memory.id;
      _busyId = null;
    });
    if (!archived) return;
    await Future<void>.delayed(DissolveOut.duration);
    if (!mounted) return;
    setState(() {
      _memories.removeWhere((item) => item.id == memory.id);
      _dissolvingId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final menuStyle = colors.palette == null
        ? null
        : colors.on(YanciTheme.bodyText);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.76,
      minChildSize: 0.48,
      maxChildSize: 0.94,
      builder: (_, scrollController) => _StatusSheetFrame(
        colors: colors,
        preset: widget.preset,
        themed: (child) => Material(
          color: YanciTheme.themedOverlaySurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        child: Column(
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: colors.secondary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      L.pick(
                        en: 'Memories from this window',
                        zhTW: '此窗口已入庫記憶',
                        zhCN: '此窗口已入库记忆',
                      ),
                      style: YanciTheme.headingMedium.copyWith(
                        fontSize: 17,
                        color: colors.palette?.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      Icons.close_rounded,
                      color: colors.palette?.primary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _memories.isEmpty
                  ? Center(
                      child: Text(
                        L.pick(
                          en: 'No confirmed memories from this window',
                          zhTW: '此窗口尚無已確認記憶',
                          zhCN: '此窗口尚无已确认记忆',
                        ),
                        style: YanciTheme.bodyText.copyWith(
                          color: colors.secondary,
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
                      itemCount: _memories.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final memory = _memories[index];
                        final busy = _busyId == memory.id;
                        final tile = Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
                          decoration: BoxDecoration(
                            color: colors.secondary.withValues(alpha: 0.045),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      memory.category.isEmpty
                                          ? L.pick(
                                              en: 'Memory',
                                              zhTW: '記憶',
                                              zhCN: '记忆',
                                            )
                                          : memory.category,
                                      style: YanciTheme.bodySmall.copyWith(
                                        color: colors.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      memory.content,
                                      style: YanciTheme.bodyText.copyWith(
                                        color: colors.palette?.primary,
                                      ),
                                    ),
                                    if (memory.triggers.trim().isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        memory.triggers,
                                        style: YanciTheme.bodySmall.copyWith(
                                          color: colors.secondary.withValues(
                                            alpha: 0.56,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (busy)
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                      color: colors.palette?.primary,
                                    ),
                                  ),
                                )
                              else
                                PopupMenuButton<String>(
                                  iconColor: colors.palette?.secondary,
                                  color:
                                      colors.surface ??
                                      YanciTheme.themedOverlaySurface,
                                  elevation: 0,
                                  shadowColor: Colors.transparent,
                                  surfaceTintColor: Colors.transparent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(
                                      color:
                                          colors.palette?.primary.withValues(
                                            alpha: 0.22,
                                          ) ??
                                          YanciTheme.themedOverlayBorder,
                                      width: 0.6,
                                    ),
                                  ),
                                  onSelected: (value) {
                                    if (value == 'edit') {
                                      _edit(memory);
                                    } else if (value == 'archive') {
                                      _archive(memory);
                                    }
                                  },
                                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                                    PopupMenuItem<String>(
                                      value: 'edit',
                                      child: Text(
                                        L.pick(
                                          en: 'Edit',
                                          zhTW: '編輯',
                                          zhCN: '编辑',
                                        ),
                                        style: menuStyle,
                                      ),
                                    ),
                                    PopupMenuItem<String>(
                                      value: 'archive',
                                      child: Text(
                                        L.pick(
                                          en: 'Move to dusty box',
                                          zhTW: '移至積灰的小盒子',
                                          zhCN: '移至积灰的小盒子',
                                        ),
                                        style: menuStyle,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        );
                        return DissolveOut(
                          key: ValueKey('window-memory-${memory.id}'),
                          dissolving: _dissolvingId == memory.id,
                          child: tile,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatCount(int value) {
  if (value < 1000) return '$value';
  if (value < 1000000) return '${(value / 1000).toStringAsFixed(1)}k';
  return '${(value / 1000000).toStringAsFixed(1)}m';
}

class _ChatWindowMemoryEditSheet extends StatefulWidget {
  const _ChatWindowMemoryEditSheet({
    required this.initialContent,
    required this.initialTriggers,
    required this.colors,
    this.preset,
  });

  final String initialContent;
  final String initialTriggers;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  @override
  State<_ChatWindowMemoryEditSheet> createState() =>
      _ChatWindowMemoryEditSheetState();
}

class _ChatWindowMemoryEditSheetState
    extends State<_ChatWindowMemoryEditSheet> {
  late final TextEditingController _content = TextEditingController(
    text: widget.initialContent,
  );
  late final TextEditingController _triggers = TextEditingController(
    text: widget.initialTriggers,
  );

  @override
  void dispose() {
    _content.dispose();
    _triggers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.colors.palette;
    InputDecoration field(String label) => palette == null
        ? InputDecoration(labelText: label)
        : widget.colors.field(labelText: label);
    final textStyle = palette == null
        ? null
        : YanciTheme.bodyText.copyWith(color: palette.primary);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: AdaptiveSheetFrame(
        colors: widget.colors,
        preset: widget.preset,
        themed: (child) => Material(
          color: YanciTheme.themedOverlaySurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: child,
        ),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: _content,
                minLines: 3,
                maxLines: 8,
                style: textStyle,
                cursorColor: palette?.primary,
                decoration: field(
                  L.pick(en: 'Memory', zhTW: '記憶內容', zhCN: '记忆内容'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _triggers,
                maxLines: 2,
                style: textStyle,
                cursorColor: palette?.primary,
                decoration: field(
                  L.pick(en: 'Recall keywords', zhTW: '召回關鍵詞', zhCN: '召回关键词'),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () =>
                      Navigator.pop(context, (_content.text, _triggers.text)),
                  child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
