import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../main.dart' show themeNotifier;
import '../../memory/database.dart';
import '../../services/background_foreground_service.dart';
import '../../services/guide_service.dart';
import '../../services/initial_setup_service.dart';
import '../../services/locale_strings.dart';
import '../../screens/cost_context_screen.dart';
import '../../screens/settings_screen.dart';
import '../../services/settings_manager.dart';
import '../../theme/app_theme.dart';
import '../coin_amount_text.dart';
import '../guide_entry.dart';
import '../page_ink.dart';
import '../shell_coin_icon.dart';
import 'holt_sidebar_shell.dart';
import 'sidebar_visual_tokens.dart';
import '../pressable_scale.dart';
import '../faded_scroll_body.dart';
import '../reveal_when_grown.dart';
import '../scroll_edge_fade.dart';

// UI_SLOT: sidebar_header
// UI_SLOT: sidebar_pages

class HoltControlSidebar extends StatefulWidget {
  const HoltControlSidebar({
    super.key,
    this.guideVisible = false,
    this.guideShowIntro = false,
    this.onGuideTap,
    this.onGuideIntroCompleted,
    this.shellEconomyVisible = false,
    this.shellBalance = 0,
    this.onShopTap,
    this.onBackpackTap,
    this.palette,
  });

  final bool guideVisible;
  final bool guideShowIntro;
  final VoidCallback? onGuideTap;
  final VoidCallback? onGuideIntroCompleted;
  final bool shellEconomyVisible;
  final int shellBalance;
  final VoidCallback? onShopTap;
  final VoidCallback? onBackpackTap;

  /// 側邊欄透出自訂背景時的字色；null＝主題字色。
  final BackgroundForegroundPalette? palette;

  @override
  State<HoltControlSidebar> createState() => _HoltControlSidebarState();
}

class _HoltControlSidebarState extends State<HoltControlSidebar> {
  Color get _accent => widget.palette?.primary ?? SidebarVisualTokens.accent;
  Color get _title => widget.palette?.primary ?? SidebarVisualTokens.itemTitle;
  Color get _subtitle =>
      widget.palette?.secondary ?? SidebarVisualTokens.itemSubtitle;

  bool _setupProgressLoaded = false;
  bool _hasApiConfiguration = false;
  bool _hasUserIdentity = false;
  bool _hasCharacter = false;
  bool _hasFirstReply = false;
  ValueListenable<bool>? _sidebarVisibility;

  /// 目前在側邊欄裡直接攤開的那一項；一次只開一個。
  Object? _openInline;

  @override
  void initState() {
    super.initState();
    // The sidebar can stay mounted while the language is changed from the
    // Settings route.  Listen directly so opening it afterwards never shows
    // the old (usually English) labels until some unrelated rebuild occurs.
    L.localeNotifier.addListener(_handleLocaleChanged);
    themeNotifier.addListener(_handleThemeChanged);
    _loadSetupProgress();
  }

  void _handleLocaleChanged() {
    if (mounted) setState(() {});
  }

