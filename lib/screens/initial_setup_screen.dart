import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart' show themeNotifier;
import '../memory/database.dart';
import '../services/initial_setup_service.dart';
import '../services/backup_service.dart';
import '../services/locale_strings.dart';
import '../services/model_info.dart';
import '../services/provider_model_catalog.dart';
import '../services/settings/api_settings.dart';
import '../services/settings/character_signature_settings.dart';
import '../services/settings/context_mode_settings.dart';
import '../services/settings/theme_settings.dart';
import '../services/settings/memory_settings.dart';
import '../services/settings/user_settings.dart';
import '../services/tool_feature_settings.dart';
import '../services/user_persona_service.dart';
import 'splash_screen.dart';
import 'local_device_sync_screen.dart';
import '../theme/app_theme.dart';
import '../theme/theme_presets.dart';
import '../widgets/ambient_particles.dart';
import '../widgets/gradient_background.dart';
import '../widgets/heartbeat_line.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/yanci_bottom_nav_bar.dart';
import '../widgets/holt_switch.dart';
import '../theme/holt_page_transitions.dart';

final _lightThemePresets = presets
    .where((preset) => !preset.isDark)
    .toList(growable: false);
final _darkThemePresets = presets
    .where((preset) => preset.isDark)
    .toList(growable: false);

/// 首次語言選擇後的功能方案、姓名、精簡 TA 人設與主題選擇。
///
/// 這不是功能導覽：完成後的 API、摘要模型與新視窗提示都由各自畫面內的
/// 弱引導負責，並共同尊重 [UserSettings.isWeakGuidanceEnabled]。
class InitialSetupScreen extends StatefulWidget {
  const InitialSetupScreen({super.key, this.apiConfigurationProbe});

  final Future<bool> Function(String provider)? apiConfigurationProbe;

  @override
  State<InitialSetupScreen> createState() => _InitialSetupScreenState();
}

