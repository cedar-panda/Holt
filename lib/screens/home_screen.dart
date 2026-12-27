import 'dart:async';
import 'dart:ui';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../desktop/desktop_layout.dart';
import 'package:uuid/uuid.dart';
import '../widgets/first_load_indicator.dart';
import '../widgets/shop_backpack_sheets.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../services/locale_strings.dart';
import '../main.dart' show themeNotifier;
import '../widgets/gradient_background.dart';
import '../widgets/ambient_particles.dart';
import '../memory/database.dart';
import '../models/message.dart';
import '../models/group_chat.dart';
import '../models/context_mode.dart';
import '../models/background_preset.dart';
import '../services/settings_manager.dart';
import '../services/backup_service.dart';
import '../services/device_file_saver.dart';
import '../services/keep_alive_service.dart';
import '../services/manual_summary_service.dart';
import '../services/token_estimator.dart';
import '../services/character_signature_service.dart';
import '../services/anniversary_service.dart';
import '../services/background_preset_service.dart';
import '../services/background_foreground_service.dart';
import '../services/home_note_service.dart';
import '../services/user_persona_service.dart';
import '../services/scratch_service.dart';
import '../services/sticker_service.dart';
import '../services/tool_feature_settings.dart';
import '../services/app_error_log_service.dart';
import '../services/settings/guide_settings.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/chat_backdrop.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/page_ink.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/tab_transition_stack.dart';
import '../widgets/yanci_bottom_nav_bar.dart';
import '../widgets/widow_safe_text.dart';
import '../widgets/character_signature_panel.dart';
import '../widgets/character_signature_history_sheet.dart';
import '../widgets/context_mode_pill.dart';
import '../widgets/user_persona_avatar_pair.dart';
import '../widgets/user_persona_switcher.dart';
import '../widgets/anniversary_panel.dart';
import '../services/settings/context_mode_settings.dart';
import '../utils/latest_request_gate.dart';
import '../utils/character_display_name.dart';
import 'manual_summary_clean_screen.dart';
import 'profile_screen.dart';
import 'character_list_screen.dart';
import 'sticker_library_screen.dart';
import 'user_profile_screen.dart';
import 'local_device_sync_screen.dart';
import 'external_chat_import_screen.dart';
import '../widgets/sidebar/holt_sidebar_shell.dart';
import '../widgets/sidebar/holt_control_sidebar.dart';
import '../widgets/heartbeat_line.dart';
import '../widgets/first_visit_hint.dart';
import '../widgets/group_chat_editor_sheet.dart';
import '../widgets/history_drawer.dart';
import 'group_chat_launcher.dart';
import 'group_chat_screen.dart';
import 'mood_calendar_screen.dart';
import 'body_sense_screen.dart';
import '../services/body_sense_service.dart';

part 'home_screen_profile.dart';
part 'home_screen_carousel.dart';
part 'home_screen_groups.dart';
part 'home_screen_manual_summary.dart';
part 'home_screen_sheets.dart';
part 'home_screen_painters.dart';

enum _BackupExportMode { save, share }

enum _BackupSheetAction {
  sync,
  save,
  share,
  importExternal,
  import,
  restoreLocal,
  cleanup,
}

