import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../memory/database.dart';
import '../models/context_mode.dart';
import '../services/locale_strings.dart';
import '../services/anniversary_service.dart';
import '../services/settings/context_mode_settings.dart';
import '../services/settings_manager.dart';
import '../services/sticker_service.dart';
import '../services/token_estimator.dart';
import '../services/user_persona_service.dart';
import '../theme/app_theme.dart';
import '../widgets/avatar_cropper.dart';
import '../widgets/context_mode_pill.dart';
import '../widgets/first_load_indicator.dart';
import '../widgets/gradient_background.dart';
import '../widgets/user_persona_avatar_pair.dart';
import '../utils/app_directories.dart';
import '../utils/app_file_safety.dart';
import '../theme/holt_page_transitions.dart';

/// Mode-aware user role file. Base identity is shared until a mode-specific
/// edit creates an override; the companion binding is shared across modes.
class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({super.key, this.personaId});

  final String? personaId;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  final _nickCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _pronounCtrl = TextEditingController();

  bool _isLoading = true;
  Object? _loadError;
  bool _isSaving = false;
  bool _loadingFields = false;
  bool _dirty = false;
  Timer? _autoSaveTimer;
  int _editRevision = 0;
  bool _hasLoadedInitial = false;
  String? _avatarPath;
  String? _persistedAvatarPath;
  final Set<String> _stagedAvatarPaths = <String>{};
  late String _personaId;
  UserPersona? _persona;
  Map<String, dynamic>? _boundCompanion;
  ContextMode _mode = ContextMode.daily;

  int _profileTokens = 0;
  int _staticTotalTokens = 0;
  CacheThresholdInfo _cacheThresholdInfo =
      const CacheThresholdInfo.unavailable();
  String _fixedStaticText = '';

  @override
  void initState() {
    super.initState();
    ContextModeSettings.revision.addListener(_handleContextModeChanged);
    for (final controller in <TextEditingController>[
      _nickCtrl,
      _pronounCtrl,
      _bioCtrl,
    ]) {
      controller.addListener(_handleFieldChanged);
    }
    _loadInitial();
  }

  void _handleContextModeChanged() {
    if (!mounted || !_hasLoadedInitial) return;
    unawaited(_syncEffectiveMode());
  }

  Future<void> _syncEffectiveMode() async {
    final characterId = await UserSettings.getActiveCharacterId();
    if (characterId.isEmpty) return;
    final nextMode = await ContextModeSettings.effectiveMode(characterId);
    if (!mounted || nextMode == _mode) return;
    await _switchMode(nextMode);
  }

  void _handleFieldChanged() {
    if (!_loadingFields) {
      _dirty = true;
      _editRevision++;
      _autoSaveTimer?.cancel();
      _autoSaveTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) unawaited(_save(showNotice: false));
      });
    }
    _recalcTokens();
  }

  Future<void> _loadInitial() async {
    if (_loadError != null) setState(() => _loadError = null);
    final error = await catchFirstLoad(
      _readInitial,
      trigger: 'user_profile_first_load',
    );
    if (error != null && mounted && _persona == null) {
      setState(() => _loadError = error);
    }
  }

  Future<void> _readInitial() async {
    final selected = await UserPersonaService.selectedPersona();
    _personaId = widget.personaId?.trim().isNotEmpty == true
        ? widget.personaId!.trim()
        : selected.id;
    final characterId = await UserSettings.getActiveCharacterId();
    _mode = characterId.isEmpty
        ? ContextMode.daily
        : await ContextModeSettings.effectiveMode(characterId);
    await _loadMode();
    await _initTokenCounter();
    _hasLoadedInitial = true;
    if (mounted) unawaited(_syncEffectiveMode());
  }

  Future<void> _loadMode() async {
    final persona =
        await UserPersonaService.personaForMode(_personaId, _mode) ??
        await UserPersonaService.ensureDefaultPersona();
    final companionId = await UserPersonaService.companionIdForPersona(
      personaId: persona.id,
      contextMode: _mode,
    );
    final companion = companionId == null
        ? null
        : await DatabaseHelper.getCharacter(companionId);
    if (!mounted) return;
    _loadingFields = true;
    _nickCtrl.text = persona.displayName;
    _pronounCtrl.text = persona.pronouns;
    _bioCtrl.text = persona.bio;
    _loadingFields = false;
    setState(() {
      _personaId = persona.id;
      _persona = persona;
      _avatarPath = persona.avatarPath.isEmpty ? null : persona.avatarPath;
      _persistedAvatarPath = _avatarPath;
      _boundCompanion = companion;
      _dirty = false;
      _isLoading = false;
    });
  }

  Future<void> _initTokenCounter() async {
    final charId = await UserSettings.getActiveCharacterId();
    final guide = await UserPersonaService.profileGuide(_personaId, _mode);
    final character = await DatabaseHelper.getCharacter(charId);
    final characterDescription =
        character?['description']?.toString().trim() ?? '';
    String sticker = '';
    try {
      sticker = await StickerService.buildStickerPrompt(characterId: charId);
    } catch (_) {}
    _fixedStaticText = [
      characterDescription,
      guide,
      sticker,
    ].where((text) => text.isNotEmpty).join('\n\n');
    _cacheThresholdInfo = await TokenEstimator.cacheThresholdInfo();
    await _recalcTokens();
  }

  Future<void> _recalcTokens() async {
    final profile = await TokenEstimator.buildProfilePrompt(
      nickname: _nickCtrl.text.trim(),
      pronouns: _pronounCtrl.text.trim(),
      bio: _bioCtrl.text.trim(),
    );
    if (!mounted) return;
    final all = [
      _fixedStaticText,
      profile,
    ].where((text) => text.isNotEmpty).join('\n\n');
    setState(() {
      _profileTokens = TokenEstimator.estimate(profile);
      _staticTotalTokens = TokenEstimator.estimate(all);
    });
  }

  Future<void> _pickAvatar() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 90,
    );
    if (picked == null) return;
    final appDir = await getAppDocumentsDirectory();
    final avatarDir = Directory('${appDir.path}/avatars');
    if (!avatarDir.existsSync()) avatarDir.createSync(recursive: true);
    final outputPath =
        '${avatarDir.path}/user_avatar_${DateTime.now().millisecondsSinceEpoch}.png';
    if (!mounted) return;
    final croppedPath = await AvatarCropperScreen.show(
      context,
      imageFile: File(picked.path),
      outputPath: outputPath,
    );
    if (croppedPath == null || !mounted) return;
    final previous = _avatarPath;
    if (previous != null && _stagedAvatarPaths.remove(previous)) {
      await AppFileSafety.deleteOwnedFiles(<String>[previous]);
    }
    _stagedAvatarPaths.add(croppedPath);
    setState(() {
      _avatarPath = croppedPath;
      _dirty = true;
    });
  }

  Future<void> _save({bool showNotice = true}) async {
    if (_isSaving || !_dirty) return;
    _autoSaveTimer?.cancel();
    final savingRevision = _editRevision;
    setState(() => _isSaving = true);
    try {
      await UserPersonaService.saveModeIdentity(
        personaId: _personaId,
        contextMode: _mode,
        displayName: _nickCtrl.text,
        pronouns: _pronounCtrl.text,
        bio: _bioCtrl.text,
        avatarPath: _avatarPath ?? '',
      );
      await UserPersonaService.selectPersona(_personaId);
      final previousAvatar = _persistedAvatarPath;
      _persistedAvatarPath = _avatarPath;
      if (_avatarPath != null) _stagedAvatarPaths.remove(_avatarPath);
      if (previousAvatar != null && previousAvatar != _avatarPath) {
        await AppFileSafety.deleteOwnedFiles(
          await DatabaseHelper.filterUnreferencedOwnedFiles(<String>[
            previousAvatar,
          ]),
        );
      }
      if (_editRevision == savingRevision) _dirty = false;
      if (mounted && showNotice) {
        showThemedPillNotice(context, L.get('saved'));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _switchMode(ContextMode mode) async {
    if (mode == _mode) return;
    await _save(showNotice: false);
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _isLoading = true;
    });
    await _loadMode();
    await _initTokenCounter();
  }

  Future<void> _requestDeletePersona() async {
    final personas = await UserPersonaService.listPersonas();
    if (!mounted) return;
    if (personas.length <= 1) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Keep at least one identity',
          zhTW: '至少需要保留一個身分',
          zhCN: '至少需要保留一个身份',
        ),
      );
      return;
    }
    final nickname = _nickCtrl.text.trim();
    final expectedName = nickname.isEmpty
        ? L.pick(en: 'Unnamed identity', zhTW: '未命名身分', zhCN: '未命名身份')
        : nickname;
    final confirmed = await showHoltDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeletePersonaDialog(expectedName: expectedName),
    );
    if (confirmed != true) return;
    final archived = await UserPersonaService.archivePersona(_personaId);
    if (!mounted) return;
    if (!archived) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'This identity could not be deleted',
          zhTW: '無法刪除這個身分',
          zhCN: '无法删除这个身份',
        ),
      );
      return;
    }
    await AnniversaryService.deleteForPersona(_personaId);
    if (!mounted) return;
    Navigator.pop(context);
  }

  Future<void> _selectCompanion() async {
    await _save(showNotice: false);
    final results = await Future.wait<dynamic>([
      DatabaseHelper.getCharacters(),
      UserPersonaService.bindingsForPersona(_personaId, contextMode: _mode),
      UserPersonaService.explicitRedLineCharacterIdForPersona(_personaId),
    ]);
    if (!mounted) return;
    final characters = results[0] as List<Map<String, dynamic>>;
    final bindings = results[1] as List<UserPersonaBinding>;
    final explicitRedLineId = results[2] as String?;
    final selected = await showModalBottomSheet<_CompanionPickerResult>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _CompanionPickerSheet(
        characters: characters,
        boundIds: bindings.map((binding) => binding.characterId).toList(),
        redLineId: _boundCompanion?['id']?.toString(),
        redLineExplicit: explicitRedLineId != null,
      ),
    );
    if (selected == null) return;
    final originalIds = bindings.map((binding) => binding.characterId).toSet();
    for (final characterId in originalIds.difference(selected.boundIds)) {
      await UserPersonaService.setCharacterBindingForPersona(
        personaId: _personaId,
        characterId: characterId,
        bound: false,
        contextMode: _mode,
      );
    }
    for (final characterId in selected.boundIds.difference(originalIds)) {
      await UserPersonaService.setCharacterBindingForPersona(
        personaId: _personaId,
        characterId: characterId,
        bound: true,
        contextMode: _mode,
      );
    }
    await UserPersonaService.setRedLineCharacterForPersona(
      personaId: _personaId,
      characterId: selected.boundIds.length > 1 && selected.redLineExplicit
          ? selected.redLineId
          : null,
    );
    await _loadMode();
  }

  Future<void> _handleBack() async {
    await _save(showNotice: false);
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    unawaited(AppFileSafety.deleteOwnedFiles(_stagedAvatarPaths));
    ContextModeSettings.revision.removeListener(_handleContextModeChanged);
    _nickCtrl.dispose();
    _bioCtrl.dispose();
    _pronounCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 允許右滑返回：彈出時補存（_save 內 setState 都有 mounted 保護）。
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_save(showNotice: false).catchError((_) {}));
        } else {
          _handleBack();
        }
      },
      child: Scaffold(
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: GradientBackground(
            child: SafeArea(
              child: Column(
                children: [
                  _buildHeader(),
                  Expanded(
                    child: _isLoading || _persona == null
                        ? FirstLoadIndicator(
                            error: _loadError,
                            onRetry: () => unawaited(_loadInitial()),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: YanciTheme.spacingMd,
                            ),
                            child: Column(
                              children: [
                                _buildIdentityHeader(),
                                const SizedBox(height: YanciTheme.spacingMd),
                                _tokenBadge(),
                                _buildBioCard(),
                                const SizedBox(height: 28),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: YanciTheme.spacingSm,
        vertical: YanciTheme.spacingXs,
      ),
      child: SizedBox(
        height: 98,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 48,
                  child: Center(
                    child: Text(
                      L.get('profile_title'),
                      style: YanciTheme.headingMedium,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                ContextModePill(
                  mode: _mode,
                  onChanged: _switchMode,
                  compact: true,
                ),
              ],
            ),
            Align(
              alignment: Alignment.topLeft,
              child: IconButton(
                icon: Icon(
                  Icons.arrow_back_ios_rounded,
                  size: 20,
                  color: YanciTheme.textPrimary,
                ),
                onPressed: _handleBack,
              ),
            ),
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                key: const ValueKey('delete-user-persona'),
                tooltip: L.pick(
                  en: 'Delete identity',
                  zhTW: '刪除身分',
                  zhCN: '删除身份',
                ),
                onPressed: _requestDeletePersona,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: contextRpColor.withValues(alpha: .72),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdentityHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        YanciTheme.spacingMd,
        8,
        YanciTheme.spacingMd,
        12,
      ),
      child: Column(
        children: [
          Center(
            child: UserPersonaAvatarPair(
              // CLAUDE MOTION HANDOFF: tune only the pair transition in
              // user_persona_avatar_pair.dart; state stays on this screen.
              key: ValueKey('profile-pair-$_personaId-${_mode.storageValue}'),
              persona: _persona!.copyWith(avatarPath: _avatarPath ?? ''),
              companion: _boundCompanion,
              size: 96,
              onUserAvatarTap: _pickAvatar,
              onBindingTap: _selectCompanion,
            ),
          ),
          const SizedBox(height: 30),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _compactField(
                  L.get('profile_name'),
                  _nickCtrl,
                  L.pick(
                    en: 'How should they address you?',
                    zhTW: 'TA 怎麼稱呼你',
                    zhCN: 'TA 怎么称呼你',
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: _compactField(
                  L.get('profile_pronoun'),
                  _pronounCtrl,
                  L.pick(
                    en: 'he / she / they / …',
                    zhTW: '他 / 她 / …',
                    zhCN: '他 / 她 / …',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _compactField(
    String label,
    TextEditingController controller,
    String hint,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: YanciTheme.bodySmall.copyWith(
            color: YanciTheme.textSecondary,
            fontSize: 11,
          ),
        ),
        TextField(
          controller: controller,
          onTapOutside: (_) {
            FocusScope.of(context).unfocus();
            unawaited(_save(showNotice: false));
          },
          style: YanciTheme.bodyText.copyWith(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary.withValues(alpha: .34),
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: YanciTheme.glassBorder),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: YanciTheme.accent, width: 1.2),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBioCard() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: const BoxConstraints(minHeight: 160, maxHeight: 260),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: YanciTheme.glassBorder, width: 1),
        ),
        child: TextField(
          controller: _bioCtrl,
          onTapOutside: (_) {
            FocusScope.of(context).unfocus();
            unawaited(_save(showNotice: false));
          },
          maxLines: null,
          minLines: 6,
          style: YanciTheme.bodyText.copyWith(fontSize: 13),
          decoration: InputDecoration(
            labelText: L.get('profile_bio'),
            hintText: L.pick(
              en: 'Tell them who you are.\nThat is where the story begins.',
              zhTW: '告訴 TA 你是誰\n故事會從這裡開始',
              zhCN: '告诉 TA 你是谁\n故事会从这里开始',
            ),
            labelStyle: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary,
            ),
            hintStyle: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary.withValues(alpha: .3),
            ),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.all(14),
          ),
        ),
      ),
    );
  }

  Widget _tokenBadge() {
    final ok = _cacheThresholdInfo.isEligibleAt(_staticTotalTokens);
    final thresholdLabel = TokenEstimator.localizedCacheThresholdLabel(
      _cacheThresholdInfo,
    );
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.bolt_outlined : Icons.info_outline,
            size: 12,
            color: ok
                ? YanciTheme.accent
                : YanciTheme.textSecondary.withValues(alpha: .5),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              L.pick(
                en: 'File ≈$_profileTokens · static total ≈$_staticTotalTokens / $thresholdLabel',
                zhTW:
                    '檔案 ≈$_profileTokens · 靜態總計 ≈$_staticTotalTokens / $thresholdLabel',
                zhCN:
                    '档案 ≈$_profileTokens · 静态总计 ≈$_staticTotalTokens / $thresholdLabel',
              ),
              style: YanciTheme.bodySmall.copyWith(
                fontSize: 10,
                color: ok
                    ? YanciTheme.accent.withValues(alpha: .8)
                    : YanciTheme.textSecondary.withValues(alpha: .6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeletePersonaDialog extends StatefulWidget {
  const _DeletePersonaDialog({required this.expectedName});

  final String expectedName;

  @override
  State<_DeletePersonaDialog> createState() => _DeletePersonaDialogState();
}

class _DeletePersonaDialogState extends State<_DeletePersonaDialog> {
  final _controller = TextEditingController();
  bool _matches = false;

  void _check(String value) {
    final matches = value.trim() == widget.expectedName.trim();
    if (_matches != matches) setState(() => _matches = matches);
  }

  void _confirm() {
    if (_matches) Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: YanciTheme.surfacePanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(
        L.pick(en: 'Delete identity', zhTW: '刪除身分', zhCN: '删除身份'),
        style: YanciTheme.headingMedium,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            L.pick(
              en: 'Enter “${widget.expectedName}” to confirm deletion.',
              zhTW: '請輸入「${widget.expectedName}」確認刪除',
              zhCN: '请输入「${widget.expectedName}」确认删除',
            ),
            style: YanciTheme.bodyText,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('delete-persona-name-field'),
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onChanged: _check,
            onSubmitted: (_) => _confirm(),
            decoration: InputDecoration(
              hintText: widget.expectedName,
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: YanciTheme.glassBorder),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: contextRpColor, width: 1.2),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(L.get('cancel')),
        ),
        TextButton(
          key: const ValueKey('confirm-delete-persona'),
          onPressed: _matches ? _confirm : null,
          child: Text(
            L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
            style: TextStyle(
              color: _matches
                  ? contextRpColor
                  : YanciTheme.textSecondary.withValues(alpha: .35),
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
        ),
      ],
    );
  }
}

class _CompanionPickerResult {
  const _CompanionPickerResult({
    required this.boundIds,
    required this.redLineId,
    required this.redLineExplicit,
  });

  final Set<String> boundIds;
  final String? redLineId;
  final bool redLineExplicit;
}

class _CompanionPickerSheet extends StatefulWidget {
  const _CompanionPickerSheet({
    required this.characters,
    required this.boundIds,
    required this.redLineId,
    required this.redLineExplicit,
  });

  final List<Map<String, dynamic>> characters;
  final List<String> boundIds;
  final String? redLineId;
  final bool redLineExplicit;

  @override
  State<_CompanionPickerSheet> createState() => _CompanionPickerSheetState();
}

class _CompanionPickerSheetState extends State<_CompanionPickerSheet> {
  late final LinkedHashSet<String> _boundIds;
  late String? _redLineId;
  late bool _redLineExplicit;
  late final Set<String> _initialBoundIds;
  late final String? _initialRedLineId;
  late final bool _initialRedLineExplicit;
  bool _allowPop = false;

  @override
  void initState() {
    super.initState();
    _boundIds = LinkedHashSet<String>.of(widget.boundIds);
    _redLineId = widget.redLineId;
    _redLineExplicit = widget.redLineExplicit && _boundIds.length > 1;
    _normalizeRedLine();
    _initialBoundIds = Set<String>.of(_boundIds);
    _initialRedLineId = _redLineId;
    _initialRedLineExplicit = _redLineExplicit;
  }

  bool get _dirty =>
      !_boundIds.containsAll(_initialBoundIds) ||
      !_initialBoundIds.containsAll(_boundIds) ||
      _redLineId != _initialRedLineId ||
      _redLineExplicit != _initialRedLineExplicit;

  Future<void> _requestDiscard() async {
    if (!_dirty) return;
    final discard = await showHoltDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          L.pick(en: 'Discard changes?', zhTW: '捨棄未保存的變更？', zhCN: '舍弃未保存的更改？'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              L.pick(en: 'Continue editing', zhTW: '繼續編輯', zhCN: '继续编辑'),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              L.pick(en: 'Discard changes', zhTW: '捨棄變更', zhCN: '舍弃更改'),
            ),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  void _normalizeRedLine() {
    if (_boundIds.isEmpty) {
      _redLineId = null;
      _redLineExplicit = false;
    } else if (_boundIds.length == 1) {
      _redLineId = _boundIds.first;
      _redLineExplicit = false;
    } else if (!_boundIds.contains(_redLineId)) {
      _redLineId = _boundIds.last;
      _redLineExplicit = false;
    }
  }

  void _toggleBinding(String id) {
    setState(() {
      if (_boundIds.remove(id)) {
        _normalizeRedLine();
        return;
      }
      _boundIds.add(id);
      if (_boundIds.length > 1 && !_redLineExplicit) _redLineId = id;
      _normalizeRedLine();
    });
  }

  void _chooseRedLine(String id) {
    if (!_boundIds.contains(id) || _boundIds.length < 2) return;
    setState(() {
      _redLineId = id;
      _redLineExplicit = true;
    });
  }

  void _save() {
    final result = _CompanionPickerResult(
      boundIds: Set<String>.of(_boundIds),
      redLineId: _redLineId,
      redLineExplicit: _redLineExplicit,
    );
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, result);
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowPop || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestDiscard());
      },
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Material(
          color: YanciTheme.surfacePanel.withValues(alpha: .94),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .72,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 34,
                    height: 3,
                    decoration: BoxDecoration(
                      color: YanciTheme.textSecondary.withValues(alpha: .2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      L.pick(
                        en: 'Character bindings',
                        zhTW: '角色綁定',
                        zhCN: '角色绑定',
                      ),
                      style: YanciTheme.headingMedium,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                    child: Text(
                      _boundIds.length > 1
                          ? L.pick(
                              en: 'Select several characters, then choose which one the red line connects to.',
                              zhTW: '可以綁定多個角色；點愛心指定紅線目前連向誰。',
                              zhCN: '可以绑定多个角色；点爱心指定红线目前连向谁。',
                            )
                          : L.pick(
                              en: 'Select any characters that belong to this identity.',
                              zhTW: '可複選與這個 user 身分綁定的角色。',
                              zhCN: '可多选与这个 user 身份绑定的角色。',
                            ),
                      textAlign: TextAlign.center,
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    ),
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: widget.characters.length,
                      itemBuilder: (context, index) {
                        final character = widget.characters[index];
                        final id = character['id']?.toString() ?? '';
                        final path = character['avatar_path']?.toString() ?? '';
                        final hasImage =
                            path.isNotEmpty && File(path).existsSync();
                        final selected = _boundIds.contains(id);
                        final isRedLine = selected && _redLineId == id;
                        return ListTile(
                          key: ValueKey('persona-binding-$id'),
                          leading: CircleAvatar(
                            backgroundColor: YanciTheme.accent.withValues(
                              alpha: .09,
                            ),
                            backgroundImage: hasImage
                                ? FileImage(File(path))
                                : null,
                            child: hasImage
                                ? null
                                : Icon(
                                    Icons.favorite_outline_rounded,
                                    color: YanciTheme.accent.withValues(
                                      alpha: .5,
                                    ),
                                  ),
                          ),
                          title: Text(character['name']?.toString() ?? ''),
                          subtitle: isRedLine && _boundIds.length > 1
                              ? Text(
                                  L.pick(
                                    en: 'Red-line connection',
                                    zhTW: '目前紅線連結',
                                    zhCN: '当前红线连接',
                                  ),
                                  style: YanciTheme.bodySmall.copyWith(
                                    color: YanciTheme.accent,
                                  ),
                                )
                              : null,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (selected && _boundIds.length > 1)
                                IconButton(
                                  key: ValueKey('red-line-$id'),
                                  tooltip: L.pick(
                                    en: 'Connect the red line here',
                                    zhTW: '將紅線連到這裡',
                                    zhCN: '将红线连到这里',
                                  ),
                                  onPressed: () => _chooseRedLine(id),
                                  icon: Icon(
                                    isRedLine
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    color: isRedLine
                                        ? YanciTheme.accent
                                        : YanciTheme.textSecondary,
                                  ),
                                ),
                              Checkbox.adaptive(
                                key: ValueKey('binding-checkbox-$id'),
                                value: selected,
                                onChanged: (_) => _toggleBinding(id),
                              ),
                            ],
                          ),
                          onTap: () => _toggleBinding(id),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        key: const ValueKey('save-persona-bindings'),
                        onPressed: _save,
                        child: Text(L.get('save')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
