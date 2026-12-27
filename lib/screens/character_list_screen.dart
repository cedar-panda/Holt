import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../services/locale_strings.dart';
import '../widgets/gradient_background.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/character_quick_picker.dart';
import '../widgets/chat_backdrop.dart';
import '../widgets/character_resource_tabs.dart';
import '../widgets/first_load_indicator.dart';
import '../widgets/group_card_panel.dart';
import '../widgets/page_ink.dart';
import '../models/background_preset.dart';
import '../memory/database.dart';
import '../services/marriage_service.dart';
import '../services/character_signature_service.dart';
import '../services/character_profile_auto_edit_service.dart';
import '../services/character_remark_service.dart';
import '../services/settings_manager.dart';
import 'chat_screen.dart';
import 'saved_messages_screen.dart';
import '../widgets/character_timeline_panel.dart';
import '../widgets/character_diary_entry.dart';
import '../widgets/character_self_notes_panel.dart';
import '../widgets/character_signature_panel.dart';
import '../widgets/character_signature_history_sheet.dart';
import '../widgets/rp_storyline_entry.dart';
import '../widgets/context_mode_pill.dart';
import '../models/context_mode.dart';
import 'bio_clock_screen.dart';
import '../services/settings/context_mode_settings.dart';
import '../utils/latest_request_gate.dart';

/// 角色管理 — 橫向卡片輪盤 + 關聯資源入口
class CharacterListScreen extends StatefulWidget {
  const CharacterListScreen({
    super.key,
    this.embedded = false,
    this.activeCharacterId,
    this.onActiveCharacterChanged,
    this.background,
  });

  final bool embedded;

  /// The character selected by the parent surface. Browsing this carousel does
  /// not write back; only the explicit "交流" action commits a new selection.
  final String? activeCharacterId;
  final ValueChanged<String>? onActiveCharacterChanged;

  /// 頁面底下鋪著的自訂背景，從這裡打開的抽屜沿用；null＝主題。
  final BackgroundPreset? background;

  @override
  State<CharacterListScreen> createState() => _CharacterListScreenState();
}

class _CharacterListScreenState extends State<CharacterListScreen> {
  PageInkColors get ink => PageInk.of(context);

  /// 輪盤卡片寬度比例與左右外距；卡片外的日常／RP 切換靠它們對齊卡片左緣。
  static const double _cardViewport = 0.82;
  static const double _cardMargin = 6;

  final ScrollController _listScrollController = ScrollController();
  List<Map<String, dynamic>> _characters = [];
  String _activeId = 'default';
  bool _isLoading = true;
  Object? _loadError;
  late PageController _pageCtrl;
  int _currentPage = 0;
  bool _isImporting = false;
  bool _timelineEnabled = true;
  bool _selfNotesEnabled = true;
  bool _globalRpEnabled = false;

  /// 頂部「角色／群聊」切換：群聊時整頁換成群聊卡。
  bool _showGroups = false;
  final GlobalKey<GroupCardPanelState> _groupPanelKey =
      GlobalKey<GroupCardPanelState>();
  final LatestRequestGate _loadGate = LatestRequestGate();

  @override
  void initState() {
    super.initState();
    _pageCtrl = PageController(viewportFraction: _cardViewport);
    ContextModeSettings.revision.addListener(_load);
    CharacterSignatureService.displayedChanges.addListener(
      _handleSignatureChanged,
    );
    _load();
  }