/// 主頁 — 角色輪盤 + 水晶球 + 底部導航
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.openBackupOnStart = false});

  final bool openBackupOnStart;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const double _homeCarouselOffsetY = 20.0;

  /// 頂部單人／群聊切換列的底緣（top 12 + 高 48）。
  static const double _homeTopBarBottom = 60.0;

  /// 輪盤框比卡片高，卡片置中：卡片頂端在輪盤框往下這麼多。
  static const double _homeCardTopInset = 14.0;

  /// 問候語區塊至少要放得下兩行（字級 22、行高 1.4）才顯示。
  static const double _homeGreetingMinSpace = 64.0;

  /// 「我的」頁上滑時，內容在頂部漸隱的高度（與聊天頁同一種處理）。
  static const double _profileTopFadeExtent = 40;
  final ScrollController _profileScrollController = ScrollController();
  final GlobalKey<HoltSidebarShellState> _sidebarKey =
      GlobalKey<HoltSidebarShellState>();
  int _currentTab = 1; // 首頁居中
  List<Map<String, dynamic>> _characters = [];
  String _activeCharacterId = 'default';
  BackgroundPreset? _boundBackgroundPreset;
  BackgroundForegroundPalette? _homeForegroundPalette;

  /// 側邊欄透出首頁背景時的底色與字色。
  AdaptiveSheetColors? _sidebarColors;

  /// 「角色」頁直接鋪首頁背景（設定開著、而且真的有圖）。
  static const double _characterPageCardAlpha = PageInk.imageCardAlpha;

  bool get _characterPageOnImage =>
      YanciTheme.characterPageBackground && _homeForegroundPalette != null;
  Map<String, BackgroundPreset?> _boundBackgroundPresets =
      <String, BackgroundPreset?>{};
  BackgroundTransitionDirection _backgroundTransitionDirection =
      BackgroundTransitionDirection.rightToLeft;
  int _backgroundTransitionRevision = 0;
  int _backgroundForegroundGeneration = 0;
  Timer? _backgroundPresetRefreshTimer;
  int _restoreRevision = 0;
  final ValueNotifier<BackgroundSwipeTransition> _backgroundSwipeTransition =
      ValueNotifier<BackgroundSwipeTransition>(
        const BackgroundSwipeTransition(),
      );
  static const Duration _characterArrivalDuration = Duration(seconds: 1);

  /// 每個角色首頁顯示的便利貼；沒有這個 key＝還沒讀，空字串＝沒有便利貼。
  final Map<String, String> _homeNotes = <String, String>{};

  // 角色輪盤
  PageController? _carouselController;
  int _currentCarouselPage = 0;
  int _characterCarouselRevision = 0;
  bool _suspendCharacterCarouselSelection = false;

  // 群聊輪盤（方案 B：單人 ⇄ 群聊雙軌）
  bool _homeGroupTrackActive = false;
  List<GroupChat> _groupChats = <GroupChat>[];

  /// 每個群最近聊的那個窗口：群聊軌道的「繼續對話」入口用。
  Map<String, GroupConversation> _latestGroupConversations =
      const <String, GroupConversation>{};
  PageController? _groupCarouselController;
  int _currentGroupPage = 0;
  int _groupCarouselRevision = 0;

  /// 群列表載入世代號：快速切換會同時跑好幾次，只讓最後一次落地。
  int _groupLoadGeneration = 0;
  Timer? _onlineDwellTimer;
  bool _onlineDwellReady = false;
  bool _onlineDwellElapsed = false;

  // 心電圖動畫
  late AnimationController _ecgController;

  // 保活心跳
  int? _heartbeat;

  /// 使用者手錶的最新快照（身體感知開著才有）。
  BodySnapshot? _bodySnapshot;
  String? _keepAliveConvId;
  String? _keepAliveConvTitle;
  StreamSubscription<KeepAliveHeartbeat>? _heartbeatSub;

  // 用戶貝殼餘額
  int _userCoins = 0;
  bool _shellEconomyEnabled = true;
  StreamSubscription<UserPersonaCoinsChanged>? _userCoinsSub;

  static const Duration _autoBackupInterval = Duration(hours: 1);
  Timer? _autoBackupTimer;
  DateTime? _lastLocalBackupAt;
  bool _autoBackupRunning = false;
  bool _backupExportRunning = false;
  bool _namePromptOpen = false;
  bool _isStartingChat = false;
  bool _reduceMotion = false;
  bool _globalRpEnabled = false;
  bool _guideAvailable = false;
  bool _showGuideIntro = false;
  final LatestRequestGate _charactersGate = LatestRequestGate();
  final LatestRequestGate _noteGate = LatestRequestGate();
  final LatestRequestGate _homeNoteWarmGate = LatestRequestGate();
  final LatestRequestGate _coinsGate = LatestRequestGate();
  final LatestRequestGate _keepAliveGate = LatestRequestGate();
  int _characterSelectionGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ContextModeSettings.revision.addListener(_handleContextModeChanged);
    CharacterSignatureService.displayedChanges.addListener(
      _handleSignatureChanged,
    );
    ToolFeatureSettings.state.addListener(_handleToolFeaturesChanged);
    BackgroundPresetService.revision.addListener(
      _handleBackgroundPresetsChanged,
    );
    GuideSettings.revision.addListener(_handleGuideSettingsChanged);
    HomeNoteService.revision.addListener(_handleHomeNoteChanged);
    themeNotifier.addListener(_handleThemeChanged);
    _ecgController = AnimationController(
      vsync: this,
      duration: _ecgDefaultSweep,
    )..repeat();
    BodySenseService.revision.addListener(_refreshBody);
    unawaited(_refreshBody());
    // 順序化啟動：先解析＋校正＋持久化 active character，再載入
    // 便箋/貝殼/保活等附屬資料——並行啟動時附屬項可能先用 default
    // 跑完把正確資料蓋掉，或失效 activeId 一直殘留在內部。
    unawaited(_reloadHomeData());
    unawaited(_loadGroupChats());
    unawaited(_refreshGuideAvailability());
    _checkFirstTimeUser();
    if (widget.openBackupOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showBackupSheet());
      });
    }

    // 監聽心跳流
    _heartbeatSub = KeepAliveService.instance.heartbeatStream.listen((event) {
      if (!mounted || event.characterId != _activeCharacterId) return;
      setState(() => _heartbeat = event.value);
    });

    // 用戶貝殼變更即時同步。聊天頁轉帳 / 刮刮卡結算時會推送這裡。
    _userCoinsSub = ScratchService.userPersonaCoinsChanged.listen((event) {
      if (!mounted ||
          !_shellEconomyEnabled ||
          event.userPersonaId != _selectedUserPersona?.id) {
        return;
      }
      setState(() => _userCoins = event.coins);
    });

    _refreshLastBackupTime();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _runAutoLocalBackup();
    });
    _autoBackupTimer = Timer.periodic(
      _autoBackupInterval,
      (_) => _runAutoLocalBackup(),
    );
  }

  Future<void> _checkFirstTimeUser() async {
    final name = await UserSettings.getUserName();
    final promptCompleted = await UserSettings.getNamePromptCompleted();
    if (name.isNotEmpty && !promptCompleted) {
      await UserSettings.saveNamePromptCompleted(true);
      return;
    }
    if (name.isEmpty && !promptCompleted && mounted && !_namePromptOpen) {
      // 延遲一幀讓畫面先渲染
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_namePromptOpen) _showNamePrompt();
      });
    }
  }

  void _showNamePrompt() {
    if (_namePromptOpen) return;
    _namePromptOpen = true;
    var enteredName = '';
    showHoltDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            backgroundColor: YanciTheme.surfacePanel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(YanciTheme.radiusSheet),
              side: BorderSide(color: YanciTheme.glassBorder, width: 0.5),
            ),
            title: Text(
              L.get('first_time_title'),
              style: YanciTheme.headingMedium,
            ),
            content: TextField(
              autofocus: true,
              onChanged: (value) => enteredName = value,
              style: YanciTheme.bodyText,
              decoration: InputDecoration(
                hintText: L.get('first_time_hint'),
                hintStyle: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.4),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, ''),
                child: Text(
                  L.get('first_time_skip'),
                  style: TextStyle(color: YanciTheme.textSecondary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, enteredName.trim()),
                child: Text(
                  L.get('confirm_ok'),
                  style: TextStyle(color: YanciTheme.accent),
                ),
              ),
            ],
          ),
        )
        .then((name) async {
          if (name == null) return;
          if (name.isNotEmpty) {
            await UserSettings.saveUserName(name);
          }
          await UserSettings.saveNamePromptCompleted(true);
          if (mounted && name.isNotEmpty) {
            unawaited(_loadLatestNote());
          }
        })
        .whenComplete(() => _namePromptOpen = false);
  }

  @override
  void dispose() {
    _groupCarouselController?.dispose();
    _profileScrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    ContextModeSettings.revision.removeListener(_handleContextModeChanged);
    CharacterSignatureService.displayedChanges.removeListener(
      _handleSignatureChanged,
    );
    ToolFeatureSettings.state.removeListener(_handleToolFeaturesChanged);
    BackgroundPresetService.revision.removeListener(
      _handleBackgroundPresetsChanged,
    );
    GuideSettings.revision.removeListener(_handleGuideSettingsChanged);
    HomeNoteService.revision.removeListener(_handleHomeNoteChanged);
    themeNotifier.removeListener(_handleThemeChanged);
    BodySenseService.revision.removeListener(_refreshBody);
    _charactersGate.invalidate();
    _noteGate.invalidate();
    _coinsGate.invalidate();
    _keepAliveGate.invalidate();
    _autoBackupTimer?.cancel();
    _backgroundPresetRefreshTimer?.cancel();
    _heartbeatSub?.cancel();
    _userCoinsSub?.cancel();
    _onlineDwellTimer?.cancel();
    _carouselController?.removeListener(_handleCharacterCarouselMotion);
    _carouselController?.dispose();
    _backgroundSwipeTransition.dispose();
    _ecgController.dispose();
    super.dispose();
  }

  void _handleThemeChanged() {
    if (mounted) setState(() {});
  }

  void _handleContextModeChanged() {
    if (!mounted) return;
    unawaited(_loadCharacters(selectId: _activeCharacterId));
    _handleHomeNoteChanged();
    unawaited(_loadPersonaShelf());
  }

  void _handleBackgroundPresetsChanged() {
    if (!mounted || _characters.isEmpty) return;
    _backgroundPresetRefreshTimer?.cancel();
    _backgroundPresetRefreshTimer = Timer(
      const Duration(milliseconds: 90),
      () => unawaited(_reloadBoundBackgroundPresets()),
    );
  }

  void _handleGuideSettingsChanged() {
    if (mounted) unawaited(_refreshGuideAvailability());
  }

  Future<void> _reloadBoundBackgroundPresets() async {
    final ids = _characters
        .map((character) => character['id'] as String)
        .toList(growable: false);
    final entries = await Future.wait<MapEntry<String, BackgroundPreset?>>(
      ids.map((id) async {
        return MapEntry(
          id,
          await BackgroundPresetService.boundPresetForCharacter(id),
        );
      }),
    );
    if (!mounted) return;
    final presets = Map<String, BackgroundPreset?>.fromEntries(entries);
    final current = presets[_activeCharacterId];
    setState(() {
      _boundBackgroundPresets = presets;
      _boundBackgroundPreset = current;
      _homeForegroundPalette = BackgroundForegroundService.cached(
        current?.homePath ?? '',
      );
    });
    _publishBackgroundSwipeTransition(page: _currentCarouselPage.toDouble());
    unawaited(_loadHomeForegroundPalette(current));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion == reduceMotion) return;
    _reduceMotion = reduceMotion;
    _syncHomeAnimations();
  }

  /// 首頁心電線一次掃描的預設時間（沒有手錶數據時，約 84 下／分）。
  static const Duration _ecgDefaultSweep = Duration(seconds: 4);

  /// _EcgPainter 一次掃描走 1.8 個寬度、波長 0.32 個寬度：一次掃過約 5.6 拍。
  static const double _ecgBeatsPerSweep = 1.8 / 0.32;

  /// 手錶剛量到的心率才拿來當首頁心跳；舊的就回到原本的節奏。
  int? get _userFreshBpm {
    final s = _bodySnapshot;
    if (s == null || !s.heartFresh(DateTime.now())) return null;
    return s.heartRate!.round();
  }

  Future<void> _refreshBody() async {
    if (!BodySenseService.isSupported) return;
    final snapshot = await BodySenseService.snapshot();
    if (!mounted) return;
    setState(() => _bodySnapshot = snapshot);
    final bpm = _userFreshBpm;
    final sweep = bpm == null
        ? _ecgDefaultSweep
        : Duration(
            milliseconds: (_ecgBeatsPerSweep * 60000 / bpm.clamp(40, 180))
                .round(),
          );
    if (_ecgController.duration == sweep) return;
    _ecgController.duration = sweep;
    // repeat() 只在開始時讀 duration，正在跑就重新起一次。
    if (_ecgController.isAnimating) _ecgController.repeat();
  }

  void _syncHomeAnimations() {
    // The ECG only exists on the home tab. TabTransitionStack keeps sibling tabs
    // alive, so checking merely "not profile" left this ticker running behind
    // the character page.
    final shouldAnimate = mounted && !_reduceMotion && _currentTab == 1;
    if (shouldAnimate) {
      if (!_ecgController.isAnimating) _ecgController.repeat();
    } else {
      _ecgController.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      // iOS enters inactive for transient interruptions such as Control Centre
      // and system overlays. A full SQLite VACUUM snapshot here can otherwise
      // run repeatedly without the app actually leaving the foreground.
      _ecgController.stop();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _ecgController.stop();
      // Preserve the hourly local backup guarantee without force-writing the
      // entire database at every foreground/background transition.
      unawaited(_runAutoLocalBackup());
    } else if (state == AppLifecycleState.resumed) {
      _syncHomeAnimations();
      unawaited(_refreshBody());
      _refreshLastBackupTime();
      unawaited(_refreshGuideAvailability());
    }
  }

  Future<void> _refreshGuideAvailability() async {
    final enabled = await GuideSettings.isEnabled();
    final introSeen = enabled && await GuideSettings.hasSeenIntro();
    if (!mounted) return;
    setState(() {
      _guideAvailable = enabled;
      _showGuideIntro = enabled && !introSeen;
    });
  }

  Future<void> _openGuide() async {
    final route = Navigator.of(context).pushNamed('/guide');
    if (_showGuideIntro) {
      await GuideSettings.markIntroSeen();
      if (mounted) setState(() => _showGuideIntro = false);
    }
    await route;
    if (mounted) unawaited(_refreshGuideAvailability());
  }

  Future<void> _completeGuideIntro() async {
    if (!_showGuideIntro) return;
    await GuideSettings.markIntroSeen();
    if (mounted) setState(() => _showGuideIntro = false);
  }

  Future<void> _refreshLastBackupTime() async {
    final last = await BackupService.getLastBackupTime();
    if (!mounted) return;
    setState(() => _lastLocalBackupAt = last);
  }

  Future<void> _runAutoLocalBackup({bool force = false}) async {
    if (_autoBackupRunning) return;
    _autoBackupRunning = true;
    try {
      final last = await BackupService.getLastBackupTime();
      if (!force &&
          last != null &&
          DateTime.now().difference(last) < _autoBackupInterval) {
        if (mounted) setState(() => _lastLocalBackupAt = last);
        return;
      }

      await BackupService.saveLocalBackup();
      final savedAt = await BackupService.getLastBackupTime();
      if (!mounted) return;
      setState(() => _lastLocalBackupAt = savedAt ?? DateTime.now());
    } catch (e) {
      debugPrint('Auto local backup failed: $e');
    } finally {
      _autoBackupRunning = false;
    }
  }

  Future<void> _loadKeepAliveInfo({String? characterId}) async {
    final charId = characterId ?? _activeCharacterId;
    final generation = _keepAliveGate.begin();
    var convId = await KeepAliveService.getActiveConvId(characterId: charId);
    var title = await KeepAliveService.getActiveConvTitle(characterId: charId);
    // Exiting a newly-created empty window disposes the chat before its async
    // database cleanup has necessarily finished. Never surface that transient
    // window as the home-screen quick entry.
    if (convId != null && await DatabaseHelper.getMessageCount(convId) == 0) {
      convId = null;
      title = null;
    }
    final hb = await KeepAliveService.getLastHeartbeat(characterId: charId);
    if (mounted &&
        charId == _activeCharacterId &&
        _keepAliveGate.isCurrent(generation)) {
      setState(() {
        _keepAliveConvId = convId;
        _keepAliveConvTitle = title;
        _heartbeat = hb;
      });
    }
  }

  Future<void> _loadUserCoins() async {
    final generation = _coinsGate.begin();
    final features = await ToolFeatureSettings.load();
    if (!features.shellEconomyEnabled) {
      if (mounted && _coinsGate.isCurrent(generation)) {
        setState(() {
          _shellEconomyEnabled = false;
          _userCoins = 0;
        });
      }
      return;
    }
    final personaId =
        _selectedUserPersona?.id ??
        (await UserPersonaService.selectedPersona()).id;
    final coins = await ScratchService.getUserCoins(personaId);
    if (mounted && _coinsGate.isCurrent(generation)) {
      setState(() {
        _shellEconomyEnabled = true;
        _userCoins = coins;
      });
    }
  }

  void _handleToolFeaturesChanged() {
    final features = ToolFeatureSettings.state.value;
    final enabled = features.shellEconomyEnabled;
    if (!mounted) return;
    setState(() {
      _shellEconomyEnabled = enabled;
    });
    if (enabled) unawaited(_loadUserCoins());
  }

  Future<void> _refreshAfterChatReturn() async {
    await _loadKeepAliveInfo(characterId: _activeCharacterId);
    await _loadUserCoins();
    await CharacterSignatureService.waitForPending(_activeCharacterId);
    final refreshed = await DatabaseHelper.getCharacter(_activeCharacterId);
    if (!mounted || refreshed == null) return;
    final index = _characters.indexWhere(
      (character) => character['id'] == _activeCharacterId,
    );
    if (index < 0) return;
    setState(() {
      final next = List<Map<String, dynamic>>.from(_characters);
      next[index] = refreshed;
      _characters = next;
    });
  }

  Future<T?> _pushChatRoute<T>({
    required Object arguments,
    String? restoreCharacterId,
  }) async {
    final expectedCharacterId = restoreCharacterId ?? _activeCharacterId;
    _suspendCharacterCarouselSelection = true;
    try {
      await ChatBackdrop.warmCharacter(context, expectedCharacterId);
      if (!mounted) return null;
      return await Navigator.of(context).pushNamed<T>(
        '/chat',
        arguments: <String, Object?>{
          if (arguments is Map) ...Map<String, Object?>.from(arguments),
          if (arguments is String) 'conversationId': arguments,
          'backdropCharacterId': expectedCharacterId,
        },
      );
    } finally {
      _suspendCharacterCarouselSelection = false;
      if (mounted) {
        await _restoreCharacterAfterChat(expectedCharacterId);
      }
    }
  }

  Future<void> _restoreCharacterAfterChat(String characterId) async {
    final targetIndex = _characters.indexWhere(
      (character) => character['id'] == characterId,
    );
    if (targetIndex < 0) return;

    if (_activeCharacterId != characterId) {
      await _selectCharacter(characterId);
    }
    if (!mounted) return;

    _currentCarouselPage = targetIndex;
    final controller = _carouselController;
    if (controller != null && controller.hasClients) {
      controller.jumpToPage(targetIndex);
    }
  }

  String _userName = '';
  List<UserPersona> _userPersonas = const <UserPersona>[];
  UserPersona? _selectedUserPersona;
  Map<String, dynamic>? _selectedPersonaCompanion;
  String? _anniversaryCharacterId;
  int _personaShelfGeneration = 0;
  int _personaSelectionGeneration = 0;
  String? _requestedPersonaId;
  bool _userPersonaCreateSlotSelected = false;
  Object? _personaShelfError;
  List<AnniversaryEntry> _anniversaries = const <AnniversaryEntry>[];
  AnniversaryDisplaySettings _anniversaryDisplaySettings =
      const AnniversaryDisplaySettings();

  List<AnniversaryEntry> _anniversariesAt(AnniversaryPlacement placement) {
    return _anniversaries
        .where((entry) => entry.placement == placement)
        .toList(growable: false);
  }

  void _setUserPersonaCreateSlot(bool selected) {
    if (!mounted || _userPersonaCreateSlotSelected == selected) return;
    setState(() => _userPersonaCreateSlotSelected = selected);
  }

  Future<void> _loadPersonaShelf() async {
    if (_selectedUserPersona != null) return _readPersonaShelf();
    if (_personaShelfError != null) setState(() => _personaShelfError = null);
    final error = await catchFirstLoad(
      _readPersonaShelf,
      trigger: 'persona_shelf_first_load',
    );
    if (error != null && mounted && _selectedUserPersona == null) {
      setState(() => _personaShelfError = error);
    }
  }

  Future<void> _readPersonaShelf() async {
    final generation = ++_personaShelfGeneration;
    final charId = _activeCharacterId;
    final mode = await ContextModeSettings.effectiveMode(charId);
    final basePersonas = await UserPersonaService.listPersonas();
    final personas = await Future.wait(
      basePersonas.map(
        (persona) async =>
            await UserPersonaService.personaForMode(persona.id, mode) ??
            persona,
      ),
    );
    final selectedBase = await UserPersonaService.selectedPersona();
    final selected =
        await UserPersonaService.personaForMode(selectedBase.id, mode) ??
        selectedBase;
    final companionId = await UserPersonaService.companionIdForPersona(
      personaId: selected.id,
      contextMode: mode,
    );
    final companion = companionId == null
        ? null
        : await DatabaseHelper.getCharacter(companionId);
    // Anniversary controls describe the two avatars currently shown on the
    // profile page. When the selected persona is bound to another character,
    // keep using that visible pair even if the user just chatted with an
    // unbound character.
    final anniversaryCharacterId = companionId ?? charId;
    final anniversaryResults = await Future.wait<Object>([
      AnniversaryService.list(
        userPersonaId: selected.id,
        characterId: anniversaryCharacterId,
      ),
      AnniversaryService.settings(
        userPersonaId: selected.id,
        characterId: anniversaryCharacterId,
      ),
    ]);
    if (!mounted ||
        charId != _activeCharacterId ||
        generation != _personaShelfGeneration) {
      return;
    }
    setState(() {
      _userPersonas = personas;
      _selectedUserPersona = selected;
      _selectedPersonaCompanion = companion;
      _anniversaryCharacterId = anniversaryCharacterId;
      _userPersonaCreateSlotSelected = false;
      _anniversaries = anniversaryResults[0] as List<AnniversaryEntry>;
      _anniversaryDisplaySettings =
          anniversaryResults[1] as AnniversaryDisplaySettings;
    });
  }

  Future<void> _selectUserPersona(UserPersona persona) async {
    final generation = ++_personaSelectionGeneration;
    _requestedPersonaId = persona.id;
    await UserPersonaService.selectPersona(persona.id);
    if (generation != _personaSelectionGeneration) {
      final latestId = _requestedPersonaId;
      if (latestId != null) await UserPersonaService.selectPersona(latestId);
      return;
    }
    // Selecting a User persona is an identity choice, not a character
    // navigation command. Bound characters resolve their own chat persona at
    // send time; unbound characters use this shelf selection.
    unawaited(_warmHomeNotes());
    await Future.wait<void>([
      _loadPersonaShelf(),
      _loadLatestNote(),
      _loadUserCoins(),
    ]);
  }

  /// 首頁現在該顯示哪張便利貼；沒有就是空字串。
  Future<({String note, String userName})> _readHomeNote(String charId) async {
    final mode = await ContextModeSettings.effectiveMode(charId);
    final persona = (await UserPersonaService.resolveForNewWindow(
      characterId: charId,
      contextMode: mode,
    )).persona;
    final selectedNoteId = await UserSettings.getHomeNoteDisplayId(
      characterId: charId,
      userPersonaId: persona.id,
    );
    var note = selectedNoteId == null
        ? null
        : await DatabaseHelper.getNoteById(
            selectedNoteId,
            characterId: charId,
            userPersonaId: persona.id,
          );
    if (note == null) {
      if (selectedNoteId != null) {
        await UserSettings.clearHomeNoteDisplayId(
          characterId: charId,
          userPersonaId: persona.id,
        );
      }
      note = await DatabaseHelper.getLatestNote(
        characterId: charId,
        userPersonaId: persona.id,
      );
    }
    return (
      note: note?['content']?.toString() ?? '',
      userName: persona.displayName,
    );
  }

  Future<void> _loadLatestNote({String? characterId}) async {
    final charId = characterId ?? _activeCharacterId;
    final generation = _noteGate.begin();
    final result = await _readHomeNote(charId);
    if (!mounted ||
        charId != _activeCharacterId ||
        !_noteGate.isCurrent(generation)) {
      return;
    }
    setState(() {
      _homeNotes[charId] = result.note;
      _userName = result.userName;
    });
  }

  /// 其他角色的便利貼先讀好，換過去那一格就有，不用等資料庫。
  Future<void> _warmHomeNotes() async {
    final generation = _homeNoteWarmGate.begin();
    _homeNotes.removeWhere((id, _) => id != _activeCharacterId);
    for (final id in [
      for (final character in _characters) character['id'] as String,
    ]) {
      if (_homeNotes.containsKey(id)) continue;
      final result = await _readHomeNote(id);
      if (!mounted || !_homeNoteWarmGate.isCurrent(generation)) return;
      // 等的時候已經換過去、讀到更新的就不要蓋掉。
      _homeNotes.putIfAbsent(id, () => result.note);
    }
  }

  void _handleHomeNoteChanged() {
    if (!mounted) return;
    unawaited(_loadLatestNote());
    unawaited(_warmHomeNotes());
  }

  Future<void> _loadCharacters({String? selectId}) async {
    final generation = _charactersGate.begin();
    final results = await Future.wait<Object>([
      DatabaseHelper.getCharacters(),
      ContextModeSettings.getGlobalRpEnabled(),
      ToolFeatureSettings.load(),
    ]);
    final rawChars = results[0] as List<Map<String, dynamic>>;
    final starredIds = await UserSettings.getStarredCharacterIds();
    final chars = <Map<String, dynamic>>[
      ...rawChars.where((character) => starredIds.contains(character['id'])),
      ...rawChars.where((character) => !starredIds.contains(character['id'])),
    ];
    final globalRp = results[1] as bool;
    final toolFeatures = results[2] as ToolFeatureState;
    final requestedActiveId =
        selectId ?? await UserSettings.getActiveCharacterId();
    final backgroundEntries =
        await Future.wait<MapEntry<String, BackgroundPreset?>>(
          chars.map((character) async {
            final id = character['id'] as String;
            return MapEntry(
              id,
              await BackgroundPresetService.boundPresetForCharacter(id),
            );
          }),
        );
    final boundBackgrounds = Map<String, BackgroundPreset?>.fromEntries(
      backgroundEntries,
    );
    final requestedIndex = chars.indexWhere(
      (character) => character['id'] == requestedActiveId,
    );
    final activeIndex = requestedIndex >= 0 ? requestedIndex : 0;
    final activeId = chars.isEmpty
        ? 'default'
        : chars[activeIndex]['id'] as String;
    final boundBackground = boundBackgrounds[activeId];

    if (!mounted || !_charactersGate.isCurrent(generation)) return;
    // Invalidate callbacks from the outgoing PageView before replacing the
    // list. A newly-created character sorts to index 0; without this guard an
    // old page index can be interpreted against the new list and select it.
    _characterCarouselRevision++;
    final outgoing = _carouselController
      ?..removeListener(_handleCharacterCarouselMotion);
    _carouselController = PageController(
      viewportFraction: 0.72,
      initialPage: activeIndex,
    )..addListener(_handleCharacterCarouselMotion);
    _disposeAfterDetach(outgoing);
    _currentCarouselPage = activeIndex;

    setState(() {
      _characters = chars;
      _activeCharacterId = activeId;
      _boundBackgroundPreset = boundBackground;
      _homeForegroundPalette = BackgroundForegroundService.cached(
        boundBackground?.homePath ?? '',
      );
      _boundBackgroundPresets = boundBackgrounds;
      _globalRpEnabled = globalRp;
      _shellEconomyEnabled = toolFeatures.shellEconomyEnabled;
    });
    if (chars.length > 10 && starredIds.isEmpty) {
      final shouldShowHint = await UserSettings.markCharacterStarHintShown();
      if (mounted && shouldShowHint) {
        showThemedPillNotice(
          context,
          L.pick(
            en: 'You have more than 10 characters. Star favorites in All characters to keep them at the front of Home.',
            zhTW: '角色已超過 10 位，可在「全部角色」加上星標，讓常用角色排在首頁最前方。',
            zhCN: '角色已超过 10 位，可在“全部角色”加上星标，让常用角色排在首页最前方。',
          ),
        );
      }
    }
    if (activeId != requestedActiveId) {
      unawaited(UserSettings.saveActiveCharacterId(activeId));
    }
    _publishBackgroundSwipeTransition(page: activeIndex.toDouble());
    unawaited(_loadHomeForegroundPalette(boundBackground));
    _beginOnlineDwell(activeId);
    unawaited(_loadKeepAliveInfo(characterId: activeId));

    // TODO: 每日自動發放貝殼 — 遊戲上線後刪除
    if (toolFeatures.shellEconomyEnabled) {
      final charIds = chars.map((c) => c['id'] as String).toList();
      final selectedPersona = await UserPersonaService.selectedPersona();
      final personas = await UserPersonaService.listPersonas();
      final personaIds = <String>[
        selectedPersona.id,
        ...personas
            .map((persona) => persona.id)
            .where((id) => id != selectedPersona.id),
      ];
      ScratchService.checkDailyGrant(
        characterIds: charIds,
        userPersonaIds: personaIds,
      ).then((_) {
        if (mounted && _charactersGate.isCurrent(generation)) {
          _loadUserCoins();
        }
      });
    }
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

  /// 首頁完整（重）載：先校正 active character（失效→退第一個並持久化），
  /// 再依資料庫／偏好順序載入所有附屬狀態。
  /// 兩個入口共用：initState 啟動、備份覆蓋還原後。
  /// 整份資料換過之後：角色頁一直活著、不會自己重讀，換 key 讓它從頭載入。
  Future<void> _reloadHomeAfterRestore() async {
    if (mounted) setState(() => _restoreRevision++);
    unawaited(_loadGroupChats());
    await _reloadHomeData();
  }

  Future<void> _reloadHomeData() async {
    final chars = await DatabaseHelper.getCharacters();
    var activeId = await UserSettings.getActiveCharacterId();
    final activeStillExists = chars.any((row) => row['id'] == activeId);
    if (!activeStillExists) {
      activeId = chars.isEmpty ? 'default' : chars.first['id'].toString();
      await UserSettings.saveActiveCharacterId(activeId);
    }

    await _loadCharacters(selectId: activeId);
    await Future.wait([
      _loadLatestNote(),
      _loadPersonaShelf(),
      _loadUserCoins(),
      _loadKeepAliveInfo(characterId: activeId),
      _refreshLastBackupTime(),
    ]);
    unawaited(_warmHomeNotes());
  }

  Future<void> _selectCharacter(String id) async {
    if (id == _activeCharacterId && _characters.isNotEmpty) return;
    final generation = ++_characterSelectionGeneration;
    _charactersGate.invalidate();
    final previousIndex = _characters.indexWhere(
      (character) => character['id'] == _activeCharacterId,
    );
    final nextIndex = _characters.indexWhere(
      (character) => character['id'] == id,
    );
    final transitionDirection = previousIndex >= 0 && nextIndex < previousIndex
        ? BackgroundTransitionDirection.leftToRight
        : BackgroundTransitionDirection.rightToLeft;

    // UI selection must change before any persistence or database await.
    if (mounted) {
      setState(() {
        _activeCharacterId = id;
        _boundBackgroundPreset = _boundBackgroundPresets[id];
        _homeForegroundPalette = BackgroundForegroundService.cached(
          _boundBackgroundPreset?.homePath ?? '',
        );
        _backgroundTransitionDirection = transitionDirection;
        _backgroundTransitionRevision++;
        _onlineDwellReady = false;
        _heartbeat = null;
        _keepAliveConvId = null;
        _keepAliveConvTitle = null;
      });
    }
    unawaited(_loadHomeForegroundPalette(_boundBackgroundPresets[id]));
    _beginOnlineDwell(id);
    _noteGate.invalidate();
    _keepAliveGate.invalidate();

    unawaited(_loadLatestNote(characterId: id));
    unawaited(_loadPersonaShelf());
    unawaited(_loadKeepAliveInfo(characterId: id));
    await UserSettings.saveActiveCharacterId(id);
    if (generation != _characterSelectionGeneration) {
      // A slower, older write may have landed last. Reassert the current choice.
      await UserSettings.saveActiveCharacterId(_activeCharacterId);
      return;
    }

    final char = await DatabaseHelper.getCharacter(id);
    if (generation != _characterSelectionGeneration) return;
    if (char != null && id == _activeCharacterId) {
      await UserSettings.saveCharacterName(char['name'] ?? '');
    }

    if (!mounted ||
        generation != _characterSelectionGeneration ||
        id != _activeCharacterId) {
      return;
    }

    // 讓輪盤滾到選中的角色
    final targetIndex = _characters.indexWhere((c) => c['id'] == id);
    if (targetIndex >= 0 &&
        _carouselController != null &&
        _carouselController!.hasClients &&
        _currentCarouselPage != targetIndex) {
      _carouselController!.animateToPage(
        targetIndex,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  void _beginOnlineDwell(String characterId) {
    _onlineDwellTimer?.cancel();
    if (!mounted) return;
    _onlineDwellElapsed = false;
    if (_onlineDwellReady) setState(() => _onlineDwellReady = false);
    _publishBackgroundSwipeTransition();
    _onlineDwellTimer = Timer(_characterArrivalDuration, () {
      if (!mounted || _activeCharacterId != characterId) return;
      _onlineDwellElapsed = true;
      _refreshOnlineDwellReady();
    });
  }

  void _handleCharacterCarouselMotion() {
    _publishBackgroundSwipeTransition();
    _refreshOnlineDwellReady();
  }

  void _refreshOnlineDwellReady() {
    if (!mounted) return;
    final controller = _carouselController;
    final activeIndex = _characters.indexWhere(
      (character) => character['id'] == _activeCharacterId,
    );
    final page = controller != null && controller.hasClients
        ? controller.page
        : activeIndex.toDouble();
    final settled =
        activeIndex >= 0 && page != null && (page - activeIndex).abs() < 0.002;
    final nextReady = _onlineDwellElapsed && settled;
    if (nextReady == _onlineDwellReady) return;
    setState(() => _onlineDwellReady = nextReady);
    _publishBackgroundSwipeTransition(page: page);
  }

  void _publishBackgroundSwipeTransition({double? page}) {
    if (_characters.isEmpty) {
      _backgroundSwipeTransition.value = BackgroundSwipeTransition(
        leftPreset: _boundBackgroundPreset,
        rightPreset: _boundBackgroundPreset,
        onlineReady: _onlineDwellReady,
      );
      return;
    }
    final controller = _carouselController;
    final rawPage =
        page ??
        (controller != null && controller.hasClients
            ? controller.page
            : _currentCarouselPage.toDouble()) ??
        _currentCarouselPage.toDouble();
    final boundedPage = rawPage.clamp(0.0, _characters.length - 1.0);
    final leftIndex = boundedPage.floor();
    final rightIndex = boundedPage.ceil();
    final leftId = _characters[leftIndex]['id'] as String;
    final rightId = _characters[rightIndex]['id'] as String;
    _backgroundSwipeTransition.value = BackgroundSwipeTransition(
      leftPreset: _boundBackgroundPresets[leftId],
      rightPreset: _boundBackgroundPresets[rightId],
      progress: rightIndex == leftIndex ? 0 : boundedPage - leftIndex,
      onlineReady: _onlineDwellReady,
    );
  }

  Future<void> _loadHomeForegroundPalette(BackgroundPreset? preset) async {
    // 停在哪個角色就先備好他的聊天背景，點進去時不用等。
    unawaited(ChatBackdrop.warmCharacter(context, _activeCharacterId));
    final generation = ++_backgroundForegroundGeneration;
    final path = preset?.homePath.trim() ?? '';
    final palette = await BackgroundForegroundService.resolve(path);
    final backdrop = await homeSheetBackdrop(preset);
    if (!mounted || generation != _backgroundForegroundGeneration) return;
    if ((_boundBackgroundPreset?.homePath.trim() ?? '') != path) return;
    setState(() {
      _homeForegroundPalette = palette;
      _sidebarColors = backdrop?.colors;
    });
  }

  Future<void> _startNewChat() async {
    if (_isStartingChat) return;
    if (_characters.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(L.get('char_create_hint'))));
      return;
    }

    _isStartingChat = true;
    try {
      // 防禦：active ID 可能因競態殘留 'default'，校正為實際角色
      var charId = _activeCharacterId;
      if (!_characters.any((c) => c['id'] == charId)) {
        charId = _characters.first['id'] as String;
        _activeCharacterId = charId;
        unawaited(UserSettings.saveActiveCharacterId(charId));
      }

      final convId = const Uuid().v4();
      final mode = await ContextModeSettings.effectiveMode(charId);
      if (!mounted) return;
      var continuityId = 'main';
      if (mode == ContextMode.rp) {
        await DatabaseHelper.ensureDefaultRpStoryline(charId);
        final storylines = await DatabaseHelper.getRpStorylines(charId);
        if (storylines.isEmpty) return;
        var selected = storylines.first;
        for (final storyline in storylines) {
          if (storyline['is_default'] == 1) {
            selected = storyline;
            break;
          }
        }
        continuityId = selected['id']?.toString() ?? 'main';
      }
      final resolvedPersona = await UserPersonaService.resolveForNewWindow(
        characterId: charId,
        contextMode: mode,
        continuityId: continuityId,
      );
      final conv = Conversation(
        id: convId,
        characterId: charId,
        contextMode: mode,
        continuityId: continuityId,
        userPersonaId: resolvedPersona.persona.id,
        userPersonaSnapshot: resolvedPersona.promptSnapshot,
      );
      await DatabaseHelper.createConversation(conv);

      if (mounted) {
        await _pushChatRoute(arguments: convId, restoreCharacterId: charId);
        if (await DatabaseHelper.getMessageCount(convId) == 0) {
          if (KeepAliveService.instance.activeConversationId == convId) {
            await KeepAliveService.instance.stop();
          }
          await DatabaseHelper.deleteConversation(convId);
        }
        // 從聊天頁返回 → 刷新保活狀態 + 貝殼餘額
        await _refreshAfterChatReturn();
      }
    } catch (e) {
      debugPrint('_startNewChat failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              L.pick(
                en: 'Could not open chat: $e',
                zhTW: '無法開啟對話：$e',
                zhCN: '无法打开对话：$e',
              ),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _isStartingChat = false;
    }
  }

  Future<void> _toggleProfileThemeMode() async {
    final nextPreset = YanciTheme.isDark
        ? await ThemeSettings.getLastLightPreset()
        : await ThemeSettings.getLastDarkPreset();

    if (!mounted) return;
    await ThemeSettings.restoreThemeBubbleColors(nextPreset);
    if (!mounted) return;
    YanciTheme.setPreset(nextPreset);
    setState(() {});
    themeNotifier.value++;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: YanciTheme.isDark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: YanciTheme.isDark
            ? Brightness.light
            : Brightness.dark,
      ),
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    await ThemeSettings.saveThemePreset(nextPreset);
  }

  Future<void> _refreshProfileTheme() async {
    final preset = await BackgroundPresetService.boundPresetForCharacter(
      _activeCharacterId,
    );
    if (!mounted) return;
    setState(() {
      _boundBackgroundPreset = preset;
      _boundBackgroundPresets[_activeCharacterId] = preset;
      _homeForegroundPalette = BackgroundForegroundService.cached(
        preset?.homePath ?? '',
      );
    });
    await _loadHomeForegroundPalette(preset);
  }

  @override
  Widget build(BuildContext context) {
    // 角色頁罩著主題底色時，側邊欄底下也是主題色，跟著照主題。
    final sidebarColors =
        DesktopLayout.isDocked(context) ||
            (_currentTab == 0 && !_characterPageOnImage)
        ? null
        : _sidebarColors;
    return HoltSidebarShell(
      key: _sidebarKey,
      colors: sidebarColors,
      sidebar: HoltControlSidebar(
        palette: sidebarColors?.palette,
        guideVisible: _guideAvailable,
        guideShowIntro: _showGuideIntro,
        shellEconomyVisible: _shellEconomyEnabled,
        shellBalance: _userCoins,
        onGuideTap: () => unawaited(_openGuide()),
        onGuideIntroCompleted: () => unawaited(_completeGuideIntro()),
        onShopTap: () => unawaited(_showShopBottomSheet(context)),
        onBackpackTap: () =>
            unawaited(_showBackpackBottomSheet(context, 'user')),
      ),
      background: GradientBackground(
        // 背景來源始終是首頁目前交流角色；角色頁只把綁定圖片失焦（設定關掉時
        // 再罩主題底色），不讓角色卡輪盤的瀏覽位置改變背景來源。
        scope: YanciBackgroundScope.home,
        presetOverride: _boundBackgroundPreset,
        transitionDirection: _backgroundTransitionDirection,
        transitionRevision: _backgroundTransitionRevision,
        transitionDuration: _characterArrivalDuration,
        customBackgroundVeiled: _currentTab == 0,
        customBackgroundVeilTinted: !_characterPageOnImage,
        swipeTransition: _backgroundSwipeTransition,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: 88,
              child: TickerMode(
                enabled: YanciTheme.starEnabled && !_reduceMotion,
                child: Offstage(
                  offstage: !YanciTheme.starEnabled,
                  child: const RepaintBoundary(child: AmbientParticleField()),
                ),
              ),
            ),
          ],
        ),
      ),
      child: Scaffold(
        extendBody: true,
        backgroundColor: Colors.transparent,
        // 底部不在這裡留白：角色頁要能捲到懸浮導航欄底下（像聊天列表
        // 滑到輸入框底下），不再在導航欄頂端被硬切一刀。首頁／我的
        // 各自在 _buildCurrentPage 內保留原本的底部安全區，版面不變。
        body: Stack(
          fit: StackFit.expand,
          children: [
            _characterPageCard(),
            SafeArea(bottom: false, child: _buildCurrentPage()),
          ],
        ),
        bottomNavigationBar: YanciBottomNavBar(
          activeIndex: _currentTab,
          reduceMotion: _reduceMotion,
          backgroundPalette: _currentTab == 0 && !_characterPageOnImage
              ? null
              : _homeForegroundPalette,
          onTap: _handleNavTap,
        ),
      ),
    );
  }

  /// 「角色」頁鋪在背景上的那張無邊框透明卡片：狀態列到導航欄底下整片蓋滿。
  /// 用背景自己的主色，把太亮太暗的地方往中間收；字色就是對這個主色算的。
  Widget _characterPageCard() {
    final image = _homeForegroundPalette?.dominant;
    return IgnorePointer(
      child: AnimatedOpacity(
        key: const ValueKey('character-page-card'),
        opacity: _currentTab == 0 && _characterPageOnImage ? 1 : 0,
        duration: _reduceMotion ? Duration.zero : TabTransitionStack.duration,
        curve: Curves.easeInOut,
        child: ColoredBox(
          color: (image ?? Colors.transparent).withValues(
            alpha: image == null ? 0 : _characterPageCardAlpha,
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentPage() {
    // 三個底部導航頁保持同層且持續存活；角色頁不再 push 新 route，
    // 因此底部導航和外層側邊欄手勢都不會消失。
    return TabTransitionStack(
      index: _currentTab,
      children: [
        TickerMode(
          enabled: _currentTab == 0,
          child: PageInk(
            palette: _characterPageOnImage ? _homeForegroundPalette : null,
            child: CharacterListScreen(
              key: ValueKey('home-character-list-$_restoreRevision'),
              embedded: true,
              background: _characterPageOnImage ? _boundBackgroundPreset : null,
              activeCharacterId: _activeCharacterId,
              onActiveCharacterChanged: (id) =>
                  unawaited(_loadCharacters(selectId: id)),
            ),
          ),
        ),
        TickerMode(
          enabled: _currentTab == 1,
          child: SafeArea(
            top: false,
            left: false,
            right: false,
            child: _buildHomePage(),
          ),
        ),
        TickerMode(
          enabled: _currentTab == 2,
          child: SafeArea(
            top: false,
            left: false,
            right: false,
            child: _buildProfilePage(),
          ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════
  // 主頁
  // ═══════════════════════════════════

  /// 換角色（[key] 變了）時舊內容淡出、新內容淡入。新角色的「繼續對話」晚幾幀
  /// 才讀到，剛好落在淡入最淡的時候，不會看到它跳出來。
  Widget _fadeOnSwitch({required Key key, required Widget child}) =>
      AnimatedSwitcher(
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 280),
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeInOut,
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: KeyedSubtree(key: key, child: child),
      );

  Widget _buildHomePage() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        // 扣除底部導航欄（extendBody: true 所以 h 包含被遮住的部分）
        const navBarH = YanciBottomNavBar.standardHeight;
        final visibleH = h - navBarH;
        // 輪盤以畫面上 1/3 線為基準，再整組下移。
        // 輪盤內容含四行簽名與卡片下方的在線提示；高度與輪盤 widget 一致，
        // 避免提示文字在 Positioned 內被擠出底部。
        final carouselH = Theme.of(context).platform == TargetPlatform.iOS
            ? 136.0
            : 156.0;
        final carouselCenterY = visibleH / 3;
        final baseCarouselTop = max(0.0, carouselCenterY - carouselH / 2);
        final carouselTop = baseCarouselTop + _homeCarouselOffsetY;
        // 問候語放在「切換列底緣」到「卡片頂端」之間，用 Center 依實際行數
        // 置中（一行、兩行都在正中間）。以前拿輪盤下移前的位置、少算切換列、
        // 又假設字高 40 去減，整體偏高約 20。
        final greetingSpaceBottom = carouselTop + _homeCardTopInset;
        final canShowGreeting =
            greetingSpaceBottom - _homeTopBarBottom >= _homeGreetingMinSpace;

        return Stack(
          children: [
            // ═══ 問候文本 ═══
            if (canShowGreeting)
              Positioned(
                top: _homeTopBarBottom,
                left: 0,
                right: 0,
                height: greetingSpaceBottom - _homeTopBarBottom,
                child: _fadeOnSwitch(
                  key: ValueKey(
                    _homeGroupTrackActive
                        ? 'home-group-greeting-${_activeGroupChat?.id ?? 'empty'}'
                        : 'home-greeting-$_activeCharacterId',
                  ),
                  child: Center(
                    child: _homeGroupTrackActive
                        ? _buildGroupGreeting()
                        : _buildGreeting(),
                  ),
                ),
              ),
            if (!canShowGreeting && !_homeGroupTrackActive)
              Positioned(
                top: 14,
                right: 68,
                child: Semantics(
                  button: true,
                  label: L.pick(en: 'Open notes', zhTW: '開啟便利貼', zhCN: '打开便利贴'),
                  child: InkWell(
                    onTap: _showNotesSheet,
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: YanciTheme.surfacePanel.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: YanciTheme.accent.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Icon(
                        Icons.sticky_note_2_outlined,
                        size: 19,
                        color:
                            _homeForegroundPalette?.primary ??
                            YanciTheme.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            // ═══ 角色輪盤／群聊輪盤（雙軌） ═══
            // 兩條軌道都一直掛著、只切換顯示：輪盤的控制器不會在快速切換時
            // 反覆脫離又重接（重接時頁碼對不上、卡片就不見了）。
            Positioned(
              top: carouselTop,
              left: 0,
              right: 0,
              height: carouselH,
              child: IndexedStack(
                index: _homeGroupTrackActive ? 1 : 0,
                children: [
                  TickerMode(
                    enabled: !_homeGroupTrackActive,
                    child: _buildCharacterCarousel(),
                  ),
                  TickerMode(
                    enabled: _homeGroupTrackActive,
                    child: _buildGroupCarousel(),
                  ),
                ],
              ),
            ),
            // ═══ 心跳 + 心電圖 + 正在聊 ═══
            Positioned(
              top: carouselTop + carouselH,
              left: 0,
              right: 0,
              bottom: 28,
              child: _fadeOnSwitch(
                key: ValueKey('home-live-state-$_activeCharacterId'),
                child: Column(
                  children: [
                    if (_anniversariesAt(
                      AnniversaryPlacement.aboveHeartbeat,
                    ).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 2),
                        child: AnniversaryDayCounterGroup(
                          entries: _anniversariesAt(
                            AnniversaryPlacement.aboveHeartbeat,
                          ),
                        ),
                      ),
                    if (!_homeGroupTrackActive &&
                        _keepAliveConvId != null &&
                        (_heartbeat != null || _userFreshBpm != null))
                      _buildHeartbeatValue(),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Semantics(
                        button: true,
                        label: _homeGroupTrackActive
                            ? L.pick(
                                en: 'Start a group chat',
                                zhTW: '開始群聊',
                                zhCN: '开始群聊',
                              )
                            : L.pick(
                                en: 'Start a new chat',
                                zhTW: '開始新對話',
                                zhCN: '开始新对话',
                              ),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _homeGroupTrackActive
                              ? _startNewGroupChat
                              : _startNewChat,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              _buildHeartbeatLine(),
                              _buildPulsingDot(),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!_homeGroupTrackActive && _keepAliveConvId != null)
                      _buildActiveConvEntry(
                        title: _keepAliveConvTitle ?? '',
                        onTap: () async {
                          if (_keepAliveConvId == null) return;
                          await _pushChatRoute(
                            arguments: _keepAliveConvId!,
                            restoreCharacterId: _activeCharacterId,
                          );
                          await _refreshAfterChatReturn();
                        },
                      ),
                    if (_homeGroupTrackActive) ?_buildRecentGroupEntry(),
                  ],
                ),
              ),
            ),
            // ═══ 側邊欄入口與貝殼餘額（左上角）═══
            Positioned(
              top: 12,
              left: 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Windows 寬視窗側邊欄已經釘在左邊，不需要打開按鈕。
                  if (!DesktopLayout.isDocked(context))
                    Tooltip(
                      message: L.pick(
                        en: 'Open settings',
                        zhTW: '打開設定',
                        zhCN: '打开设置',
                      ),
                      child: IconButton(
                        onPressed: () => _sidebarKey.currentState?.open(),
                        icon: Icon(
                          Icons.menu_rounded,
                          size: _homeTopIconSize,
                          color:
                              _homeForegroundPalette?.primary ??
                              YanciTheme.textSecondary.withValues(
                                alpha: _homeTopIconAlpha,
                              ),
                        ),
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                      ),
                    ),
                  // 貝殼餘額只在側邊欄顯示（首頁左上角不再重複）。
                ],
              ),
            ),
            // ═══ 單人 ⇄ 群聊雙軌切換（頂部置中）═══
            // 跟左右兩顆 48 高的圖示同一條中線：同樣從 top 12 起、同樣 48 高再置中。
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              height: 48,
              child: Center(child: _buildHomeTrackSwitcher()),
            ),
            // ═══ 歷史對話按鈕（右上角）═══
            Positioned(
              top: 12,
              right: 20,
              child: Tooltip(
                message: _homeGroupTrackActive
                    ? L.pick(en: 'Group history', zhTW: '群聊歷史', zhCN: '群聊历史')
                    : L.pick(en: 'Chat history', zhTW: '歷史對話', zhCN: '历史对话'),
                child: Semantics(
                  button: true,
                  label: _homeGroupTrackActive
                      ? L.pick(en: 'Group history', zhTW: '群聊歷史', zhCN: '群聊历史')
                      : L.pick(en: 'Chat history', zhTW: '歷史對話', zhCN: '历史对话'),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _homeGroupTrackActive
                        ? _showGroupConversationList
                        : _showConversationList,
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: Icon(
                          Icons.history_rounded,
                          size: _homeTopIconSize,
                          color:
                              _homeForegroundPalette?.primary ??
                              YanciTheme.textSecondary.withValues(
                                alpha: _homeTopIconAlpha,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 58,
              left: 16,
              right: 16,
              child: FirstVisitHint(
                id: 'home_overview',
                body: L.pick(
                  en: 'Tap the heartbeat in the center to open your conversation. The note greeting at the top opens your shared sticky notes; the top-left menu opens the sidebar and Guide.',
                  zhTW: '點中央心電圖即可進入對話；頂部的便利貼問候區可打開你們的留言，左上角則可拉開側邊欄找到「✦ 嚮導」與設定。',
                  zhCN: '点中央心电图即可进入对话；顶部的便利贴问候区可打开你们的留言，左上角可拉开侧边栏找到“✦ 向导”与设置。',
                ),
                guideQuestion: L.pick(
                  en: 'How do I start chatting in Holt?',
                  zhTW: '怎麼在 Holt 開始第一場對話？',
                  zhCN: '怎么在 Holt 开始第一场对话？',
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _defaultHomeGreeting() {
    final hour = DateTime.now().hour;
    var greeting = hour < 6
        ? L.get('greeting_night')
        : hour < 12
        ? L.get('greeting_morning')
        : hour < 18
        ? L.get('greeting_afternoon')
        : L.get('greeting_evening');
    if (_userName.isNotEmpty) greeting = '$greeting，$_userName';
    return greeting;
  }

  /// 換掉輪盤控制器時，舊的那個這一幀還掛在舊的 PageView 上；
  /// 等新的 PageView 換上、舊的脫離之後再丟，不然會「用了已丟棄的控制器」。
  void _disposeAfterDetach(PageController? controller) {
    if (controller == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  /// 首頁頂排左右兩顆圖示（側邊欄、歷史）同一個大小與濃淡，中間的切換才不會看起來歪。
  static const double _homeTopIconSize = 22;
  static const double _homeTopIconAlpha = 0.64;

  /// 問候語字距：原本 1.5，收一點讓 12 字的便箋不用縮就能一行放下。
  static const double _greetingLetterSpacing = 1.0;

  /// 問候語最多縮到這麼小；再放不下才換行。
  static const double _greetingMinFontSize = 15;

  /// 問候語盡量一行：先用原本字級，放不下就逐級縮小，
  /// 縮到 [_greetingMinFontSize] 還放不下才用最小字級換成兩行（兩行盡量等長）。
  Widget _buildFittedGreeting(String text, TextStyle style) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        bool fitsOneLine(double size) {
          final painter = TextPainter(
            text: TextSpan(
              text: text,
              style: style.copyWith(fontSize: size),
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
            maxLines: 1,
          )..layout(maxWidth: constraints.maxWidth);
          return !painter.didExceedMaxLines;
        }

        var size = style.fontSize ?? 20;
        while (size > _greetingMinFontSize && !fitsOneLine(size)) {
          size -= 1;
        }
        final oneLine = fitsOneLine(size);
        return WidowSafeText(
          text,
          style: style.copyWith(fontSize: size),
          textAlign: TextAlign.center,
          maxLines: oneLine ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          balanceLines: !oneLine,
        );
      },
    );
  }

  Widget _buildGreeting() {
    final imagePrimary = _homeForegroundPalette?.primary;
    // 優先顯示 AI 便箋
    final noteToShow = _homeNotes[_activeCharacterId];

    if (noteToShow != null && noteToShow.isNotEmpty) {
      final notePreview = noteToShow.replaceAll(RegExp(r'\s+'), ' ').trim();
      return Semantics(
        button: true,
        label: L.pick(en: 'Open notes', zhTW: '開啟便箋', zhCN: '打开便笺'),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _showNotesSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: _buildFittedGreeting(
              '「$notePreview」',
              TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w300,
                color:
                    imagePrimary ??
                    YanciTheme.textPrimary.withValues(alpha: 0.8),
                fontFamily: YanciTheme.fontFamily,
                letterSpacing: _greetingLetterSpacing,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }

    // 沒有便箋，回退到時間段問候。
    final greeting = _defaultHomeGreeting();

    return Semantics(
      button: true,
      label: L.pick(en: 'Open notes', zhTW: '開啟便箋', zhCN: '打开便笺'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _showNotesSheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          // 還沒讀到這個角色的便利貼：先佔位，不閃一下預設問候再換掉。
          child: Opacity(
            opacity: noteToShow == null ? 0 : 1,
            child: _buildFittedGreeting(
              greeting,
              TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w300,
                color:
                    imagePrimary ??
                    YanciTheme.textPrimary.withValues(alpha: 0.7),
                fontFamily: YanciTheme.fontFamily,
                letterSpacing: _greetingLetterSpacing,
                height: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════
  // 角色輪盤（卡片式撥動切換 + 居中放大 + 兩側漸小漸淡）
  // ═══════════════════════════════════

  // ═══════════════════════════════════
  // 心跳數值顯示（輪盤正下方）
  // ═══════════════════════════════════

  // ═══════════════════════════════════
  // 正在聊窗口入口
  // ═══════════════════════════════════

  // ═══════════════════════════════════
  // 心電圖動畫（貫穿橫屏中段）
  // ═══════════════════════════════════

  /// 便利貼面板

  // ═══════════════════════════════════
  // 歷史對話
  // 歷史對話

  /// 歷史列表操作按鈕 — 最小觸控 44×44（無障礙標準）

  // ═══════════════════════════════════
  // 編輯對話標題
  // ═══════════════════════════════════

  // ═══════════════════════════════════
  // 我的 tab
  // ═══════════════════════════════════

  // ═══════════════════════════════════
  // 底部導航
  // ═══════════════════════════════════

  void _handleNavTap(int index) {
    if (index == _currentTab) return;
    HapticFeedback.selectionClick();
    // 不等存檔：等的話導航藥丸先走、頁面慢一拍才換。
    if (index == 0) {
      unawaited(UserSettings.saveActiveCharacterId(_activeCharacterId));
    }
    setState(() => _currentTab = index);
    if (index != 0) unawaited(_loadCharacters());
    _syncHomeAnimations();
    if (index != 0) unawaited(_refreshBody());
  }
}