class _InitialSetupScreenState extends State<InitialSetupScreen>
    with SingleTickerProviderStateMixin {
  final _userNameController = TextEditingController();
  final _userBioController = TextEditingController();
  final _characterNameController = TextEditingController();
  final _genderController = TextEditingController();
  final _relationshipController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _userNameFocus = FocusNode();
  final _characterNameFocus = FocusNode();
  late final PageController _lightThemeCarouselController;
  late final PageController _darkThemeCarouselController;
  late final AnimationController _birthHeartbeatController;

  int _step = 0;
  int _stepDirection = 1;
  late int _lightPreviewIndex;
  late int _darkPreviewIndex;
  // Prevent taps before the existing-character check and saved page have
  // finished loading. Otherwise a fast tap can take the fresh-install branch
  // during a replay and strand the flow on the wrong page.
  bool _busy = true;
  bool _playingBirthHeartbeat = false;
  bool _finishingTheme = false;
  bool _showCharacterNameError = false;
  bool _characterCommitted = false;
  bool _choosingDarkTheme = false;
  bool _lightThemeConfirmed = false;
  bool _darkThemeConfirmed = false;
  bool _themeSelectionTouched = false;
  bool _hasExistingCharacter = false;
  bool _hasApiConfiguration = false;
  String _selectedMode = 'daily';
  bool _customEmotion = true;
  bool _customBioclock = true;
  bool _customTimeline = true;
  bool _customAvatar = false;
  bool _customSelfNotes = true;

  @override
  void initState() {
    super.initState();
    final activePreset = YanciTheme.preset;
    _lightPreviewIndex = _presetIndex(
      _lightThemePresets,
      activePreset.isDark ? 'ivory' : activePreset.id,
    );
    _darkPreviewIndex = _presetIndex(
      _darkThemePresets,
      activePreset.isDark ? activePreset.id : 'nightlamp',
    );
    _lightThemeCarouselController = PageController(
      viewportFraction: 0.22,
      initialPage: _lightPreviewIndex,
    );
    _darkThemeCarouselController = PageController(
      viewportFraction: 0.22,
      initialPage: _darkPreviewIndex,
    );
    _birthHeartbeatController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 540),
    );
    _restoreProgress();
  }

  int _presetIndex(List<ThemePreset> choices, String id) {
    final index = choices.indexWhere((preset) => preset.id == id);
    return index < 0 ? 0 : index;
  }

  Future<void> _restoreProgress() async {
    final name = await UserSettings.getUserName();
    final bio = await UserSettings.getUserBio();
    final savedStep = await UserSettings.getInitialSetupStep();
    var hasExistingCharacter = false;
    try {
      hasExistingCharacter = await InitialSetupService.hasExistingCharacter();
    } catch (_) {
      // The first frame must remain usable while the local database is still
      // being initialized (and in widget tests without a sqflite factory).
    }
    final savedMode = await UserSettings.getInitialSetupMode();
    final normalizedMode = switch (savedMode) {
      'basic' => 'later',
      'advanced' => 'daily',
      'custom' => 'both',
      '' => 'daily',
      _ => savedMode,
    };
    final restoredStep = savedStep == 0
        ? 0
        : savedMode.isEmpty
        ? (savedStep >= 3 ? savedStep : (name.isNotEmpty ? 2 : 1))
        : hasExistingCharacter
        ? (savedStep >= 4 ? 4 : 3)
        : savedStep;
    if (!mounted) return;
    if (name.isNotEmpty) _userNameController.text = name;
    if (bio.isNotEmpty) _userBioController.text = bio;
    setState(() {
      _selectedMode = normalizedMode;
      _hasExistingCharacter = hasExistingCharacter;
      _step = restoredStep;
      _characterCommitted = hasExistingCharacter;
      // The first page only depends on saved progress and local characters.
      // Keychain/API and theme restoration must not keep its actions disabled.
      _busy = false;
    });

    var hasApiConfiguration = false;
    try {
      final provider = await ApiSettings.getApiProvider();
      hasApiConfiguration =
          await (widget.apiConfigurationProbe ??
              ApiSettings.hasUsableProviderConfiguration)(provider);
    } catch (_) {
      // API 偵測失敗不應阻塞純本機的新手流程；連線頁仍可稍後重試。
    }
    final savedEmotion = await MemorySettings.isAbilityEnabled('emotion');
    final savedBioclock = await MemorySettings.isAbilityEnabled('bioclock');
    final savedTimeline = await MemorySettings.getTimelineEnabled();
    final savedSelfNotes = await MemorySettings.getSelfNotesEnabled();
    final savedAvatar = await UserSettings.getShowChatAvatar();
    final savedLightPreset = await ThemeSettings.getLastLightPreset();
    final savedDarkPreset = await ThemeSettings.getLastDarkPreset();
    if (!mounted) return;
    setState(() {
      _customEmotion = savedEmotion;
      _customBioclock = savedBioclock;
      _customTimeline = savedTimeline;
      _customSelfNotes = savedSelfNotes;
      _customAvatar = savedAvatar;
      _hasApiConfiguration = hasApiConfiguration;
      if (!_themeSelectionTouched) {
        final activePreset = YanciTheme.preset;
        _lightPreviewIndex = _presetIndex(
          _lightThemePresets,
          activePreset.isDark ? savedLightPreset : activePreset.id,
        );
        _darkPreviewIndex = _presetIndex(
          _darkThemePresets,
          activePreset.isDark ? activePreset.id : savedDarkPreset,
        );
      }
    });
    if (!_themeSelectionTouched) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_lightThemeCarouselController.hasClients) {
          _lightThemeCarouselController.jumpToPage(_lightPreviewIndex);
        }
        if (_darkThemeCarouselController.hasClients) {
          _darkThemeCarouselController.jumpToPage(_darkPreviewIndex);
        }
      });
    }
  }

  @override
  void dispose() {
    _birthHeartbeatController.dispose();
    _userNameController.dispose();
    _userBioController.dispose();
    _characterNameController.dispose();
    _genderController.dispose();
    _relationshipController.dispose();
    _descriptionController.dispose();
    _userNameFocus.dispose();
    _characterNameFocus.dispose();
    _lightThemeCarouselController.dispose();
    _darkThemeCarouselController.dispose();
    super.dispose();
  }

  Future<void> _continueFromName() async {
    if (_busy) return;
    final name = _userNameController.text.trim();
    final bio = _userBioController.text.trim();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      await UserSettings.saveUserName(name);
      await UserSettings.saveUserBio(bio);
      if (name.isNotEmpty || bio.isNotEmpty) {
        await UserPersonaService.syncDefaultPersonaIdentity(
          displayName: name,
          bio: bio,
        );
      }
      await UserSettings.saveInitialSetupStep(2);
      if (!mounted) return;
      HapticFeedback.selectionClick();
      setState(() {
        _busy = false;
        _stepDirection = 1;
        _step = 2;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not save your identity. Please try again.',
              zhTW: '暫時無法保存你的身分，請再試一次。',
              zhCN: '暂时无法保存你的身份，请再试一次。',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _skipName() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await UserSettings.saveInitialSetupStep(2);
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _stepDirection = 1;
      _step = 2;
    });
  }

  Future<void> _saveCharacter() async {
    if (_busy) return;
    final name = _characterNameController.text.trim();
    if (name.isEmpty) {
      setState(() => _showCharacterNameError = true);
      _characterNameFocus.requestFocus();
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() => _busy = true);
    try {
      await InitialSetupService.createCharacter(
        InitialCharacterDraft(
          name: name,
          gender: _genderController.text,
          relationship: _relationshipController.text,
          description: _descriptionController.text,
        ),
      );
      await UserSettings.saveInitialSetupStep(3);
      if (!mounted) return;
      if (!reduceMotion) {
        HapticFeedback.mediumImpact();
        setState(() => _playingBirthHeartbeat = true);
        await _birthHeartbeatController.forward(from: 0);
        if (!mounted) return;
      } else {
        HapticFeedback.selectionClick();
      }
      setState(() {
        _busy = false;
        _playingBirthHeartbeat = false;
        _stepDirection = 1;
        _step = 3;
        _characterCommitted = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _playingBirthHeartbeat = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not create TA. Please try again.',
              zhTW: '暫時無法建立 TA，請再試一次。',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _skipCharacter() async {
    if (_busy) return;
    setState(() => _busy = true);
    await UserSettings.saveInitialSetupStep(3);
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _busy = false;
      _stepDirection = 1;
      _step = 3;
      _characterCommitted = false;
    });
  }

  Future<void> _openApiSettings() async {
    if (_busy) return;
    await Navigator.of(context).pushNamed('/api_settings');
    final provider = await ApiSettings.getApiProvider();
    final connected = await ApiSettings.hasUsableProviderConfiguration(
      provider,
    );
    if (!mounted) return;
    setState(() => _hasApiConfiguration = connected);
  }

  Future<void> _continueFromConnection() async {
    if (_busy || !_hasApiConfiguration) return;
    await UserSettings.saveInitialSetupStep(4);
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _stepDirection = 1;
      _step = 4;
    });
  }

  Future<void> _skipConnection() async {
    if (_busy) return;
    await UserSettings.saveInitialSetupStep(4);
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _stepDirection = 1;
      _step = 4;
    });
  }

  void _selectThemeMode(bool dark) {
    if (_busy || _choosingDarkTheme == dark) return;
    HapticFeedback.selectionClick();
    setState(() {
      _themeSelectionTouched = true;
      _choosingDarkTheme = dark;
    });
    _syncActiveThemeCarouselAfterBuild();
  }

  void _syncActiveThemeCarouselAfterBuild() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = _choosingDarkTheme
          ? _darkThemeCarouselController
          : _lightThemeCarouselController;
      final index = _choosingDarkTheme ? _darkPreviewIndex : _lightPreviewIndex;
      if (controller.hasClients && controller.page?.round() != index) {
        controller.jumpToPage(index);
      }
    });
  }

  void _previewTheme(int index) {
    final currentIndex = _choosingDarkTheme
        ? _darkPreviewIndex
        : _lightPreviewIndex;
    if (currentIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() {
      _themeSelectionTouched = true;
      if (_choosingDarkTheme) {
        _darkPreviewIndex = index;
        _darkThemeConfirmed = false;
      } else {
        _lightPreviewIndex = index;
        _lightThemeConfirmed = false;
      }
    });
  }

  Future<void> _applyThemePair({required bool activateDark}) async {
    if (_busy) return;
    final lightPreset = _lightThemePresets[_lightPreviewIndex];
    final darkPreset = _darkThemePresets[_darkPreviewIndex];
    final activePreset = activateDark ? darkPreset : lightPreset;
    final previousId = YanciTheme.presetId;
    final previousLightId = await ThemeSettings.getLastLightPreset();
    final previousDarkId = await ThemeSettings.getLastDarkPreset();
    final previousPreset = findPreset(previousId);
    final rollbackLightId = previousPreset.isDark
        ? previousLightId
        : previousId;
    final rollbackDarkId = previousPreset.isDark ? previousId : previousDarkId;
    if (!mounted) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _busy = true;
      _finishingTheme = !reduceMotion;
    });

    try {
      await ThemeSettings.saveThemePair(
        lightPresetId: lightPreset.id,
        darkPresetId: darkPreset.id,
        activePresetId: activePreset.id,
      );
      await ThemeSettings.restoreThemeBubbleColors(activePreset.id);
      YanciTheme.setPreset(activePreset.id);
      themeNotifier.value++;
      if (!reduceMotion) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
        if (!mounted) return;
      }
      await _completeAndOpenHome(skipAllGuidance: false);
    } catch (_) {
      await ThemeSettings.saveThemePair(
        lightPresetId: rollbackLightId,
        darkPresetId: rollbackDarkId,
        activePresetId: previousId,
      );
      await ThemeSettings.restoreThemeBubbleColors(previousId);
      YanciTheme.setPreset(previousId);
      themeNotifier.value++;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _finishingTheme = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not save the themes. Please try again.',
              zhTW: '暫時無法保存日夜主題，請再試一次。',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _skipTheme() => _finish(skipAllGuidance: false);

  Future<void> _continueFromMode(String mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await UserSettings.saveInitialSetupMode(mode);
      final tools = await ToolFeatureSettings.load();
      if (mode == 'basic' || mode == 'later') {
        await ContextModeSettings.setGlobalRpEnabled(false);
        await MemorySettings.saveTimelineEnabled(false);
        await MemorySettings.saveSelfNotesEnabled(false);
        await MemorySettings.saveTimelinePromptMode('normal');
        await MemorySettings.saveRpWorldbookAutoWriteEnabled(false);
        await CharacterSignatureSettings.setEnabled(false);
        await ToolFeatureSettings.saveState(
          tools.withAll(false).copyWith(rpDailyLifeToolsEnabled: false),
        );
      } else if (mode == 'advanced' || mode == 'daily') {
        await ContextModeSettings.setGlobalRpEnabled(false);
        await MemorySettings.saveTimelineEnabled(true);
        await MemorySettings.saveSelfNotesEnabled(true);
        await MemorySettings.saveTimelinePromptMode('normal');
        await MemorySettings.saveRpWorldbookAutoWriteEnabled(false);
        await CharacterSignatureSettings.setEnabled(true);
        await ToolFeatureSettings.saveState(
          tools.withAll(true).copyWith(rpDailyLifeToolsEnabled: false),
        );
      } else if (mode == 'rp') {
        await ContextModeSettings.setGlobalRpEnabled(true);
        await MemorySettings.saveTimelineEnabled(true);
        await MemorySettings.saveSelfNotesEnabled(false);
        await MemorySettings.saveTimelinePromptMode('plot');
        await MemorySettings.saveRpWorldbookAutoWriteEnabled(true);
        await CharacterSignatureSettings.setEnabled(false);
        // RP 的修正、記憶與世界書動作依賴工具協議；重跑引導時不能
        // 沿用基礎模式留下的關閉狀態。日常生活工具仍由下方總開關隔離。
        await ToolFeatureSettings.saveState(
          tools
              .withAll(true)
              .copyWith(
                emotionEnabled: false,
                bioclockEnabled: false,
                shellEconomyEnabled: tools.shellEconomyEnabled,
                modelGreetingEnabled: tools.modelGreetingEnabled,
                emailDraftEnabled: tools.emailDraftEnabled,
                rpDailyLifeToolsEnabled: false,
              ),
        );
      } else if (mode == 'both') {
        await ContextModeSettings.setGlobalRpEnabled(false);
        await MemorySettings.saveTimelineEnabled(true);
        await MemorySettings.saveSelfNotesEnabled(true);
        await MemorySettings.saveTimelinePromptMode('normal');
        await MemorySettings.saveRpWorldbookAutoWriteEnabled(true);
        await CharacterSignatureSettings.setEnabled(true);
        await ToolFeatureSettings.saveState(
          tools.withAll(true).copyWith(rpDailyLifeToolsEnabled: false),
        );
      } else {
        await ContextModeSettings.setGlobalRpEnabled(false);
        await MemorySettings.setAbilityEnabled('emotion', _customEmotion);
        await MemorySettings.setAbilityEnabled('bioclock', _customBioclock);
        await MemorySettings.saveTimelineEnabled(_customTimeline);
        await MemorySettings.saveSelfNotesEnabled(_customSelfNotes);
        await UserSettings.saveShowChatAvatar(_customAvatar);
        await MemorySettings.saveTimelinePromptMode('normal');
      }
      // 方案只設定預設值；不鎖定策略。已有角色重新走引導時，先套用
      // 「含記憶方案預設使用蛛網記憶」，之後仍可在「記憶」頁切回經典記憶。
      if (_hasExistingCharacter) {
        final activeId = await UserSettings.getActiveCharacterId();
        if (activeId != 'default') {
          await DatabaseHelper.updateCharacter(activeId, {
            'is_spider_web_enabled': 1,
          });
        }
      }
      final nextStep = _hasExistingCharacter ? 3 : 1;
      await UserSettings.saveInitialSetupStep(nextStep);
      if (!mounted) return;
      HapticFeedback.selectionClick();
      setState(() {
        _busy = false;
        _stepDirection = 1;
        _step = nextStep;
      });
    } catch (error) {
      debugPrint('Initial setup mode apply failed: $error');
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not save this setup. Please try again.',
              zhTW: '暫時無法保存這套設定，請再試一次。',
              zhCN: '暂时无法保存这套设置，请再试一次。',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _skipAllGuidance() => _finish(skipAllGuidance: true);

  Future<void> _restoreBackup() async {
    if (_busy) return;
    final mode = await showModalBottomSheet<String>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: YanciTheme.surfacePanel,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: Text(L.pick(en: 'Restore from a file', zhTW: '從本地檔案還原')),
              onTap: () => Navigator.pop(sheetContext, 'file'),
            ),
            ListTile(
              leading: const Icon(Icons.wifi_rounded),
              title: Text(
                L.pick(en: 'Face-to-face Wi-Fi sync', zhTW: '面對面 Wi-Fi 同步'),
              ),
              onTap: () => Navigator.pop(sheetContext, 'wifi'),
            ),
          ],
        ),
      ),
    );
    if (mode == null || !mounted) return;
    if (mode == 'wifi') {
      final restored = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const LocalDeviceSyncScreen()),
      );
      if (restored == true) {
        await _completeAndOpenHome(skipAllGuidance: true);
      }
      return;
    }

    final picked = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: false,
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final file = File(path);
      final encrypted = await BackupService.isEncryptedBackup(path);
      if (!mounted) return;
      String? password;
      if (encrypted) {
        password = await showHoltDialog<String>(
          context: context,
          builder: (dialogContext) => ManagedTextControllers(
            initialValues: const <String>[''],
            builder: (dialogContext, controllers) => AlertDialog(
              title: Text(L.pick(en: 'Backup password', zhTW: '備份密碼')),
              content: TextField(
                controller: controllers.single,
                obscureText: true,
                autofocus: true,
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(L.get('cancel')),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.pop(dialogContext, controllers.single.text),
                  child: Text(L.pick(en: 'Restore', zhTW: '還原')),
                ),
              ],
            ),
          ),
        );
        if (password == null || password.trim().isEmpty) return;
      }
      final header = await file.openRead(0, 4).first;
      final isZip =
          header.length >= 2 && header[0] == 0x50 && header[1] == 0x4b;
      if (encrypted) {
        await BackupService.importEncryptedPortableBundle(
          path: path,
          password: password!,
        );
      } else if (isZip) {
        await BackupService.importPortableBundle(path);
      } else {
        await BackupService.importFromJson(
          jsonDecode(await file.readAsString()) as Map<String, dynamic>,
        );
      }
      await _completeAndOpenHome(skipAllGuidance: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Restore failed: $error',
              zhTW: '還原失敗：$error',
              zhCN: '还原失败：$error',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted && _busy) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _returnToLanguageSelection() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await UserSettings.saveInitialSetupStep(0);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const SplashScreen(showLanguagePicker: true),
      ),
    );
  }

  Future<void> _finish({required bool skipAllGuidance}) async {
    if (_busy) return;
    setState(() => _busy = true);
    await _completeAndOpenHome(skipAllGuidance: skipAllGuidance);
  }

  Future<void> _completeAndOpenHome({required bool skipAllGuidance}) async {
    await UserSettings.completeInitialSetup(skipAllGuidance: skipAllGuidance);
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false);
  }

  Future<void> _returnToPreviousStep() async {
    if (_busy || _step == 0) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_step == 4) {
      await UserSettings.saveInitialSetupStep(3);
      if (mounted) {
        setState(() {
          _stepDirection = -1;
          _step = 3;
        });
      }
      return;
    }
    if (_step == 3) {
      // 已建立正式角色後略過建卡頁，避免返回時重複產生角色資料。
      final target = _characterCommitted ? 1 : 2;
      await UserSettings.saveInitialSetupStep(target);
      if (mounted) {
        setState(() {
          _stepDirection = -1;
          _step = target;
        });
      }
      return;
    }
    if (_step == 2) {
      await UserSettings.saveInitialSetupStep(1);
      if (mounted) {
        setState(() {
          _stepDirection = -1;
          _step = 1;
        });
      }
      return;
    }
    await UserSettings.saveInitialSetupStep(0);
    if (mounted) {
      setState(() {
        _stepDirection = -1;
        _step = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final activeThemePreview = _choosingDarkTheme
        ? _darkThemePresets[_darkPreviewIndex]
        : _lightThemePresets[_lightPreviewIndex];
    final backgroundColors = _step == 4
        ? activeThemePreview.gradient
        : YanciTheme.backgroundGradient;

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _returnToPreviousStep();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: GradientBackground(
          child: AnimatedContainer(
            key: const ValueKey('initial-setup-sky-backdrop'),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: backgroundColors,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const IgnorePointer(
                  child: ExcludeSemantics(
                    child: RepaintBoundary(child: AmbientParticleField()),
                  ),
                ),
                SafeArea(
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      if (reduceMotion) {
                        return FadeTransition(opacity: animation, child: child);
                      }
                      final isIncoming =
                          child.key == ValueKey(_stepWidgetKey(_step));
                      final direction = _stepDirection.toDouble();
                      final beginOffset = isIncoming
                          ? Offset(0.065 * direction, 0)
                          : Offset(-0.045 * direction, 0);
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: beginOffset,
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: switch (_step) {
                      0 => _ModeStep(
                        key: const ValueKey('initial-mode-step'),
                        selectedMode: _selectedMode,
                        customEmotion: _customEmotion,
                        customBioclock: _customBioclock,
                        customTimeline: _customTimeline,
                        customAvatar: _customAvatar,
                        customSelfNotes: _customSelfNotes,
                        busy: _busy,
                        onBack: _returnToLanguageSelection,
                        onModeChanged: (mode) {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedMode = mode);
                        },
                        onCustomChanged: (key, value) {
                          setState(() {
                            switch (key) {
                              case 'emotion':
                                _customEmotion = value;
                              case 'bioclock':
                                _customBioclock = value;
                              case 'timeline':
                                _customTimeline = value;
                              case 'avatar':
                                _customAvatar = value;
                              case 'selfNotes':
                                _customSelfNotes = value;
                            }
                          });
                        },
                        onContinue: () => _continueFromMode(_selectedMode),
                        onSkipAll: _skipAllGuidance,
                        onRestoreBackup: _restoreBackup,
                      ),
                      1 => _NameStep(
                        key: const ValueKey('initial-name-step'),
                        controller: _userNameController,
                        bioController: _userBioController,
                        focusNode: _userNameFocus,
                        busy: _busy,
                        onBack: _returnToPreviousStep,
                        onContinue: _continueFromName,
                        onSkip: _skipName,
                        onSkipAll: _skipAllGuidance,
                      ),
                      2 => _CharacterStep(
                        key: const ValueKey('initial-character-step'),
                        userName: _userNameController.text.trim(),
                        nameController: _characterNameController,
                        genderController: _genderController,
                        relationshipController: _relationshipController,
                        descriptionController: _descriptionController,
                        nameFocusNode: _characterNameFocus,
                        busy: _busy,
                        playingBirthHeartbeat: _playingBirthHeartbeat,
                        birthHeartbeatProgress: _birthHeartbeatController,
                        onBack: _returnToPreviousStep,
                        showNameError: _showCharacterNameError,
                        onNameChanged: (_) {
                          if (_showCharacterNameError) {
                            setState(() => _showCharacterNameError = false);
                          }
                        },
                        onSave: _saveCharacter,
                        onSkip: _skipCharacter,
                        onSkipAll: _skipAllGuidance,
                      ),
                      3 => _ConnectionStep(
                        key: const ValueKey('initial-connection-step'),
                        connected: _hasApiConfiguration,
                        busy: _busy,
                        onBack: _returnToPreviousStep,
                        onOpenSettings: _openApiSettings,
                        onContinue: _continueFromConnection,
                        onSkip: _skipConnection,
                        onSkipAll: _skipAllGuidance,
                        onConfigurationChanged: (configured) {
                          if (_hasApiConfiguration != configured) {
                            setState(() => _hasApiConfiguration = configured);
                          }
                        },
                      ),
                      _ => _ThemeStep(
                        key: const ValueKey('initial-theme-step'),
                        presets: _choosingDarkTheme
                            ? _darkThemePresets
                            : _lightThemePresets,
                        preset: activeThemePreview,
                        lightPreset: _lightThemePresets[_lightPreviewIndex],
                        darkPreset: _darkThemePresets[_darkPreviewIndex],
                        previewIndex: _choosingDarkTheme
                            ? _darkPreviewIndex
                            : _lightPreviewIndex,
                        controller: _choosingDarkTheme
                            ? _darkThemeCarouselController
                            : _lightThemeCarouselController,
                        choosingDarkTheme: _choosingDarkTheme,
                        lightThemeConfirmed: _lightThemeConfirmed,
                        darkThemeConfirmed: _darkThemeConfirmed,
                        busy: _busy,
                        finishingTheme: _finishingTheme,
                        reduceMotion: reduceMotion,
                        onBack: _returnToPreviousStep,
                        onSelectLight: () => _selectThemeMode(false),
                        onSelectDark: () => _selectThemeMode(true),
                        onPreviewChanged: _previewTheme,
                        onApply: () =>
                            _applyThemePair(activateDark: _choosingDarkTheme),
                        onSkip: _skipTheme,
                        onSkipAll: _skipAllGuidance,
                      ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _stepWidgetKey(int step) => switch (step) {
    0 => 'initial-mode-step',
    1 => 'initial-name-step',
    2 => 'initial-character-step',
    3 => 'initial-connection-step',
    _ => 'initial-theme-step',
  };
}

class _ModeStep extends StatelessWidget {
  const _ModeStep({
    super.key,
    required this.selectedMode,
    required this.customEmotion,
    required this.customBioclock,
    required this.customTimeline,
    required this.customAvatar,
    required this.customSelfNotes,
    required this.busy,
    required this.onBack,
    required this.onModeChanged,
    required this.onCustomChanged,
    required this.onContinue,
    required this.onSkipAll,
    required this.onRestoreBackup,
  });

  final String selectedMode;
  final bool customEmotion;
  final bool customBioclock;
  final bool customTimeline;
  final bool customAvatar;
  final bool customSelfNotes;
  final bool busy;
  final VoidCallback onBack;
  final ValueChanged<String> onModeChanged;
  final void Function(String key, bool value) onCustomChanged;
  final VoidCallback onContinue;
  final VoidCallback onSkipAll;
  final VoidCallback onRestoreBackup;

  String _label(String mode) => switch (mode) {
    'daily' => L.pick(en: 'Daily companion', zhTW: '日常陪伴', zhCN: '日常陪伴'),
    'rp' => L.pick(en: 'RP stories', zhTW: 'RP 故事', zhCN: 'RP 故事'),
    'both' => L.pick(en: 'Daily & RP', zhTW: '日常與 RP', zhCN: '日常与 RP'),
    _ => L.pick(en: 'Minimal chat', zhTW: '極簡純聊', zhCN: '极简纯聊'),
  };

  String _description(String mode) => switch (mode) {
    'daily' => L.pick(
      en: 'Emotion, routines and everyday continuity',
      zhTW: '情緒、作息與日常記憶延續',
      zhCN: '情绪、作息与日常记忆延续',
    ),
    'rp' => L.pick(
      en: 'Story timeline, worldbook and plot continuity',
      zhTW: '劇情時間線、世界書與情節延續',
      zhCN: '剧情时间线、世界书与情节延续',
    ),
    'both' => L.pick(
      en: 'Keep both sets of tools ready and switch anytime',
      zhTW: '兩套能力都先準備好，之後隨時切換',
      zhCN: '两套能力都先准备好，之后随时切换',
    ),
    _ => L.pick(
      en: 'Turn off advanced modules and keep basic chat only',
      zhTW: '關閉進階模組，僅保留基礎對話',
      zhCN: '关闭进阶模块，仅保留基础对话',
    ),
  };

  Widget _modeCard(BuildContext context, String mode) {
    final selected = selectedMode == mode;
    final recommended = mode == 'daily';
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: PressableScale(
          child: Semantics(
            button: true,
            selected: selected,
            label: _label(mode),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: busy ? null : () => onModeChanged(mode),
              child: AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                decoration: BoxDecoration(
                  color: selected
                      ? YanciTheme.accent.withValues(alpha: 0.13)
                      : YanciTheme.glassInputBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: selected
                        ? YanciTheme.accent.withValues(alpha: 0.58)
                        : YanciTheme.accent.withValues(alpha: 0.15),
                    width: selected ? 1.1 : 0.7,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: YanciTheme.accent.withValues(alpha: 0.16),
                            blurRadius: 16,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _label(mode),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: YanciTheme.bodyText.copyWith(
                              fontSize:
                                  (YanciTheme.bodyText.fontSize ?? 15) + 2,
                              fontWeight: FontWeight.w600,
                              color: YanciTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (recommended) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: YanciTheme.accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(
                                YanciTheme.radiusPill,
                              ),
                              border: Border.all(
                                color: YanciTheme.accent.withValues(
                                  alpha: 0.38,
                                ),
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              L.pick(en: 'Recommended', zhTW: '推薦', zhCN: '推荐'),
                              maxLines: 1,
                              style: TextStyle(
                                fontFamily: YanciTheme.fontFamily,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: YanciTheme.accent,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _description(mode),
                      textAlign: TextAlign.center,
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary.withValues(alpha: 0.72),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _customSwitch(
    String key,
    String title,
    String description,
    bool value,
  ) {
    final enabled = !busy;
    return Semantics(
      container: true,
      toggled: value,
      enabled: enabled,
      label: '$title，$description',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled ? () => onCustomChanged(key, !value) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: YanciTheme.bodyText.copyWith(fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.7,
                          ),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Transform.scale(
                          scale: 0.78,
                          child: HoltSwitch(
                            value: value,
                            activeThumbColor: YanciTheme.accent,
                            onChanged: enabled ? (_) {} : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _SetupLayout(
      progressStep: 1,
      progressTotal: 5,
      topLeft: _BackButton(onPressed: busy ? null : onBack),
      topRight: const SizedBox(width: 56, height: 48),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            key: const ValueKey('initial-restore-backup'),
            onPressed: busy ? null : onRestoreBackup,
            child: Text(
              L.pick(
                en: 'Have a backup? Restore data ›',
                zhTW: '已有備份？直接還原 ›',
                zhCN: '已有备份？直接还原 ›',
              ),
            ),
          ),
          _SkipAllButton(onPressed: busy ? null : onSkipAll),
        ],
      ),
      alignContentToTop: true,
      centerAction: _StaggeredReveal(
        index: 5,
        child: _PrimaryButton(
          key: const ValueKey('initial-mode-continue'),
          onPressed: busy ? null : onContinue,
          busy: busy,
          label: L.pick(en: 'Continue', zhTW: '繼續', zhCN: '继续'),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StaggeredReveal(
                index: 0,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L.pick(
                        en: 'How would you like to spend time together?',
                        zhTW: '選擇你們的相處模式',
                        zhCN: '选择你们的相处模式',
                      ),
                      textScaler: const TextScaler.linear(1),
                      style: YanciTheme.headingLarge.copyWith(
                        color: YanciTheme.textPrimary,
                        fontSize: 27,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      L.pick(
                        en: 'This only chooses a starting point. You can change every feature later.',
                        zhTW: '這只決定開始時的預設；之後每項功能都能再調整。',
                        zhCN: '这只决定开始时的默认；之后每项功能都能再调整。',
                      ),
                      style: YanciTheme.bodySmall.copyWith(height: 1.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              _StaggeredReveal(index: 1, child: _modeCard(context, 'daily')),
              _StaggeredReveal(index: 2, child: _modeCard(context, 'rp')),
              _StaggeredReveal(index: 3, child: _modeCard(context, 'both')),
              _StaggeredReveal(index: 4, child: _modeCard(context, 'later')),
              if (selectedMode == 'custom')
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Container(
                      margin: const EdgeInsets.only(top: 2, bottom: 18),
                      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                      decoration: BoxDecoration(
                        color: YanciTheme.glassInputBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: YanciTheme.glassBorder),
                      ),
                      child: Column(
                        children: [
                          _customSwitch(
                            'emotion',
                            L.pick(en: 'Emotion', zhTW: '情緒', zhCN: '情绪'),
                            L.pick(
                              en: 'Inject emotion coordinates into replies.',
                              zhTW: '將情緒座標注入對話。',
                              zhCN: '将情绪坐标注入对话。',
                            ),
                            customEmotion,
                          ),
                          _customSwitch(
                            'bioclock',
                            L.pick(en: 'Bio clock', zhTW: '生物鐘', zhCN: '生物钟'),
                            L.pick(
                              en: 'Use fatigue and sleep rhythm cues.',
                              zhTW: '使用疲勞與作息提示。',
                              zhCN: '使用疲劳与作息提示。',
                            ),
                            customBioclock,
                          ),
                          _customSwitch(
                            'timeline',
                            L.pick(en: 'Timeline', zhTW: '時間線', zhCN: '时间线'),
                            L.pick(
                              en: 'Show and inject character timeline context.',
                              zhTW: '顯示並注入角色時間線內容。',
                              zhCN: '显示并注入角色时间线内容。',
                            ),
                            customTimeline,
                          ),
                          _customSwitch(
                            'avatar',
                            L.pick(
                              en: 'Chat avatars',
                              zhTW: '對話框內頭像',
                              zhCN: '对话框内头像',
                            ),
                            L.pick(
                              en: 'Show avatars beside chat bubbles.',
                              zhTW: '在對話氣泡旁顯示頭像。',
                              zhCN: '在对话气泡旁显示头像。',
                            ),
                            customAvatar,
                          ),
                          _customSwitch(
                            'selfNotes',
                            L.pick(
                              en: 'Secretly remembering you',
                              zhTW: '偷偷記住你',
                              zhCN: '偷偷记住你',
                            ),
                            L.pick(
                              en: 'Keep the quiet self-notes panel and prompt.',
                              zhTW: '保留安靜的自我註記面板與提示。',
                              zhCN: '保留安静的自我注记面板与提示。',
                            ),
                            customSelfNotes,
                          ),
                        ],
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

class _NameStep extends StatelessWidget {
  const _NameStep({
    super.key,
    required this.controller,
    required this.bioController,
    required this.focusNode,
    required this.busy,
    required this.onBack,
    required this.onContinue,
    required this.onSkip,
    required this.onSkipAll,
  });

  final TextEditingController controller;
  final TextEditingController bioController;
  final FocusNode focusNode;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onContinue;
  final VoidCallback onSkip;
  final VoidCallback onSkipAll;

  @override
  Widget build(BuildContext context) {
    return _SetupLayout(
      progressStep: 2,
      progressTotal: 5,
      topLeft: _BackButton(onPressed: busy ? null : onBack),
      topRight: _SkipButton(onPressed: busy ? null : onSkip),
      bottom: _SkipAllButton(onPressed: busy ? null : onSkipAll),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StaggeredReveal(
              index: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L.pick(en: 'What should I call you?', zhTW: '怎麼稱呼你～'),
                    key: const ValueKey('initial-name-title'),
                    textScaler: const TextScaler.linear(1),
                    style: YanciTheme.headingLarge.copyWith(
                      color: YanciTheme.textPrimary,
                      fontSize: 27,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    L.pick(
                      en: 'You can change this later in your profile.',
                      zhTW: '之後也能在個人檔案裡修改。',
                    ),
                    style: YanciTheme.bodySmall.copyWith(height: 1.6),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 34),
            _StaggeredReveal(
              index: 1,
              child: _SetupTextField(
                key: const ValueKey('initial-user-name'),
                label: L.pick(en: 'Your name', zhTW: '你的名字'),
                hint: L.pick(en: 'Enter a name', zhTW: '輸入稱呼'),
                controller: controller,
                focusNode: focusNode,
                autofocus: false,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.nickname],
                onSubmitted: (_) => onContinue(),
              ),
            ),
            const SizedBox(height: 20),
            _StaggeredReveal(
              index: 2,
              child: _SetupTextField(
                key: const ValueKey('initial-user-bio'),
                label: L.pick(
                  en: 'One-line intro or how to get along (optional)',
                  zhTW: '一句話介紹自己或相處方式（選填）',
                  zhCN: '一句话介绍自己或相处方式（选填）',
                ),
                hint: L.pick(
                  en: 'e.g. How you like to be treated, or a short intro…',
                  zhTW: '例如：喜歡被溫柔哄著、睡前聊聊天……',
                  zhCN: '例如：喜欢被温柔哄着、睡前聊聊天……',
                ),
                controller: bioController,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.newline,
              ),
            ),
            const SizedBox(height: 28),
            _StaggeredReveal(
              index: 3,
              child: _PrimaryButton(
                key: const ValueKey('initial-name-continue'),
                onPressed: busy ? null : onContinue,
                label: L.pick(en: 'Continue', zhTW: '繼續'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CharacterStep extends StatelessWidget {
  const _CharacterStep({
    super.key,
    required this.userName,
    required this.nameController,
    required this.genderController,
    required this.relationshipController,
    required this.descriptionController,
    required this.nameFocusNode,
    required this.busy,
    required this.playingBirthHeartbeat,
    required this.birthHeartbeatProgress,
    required this.onBack,
    required this.showNameError,
    required this.onNameChanged,
    required this.onSave,
    required this.onSkip,
    required this.onSkipAll,
  });

  final String userName;
  final TextEditingController nameController;
  final TextEditingController genderController;
  final TextEditingController relationshipController;
  final TextEditingController descriptionController;
  final FocusNode nameFocusNode;
  final bool busy;
  final bool playingBirthHeartbeat;
  final Animation<double> birthHeartbeatProgress;
  final VoidCallback onBack;
  final bool showNameError;
  final ValueChanged<String> onNameChanged;
  final VoidCallback onSave;
  final VoidCallback onSkip;
  final VoidCallback onSkipAll;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return _SetupLayout(
      progressStep: 3,
      progressTotal: 5,
      topLeft: _BackButton(onPressed: busy ? null : onBack),
      topRight: _SkipButton(onPressed: busy ? null : onSkip),
      bottom: _SkipAllButton(onPressed: busy ? null : onSkipAll),
      alignContentToTop: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StaggeredReveal(
              index: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (userName.isNotEmpty)
                    Padding(
                      key: const ValueKey('initial-character-user-greeting'),
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        L.pick(
                          en: 'Hello, $userName. Now let’s awaken the one beside you—',
                          zhTW: '你好，$userName。現在來喚醒與你相伴的那個 TA 吧——',
                          zhCN: '你好，$userName。现在来唤醒与你相伴的那个 TA 吧——',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.accent,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  _TaTitle(),
                  const SizedBox(height: 14),
                  Text(
                    L.pick(
                      en: 'Start with only what matters. Everything can be refined later.',
                      zhTW: '先留下最重要的部分，之後都能慢慢補充。',
                    ),
                    style: YanciTheme.bodySmall.copyWith(height: 1.6),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _StaggeredReveal(
              index: 1,
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                decoration: BoxDecoration(
                  color: YanciTheme.glassInputBg.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
                  border: Border.all(
                    color: YanciTheme.glassBorder.withValues(alpha: 0.9),
                    width: 0.7,
                  ),
                ),
                child: Column(
                  children: [
                    _CompactSetupField(
                      key: const ValueKey('initial-character-name'),
                      label: L.get('char_name_label'),
                      hint: L.get('char_name'),
                      controller: nameController,
                      focusNode: nameFocusNode,
                      errorText: showNameError
                          ? L.get('char_name_required')
                          : null,
                      onChanged: onNameChanged,
                    ),
                    _CompactSetupField(
                      key: const ValueKey('initial-character-gender'),
                      label: L.get('char_gender_label'),
                      hint: L.get('char_gender_hint'),
                      controller: genderController,
                    ),
                    _CompactSetupField(
                      key: const ValueKey('initial-character-relationship'),
                      label: L.get('char_relation_label'),
                      hint: L.get('char_relation_hint'),
                      controller: relationshipController,
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: relationshipController,
                        builder: (context, value, _) {
                          final currentRel = value.text.trim();
                          return Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final relation in <String>[
                                L.pick(en: 'Partner', zhTW: '戀人', zhCN: '恋人'),
                                L.pick(
                                  en: 'Childhood friend',
                                  zhTW: '青梅竹馬',
                                  zhCN: '青梅竹马',
                                ),
                                L.pick(en: 'Crush', zhTW: '曖昧對象', zhCN: '暧昧对象'),
                                L.pick(
                                  en: 'Best friend',
                                  zhTW: '摯友',
                                  zhCN: '挚友',
                                ),
                                L.pick(en: 'Rival', zhTW: '死對頭', zhCN: '死对头'),
                              ])
                                PressableScale(
                                  child: ActionChip(
                                    label: Text(
                                      relation,
                                      style: TextStyle(
                                        color: currentRel == relation
                                            ? YanciTheme.accent
                                            : YanciTheme.textPrimary,
                                        fontWeight: currentRel == relation
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                    backgroundColor: currentRel == relation
                                        ? YanciTheme.accent.withValues(
                                            alpha: 0.14,
                                          )
                                        : null,
                                    onPressed: busy
                                        ? null
                                        : () {
                                            HapticFeedback.selectionClick();
                                            relationshipController.text =
                                                relation;
                                          },
                                    visualDensity: VisualDensity.compact,
                                    side: BorderSide(
                                      color: currentRel == relation
                                          ? YanciTheme.accent.withValues(
                                              alpha: 0.55,
                                            )
                                          : YanciTheme.accent.withValues(
                                              alpha: 0.22,
                                            ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        L.pick(en: 'Introduction', zhTW: '簡介'),
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 7),
                    TextField(
                      key: const ValueKey('initial-character-description'),
                      controller: descriptionController,
                      minLines: 3,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      style: YanciTheme.bodyText.copyWith(
                        color: YanciTheme.textPrimary,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: L.pick(
                          en: 'Personality, background, how TA gets along with you…',
                          zhTW: '個性、背景、TA 與你相處的樣子……',
                        ),
                        hintStyle: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.48,
                          ),
                        ),
                        filled: false,
                        border: const UnderlineInputBorder(),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.22,
                            ),
                          ),
                        ),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: YanciTheme.accent),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            _StaggeredReveal(
              index: 2,
              child: Text(
                L.pick(
                  en: '✦ Only a name is required to start. You can ask the Guide on Home anytime to help craft a full persona.',
                  zhTW: '✦ 只填名字就能先建立；進首頁後隨時能找「嚮導」陪你一起捏完整人設。',
                  zhCN: '✦ 只填名字就能先建立；进首页后随时能找“向导”陪你一起捏完整人设。',
                ),
                style: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: 10),
            _StaggeredReveal(
              index: 3,
              child: playingBirthHeartbeat && !reduceMotion
                  ? Container(
                      key: const ValueKey('initial-character-birth-heartbeat'),
                      width: double.infinity,
                      height: 52,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 36,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Color.lerp(
                          YanciTheme.surfacePanel,
                          YanciTheme.accent,
                          YanciTheme.isDark ? 0.28 : 0.22,
                        ),
                        borderRadius: BorderRadius.circular(
                          YanciTheme.radiusPill,
                        ),
                        border: Border.all(
                          color: YanciTheme.accent.withValues(alpha: 0.65),
                          width: 1.1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: YanciTheme.accent.withValues(alpha: 0.24),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: HeartbeatLine(
                        color: YanciTheme.accent,
                        progress: birthHeartbeatProgress,
                      ),
                    )
                  : _PrimaryButton(
                      key: const ValueKey('initial-character-save'),
                      onPressed: busy ? null : onSave,
                      label: L.pick(en: 'Create TA', zhTW: '建立 TA'),
                      busy: busy,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionStep extends StatefulWidget {
  const _ConnectionStep({
    super.key,
    required this.connected,
    required this.busy,
    required this.onBack,
    required this.onOpenSettings,
    required this.onContinue,
    required this.onSkip,
    required this.onSkipAll,
    required this.onConfigurationChanged,
  });

  final bool connected;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onOpenSettings;
  final VoidCallback onContinue;
  final VoidCallback onSkip;
  final VoidCallback onSkipAll;
  final ValueChanged<bool> onConfigurationChanged;

  @override
  State<_ConnectionStep> createState() => _ConnectionStepState();
}

class _ConnectionStepState extends State<_ConnectionStep> {
  static const _providers = <String>[
    'gemini',
    'openrouter',
    'aihubmix',
    'deepseek',
    'xai',
    'openai_compatible',
  ];
  final _keyController = TextEditingController();
  final _baseUrlController = TextEditingController();
  final _modelController = TextEditingController();
  String _provider = 'gemini';
  String _selectedModel = '';
  List<ModelInfo> _models = const [];
  bool _obscureKey = true;
  bool _fetching = false;
  bool _saving = false;
  bool _loadingProvider = true;
  bool _helpExpanded = false;
  bool _bindSummary = true;
  bool _hydrating = false;
  late bool _externalConnected;
  String? _error;
  final _autoFetchedKeys = <String>{};
  Timer? _saveDebounce;
  int _providerLoadRevision = 0;
  int _fetchRevision = 0;

  bool get _isCustom => _provider == 'openai_compatible';
  String get _model =>
      _models.isEmpty ? _modelController.text.trim() : _selectedModel.trim();
  bool get _configured {
    final key = _keyController.text.trim();
    return key.isNotEmpty &&
        _model.isNotEmpty &&
        (!_isCustom || _baseUrlController.text.trim().isNotEmpty);
  }

  @override
  void initState() {
    super.initState();
    _externalConnected = widget.connected;
    _keyController.addListener(_onChanged);
    _baseUrlController.addListener(_onChanged);
    _modelController.addListener(_onChanged);
    _loadProvider();
  }

  @override
  void didUpdateWidget(covariant _ConnectionStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connected &&
        !oldWidget.connected &&
        !_externalConnected &&
        !_configured) {
      setState(() => _externalConnected = true);
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _keyController.dispose();
    _baseUrlController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  Future<void> _loadProvider([String? requested]) async {
    final revision = ++_providerLoadRevision;
    if (requested != null) {
      if (mounted) setState(() => _loadingProvider = true);
      _saveDebounce?.cancel();
      try {
        await _saveConfig();
      } catch (_) {
        if (mounted && revision == _providerLoadRevision) {
          setState(() => _loadingProvider = false);
        }
        _showSaveError();
        return;
      }
      if (!mounted || revision != _providerLoadRevision) return;
    }
    final provider = requested ?? await ApiSettings.getApiProvider();
    final providerIsQuick = _providers.contains(provider);
    final normalized = providerIsQuick ? provider : 'gemini';
    final key = await ApiSettings.getApiKeyForProvider(normalized);
    final model = await ApiSettings.getModelForProvider(normalized);
    final base = normalized == 'openai_compatible'
        ? await ApiSettings.getOaiCompatBaseUrl()
        : '';
    if (requested != null) {
      await ApiSettings.saveApiProvider(normalized);
    }
    if (!mounted || revision != _providerLoadRevision) return;
    _hydrating = true;
    setState(() {
      if (requested != null) _externalConnected = false;
      _provider = normalized;
      _keyController.text = key;
      _baseUrlController.text = base;
      _selectedModel = model.trim();
      _modelController.text = _selectedModel;
      _models = const [];
      _error = null;
      _loadingProvider = false;
    });
    _hydrating = false;
    if (requested != null || (providerIsQuick && _configured)) {
      _notifyValidity();
    }
  }

  void _notifyValidity() => widget.onConfigurationChanged(_configured);

  void _activateQuickConfiguration() {
    if (_externalConnected && mounted) {
      setState(() => _externalConnected = false);
    }
  }

  void _onChanged() {
    if (_hydrating) return;
    _activateQuickConfiguration();
    _notifyValidity();
    final key = _keyController.text.trim();
    final usable = _isCustom
        ? key.length >= 8 && _baseUrlController.text.trim().isNotEmpty
        : ProviderModelCatalog.looksUsableKey(_provider, key);
    if (usable && _autoFetchedKeys.add('$_provider\u0000$key')) {
      unawaited(_fetchModels());
    }
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(
        _saveConfig().catchError((Object error) {
          _showSaveError();
        }),
      );
    });
  }

  void _showSaveError() {
    if (!mounted) return;
    setState(() {
      _error = L.pick(
        en: 'Could not save this model configuration. Please try again.',
        zhTW: '暫時無法保存模型設定，請再試一次。',
        zhCN: '暂时无法保存模型设置，请再试一次。',
      );
    });
  }

  Future<void> _saveConfig() async {
    final provider = _provider;
    final key = _keyController.text.trim();
    final baseUrl = _baseUrlController.text.trim();
    final model = _model;
    await ApiSettings.saveApiProvider(provider);
    await ApiSettings.saveApiKeyForProvider(provider, key);
    if (provider == 'openai_compatible') {
      await ApiSettings.saveOaiCompatBaseUrl(baseUrl);
    }
    if (model.isNotEmpty) {
      await ApiSettings.saveProviderModelSelection(provider, model);
    }
  }

  Future<void> _fetchModels() async {
    _activateQuickConfiguration();
    _notifyValidity();
    final revision = ++_fetchRevision;
    final provider = _provider;
    final key = _keyController.text.trim();
    final baseUrl = _baseUrlController.text.trim();
    final isCustom = provider == 'openai_compatible';
    if (key.isEmpty || (isCustom && baseUrl.isEmpty)) {
      return;
    }
    if (mounted) {
      setState(() {
        _fetching = true;
        _error = null;
      });
    }
    try {
      final models = await ProviderModelCatalog.fetch(
        provider: provider,
        apiKey: key,
        baseUrl: baseUrl,
      );
      if (!mounted ||
          revision != _fetchRevision ||
          provider != _provider ||
          key != _keyController.text.trim()) {
        return;
      }
      setState(() {
        _models = models;
        if (models.isNotEmpty &&
            (_selectedModel.isEmpty ||
                !models.any((model) => model.id == _selectedModel))) {
          _selectedModel = models.first.id;
        }
      });
      if (_selectedModel.isNotEmpty) await _selectModel(_selectedModel);
    } catch (error) {
      if (mounted && revision == _fetchRevision && provider == _provider) {
        setState(() => _error = '$error');
      }
    } finally {
      if (mounted && revision == _fetchRevision) {
        setState(() => _fetching = false);
      }
    }
  }

  Future<void> _selectModel(String value) async {
    final model = value.trim();
    if (model.isEmpty) {
      return;
    }
    _activateQuickConfiguration();
    final provider = _provider;
    final bindSummary = _bindSummary;
    try {
      setState(() {
        _selectedModel = model;
        if (_isCustom) {
          _modelController.text = model;
        }
      });
      await ApiSettings.saveProviderModelSelection(provider, model);
      await ApiSettings.addStarredModelEntry(
        provider: provider,
        modelId: model,
      );
      if (bindSummary) {
        await MemorySettings.saveSummarySelection(
          provider: provider,
          model: model,
        );
      }
      if (mounted && provider == _provider) _notifyValidity();
    } catch (_) {
      _showSaveError();
    }
  }

  Future<void> _continue() async {
    if (_saving) return;
    _saveDebounce?.cancel();
    setState(() => _saving = true);
    final provider = _provider;
    final bindSummary = _bindSummary;
    final model = _model;
    try {
      await _saveConfig();
      if (model.isNotEmpty) {
        await ApiSettings.addStarredModelEntry(
          provider: provider,
          modelId: model,
        );
        if (bindSummary) {
          await MemorySettings.saveSummarySelection(
            provider: provider,
            model: model,
          );
        }
      }
      if (mounted) widget.onContinue();
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = YanciTheme.accent;
    final controlsBusy = widget.busy || _saving || _loadingProvider;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isReady = _configured || _externalConnected;
    return _SetupLayout(
      progressStep: 4,
      progressTotal: 5,
      topLeft: _BackButton(onPressed: controlsBusy ? null : widget.onBack),
      topRight: _SkipButton(onPressed: controlsBusy ? null : widget.onSkip),
      bottom: _SkipAllButton(onPressed: controlsBusy ? null : widget.onSkipAll),
      alignContentToTop: true,
      topGap: 12,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StaggeredReveal(
              index: 0,
              child: Text(
                L.pick(en: 'Connect a model', zhTW: '連接聊天模型', zhCN: '连接聊天模型'),
                style: YanciTheme.headingLarge.copyWith(
                  color: YanciTheme.textPrimary,
                  fontSize: 27,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const SizedBox(height: 16),
            _StaggeredReveal(
              index: 1,
              child: AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isReady ? 0.11 : 0.05),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: accent.withValues(alpha: isReady ? 0.56 : 0.24),
                    width: isReady ? 1.25 : 1.0,
                  ),
                  boxShadow: isReady
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.18),
                            blurRadius: 18,
                            spreadRadius: 1,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            L.pick(
                              en: '① Choose a provider',
                              zhTW: '① 選擇來源',
                              zhCN: '① 选择来源',
                            ),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: CurvedAnimation(
                                    parent: animation,
                                    curve: Curves.easeOutBack,
                                  ),
                                  child: child,
                                ),
                              ),
                          child: isReady
                              ? Container(
                                  key: const ValueKey(
                                    'initial-connection-ready-badge',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(
                                      YanciTheme.radiusPill,
                                    ),
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.55),
                                      width: 0.85,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.check_circle_rounded,
                                        size: 13,
                                        color: accent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        L.pick(
                                          en: 'Ready',
                                          zhTW: '已就緒',
                                          zhCN: '已就绪',
                                        ),
                                        style: YanciTheme.bodySmall.copyWith(
                                          color: YanciTheme.textPrimary,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final provider in _providers)
                          PressableScale(
                            child: ChoiceChip(
                              label: Text(switch (provider) {
                                'openrouter' => 'OpenRouter',
                                'aihubmix' => 'AIHubMix',
                                'deepseek' => 'DeepSeek',
                                'xai' => 'xAI',
                                'openai_compatible' => L.pick(
                                  en: 'Custom relay',
                                  zhTW: '自訂中轉站',
                                  zhCN: '自定义中转站',
                                ),
                                _ => 'Gemini',
                              }),
                              selected: provider == _provider,
                              onSelected: controlsBusy
                                  ? null
                                  : (_) => _loadProvider(provider),
                            ),
                          ),
                      ],
                    ),
                    if (_isCustom) ...[
                      const SizedBox(height: 8),
                      _SetupTextField(
                        key: const ValueKey('initial-api-base-url'),
                        label: L.pick(
                          en: 'Base URL',
                          zhTW: '接口網址（Base URL）',
                          zhCN: '接口网址（Base URL）',
                        ),
                        hint: 'https://api.example.com/v1',
                        controller: _baseUrlController,
                        enabled: !controlsBusy,
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      L.pick(
                        en: '② API key',
                        zhTW: '② API Key',
                        zhCN: '② API Key',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('initial-api-key-field'),
                            controller: _keyController,
                            enabled: !controlsBusy,
                            obscureText: _obscureKey,
                            decoration: InputDecoration(
                              hintText: 'API key',
                              suffixIcon: IconButton(
                                onPressed: () =>
                                    setState(() => _obscureKey = !_obscureKey),
                                icon: Icon(
                                  _obscureKey
                                      ? Icons.visibility_rounded
                                      : Icons.visibility_off_rounded,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          key: const ValueKey('initial-api-key-paste'),
                          onPressed: controlsBusy
                              ? null
                              : () async {
                                  final data = await Clipboard.getData(
                                    Clipboard.kTextPlain,
                                  );
                                  if (data?.text != null) {
                                    _keyController.text = data!.text!.trim();
                                  }
                                },
                          child: Text(
                            L.pick(en: 'Paste', zhTW: '貼上', zhCN: '粘贴'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      L.pick(
                        en: '③ Chat model',
                        zhTW: '③ 聊天模型',
                        zhCN: '③ 聊天模型',
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (_models.isNotEmpty)
                      DropdownButtonFormField<String>(
                        key: const ValueKey('initial-model-dropdown'),
                        initialValue: _models.any((m) => m.id == _selectedModel)
                            ? _selectedModel
                            : null,
                        items: [
                          for (final model in _models)
                            DropdownMenuItem(
                              value: model.id,
                              child: Text(
                                model.name.isEmpty ? model.id : model.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: controlsBusy
                            ? null
                            : (value) {
                                if (value != null) {
                                  unawaited(_selectModel(value));
                                }
                              },
                        decoration: InputDecoration(
                          hintText: L.pick(
                            en: 'Select a model',
                            zhTW: '選擇模型',
                            zhCN: '选择模型',
                          ),
                        ),
                      )
                    else
                      TextField(
                        key: const ValueKey('initial-model-dropdown'),
                        controller: _modelController,
                        enabled: !controlsBusy,
                        decoration: InputDecoration(
                          hintText: L.pick(
                            en: 'Model ID (load models or enter manually)',
                            zhTW: '模型 ID（可載入清單，也可手動輸入）',
                            zhCN: '模型 ID（可加载清单，也可手动输入）',
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('initial-fetch-models'),
                          onPressed: _fetching || controlsBusy
                              ? null
                              : _fetchModels,
                          icon: _fetching
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 17),
                          label: Text(
                            L.pick(
                              en: 'Load models',
                              zhTW: '載入模型',
                              zhCN: '加载模型',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Material(
                            type: MaterialType.transparency,
                            child: CheckboxListTile(
                              key: const ValueKey('initial-bind-summary-model'),
                              value: _bindSummary,
                              onChanged: controlsBusy
                                  ? null
                                  : (value) {
                                      _activateQuickConfiguration();
                                      _notifyValidity();
                                      final enabled = value ?? true;
                                      setState(() => _bindSummary = enabled);
                                      if (enabled && _model.isNotEmpty) {
                                        unawaited(
                                          MemorySettings.saveSummarySelection(
                                            provider: _provider,
                                            model: _model,
                                          ).catchError((Object error) {
                                            _showSaveError();
                                          }),
                                        );
                                      }
                                    },
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                L.pick(
                                  en: 'Also use this as memory summary model (recommended)',
                                  zhTW: '同時設為記憶摘要模型（推薦）',
                                  zhCN: '同时设为记忆摘要模型（推荐）',
                                ),
                                style: YanciTheme.bodySmall,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _StaggeredReveal(
              index: 2,
              child: ExpansionTile(
                key: const ValueKey('initial-api-key-help'),
                initiallyExpanded: _helpExpanded,
                onExpansionChanged: (value) =>
                    setState(() => _helpExpanded = value),
                title: Text(
                  L.pick(
                    en: '❓ No API key yet? How to get one',
                    zhTW: '❓ 還沒有 API Key？怎麼取得',
                    zhCN: '❓ 还没有 API Key？怎么取得',
                  ),
                ),
                children: [
                  ListTile(
                    dense: true,
                    title: Text(
                      L.pick(
                        en: 'Official direct access: get a Gemini API key from Google AI Studio.',
                        zhTW: '官方直連入門：可前往 Google AI Studio 申請 Gemini API Key',
                        zhCN: '官方直连入门：可前往 Google AI Studio 申请 Gemini API Key',
                      ),
                    ),
                  ),
                  ListTile(
                    dense: true,
                    title: Text(
                      L.pick(
                        en: 'Aggregators supporting Claude / GPT / Gemini / DeepSeek: OpenRouter or AIHubMix.',
                        zhTW:
                            '一站式聚合平台（支援 Claude／GPT／Gemini／DeepSeek）：可前往 OpenRouter 或 AIHubMix 申請 Key',
                        zhCN:
                            '一站式聚合平台（支持 Claude／GPT／Gemini／DeepSeek）：可前往 OpenRouter 或 AIHubMix 申请 Key',
                      ),
                    ),
                  ),
                  ListTile(
                    dense: true,
                    title: Text(
                      L.pick(
                        en: 'You can also skip and ask ✦ Guide from the Home sidebar.',
                        zhTW: '也可先點右上角「跳過」，進首頁後打開側邊欄找「✦ 嚮導」詢問步驟。',
                        zhCN: '也可先点右上角“跳过”，进首页后打开侧边栏找“✦ 向导”询问步骤。',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _StaggeredReveal(
              index: 3,
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey('initial-open-api-settings'),
                      onPressed: controlsBusy ? null : widget.onOpenSettings,
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: Text(
                        L.pick(
                          en: 'More sources ›',
                          zhTW: '更多來源 ›',
                          zhCN: '更多来源 ›',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _PrimaryButton(
                    key: const ValueKey('initial-connection-continue'),
                    onPressed: isReady && !widget.busy && !_saving
                        ? _externalConnected
                              ? widget.onContinue
                              : _continue
                        : null,
                    label: L.pick(en: 'Continue', zhTW: '繼續', zhCN: '继续'),
                    busy: _saving,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeStep extends StatelessWidget {
  const _ThemeStep({
    super.key,
    required this.presets,
    required this.preset,
    required this.lightPreset,
    required this.darkPreset,
    required this.previewIndex,
    required this.controller,
    required this.choosingDarkTheme,
    required this.lightThemeConfirmed,
    required this.darkThemeConfirmed,
    required this.busy,
    required this.finishingTheme,
    required this.reduceMotion,
    required this.onBack,
    required this.onSelectLight,
    required this.onSelectDark,
    required this.onPreviewChanged,
    required this.onApply,
    required this.onSkip,
    required this.onSkipAll,
  });

  final List<ThemePreset> presets;
  final ThemePreset preset;
  final ThemePreset lightPreset;
  final ThemePreset darkPreset;
  final int previewIndex;
  final PageController controller;
  final bool choosingDarkTheme;
  final bool lightThemeConfirmed;
  final bool darkThemeConfirmed;
  final bool busy;
  final bool finishingTheme;
  final bool reduceMotion;
  final VoidCallback onBack;
  final VoidCallback onSelectLight;
  final VoidCallback onSelectDark;
  final ValueChanged<int> onPreviewChanged;
  final VoidCallback onApply;
  final VoidCallback onSkip;
  final VoidCallback onSkipAll;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                _BackButton(
                  onPressed: busy ? null : onBack,
                  color: preset.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L.pick(en: 'Theme', zhTW: '主題', zhCN: '主题'),
                    key: const ValueKey('initial-theme-title'),
                    textScaler: const TextScaler.linear(1),
                    style: YanciTheme.headingMedium.copyWith(
                      color: preset.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                _StarTrackProgress(
                  step: 5,
                  total: 5,
                  accentColor: preset.accent,
                  secondaryColor: preset.textSecondary,
                  compact: true,
                ),
                const SizedBox(width: 6),
                _SkipButton(
                  onPressed: busy ? null : onSkip,
                  color: preset.textSecondary,
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              L.pick(
                en: 'Preview both sides freely, then apply the pair once.',
                zhTW: '日間與夜間都能自由預覽，最後一次套用這組配對。',
                zhCN: '日间与夜间都能自由预览，最后一次套用这组配对。',
              ),
              style: YanciTheme.bodySmall.copyWith(
                color: preset.textSecondary,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _ThemeModeTabs(
            choosingDarkTheme: choosingDarkTheme,
            lightPreset: lightPreset,
            darkPreset: darkPreset,
            lightThemeConfirmed: lightThemeConfirmed,
            darkThemeConfirmed: darkThemeConfirmed,
            reduceMotion: reduceMotion,
            onSelectLight: onSelectLight,
            onSelectDark: onSelectDark,
          ),
          const SizedBox(height: 10),
          Expanded(
            child: AnimatedScale(
              scale: finishingTheme ? 1.04 : 1.0,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: finishingTheme ? 0.0 : 1.0,
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: _ThemePreview(
                  preset: preset,
                  reduceMotion: reduceMotion,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          _ThemeWheel(
            presets: presets,
            controller: controller,
            previewIndex: previewIndex,
            isDarkMode: choosingDarkTheme,
            reduceMotion: reduceMotion,
            onPreviewChanged: onPreviewChanged,
          ),
          const SizedBox(height: 4),
          _PrimaryButton(
            key: const ValueKey('initial-theme-apply'),
            onPressed: busy ? null : onApply,
            label: L.pick(
              en: 'Finish theme setup',
              zhTW: '完成並進入 Holt',
              zhCN: '完成并进入 Holt',
            ),
            busy: busy,
            backgroundColor: preset.accent,
            foregroundColor: _onColor(preset.accent),
          ),
          _SkipAllButton(
            onPressed: busy ? null : onSkipAll,
            color: preset.textSecondary,
          ),
        ],
      ),
    );
  }
}

class _ThemeModeTabs extends StatelessWidget {
  const _ThemeModeTabs({
    required this.choosingDarkTheme,
    required this.lightPreset,
    required this.darkPreset,
    required this.lightThemeConfirmed,
    required this.darkThemeConfirmed,
    required this.reduceMotion,
    required this.onSelectLight,
    required this.onSelectDark,
  });

  final bool choosingDarkTheme;
  final ThemePreset lightPreset;
  final ThemePreset darkPreset;
  final bool lightThemeConfirmed;
  final bool darkThemeConfirmed;
  final bool reduceMotion;
  final VoidCallback onSelectLight;
  final VoidCallback onSelectDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: YanciTheme.glassInputBg,
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: YanciTheme.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ThemeModeTab(
              key: const ValueKey('initial-theme-mode-light'),
              label: L.pick(en: 'Day', zhTW: '日間'),
              preset: lightPreset,
              selected: !choosingDarkTheme,
              confirmed: lightThemeConfirmed,
              reduceMotion: reduceMotion,
              onTap: onSelectLight,
            ),
          ),
          Expanded(
            child: _ThemeModeTab(
              key: const ValueKey('initial-theme-mode-dark'),
              label: L.pick(en: 'Night', zhTW: '夜間'),
              preset: darkPreset,
              selected: choosingDarkTheme,
              confirmed: darkThemeConfirmed,
              reduceMotion: reduceMotion,
              onTap: onSelectDark,
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeModeTab extends StatelessWidget {
  const _ThemeModeTab({
    super.key,
    required this.label,
    required this.preset,
    required this.selected,
    required this.confirmed,
    required this.reduceMotion,
    required this.onTap,
  });

  final String label;
  final ThemePreset preset;
  final bool selected;
  final bool confirmed;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = selected ? preset.textPrimary : YanciTheme.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      label: confirmed
          ? L.pick(en: '$label theme confirmed', zhTW: '$label主題已確認')
          : L.pick(en: 'Choose $label theme', zhTW: '選擇$label主題'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            decoration: BoxDecoration(
              color: selected ? preset.navBarBg : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
              border: selected
                  ? Border.all(color: preset.accent.withValues(alpha: 0.5))
                  : null,
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: preset.gradient),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: preset.accent.withValues(alpha: 0.65),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: YanciTheme.bodyText.copyWith(
                    color: textColor,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                if (confirmed) ...[
                  const SizedBox(width: 5),
                  Icon(Icons.check_rounded, size: 15, color: textColor),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.preset, required this.reduceMotion});

  final ThemePreset preset;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final themeName = L.get('theme_preset_${preset.id}');
    return Semantics(
      container: true,
      label: L.pick(en: '$themeName theme preview', zhTW: '$themeName主題預覽'),
      child: AnimatedSwitcher(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) =>
            FadeTransition(opacity: animation, child: child),
        child: _ThemePreviewScene(
          key: ValueKey('initial-theme-preview-${preset.id}'),
          preset: preset,
          themeName: themeName,
        ),
      ),
    );
  }
}

class _ThemePreviewScene extends StatelessWidget {
  const _ThemePreviewScene({
    super.key,
    required this.preset,
    required this.themeName,
  });

  final ThemePreset preset;
  final String themeName;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: preset.gradient,
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: preset.accent.withValues(alpha: 0.42),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: preset.accent.withValues(alpha: 0.18),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                right: 18,
                top: 42,
                child: _PreviewGlowDot(preset: preset, size: 22),
              ),
              Positioned(
                right: 50,
                top: 68,
                child: _PreviewGlowDot(preset: preset, size: 11),
              ),
              Positioned(
                right: 82,
                top: 35,
                child: _PreviewGlowDot(preset: preset, size: 7),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 15, 18, 14),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.15,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Holt',
                            style: TextStyle(
                              color: preset.textPrimary,
                              fontFamily: YanciTheme.fontFamily,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 2,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: preset.accent,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: preset.accent.withValues(alpha: 0.5),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      _PreviewBubble(
                        preset: preset,
                        text: L.pick(
                          en: 'Where should we begin today?',
                          zhTW: '今天想從哪裡開始？',
                        ),
                        fromUser: false,
                      ),
                      const SizedBox(height: 9),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _PreviewBubble(
                          preset: preset,
                          text: L.pick(
                            en: 'Stay with me for a while.',
                            zhTW: '先陪我待一會。',
                          ),
                          fromUser: true,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        themeName,
                        key: const ValueKey('initial-theme-preview-name'),
                        style: TextStyle(
                          color: preset.textPrimary,
                          fontFamily: YanciTheme.fontFamily,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        L.get('theme_subtitle_${preset.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: preset.textSecondary,
                          fontFamily: YanciTheme.fontFamily,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 10),
                      YanciBottomNavBar(
                        activeIndex: 2,
                        compact: true,
                        themePreset: preset,
                      ),
                    ],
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

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({
    required this.preset,
    required this.text,
    required this.fromUser,
  });

  final ThemePreset preset;
  final String text;
  final bool fromUser;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: fromUser ? 0.68 : 0.82,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textStyle = TextStyle(
            color: preset.textOnBubble,
            fontFamily: YanciTheme.fontFamily,
            fontSize: 12,
            height: 1.35,
          );
          final painter = TextPainter(
            text: TextSpan(text: text, style: textStyle),
            maxLines: 2,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth - 26);
          final singleLine = painter.computeLineMetrics().length <= 1;
          final bubbleColor = fromUser ? preset.userBubble : preset.aiBubble;
          final borderColor = fromUser
              ? preset.userBubbleBorder
              : preset.aiBubbleBorder;
          final presetGradient = !fromUser && preset.aiBubbleTop != null
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [preset.aiBubbleTop!, preset.aiBubble],
                )
              : null;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: bubbleColor,
              gradient:
                  presetGradient ??
                  YanciTheme.bubbleGlazeGradient(
                    bubbleColor,
                    isDark: preset.isDark,
                  ),
              borderRadius: BorderRadius.circular(
                singleLine ? YanciTheme.radiusPill : 22,
              ),
              border: Border.all(
                color: YanciTheme.bubbleGlazeBorderColor(
                  borderColor,
                  isDark: preset.isDark,
                ),
                width: 0.65,
              ),
              boxShadow: YanciTheme.bubbleGlazeShadows(isDark: preset.isDark),
            ),
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
          );
        },
      ),
    );
  }
}

class _PreviewGlowDot extends StatelessWidget {
  const _PreviewGlowDot({required this.preset, required this.size});

  final ThemePreset preset;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                preset.starColor.withValues(alpha: 0.48),
                preset.starGlow.withValues(alpha: 0.34),
                preset.starGlow.withValues(alpha: 0),
              ],
              stops: const [0, 0.34, 1],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeWheel extends StatelessWidget {
  const _ThemeWheel({
    required this.presets,
    required this.controller,
    required this.previewIndex,
    required this.isDarkMode,
    required this.reduceMotion,
    required this.onPreviewChanged,
  });

  final List<ThemePreset> presets;
  final PageController controller;
  final int previewIndex;
  final bool isDarkMode;
  final bool reduceMotion;
  final ValueChanged<int> onPreviewChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: isDarkMode
          ? L.pick(en: 'Night theme preview wheel', zhTW: '夜間主題預覽輪盤')
          : L.pick(en: 'Day theme preview wheel', zhTW: '日間主題預覽輪盤'),
      child: SizedBox(
        height: 92,
        child: PageView.builder(
          key: ValueKey(
            isDarkMode
                ? 'initial-theme-carousel-dark'
                : 'initial-theme-carousel-light',
          ),
          controller: controller,
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          itemCount: presets.length,
          onPageChanged: onPreviewChanged,
          itemBuilder: (context, index) {
            final item = presets[index];
            return AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                var page = previewIndex.toDouble();
                try {
                  if (controller.hasClients) {
                    page = controller.page ?? page;
                  }
                } catch (_) {
                  page = previewIndex.toDouble();
                }
                final difference = (page - index).abs();
                final scale = (1 - difference * 0.24).clamp(0.62, 1.0);
                final opacity = (1 - difference * 0.36).clamp(0.28, 1.0);
                final isPreviewed = difference < 0.5;

                return Center(
                  child: Transform.scale(
                    scale: scale,
                    child: Opacity(
                      opacity: opacity,
                      child: Semantics(
                        button: true,
                        selected: isPreviewed,
                        label: L.pick(
                          en: 'Preview ${L.get('theme_preset_${item.id}')}',
                          zhTW: '預覽${L.get('theme_preset_${item.id}')}',
                        ),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => controller.animateToPage(
                            index,
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 320),
                            curve: Curves.easeOutCubic,
                          ),
                          child: AnimatedContainer(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            width: isPreviewed ? 70 : 52,
                            height: isPreviewed ? 70 : 52,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: item.gradient,
                              ),
                              borderRadius: BorderRadius.circular(
                                isPreviewed ? 21 : 15,
                              ),
                              border: Border.all(
                                color: isPreviewed
                                    ? item.accent
                                    : item.glassBorder.withValues(alpha: 0.8),
                                width: isPreviewed ? 2.5 : 0.8,
                              ),
                              boxShadow: isPreviewed
                                  ? [
                                      BoxShadow(
                                        color: item.accent.withValues(
                                          alpha: 0.42,
                                        ),
                                        blurRadius: 18,
                                        spreadRadius: 2,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Positioned(
                                  top: isPreviewed ? 15 : 11,
                                  left: 8,
                                  child: Container(
                                    width: isPreviewed ? 23 : 17,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: item.aiBubble,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: isPreviewed ? 15 : 11,
                                  right: 8,
                                  child: Container(
                                    width: isPreviewed ? 17 : 13,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: item.userBubble,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _TaTitle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final baseStyle = YanciTheme.headingMedium.copyWith(
      color: YanciTheme.textPrimary,
      fontSize: 20,
      fontWeight: FontWeight.w500,
    );
    if (L.locale == 'en') {
      return Text(
        'The one beside you',
        key: const ValueKey('initial-character-title'),
        textScaler: const TextScaler.linear(1),
        style: baseStyle,
      );
    }
    return Text.rich(
      key: const ValueKey('initial-character-title'),
      textScaler: const TextScaler.linear(1),
      TextSpan(
        style: baseStyle,
        children: [
          TextSpan(
            text: L.pick(en: '', zhTW: '與你相伴的那個'),
          ),
          const TextSpan(text: 'TA'),
        ],
      ),
    );
  }
}

class _SetupLayout extends StatelessWidget {
  const _SetupLayout({
    required this.child,
    required this.topRight,
    required this.bottom,
    required this.progressStep,
    required this.progressTotal,
    this.alignContentToTop = false,
    this.topGap,
    this.topLeft,
    this.centerAction,
  });

  final Widget child;
  final Widget topRight;
  final Widget bottom;
  final int progressStep;
  final int progressTotal;
  final bool alignContentToTop;

  /// 內容靠上時離進度列多遠；內容長的頁面要貼近一點。
  final double? topGap;
  final Widget? topLeft;
  final Widget? centerAction;

  @override
  Widget build(BuildContext context) {
    final header = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          topLeft ?? const SizedBox(width: 48),
          Expanded(
            child: Center(
              child: _StarTrackProgress(
                step: progressStep,
                total: progressTotal,
                accentColor: YanciTheme.accent,
                secondaryColor: YanciTheme.textSecondary,
              ),
            ),
          ),
          topRight,
        ],
      ),
    );
    final content = Align(alignment: Alignment.center, child: child);
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        // 表單依實際內容決定高度，避免 intrinsic 估算少算造成底部溢出。
        SliverLayoutBuilder(
          builder: (context, constraints) => SliverToBoxAdapter(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.viewportMainAxisExtent,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // 模式頁有中間繼續鈕，讓間距收縮以優先露出底部還原入口。
                    if (alignContentToTop &&
                        (centerAction == null || topGap != null))
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          header,
                          SizedBox(
                            height:
                                topGap ??
                                MediaQuery.sizeOf(context).height * 0.072,
                          ),
                          content,
                        ],
                      )
                    else ...[
                      header,
                      content,
                    ],
                    if (centerAction != null) Center(child: centerAction),
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: bottom,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SetupTextField extends StatelessWidget {
  const _SetupTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    this.focusNode,
    this.textInputAction = TextInputAction.done,
    this.autofillHints = const <String>[],
    this.onSubmitted,
    this.autofocus = false,
    this.minLines,
    this.maxLines = 1,
    this.enabled = true,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final TextInputAction textInputAction;
  final Iterable<String> autofillHints;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      focusNode: focusNode,
      autofocus: autofocus,
      textInputAction: textInputAction,
      autofillHints: autofillHints,
      onSubmitted: onSubmitted,
      minLines: minLines,
      maxLines: maxLines,
      style: YanciTheme.bodyText.copyWith(
        color: YanciTheme.textPrimary,
        fontSize: 17,
      ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: YanciTheme.bodySmall.copyWith(
          color: YanciTheme.textSecondary,
        ),
        hintStyle: YanciTheme.bodyText.copyWith(
          color: YanciTheme.textSecondary.withValues(alpha: 0.42),
        ),
        filled: true,
        fillColor: YanciTheme.glassInputBg.withValues(alpha: 0.72),
        border: _fieldBorder(),
        enabledBorder: _fieldBorder(),
        focusedBorder: _fieldBorder(color: YanciTheme.accent),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 18,
        ),
      ),
    );
  }
}

class _CompactSetupField extends StatelessWidget {
  const _CompactSetupField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    this.focusNode,
    this.errorText,
    this.onChanged,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? errorText;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '$label${L.get('char_colon')}',
                style: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              onChanged: onChanged,
              textCapitalization: TextCapitalization.sentences,
              style: YanciTheme.bodyText.copyWith(
                color: YanciTheme.textPrimary,
                fontSize: 14,
              ),
              decoration: InputDecoration(
                hintText: hint,
                errorText: errorText,
                isDense: true,
                hintStyle: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.42),
                ),
                border: const UnderlineInputBorder(),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(
                    color: YanciTheme.textSecondary.withValues(alpha: 0.22),
                  ),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: YanciTheme.accent),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed, this.color});

  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const ValueKey('initial-skip-step'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color ?? YanciTheme.textSecondary,
        minimumSize: const Size(56, 48),
      ),
      child: Text(L.pick(en: 'Skip', zhTW: '跳過')),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onPressed, this.color});

  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('initial-back'),
      onPressed: onPressed,
      tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: Icon(
        Icons.arrow_back_rounded,
        size: 22,
        color: color ?? YanciTheme.textSecondary,
      ),
    );
  }
}

class _SkipAllButton extends StatelessWidget {
  const _SkipAllButton({required this.onPressed, this.color});

  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final textColor = (color ?? YanciTheme.textSecondary).withValues(
      alpha: 0.76,
    );
    return TextButton(
      key: const ValueKey('initial-skip-all'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: textColor,
        minimumSize: const Size(200, 48),
      ),
      child: Text(
        L.pick(en: 'Skip guidance', zhTW: '無需引導', zhCN: '无需引导'),
        textAlign: TextAlign.center,
        style: YanciTheme.bodySmall.copyWith(color: textColor),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.busy = false,
    this.backgroundColor,
    this.foregroundColor,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool busy;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final accent = backgroundColor ?? YanciTheme.accent;
    // 指定了底色就照著填滿（最後那顆「完成」要一眼看得出能按）；
    // 沒指定的步驟維持淡底。
    final background =
        backgroundColor ??
        Color.lerp(
          YanciTheme.surfacePanel,
          accent,
          YanciTheme.isDark ? 0.28 : 0.22,
        )!;
    final foreground = foregroundColor ?? YanciTheme.textPrimary;
    return PressableScale(
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: background,
            foregroundColor: foreground,
            disabledBackgroundColor: background.withValues(alpha: 0.45),
            disabledForegroundColor: foreground.withValues(alpha: 0.62),
            side: BorderSide(color: accent.withValues(alpha: 0.48), width: 0.9),
            elevation: 0,
            overlayColor: (backgroundColor == null ? accent : foreground)
                .withValues(alpha: 0.08),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
            ),
          ),
          child: busy
              ? SizedBox.square(
                  dimension: 19,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: foreground,
                  ),
                )
              : Text(
                  label,
                  style: YanciTheme.bodyText.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

class _StaggeredReveal extends StatelessWidget {
  const _StaggeredReveal({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) return child;
    final delayMs = (index * 45).clamp(0, 270);
    final totalMs = 320 + delayMs;
    final startFraction = delayMs / totalMs;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: totalMs),
      builder: (context, value, child) {
        final localT = ((value - startFraction) / (1.0 - startFraction)).clamp(
          0.0,
          1.0,
        );
        final curved = Curves.easeOutCubic.transform(localT);
        return Opacity(
          opacity: curved,
          child: Transform.translate(
            offset: Offset(0, (1.0 - curved) * 12.0),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _StarTrackProgress extends StatelessWidget {
  const _StarTrackProgress({
    required this.step,
    required this.total,
    required this.accentColor,
    required this.secondaryColor,
    this.compact = false,
  });

  final int step;
  final int total;
  final Color accentColor;
  final Color secondaryColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final trackWidth = compact ? 10.0 : 16.0;
    return Semantics(
      container: true,
      label: L.pick(
        en: 'Step $step of $total',
        zhTW: '第 $step 步，共 $total 步',
        zhCN: '第 $step 步，共 $total 步',
      ),
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: step.toDouble()),
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
          builder: (context, animatedStep, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < total; i++) ...[
                  if (i > 0)
                    _buildSegment(
                      fill: (animatedStep - i).clamp(0.0, 1.0),
                      width: trackWidth,
                    ),
                  _buildStarNode(
                    nodeStep: i + 1,
                    animatedStep: animatedStep,
                    reduceMotion: reduceMotion,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSegment({required double fill, required double width}) {
    final baseColor = secondaryColor.withValues(alpha: 0.22);
    return Container(
      width: width,
      height: 1.6,
      margin: const EdgeInsets.symmetric(horizontal: 2.5),
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: BorderRadius.circular(1),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: fill,
        child: Container(
          height: 1.6,
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(1),
            boxShadow: fill > 0.1
                ? [
                    BoxShadow(
                      color: accentColor.withValues(alpha: 0.35 * fill),
                      blurRadius: 4,
                    ),
                  ]
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildStarNode({
    required int nodeStep,
    required double animatedStep,
    required bool reduceMotion,
  }) {
    final isCurrent = nodeStep == step;
    final isCompleted = nodeStep < step;
    final proximity = (1.0 - (animatedStep - nodeStep).abs()).clamp(0.0, 1.0);
    final size = isCurrent
        ? (compact ? 8.5 : 9.5)
        : isCompleted
        ? (compact ? 6.0 : 6.5)
        : (compact ? 5.0 : 5.5);
    final nodeColor = (isCurrent || isCompleted)
        ? Color.lerp(
            secondaryColor.withValues(alpha: 0.32),
            accentColor,
            math.max(isCompleted ? 0.85 : 0.0, proximity),
          )!
        : secondaryColor.withValues(alpha: 0.28);

    return AnimatedContainer(
      key: ValueKey('initial-star-node-$nodeStep'),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: nodeColor,
        shape: BoxShape.circle,
        border: isCurrent
            ? Border.all(
                color: Colors.white.withValues(alpha: 0.65),
                width: 1.1,
              )
            : null,
        boxShadow: isCurrent
            ? [
                BoxShadow(
                  color: accentColor.withValues(alpha: 0.55),
                  blurRadius: 8,
                  spreadRadius: 1.5,
                ),
              ]
            : isCompleted
            ? [
                BoxShadow(
                  color: accentColor.withValues(alpha: 0.25),
                  blurRadius: 4,
                ),
              ]
            : null,
      ),
    );
  }
}

Color _onColor(Color background) {
  return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
      ? Colors.white
      : const Color(0xFF17151A);
}

OutlineInputBorder _fieldBorder({Color? color}) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
    borderSide: BorderSide(
      color: color ?? YanciTheme.glassBorder.withValues(alpha: 0.9),
      width: color == null ? 0.7 : 1.1,
    ),
  );
}