  @override
  void didUpdateWidget(covariant CharacterListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeCharacterId != widget.activeCharacterId) {
      _syncToExternalActive(widget.activeCharacterId);
    }
  }

  @override
  void dispose() {
    _loadGate.invalidate();
    ContextModeSettings.revision.removeListener(_load);
    CharacterSignatureService.displayedChanges.removeListener(
      _handleSignatureChanged,
    );
    _pageCtrl.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  Widget _buildListScroll(BuildContext context) {
    return SingleChildScrollView(
      controller: _listScrollController,
      // 嵌在首頁時內容延伸到懸浮導航欄底下：底部多留導航欄高度，
      // 最後一段仍可完整捲到導航欄上方，平時則從導航欄底下透出。
      padding: EdgeInsets.only(
        top: 6,
        bottom:
            24 + (widget.embedded ? MediaQuery.paddingOf(context).bottom : 0),
      ),
      child: _showGroups
          ? GroupCardPanel(key: _groupPanelKey, background: widget.background)
          : Column(
              children: [
                // 日常／RP：卡片外左上，左緣對齊卡片。
                if (!_isLoading && _characters.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      MediaQuery.sizeOf(context).width *
                              (1 - _cardViewport) /
                              2 +
                          _cardMargin,
                      12,
                      0,
                      2,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ContextModePill(
                        key: ValueKey('character-mode-$_currentCharId'),
                        mode: _currentCharacterIsRp
                            ? ContextMode.rp
                            : ContextMode.daily,
                        enabled: true,
                        compact: true,
                        onChanged: (mode) => unawaited(_setCurrentMode(mode)),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 12),

                // ═══ 橫向卡片輪盤 ═══
                _isLoading
                    ? Padding(
                        padding: const EdgeInsets.all(40),
                        child: FirstLoadIndicator(
                          error: _loadError,
                          color: ink.palette?.primary,
                          onRetry: _load,
                        ),
                      )
                    : _characters.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(40),
                        child: Column(
                          children: [
                            Icon(
                              Icons.person_add_outlined,
                              size: 48,
                              color: ink.faint(ink.secondary, 0.3),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              L.get('char_empty_hint'),
                              textAlign: TextAlign.center,
                              style: YanciTheme.bodySmall.copyWith(
                                color: ink.faint(ink.secondary, 0.5),
                              ),
                            ),
                          ],
                        ),
                      )
                    : SizedBox(
                        height:
                            (MediaQuery.sizeOf(context).height * 0.4).clamp(
                              320.0,
                              380.0,
                            ) +
                            ((YanciTheme.fontScale *
                                            MediaQuery.textScalerOf(
                                              context,
                                            ).scale(1) -
                                        1)
                                    .clamp(0.0, 1.0) *
                                72),
                        child: PageView.builder(
                          controller: _pageCtrl,
                          // 卡片的光暈比輪盤高，預設裁切會把上下緣切成硬邊。
                          clipBehavior: Clip.none,
                          itemCount: _characters.length,
                          onPageChanged: (i) {
                            HapticFeedback.selectionClick();
                            setState(() => _currentPage = i);
                          },
                          itemBuilder: (ctx, i) =>
                              _buildCard(_characters[i], i),
                        ),
                      ),

                // ═══ 頁面指示器 ═══
                if (_characters.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _buildPageIndicator(),
                  ),

                const SizedBox(height: 16),

                const SizedBox(height: 20),

                // ═══ 時間線 ═══
                if (_characters.isNotEmpty &&
                    _timelineEnabled &&
                    !_currentCharacterIsRp)
                  CharacterTimelinePanel(
                    key: ValueKey('timeline-$_currentCharId'),
                    characterId: _currentCharId,
                    modeOverride: ContextMode.daily,
                    showContextModeControl: false,
                    initiallyCollapsed: true,
                  ),
                // The diary archive is a stable Daily-mode destination.
                // Its feature switch controls model writing only; it
                // must not make previously written entries or the empty
                // archive affordance disappear.
                if (_characters.isNotEmpty && !_currentCharacterIsRp)
                  CharacterDiaryReader(
                    key: ValueKey('daily-diary-$_currentCharId'),
                    characterId: _currentCharId,
                    background: widget.background,
                  ),
                if (_characters.isNotEmpty && _currentCharacterIsRp)
                  RpStorylineEntry(
                    key: ValueKey('rp-storylines-$_currentCharId'),
                    characterId: _currentCharId,
                  ),
                if (_characters.isNotEmpty &&
                    _selfNotesEnabled &&
                    !_currentCharacterIsRp) ...[
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
                    child: CharacterSelfNotesPanel(
                      key: ValueKey('self-notes-timeline-$_currentCharId'),
                      characterId: _currentCharId,
                      background: widget.background,
                      embedded: true,
                      initiallyCollapsed: false,
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Future<void> _load() async {
    if (!_isLoading) return _readCharacters();
    if (_loadError != null) setState(() => _loadError = null);
    final error = await catchFirstLoad(
      _readCharacters,
      trigger: 'character_list_first_load',
    );
    if (error != null && mounted && _isLoading) {
      setState(() => _loadError = error);
    }
  }

  Future<void> _readCharacters() async {
    final generation = _loadGate.begin();
    final previousVisibleId =
        _characters.isNotEmpty &&
            _currentPage >= 0 &&
            _currentPage < _characters.length
        ? _characters[_currentPage]['id']?.toString()
        : null;
    final chars = await DatabaseHelper.getCharacters();
    final savedActiveId = await UserSettings.getActiveCharacterId();
    final externalActiveId = widget.activeCharacterId?.trim();
    final activeId = externalActiveId != null && externalActiveId.isNotEmpty
        ? externalActiveId
        : savedActiveId;
    final timelineEnabled = await MemorySettings.getTimelineEnabled();
    final selfNotesEnabled = await MemorySettings.getSelfNotesEnabled();
    final globalRpEnabled = await ContextModeSettings.getGlobalRpEnabled();
    final previousVisibleIndex = previousVisibleId == null
        ? -1
        : chars.indexWhere((c) => c['id'] == previousVisibleId);
    final activeIndex = chars.indexWhere((c) => c['id'] == activeId);
    final externalSelectionChanged =
        externalActiveId != null &&
        externalActiveId.isNotEmpty &&
        externalActiveId != previousVisibleId;
    final targetIndex = externalSelectionChanged
        ? (activeIndex >= 0 ? activeIndex : 0)
        : previousVisibleIndex >= 0
        ? previousVisibleIndex
        : (activeIndex >= 0 ? activeIndex : 0);
    if (!mounted || !_loadGate.isCurrent(generation)) return;
    setState(() {
      _characters = List<Map<String, dynamic>>.of(chars);
      _activeId = activeId;
      _isLoading = false;
      _currentPage = targetIndex;
      _timelineEnabled = timelineEnabled;
      _selfNotesEnabled = selfNotesEnabled;
      _globalRpEnabled = globalRpEnabled;
    });
    // 等一幀再跳，確保 PageController 已掛載
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _loadGate.isCurrent(generation) &&
          _pageCtrl.hasClients &&
          chars.isNotEmpty &&
          _pageCtrl.page?.round() != targetIndex) {
        _pageCtrl.jumpToPage(targetIndex);
      }
    });
  }

  void _syncToExternalActive(String? characterId) {
    final id = characterId?.trim();
    if (id == null || id.isEmpty || _characters.isEmpty) return;
    final targetIndex = _characters.indexWhere(
      (character) => character['id']?.toString() == id,
    );
    if (targetIndex < 0) return;

    if (_activeId != id || _currentPage != targetIndex) {
      setState(() {
        _activeId = id;
        _currentPage = targetIndex;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageCtrl.hasClients) return;
      if (_pageCtrl.page?.round() != targetIndex) {
        // The tab can be offstage while Home changes character. Jumping keeps
        // the next reveal deterministic without animating an invisible page.
        _pageCtrl.jumpToPage(targetIndex);
      }
    });
  }

  Future<void> _setCurrentMode(ContextMode mode) async {
    if (_characters.isEmpty) return;
    final characterId = _currentCharId;
    var preferredModeSaved = false;
    if (_globalRpEnabled) {
      if (mode != ContextMode.daily) return;
      final confirmed = await confirmDisableGlobalRp(context);
      if (!mounted || !confirmed) return;
      // 先存角色偏好，再解除全域覆蓋；任一步失敗都不會讓既有 RP
      // 對話改變身份，成功後 revision 會讓所有相關頁面同步刷新。
      await ContextModeSettings.setCharacterPreferredMode(characterId, mode);
      preferredModeSaved = true;
      await ContextModeSettings.setGlobalRpEnabled(false);
      if (!mounted) return;
      setState(() {
        _globalRpEnabled = false;
        _characters[_currentPage] = <String, dynamic>{
          ..._characters[_currentPage],
          'preferred_context_mode': mode.storageValue,
        };
      });
    }
    if (!preferredModeSaved) {
      await ContextModeSettings.setCharacterPreferredMode(characterId, mode);
    }
    final differs = await ContextModeSettings.latestWindowDiffers(
      characterId,
      mode,
    );
    if (!mounted) return;
    final base = mode == ContextMode.rp
        ? L.pick(
            en: 'This companion is now in RP mode.',
            zhTW: '該夥伴已打開 RP 模式。',
            zhCN: '该伙伴已打开 RP 模式。',
          )
        : L.pick(
            en: 'This companion has returned to daily mode.',
            zhTW: '該夥伴已回歸日常。',
            zhCN: '该伙伴已回归日常。',
          );
    final next = !differs
        ? ''
        : mode == ContextMode.rp
        ? L.pick(
            en: ' Open a new window to begin RP.',
            zhTW: ' 請開啟新窗口進行 RP。',
            zhCN: ' 请开启新窗口进行 RP。',
          )
        : L.pick(
            en: ' Open a new window to begin your daily life.',
            zhTW: ' 請開啟新窗口開始你們的日常。',
            zhCN: ' 请开启新窗口开始你们的日常。',
          );
    showContextModeNotice(context, '$base$next');
  }

  Future<void> _showSignatureHistoryFor(String characterId) =>
      showCharacterSignatureHistory(context, characterId);

  /// 任何地方換了顯示中的簽名（首頁、角色頁、背景生成）都同步到這頁。
  void _handleSignatureChanged() {
    final change = CharacterSignatureService.displayedChanges.value;
    if (!mounted || change == null) return;
    final index = _characters.indexWhere(
      (row) => row['id'] == change.characterId,
    );
    if (index < 0 || _characters[index]['signature'] == change.signature) {
      return;
    }
    setState(() {
      _characters[index] = <String, dynamic>{
        ..._characters[index],
        'signature': change.signature,
      };
    });
  }

  Future<void> _editCharacterRemark(
    String characterId,
    String characterName,
    String currentRemark,
  ) async {
    final nextRemark = await showHoltDialog<String>(
      context: context,
      builder: (dialogContext) => ManagedTextControllers(
        initialValues: <String>[currentRemark],
        builder: (dialogContext, controllers) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          ),
          title: Text(
            L.pick(
              en: 'Remark for $characterName',
              zhTW: '給$characterName改備注',
              zhCN: '给$characterName改备注',
            ),
            style: YanciTheme.headingMedium.copyWith(
              fontWeight: FontWeight.w400,
            ),
          ),
          content: TextField(
            controller: controllers.single,
            autofocus: true,
            maxLength: 24,
            textInputAction: TextInputAction.done,
            decoration: YanciTheme.themedInputDecoration(
              hintText: L.pick(
                en: 'Shown in chat instead of the original name',
                zhTW: '對話中會優先顯示這個稱呼',
                zhCN: '对话中会优先显示这个称呼',
              ),
            ),
            onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controllers.single.text.trim()),
              child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
            ),
          ],
        ),
      ),
    );
    if (!mounted || nextRemark == null || nextRemark == currentRemark) return;
    await DatabaseHelper.updateCharacter(characterId, <String, dynamic>{
      'remark': nextRemark,
    });
    await CharacterRemarkService.recordChange(
      characterId: characterId,
      previousRemark: currentRemark,
      nextRemark: nextRemark,
    );
    if (!mounted) return;
    final index = _characters.indexWhere((row) => row['id'] == characterId);
    if (index < 0) return;
    setState(() {
      _characters[index] = <String, dynamic>{
        ..._characters[index],
        'remark': nextRemark,
      };
    });
  }

  String get _currentCharId {
    if (_characters.isEmpty) return 'default';
    return _characters[_currentPage]['id'] as String? ?? 'default';
  }

  bool get _currentCharacterIsRp {
    if (_characters.isEmpty || _currentPage >= _characters.length) return false;
    return _isRpCharacter(_characters[_currentPage]);
  }

  bool _isRpCharacter(Map<String, dynamic> character) =>
      _globalRpEnabled ||
      ContextMode.fromStorage(character['preferred_context_mode']) ==
          ContextMode.rp;

  Future<void> _showCreateCharacterSheet() async {
    var blankMode = _globalRpEnabled ? ContextMode.rp : ContextMode.daily;
    final choice = await showModalBottomSheet<String>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: YanciTheme.surfacePanel,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final accent = YanciTheme.accent;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    L.pick(en: 'Create character', zhTW: '新增角色', zhCN: '新增角色'),
                    textAlign: TextAlign.center,
                    style: YanciTheme.headingMedium.copyWith(fontSize: 16),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: YanciTheme.surfacePanel.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.28),
                        width: 0.9,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.auto_awesome_rounded,
                              size: 18,
                              color: accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                L.pick(
                                  en: 'Start from a blank slate',
                                  zhTW: '無設定空白建立',
                                  zhCN: '无设定空白建立',
                                ),
                                style: YanciTheme.bodySmall.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: YanciTheme.textPrimary,
                                ),
                              ),
                            ),
                            ContextModePill(
                              key: const ValueKey('blank-char-mode-pill'),
                              mode: blankMode,
                              enabled: true,
                              compact: true,
                              onChanged: (next) =>
                                  setSheetState(() => blankMode = next),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          L.pick(
                            en: 'No name or profile required. Chat directly and co-build the character with the model.',
                            zhTW: '不用填名字與設定，直接進對話框，邊聊邊和模型一起構建角色檔案。',
                            zhCN: '不用填名字与设定，直接进对话框，边聊边和模型一起构建角色档案。',
                          ),
                          style: YanciTheme.bodySmall.copyWith(
                            color: YanciTheme.textSecondary,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            key: const ValueKey('create-blank-character-go'),
                            onPressed: () =>
                                Navigator.pop(sheetContext, 'blank'),
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              L.pick(
                                en: 'Start chatting now',
                                zhTW: '直接進入聊天',
                                zhCN: '直接进入聊天',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const ValueKey('create-full-character-card'),
                    onPressed: () => Navigator.pop(sheetContext, 'card'),
                    icon: Icon(
                      Icons.badge_outlined,
                      size: 18,
                      color: YanciTheme.textPrimary,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      side: BorderSide(
                        color: YanciTheme.textSecondary.withValues(alpha: 0.25),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    label: Text(
                      L.pick(
                        en: 'Fill in character card',
                        zhTW: '填寫角色卡建立',
                        zhCN: '填写角色卡建立',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        fontSize: 14,
                        color: YanciTheme.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  // 匯入分享碼原本在頂欄，收進新增流程，頂欄只留「全部／＋」。
                  TextButton.icon(
                    key: const ValueKey('create-import-share-code'),
                    onPressed: () => Navigator.pop(sheetContext, 'import'),
                    icon: Icon(Icons.download_rounded, size: 18, color: accent),
                    style: TextButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                    ),
                    label: Text(
                      L.pick(
                        en: 'Import from share code',
                        zhTW: '用分享碼匯入',
                        zhCN: '用分享码导入',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        fontSize: 14,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'import') {
      _importFromCode();
      return;
    }
    if (choice == 'card') {
      await Navigator.of(context).pushNamed('/character');
      if (!mounted) return;
      _load();
      return;
    }
    if (choice == 'blank') {
      final created =
          await CharacterProfileAutoEditService.createBlankCharacterAndConversation(
            mode: blankMode,
          );
      if (!mounted) return;
      widget.onActiveCharacterChanged?.call(created.characterId);
      await ChatBackdrop.warmCharacter(context, created.characterId);
      if (!mounted) return;
      await Navigator.of(context).push(
        PreparedPageRoute<void>(
          builder: (_) => ChatScreen(
            conversationId: created.conversation.id,
            backdropCharacterId: created.characterId,
          ),
        ),
      );
      if (!mounted) return;
      _load();
    }
  }

  Future<void> _showAllCharacters() async {
    if (_characters.isEmpty) return;
    final selectedIndex = await showCharacterQuickPicker(
      context,
      characters: _characters,
      selectedIndex: _currentPage,
    );
    if (!mounted || selectedIndex == null || selectedIndex == _currentPage) {
      return;
    }
    if (selectedIndex == characterQuickPickerCreate) {
      await _showCreateCharacterSheet();
      return;
    }
    setState(() => _currentPage = selectedIndex);
    if (!_pageCtrl.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageCtrl.jumpToPage(selectedIndex);
      return;
    }
    await _pageCtrl.animateToPage(
      selectedIndex,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  /// 頂欄下面的「角色／群聊」切換。
  Widget _buildTrackSwitch() {
    Widget pill(String label, bool groups) {
      final selected = _showGroups == groups;
      return Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (selected) return;
            HapticFeedback.selectionClick();
            setState(() => _showGroups = groups);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 32, minWidth: 56),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: selected
                  ? ink.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              label,
              style: YanciTheme.bodySmall.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? ink.accent : ink.secondary,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill(L.pick(en: 'Characters', zhTW: '角色', zhCN: '角色'), false),
        pill(L.pick(en: 'Groups', zhTW: '群聊', zhCN: '群聊'), true),
      ],
    );
  }

  Widget _buildPageIndicator() {
    final count = _characters.length;
    if (count <= 1) return const SizedBox.shrink();
    final visibleCount = count.clamp(1, 5);
    final maxStart = count - visibleCount;
    final start = (_currentPage - visibleCount ~/ 2).clamp(0, maxStart);
    final indices = List<int>.generate(
      visibleCount,
      (offset) => start + offset,
    );
    final label = L.pick(
      en: 'Character ${_currentPage + 1} of $count',
      zhTW: '第 ${_currentPage + 1} 個角色，共 $count 個',
      zhCN: '第 ${_currentPage + 1} 个角色，共 $count 个',
    );
    return Semantics(
      label: label,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ...indices.map((index) {
            final isActive = index == _currentPage;
            return AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: isActive ? 18 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: isActive
                    ? ink.accent
                    : ink.secondary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(3),
              ),
            );
          }),
          if (count > visibleCount) ...[
            const SizedBox(width: 8),
            Text(
              '${_currentPage + 1}/$count',
              style: YanciTheme.bodySmall.copyWith(
                fontSize: 10,
                color: ink.faint(ink.secondary, 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        // ═══ 頂部欄 ═══
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: YanciTheme.spacingSm,
            vertical: YanciTheme.spacingXs,
          ),
          child: SizedBox(
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.embedded)
                        IconButton(
                          tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                          icon: Icon(
                            Icons.arrow_back_ios_rounded,
                            size: 20,
                            color: ink.primary,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      if (!_showGroups)
                        TextButton.icon(
                          key: const ValueKey('show-all-characters'),
                          onPressed: _characters.isEmpty
                              ? null
                              : _showAllCharacters,
                          icon: Icon(
                            Icons.person_outline_rounded,
                            size: 18,
                            color: ink.accent,
                          ),
                          label: Text(
                            L.pick(en: 'All', zhTW: '全部', zhCN: '全部'),
                            style: YanciTheme.bodySmall.copyWith(
                              color: ink.accent,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // 頂欄中間只放「角色／群聊」；日常／RP 是這張卡的事，放在卡片左上。
                _buildTrackSwitch(),
                Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const ValueKey('create-character-btn'),
                        tooltip: L.pick(
                          en: 'Create character',
                          zhTW: '新增角色',
                          zhCN: '新增角色',
                        ),
                        icon: Icon(
                          Icons.add_rounded,
                          size: 22,
                          color: ink.accent,
                        ),
                        onPressed: _showGroups
                            ? () => _groupPanelKey.currentState?.createGroup()
                            : _showCreateCharacterSheet,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          // 頂部常駐柔和漸出（不硬切卡片與陰影）；嵌在首頁時底部也同步漸隱入懸浮導航欄。
          child: ScrollEdgeFade(
            controller: _listScrollController,
            topExtent: 34,
            bottomExtent: widget.embedded
                ? MediaQuery.paddingOf(context).bottom + 28
                : 24,
            blurSigma: 0,
            alwaysFadeTop: true,
            alwaysFadeBottom: widget.embedded,
            child: _buildListScroll(context),
          ),
        ),
      ],
    );

    if (widget.embedded) return content;
    return Scaffold(
      // 填帳號等彈鍵盤時，底層畫面不縮高 → 不再擠爆這條 Column（Spacer 吸不住 43px）
      resizeToAvoidBottomInset: false,
      body: GradientBackground(child: SafeArea(child: content)),
    );
  }

  Widget _buildCard(Map<String, dynamic> c, int index) {
    final id = c['id'] as String;
    final name = c['name'] as String? ?? '未命名';
    final remark = (c['remark'] as String? ?? '').trim();
    final avatarPath = c['avatar_path'] as String? ?? '';
    final isActive = id == _activeId;
    final isCurrent = index == _currentPage;

    return AnimatedScale(
      scale: isCurrent ? 1.0 : 0.92,
      duration: const Duration(milliseconds: 200),
      child: GestureDetector(
        onTap: () async {
          await Navigator.of(context).pushNamed('/character', arguments: id);
          if (!mounted) return;
          _load();
        },
        // 不用 iOS 原生玻璃：原生視圖吃不到 Flutter 的漸隱遮罩，捲到頂會硬切。
        child: Container(
          margin: const EdgeInsets.symmetric(
            horizontal: _cardMargin,
            vertical: 8,
          ),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color:
                Color.lerp(
                  YanciTheme.surfacePanel.withValues(alpha: 1.0),
                  YanciTheme.accent,
                  isActive ? 0.10 : 0.04,
                )!.withValues(
                  alpha: YanciTheme.isDark
                      ? (isActive ? 0.80 : 0.66)
                      : (isActive ? 0.84 : 0.70),
                ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isActive
                  ? YanciTheme.accent.withValues(
                      alpha: YanciTheme.isDark ? 0.34 : 0.28,
                    )
                  : YanciTheme.themedCardBorder(),
              width: isActive ? 1.0 : 0.6,
            ),
            boxShadow: isCurrent
                ? [
                    BoxShadow(
                      color: YanciTheme.accent.withValues(
                        alpha: YanciTheme.isDark ? 0.10 : 0.07,
                      ),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: YanciTheme.accent.withValues(alpha: 0.06),
                        border: Border.all(
                          color: isActive
                              ? YanciTheme.accent.withValues(alpha: 0.15)
                              : YanciTheme.textSecondary.withValues(
                                  alpha: 0.08,
                                ),
                          width: 0.5,
                        ),
                        image:
                            avatarPath.isNotEmpty &&
                                File(avatarPath).existsSync()
                            ? DecorationImage(
                                image: FileImage(File(avatarPath)),
                                fit: BoxFit.cover,
                              )
                            : null,
                      ),
                      child:
                          avatarPath.isEmpty || !File(avatarPath).existsSync()
                          ? Icon(
                              Icons.person_rounded,
                              size: 36,
                              color: YanciTheme.accent.withValues(alpha: 0.4),
                            )
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      name.trim().isEmpty
                                          ? L.pick(
                                              en: 'Unnamed',
                                              zhTW: '未命名',
                                              zhCN: '未命名',
                                            )
                                          : name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: YanciTheme.headingMedium.copyWith(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  IconButton(
                                    key: ValueKey('character-remark-$id'),
                                    tooltip: L.pick(
                                      en: 'Edit remark',
                                      zhTW: '編輯備注',
                                      zhCN: '编辑备注',
                                    ),
                                    onPressed: () =>
                                        _editCharacterRemark(id, name, remark),
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                      color: YanciTheme.textSecondary
                                          .withValues(alpha: 0.78),
                                    ),
                                    constraints: const BoxConstraints.tightFor(
                                      width: 44,
                                      height: 44,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (remark.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 1,
                                  right: 8,
                                ),
                                child: Text(
                                  '（$remark）',
                                  softWrap: true,
                                  style: YanciTheme.bodySmall.copyWith(
                                    color: YanciTheme.textSecondary.withValues(
                                      alpha: 0.78,
                                    ),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            FutureBuilder<bool>(
                              future: MarriageService.isMarried(id),
                              builder: (context, snap) {
                                if (snap.data != true) {
                                  return const SizedBox.shrink();
                                }
                                final gold = YanciTheme.characterMarriageGold;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '❦',
                                        style: TextStyle(
                                          fontSize: 9,
                                          color: gold,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        L.pick(
                                          en: 'Married',
                                          zhTW: '已婚',
                                          zhCN: '已婚',
                                        ),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: gold,
                                          letterSpacing: 1,
                                          fontFamily: YanciTheme.fontFamily,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                            CharacterSignaturePanel(
                              key: ValueKey('character-signature-card-$id'),
                              compact: true,
                              onShowHistory: () => _showSignatureHistoryFor(id),
                              signature: c['signature'] as String?,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!isActive)
                      Semantics(
                        button: true,
                        label: L.get('char_use'),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () async {
                            HapticFeedback.mediumImpact();
                            await UserSettings.saveActiveCharacterId(id);
                            await UserSettings.saveCharacterName(name);
                            if (!mounted) return;
                            setState(() {
                              _activeId = id;
                            });
                            widget.onActiveCharacterChanged?.call(id);
                          },
                          child: SizedBox(
                            key: const ValueKey('character-card-talk-button'),
                            width: 64,
                            height: 44,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: YanciTheme.accent.withValues(
                                    alpha: 0.1,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  L.get('char_use'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: YanciTheme.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                height: Theme.of(context).platform == TargetPlatform.iOS
                    ? 12
                    : 64,
              ),
              const Spacer(),
              _buildResourceTabs(c, name),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResourceTabs(Map<String, dynamic> character, String name) {
    final id = character['id'] as String;
    void openNamed(String route) =>
        Navigator.of(context).pushNamed(route, arguments: id);
    void open(Widget page) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));

    return CharacterResourceTabs(
      showRhythm: !_isRpCharacter(character),
      onVoice: () => openNamed('/voice_library'),
      onSticker: () => openNamed('/sticker'),
      onMemory: () => openNamed('/memory'),
      onRhythm: () => open(BioClockScreen(characterId: id)),
      onSaved: () =>
          open(SavedMessagesScreen(characterId: id, characterName: name)),
    );
  }

  // ═══════════════════════════════════
  // JSON 導入
  // ═══════════════════════════════════

  void _importFromCode() {
    showHoltDialog(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: const <String>[''],
        builder: (ctx, controllers) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          ),
          title: Text(
            L.get('char_import_code'),
            style: YanciTheme.headingMedium,
          ),
          content: TextField(
            controller: controllers.single,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: L.pick(en: 'Paste share code…', zhTW: '貼上分享碼……'),
              hintStyle: YanciTheme.bodySmall.copyWith(
                color: YanciTheme.textSecondary.withValues(alpha: 0.4),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                L.get('cancel'),
                style: TextStyle(color: YanciTheme.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () async {
                if (_isImporting) return;
                _isImporting = true;
                try {
                  final decoded = utf8.decode(
                    base64Decode(controllers.single.text.trim()),
                  );
                  final json = jsonDecode(decoded) as Map<String, dynamic>;
                  if (json['yanci_character'] != 1) throw '格式錯誤';

                  final now = DateTime.now().toIso8601String();
                  final id = const Uuid().v4();

                  await DatabaseHelper.insertCharacter({
                    'id': id,
                    'name': json['name'] ?? '匯入角色',
                    'gender': json['gender'] ?? '',
                    'relationship': json['relationship'] ?? '',
                    'description': json['description'] ?? '',
                    'race': json['race'] ?? '',
                    'skill': json['skill'] ?? '',
                    'age': json['age'] ?? '',
                    'height': json['height'] ?? '',
                    'signature': json['signature'] ?? '',
                    // 與新建角色一致：預設啟用蛛網（只在日常模式生效）。
                    'is_spider_web_enabled': 1,
                    'created_at': now,
                    'updated_at': now,
                  });

                  await UserSettings.saveActiveCharacterId(id);

                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  await _load();
                  if (!mounted) return;
                  showThemedPillNotice(
                    context,
                    L.fmt('char_imported', [json['name']]),
                  );
                } catch (e) {
                  if (!mounted) return;
                  showThemedPillNotice(
                    context,
                    L.get('char_code_error'),
                    tone: ThemedNoticeTone.error,
                  );
                } finally {
                  _isImporting = false;
                }
              },
              child: Text(
                L.get('char_import_btn'),
                style: TextStyle(color: YanciTheme.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