  void _handleThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visibility = HoltSidebarShell.maybeOf(context)?.sidebarVisibility;
    if (identical(visibility, _sidebarVisibility)) return;
    _sidebarVisibility?.removeListener(_handleSidebarVisibility);
    _sidebarVisibility = visibility;
    _sidebarVisibility?.addListener(_handleSidebarVisibility);
  }

  void _handleSidebarVisibility() {
    final visible = _sidebarVisibility?.value ?? false;
    // 收起側邊欄就一併收掉展開的項目：設定可能在別頁被改過，下次重讀。
    if (mounted) {
      setState(() {
        if (!visible) _openInline = null;
      });
    }
    if (visible) unawaited(_loadSetupProgress());
  }

  @override
  void dispose() {
    L.localeNotifier.removeListener(_handleLocaleChanged);
    themeNotifier.removeListener(_handleThemeChanged);
    _sidebarVisibility?.removeListener(_handleSidebarVisibility);
    super.dispose();
  }

  Future<void> _loadSetupProgress() async {
    var hasApiConfiguration = false;
    var hasUserIdentity = false;
    var hasCharacter = false;
    var hasFirstReply = false;
    try {
      hasApiConfiguration = await GuideService.hasAnyApiConfiguration();
    } catch (_) {}
    try {
      hasUserIdentity = (await UserSettings.getUserName()).trim().isNotEmpty;
    } catch (_) {}
    try {
      hasCharacter = await InitialSetupService.hasExistingCharacter();
    } catch (_) {}
    try {
      hasFirstReply = await UserSettings.hasFirstChatReplyReceived();
      if (!hasFirstReply) {
        hasFirstReply = await DatabaseHelper.hasAnyAssistantMessage();
        if (hasFirstReply) {
          await UserSettings.markFirstChatReplyReceived();
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _hasApiConfiguration = hasApiConfiguration;
      _hasUserIdentity = hasUserIdentity;
      _hasCharacter = hasCharacter;
      _hasFirstReply = hasFirstReply;
      _setupProgressLoaded = true;
    });
  }

  Future<void> _continueSetup() async {
    if (_hasUserIdentity && _hasCharacter && _hasApiConfiguration) {
      HoltSidebarShell.of(context).close();
      return;
    }
    final route = !_hasUserIdentity
        ? '/user_profile'
        : !_hasCharacter
        ? '/character'
        : '/api_settings';
    HoltSidebarShell.of(context).close();
    await Navigator.of(context).pushNamed(route);
    await _loadSetupProgress();
  }

  Widget _setupProgressCard() {
    if (!_setupProgressLoaded ||
        (_hasApiConfiguration &&
            _hasUserIdentity &&
            _hasCharacter &&
            _hasFirstReply)) {
      return const SizedBox.shrink();
    }
    final missingCount = <bool>[
      _hasUserIdentity,
      _hasCharacter,
      _hasApiConfiguration,
      _hasFirstReply,
    ].where((done) => !done).length;
    final accent = _accent;

    Widget item(bool done, String label) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 15,
            color: done
                ? accent
                : _subtitle.withValues(alpha: 0.72),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              style: YanciTheme.bodySmall.copyWith(
                color: done
                    ? _subtitle
                    : _title,
                fontSize: 11.5,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: Semantics(
        button: true,
        label: L.pick(
          en: '$missingCount setup steps remaining',
          zhTW: '還有 $missingCount 個設定步驟',
          zhCN: '还有 $missingCount 个设置步骤',
        ),
        child: InkWell(
          key: const ValueKey('sidebar-setup-progress'),
          borderRadius: BorderRadius.circular(14),
          onTap: _continueSetup,
          child: Container(
            padding: const EdgeInsets.fromLTRB(13, 11, 12, 11),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: accent.withValues(alpha: 0.24),
                width: 0.7,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        L.pick(
                          en: 'Finish setting up Holt',
                          zhTW: '完成 Holt 初次設定',
                          zhCN: '完成 Holt 初次设置',
                        ),
                        style: YanciTheme.bodyText.copyWith(
                          color: _title,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      L.pick(
                        en: '$missingCount left',
                        zhTW: '還差 $missingCount 步',
                        zhCN: '还差 $missingCount 步',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        color: accent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                item(
                  _hasUserIdentity,
                  L.pick(en: 'Your identity', zhTW: '你的身分', zhCN: '你的身份'),
                ),
                item(
                  _hasCharacter,
                  L.pick(en: 'Your first TA', zhTW: '第一位 TA', zhCN: '第一位 TA'),
                ),
                item(
                  _hasApiConfiguration,
                  L.pick(en: 'Connect a model', zhTW: '連接聊天模型', zhCN: '连接聊天模型'),
                ),
                item(
                  _hasFirstReply,
                  L.pick(
                    en: 'Receive the first reply',
                    zhTW: '收到第一則回覆',
                    zhCN: '收到第一则回复',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const double _horizontalInset = 20;

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(
      _horizontalInset,
      20,
      _horizontalInset,
      4,
    ),
    child: Row(
      children: [
        Text(
          title,
          style: YanciTheme.bodySmall.copyWith(
            color: _accent,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Divider(
            height: 1,
            thickness: 0.8,
            color: _accent.withValues(alpha: 0.32),
          ),
        ),
      ],
    ),
  );

  /// 固定兩欄、每行一樣高；單數時最後一格留空，第二欄才會整條對齊。
  Widget _grid(List<_SidebarEntry> entries) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: _horizontalInset - 8),
    child: Column(
      children: [
        for (var i = 0; i < entries.length; i += 2) ...[
          Row(
            children: [
              Expanded(child: _cell(entries[i])),
              Expanded(
                child: i + 1 < entries.length
                    ? _cell(entries[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          _inlineBody(entries.skip(i).take(2)),
        ],
      ],
    ),
  );

  /// 這一行裡被點開的項目，內容攤在整行下面，用滿兩欄寬。
  Widget _inlineBody(Iterable<_SidebarEntry> row) {
    final open = row.where((e) => _isOpen(e)).firstOrNull;
    return RevealWhenGrown(
      trigger: open?.inlineId,
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: open == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey(open.inlineId),
                padding: const EdgeInsets.only(bottom: 10),
                // 攤開的設定跟設定頁共用，在這裡跟著側邊欄的字色。
                child: PageInk(palette: widget.palette, child: open.inline!()),
              ),
      ),
    );
  }

  bool _isOpen(_SidebarEntry entry) =>
      entry.inlineId != null && entry.inlineId == _openInline;

  void _handleTap(_SidebarEntry entry) {
    HapticFeedback.lightImpact();
    if (entry.inlineId != null) {
      setState(() => _openInline = _isOpen(entry) ? null : entry.inlineId);
      return;
    }
    HoltSidebarShell.of(context).close();
    entry.open!();
  }

  Widget _cell(_SidebarEntry entry) => PressableScale(
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _handleTap(entry),
        child: Container(
          height: 44,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // 英文名稱較長，放不下就略縮，不截斷。
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              entry.label,
              style: YanciTheme.bodyText.copyWith(
                color: _isOpen(entry)
                    ? _accent
                    : _title,
                fontSize: 14,
                fontWeight: _isOpen(entry) ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  void _push(Widget page) => unawaited(
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
  );

  _SidebarEntry _page(CostContextSection section) => _SidebarEntry(
    section.title,
    open: () => _push(CostContextScreen(section: section)),
  );

  /// 只有兩三項的：不開頁，直接在側邊欄裡攤開。
  _SidebarEntry _inline(CostContextSection section) => _SidebarEntry.inline(
    section.title,
    inlineId: section,
    inline: () => CostContextSectionBody(section: section),
  );

  _SidebarEntry _appPage(SettingsSection section) => _SidebarEntry(
    section.title,
    open: () => _push(SettingsScreen(section: section)),
  );

  List<Widget> _entries() => [
    _heading(L.pick(en: 'Models', zhTW: '模型', zhCN: '模型')),
    _grid([
      _SidebarEntry(
        L.pick(en: 'Chat model', zhTW: '聊天模型', zhCN: '聊天模型'),
        open: () => Navigator.of(context).pushNamed('/api_settings'),
      ),
      _SidebarEntry(
        L.pick(en: 'Usage', zhTW: '用量', zhCN: '用量'),
        open: () => Navigator.of(context).pushNamed('/usage'),
      ),
    ]),
    _heading(L.pick(en: 'Talk & memory', zhTW: '交流與記憶', zhCN: '交流与记忆')),
    _grid([
      // 開頁的排一行、直接展開的排一行（下面幾組同理）。
      _page(CostContextSection.talk),
      _page(CostContextSection.memory),
      _inline(CostContextSection.contextStrategy),
      _inline(CostContextSection.summary),
    ]),
    _heading('RP'),
    _grid([
      _SidebarEntry(
        L.pick(en: 'Details', zhTW: '詳細設定', zhCN: '详细设置'),
        open: () =>
            _push(const CostContextScreen(section: CostContextSection.rp)),
      ),
    ]),
    _heading(L.pick(en: 'What TA can do', zhTW: 'TA 會做的事', zhCN: 'TA 会做的事')),
    _grid([
      _page(CostContextSection.interactions),
      _page(CostContextSection.voice),
      _inline(CostContextSection.sensing),
      _inline(CostContextSection.writing),
    ]),
    _heading(L.pick(en: 'App', zhTW: 'App 設定', zhCN: 'App 设置')),
    _grid([
      _page(CostContextSection.presets),
      _appPage(SettingsSection.language),
      _appPage(SettingsSection.guide),
      _appPage(SettingsSection.storage),
      _SidebarEntry.inline(
        SettingsSection.notifications.title,
        inlineId: SettingsSection.notifications,
        inline: () =>
            const SettingsSectionBody(section: SettingsSection.notifications),
      ),
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final accent = _accent;

    return SafeArea(
      // only pad top — bottom handled by ListView padding
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // UI_SLOT: sidebar_header
          if (widget.guideVisible || widget.shellEconomyVisible)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.guideVisible)
                    // UI_SLOT: sidebar_guide_entry
                    GuideEntry(
                      showIntro:
                          widget.guideShowIntro &&
                          (HoltSidebarShell.maybeOf(context)?.isDocked ==
                                  true ||
                              (_sidebarVisibility?.value ?? false)),
                      reduceMotion: MediaQuery.disableAnimationsOf(context),
                      color: accent,
                      onIntroCompleted: widget.onGuideIntroCompleted ?? () {},
                      onTap: () {
                        HapticFeedback.lightImpact();
                        HoltSidebarShell.of(context).close();
                        widget.onGuideTap?.call();
                      },
                    ),
                  const Spacer(),
                  if (widget.shellEconomyVisible) ...[
                    // UI_SLOT: sidebar_shell_balance_shop
                    Tooltip(
                      message: L.pick(
                        en: 'Open Shell Shop',
                        zhTW: '點擊餘額進入貝殼商店',
                        zhCN: '点击余额进入贝壳商店',
                      ),
                      child: Semantics(
                        button: true,
                        label: L.pick(
                          en: 'Shell balance ${widget.shellBalance}; open shop',
                          zhTW: '貝殼餘額 ${widget.shellBalance}；進入商店',
                          zhCN: '贝壳余额 ${widget.shellBalance}；进入商店',
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: widget.onShopTap,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ShellCoinIcon(size: 19, color: accent),
                                  const SizedBox(width: 5),
                                  CoinAmountText(
                                    widget.shellBalance,
                                    color: widget.palette?.primary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // UI_SLOT: sidebar_shell_backpack
                    IconButton(
                      tooltip: L.pick(en: 'Backpack', zhTW: '背包', zhCN: '背包'),
                      onPressed: widget.onBackpackTap,
                      icon: const Icon(Icons.backpack_outlined, size: 20),
                      color: accent.withValues(alpha: 0.86),
                      constraints: const BoxConstraints.tightFor(
                        width: 44,
                        height: 44,
                      ),
                    ),
                  ],
                ],
              ),
            ),

          _setupProgressCard(),

          Expanded(
            child: FadedScrollBody(
              builder: (controller) => ListView(
                controller: controller,
                padding: const EdgeInsets.only(bottom: 46),
                physics: stableVerticalScrollPhysics,
                children: _entries(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarEntry {
  const _SidebarEntry(this.label, {required VoidCallback this.open})
    : inlineId = null,
      inline = null;

  const _SidebarEntry.inline(
    this.label, {
    required Object this.inlineId,
    required Widget Function() this.inline,
  }) : open = null;

  final String label;
  final VoidCallback? open;
  final Object? inlineId;
  final Widget Function()? inline;
}
