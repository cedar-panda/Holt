import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/gradient_background.dart';
import '../widgets/holt_menu_item.dart';
import '../widgets/ambient_particles.dart';
import '../widgets/avatar_cropper.dart';
import '../widgets/managed_text_controllers.dart';
import '../memory/database.dart';
import '../services/settings_manager.dart';
import '../services/token_estimator.dart';
import '../services/sticker_service.dart';
import '../services/spider_web_state_service.dart';
import '../models/context_mode.dart';
import '../services/character_profile_auto_edit_service.dart';
import '../services/character_card_png_service.dart';
import '../utils/app_file_safety.dart';
import '../widgets/character_profile_diff_sheet.dart';
import '../widgets/context_mode_pill.dart';
import '../widgets/x_post_panel.dart';
import '../widgets/character_signature_history_sheet.dart';
import '../widgets/emotion_panel.dart';
import '../utils/latest_request_gate.dart';
import '../utils/app_directories.dart';
import '../widgets/holt_switch.dart';
import '../widgets/scroll_edge_fade.dart';
import '../theme/holt_page_transitions.dart';

/// 人設卡 — 創建/編輯（存 DB，無行數限制）
class CharacterCardScreen extends StatefulWidget {
  final String? characterId; // null = 新建

  const CharacterCardScreen({super.key, this.characterId});

  @override
  State<CharacterCardScreen> createState() => _CharacterCardScreenState();
}

class _CharacterCardScreenState extends State<CharacterCardScreen> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _raceController = TextEditingController();
  final _skillController = TextEditingController();
  final _ageController = TextEditingController();
  final _heightController = TextEditingController();
  final _genderController = TextEditingController();
  final _relationController = TextEditingController();
  final _drawAnchorUserCtrl = TextEditingController();
  final _drawAnchorCharCtrl = TextEditingController();
  final _drawStyleCtrl = TextEditingController();
  final _bodyScrollController = ScrollController();

  // ═══ Token 計數（緩存門檻提示）═══
  int _descTokens = 0;
  int _staticTotalTokens = 0;
  CacheThresholdInfo _cacheThresholdInfo =
      const CacheThresholdInfo.unavailable();
  String _fixedStaticText = ''; // 用戶檔案 + 表情包（本頁不變的部分）
  String? _avatarPath;
  String? _persistedAvatarPath;
  final Set<String> _stagedAvatarPaths = <String>{};

  /// 角色卡上顯示／編輯的是「目前 TTS 來源」那一家的綁定。
  bool _isLoading = true;
  bool _showExtras = false;
  bool _isEditing = false;
  bool _isSaving = false;
  bool _dirty = false;
  bool _suppressDirtyTracking = true;
  bool _allowPop = false;
  ContextMode _editingMode = ContextMode.daily;
  bool _autoProfileEditDaily = false;
  bool _autoProfileEditRp = false;
  bool _rpProfileCustomized = false;
  String _characterRemark = '';
  Map<String, String> _dailyProfileDraft = const <String, String>{};
  Map<String, String> _rpProfileDraft = const <String, String>{};
  CharacterProfileRevision? _latestModeRevision;
  final LatestRequestGate _loadGate = LatestRequestGate();
  final LatestRequestGate _tokenGate = LatestRequestGate();

  @override
  void initState() {
    super.initState();
    for (final controller in _editableControllers) {
      controller.addListener(_markDirty);
    }
    for (final controller in _modeScopedControllers) {
      controller.addListener(_markModeScopedDirty);
    }
    _nameController.addListener(_handleNameChanged);
    _descController.addListener(_recalcTokens);
    _initTokenCounter();
    _loadExisting();
  }

  Future<void> _loadExisting() async {
    final generation = _loadGate.begin();
    final characterId = widget.characterId;
    Map<String, dynamic>? char;
    if (characterId != null) {
      char = await DatabaseHelper.getCharacter(characterId);
    }
    if (!mounted ||
        characterId != widget.characterId ||
        !_loadGate.isCurrent(generation)) {
      return;
    }

    _suppressDirtyTracking = true;
    _isEditing = characterId != null;
    _resetEditableFields();
    if (char != null) {
      _nameController.text = char['name'] ?? '';
      _characterRemark = (char['remark'] as String? ?? '').trim();
      _editingMode = ContextMode.fromStorage(char['preferred_context_mode']);
      _autoProfileEditDaily =
          (char['auto_profile_edit_daily'] as int? ?? 0) == 1;
      _autoProfileEditRp = (char['auto_profile_edit_rp'] as int? ?? 0) == 1;
      _rpProfileCustomized = (char['rp_profile_customized'] as int? ?? 0) == 1;
      _dailyProfileDraft = <String, String>{
        'description': char['description']?.toString() ?? '',
        'gender': char['gender']?.toString() ?? '',
        'relationship': char['relationship']?.toString() ?? '',
        'race': char['race']?.toString() ?? '',
        'skill': char['skill']?.toString() ?? '',
        'age': char['age']?.toString() ?? '',
        'height': char['height']?.toString() ?? '',
      };
      _rpProfileDraft = <String, String>{
        'description': char['rp_description']?.toString() ?? '',
        'gender': char['rp_gender']?.toString() ?? '',
        'relationship': char['rp_relationship']?.toString() ?? '',
        'race': char['rp_race']?.toString() ?? '',
        'skill': char['rp_skill']?.toString() ?? '',
        'age': char['rp_age']?.toString() ?? '',
        'height': char['rp_height']?.toString() ?? '',
      };
      _applyModeFieldsToControllers(_editingMode);
      _avatarPath = char['avatar_path'];
      _persistedAvatarPath = _avatarPath;
      _drawAnchorUserCtrl.text = char['draw_anchor_user'] ?? '';
      _drawAnchorCharCtrl.text = char['draw_anchor_char'] ?? '';
      _drawStyleCtrl.text = char['draw_style'] ?? '';
      // 已保存的更多屬性仍完整載入，但編輯頁初始保持收合。
      _showExtras = false;
      final latestRow = await DatabaseHelper.getLatestCharacterProfileRevision(
        characterId!,
        _editingMode,
      );
      _latestModeRevision = latestRow == null
          ? null
          : CharacterProfileRevision.fromRow(latestRow);
    }
    _suppressDirtyTracking = false;
    setState(() {
      _dirty = false;
      _allowPop = false;
      _isLoading = false;
    });
  }

  Iterable<TextEditingController> get _editableControllers =>
      <TextEditingController>[
        _nameController,
        _descController,
        _raceController,
        _skillController,
        _ageController,
        _heightController,
        _genderController,
        _relationController,
        _drawAnchorUserCtrl,
        _drawAnchorCharCtrl,
        _drawStyleCtrl,
      ];

  Iterable<TextEditingController> get _modeScopedControllers =>
      <TextEditingController>[
        _descController,
        _raceController,
        _skillController,
        _ageController,
        _heightController,
        _genderController,
        _relationController,
      ];

  void _handleNameChanged() {
    if (_suppressDirtyTracking || !mounted) return;
    setState(() {});
  }

  void _markModeScopedDirty() {
    if (_suppressDirtyTracking || !mounted) return;
    if (_editingMode == ContextMode.rp && !_rpProfileCustomized) {
      setState(() {
        _rpProfileCustomized = true;
        _dirty = true;
      });
    }
  }

  void _markDirty() {
    if (_suppressDirtyTracking || _dirty || !mounted) return;
    setState(() => _dirty = true);
  }

  Map<String, String> _readModeFieldsFromControllers() => <String, String>{
    'description': _descController.text,
    'gender': _genderController.text,
    'relationship': _relationController.text,
    'race': _raceController.text,
    'skill': _skillController.text,
    'age': _ageController.text,
    'height': _heightController.text,
  };

  void _applyModeFieldsToControllers(ContextMode mode) {
    final source = mode == ContextMode.rp && _rpProfileCustomized
        ? _rpProfileDraft
        : _dailyProfileDraft;
    _descController.text = source['description'] ?? '';
    _genderController.text = source['gender'] ?? '';
    _relationController.text = source['relationship'] ?? '';
    _raceController.text = source['race'] ?? '';
    _skillController.text = source['skill'] ?? '';
    _ageController.text = source['age'] ?? '';
    _heightController.text = source['height'] ?? '';
  }

  bool get _currentAutoEditEnabled => _editingMode == ContextMode.rp
      ? _autoProfileEditRp
      : _autoProfileEditDaily;

  String get _autoEditDisplayName {
    if (_characterRemark.isNotEmpty) return _characterRemark;
    final name = _nameController.text.trim();
    if (name.isNotEmpty) return name;
    return L.pick(en: 'Unnamed', zhTW: '未命名', zhCN: '未命名');
  }

  Future<void> _switchEditingMode(ContextMode nextMode) async {
    if (nextMode == _editingMode) return;
    final currentValues = _readModeFieldsFromControllers();
    if (_editingMode == ContextMode.daily) {
      _dailyProfileDraft = currentValues;
    } else if (_rpProfileCustomized) {
      _rpProfileDraft = currentValues;
    }
    _suppressDirtyTracking = true;
    _editingMode = nextMode;
    _applyModeFieldsToControllers(nextMode);
    _suppressDirtyTracking = false;
    CharacterProfileRevision? latest;
    final id = widget.characterId;
    if (id != null) {
      final row = await DatabaseHelper.getLatestCharacterProfileRevision(
        id,
        nextMode,
      );
      latest = row == null ? null : CharacterProfileRevision.fromRow(row);
    }
    if (!mounted) return;
    setState(() => _latestModeRevision = latest);
    _recalcTokens();
  }

  void _copyDailyToRp() {
    _suppressDirtyTracking = true;
    _rpProfileDraft = Map<String, String>.from(_dailyProfileDraft);
    _rpProfileCustomized = true;
    _applyModeFieldsToControllers(ContextMode.rp);
    _suppressDirtyTracking = false;
    setState(() => _dirty = true);
    _recalcTokens();
  }

  Widget _buildTopAutoEditHeader() {
    final accent = YanciTheme.accent;
    final displayName = _autoEditDisplayName;
    final enabled = _currentAutoEditEnabled;
    final latest = _latestModeRevision;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const ValueKey('char-auto-profile-edit-card'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: YanciTheme.surfacePanel.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: enabled
                    ? accent.withValues(alpha: 0.34)
                    : YanciTheme.textSecondary.withValues(alpha: 0.14),
                width: 0.8,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 16,
                      color: enabled ? accent : YanciTheme.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        L.pick(
                          en: "$displayName's autonomous profile editing",
                          zhTW: '$displayName的檔案自主更改',
                          zhCN: '$displayName的档案自主更改',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: YanciTheme.textPrimary,
                        ),
                      ),
                    ),
                    HoltSwitch(
                      key: const ValueKey('char-auto-profile-edit-switch'),
                      value: enabled,
                      onChanged: (value) {
                        setState(() {
                          if (_editingMode == ContextMode.rp) {
                            _autoProfileEditRp = value;
                          } else {
                            _autoProfileEditDaily = value;
                          }
                          _dirty = true;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  L.pick(
                    en: 'Takes effect in a new window or after continuing the dialogue. User remark is never overwritten.',
                    zhTW: '與你商量好後可自動寫入本模式檔案，於新窗口或右上角「繼續這段對話」後生效（不改本地備注）。',
                    zhCN: '与你商量好后可自动写入本模式档案，于新窗口或右上角「继续这段对话」后生效（不改本地备注）。',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    height: 1.4,
                    color: YanciTheme.textSecondary.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ContextModePill(
                key: const ValueKey('char-card-profile-mode-pill'),
                mode: _editingMode,
                enabled: true,
                compact: true,
                onChanged: (mode) => unawaited(_switchEditingMode(mode)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _editingMode == ContextMode.rp
                      ? (_rpProfileCustomized
                            ? L.pick(
                                en: 'Independent RP profile',
                                zhTW: 'RP 獨立檔案（不影響日常）',
                                zhCN: 'RP 独立档案（不影响日常）',
                              )
                            : L.pick(
                                en: 'Inheriting Daily profile until edited',
                                zhTW: '目前沿用日常檔案，編輯後自動獨立',
                                zhCN: '目前沿用日常档案，编辑后自动独立',
                              ))
                      : L.pick(
                          en: 'Daily profile',
                          zhTW: '日常模式檔案',
                          zhCN: '日常模式档案',
                        ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: YanciTheme.textSecondary,
                  ),
                ),
              ),
              if (_editingMode == ContextMode.rp && !_rpProfileCustomized)
                TextButton(
                  onPressed: _copyDailyToRp,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    L.pick(en: 'Copy Daily', zhTW: '從日常複製', zhCN: '从日常复制'),
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 11.5,
                      color: accent,
                    ),
                  ),
                ),
            ],
          ),
          if (latest != null && !latest.isReverted) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  final reverted = await showCharacterProfileDiffSheet(
                    context,
                    revision: latest,
                    characterDisplayName: displayName,
                    onRevert: () =>
                        CharacterProfileAutoEditService.revertRevision(
                          latest.id,
                        ),
                  );
                  if (reverted == true && mounted) {
                    unawaited(_loadExisting());
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history_edu_rounded, size: 14, color: accent),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          L.pick(
                            en: 'Last auto-update: ${CharacterProfileAutoEditService.formatChangedFieldsSummary(latest.changedFields)} · View',
                            zhTW:
                                '上次自主更改：${CharacterProfileAutoEditService.formatChangedFieldsSummary(latest.changedFields)} · 查看',
                            zhCN:
                                '上次自主更改：${CharacterProfileAutoEditService.formatChangedFieldsSummary(latest.changedFields)} · 查看',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 11.5,
                            color: accent,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _resetEditableFields() {
    _nameController.clear();
    _descController.clear();
    _raceController.clear();
    _skillController.clear();
    _ageController.clear();
    _heightController.clear();
    _genderController.clear();
    _relationController.clear();
    _drawAnchorUserCtrl.clear();
    _drawAnchorCharCtrl.clear();
    _drawStyleCtrl.clear();
    _avatarPath = null;
    _editingMode = ContextMode.daily;
    _autoProfileEditDaily = false;
    _autoProfileEditRp = false;
    _rpProfileCustomized = false;
    _characterRemark = '';
    _dailyProfileDraft = const <String, String>{};
    _rpProfileDraft = const <String, String>{};
    _latestModeRevision = null;
    _showExtras = false;
  }

  Future<void> _initTokenCounter() async {
    final generation = _tokenGate.begin();
    final characterId = widget.characterId;
    // 固定部分：用戶檔案 + 表情包（與 chat_screen 靜態組裝同構）
    final profile = await TokenEstimator.buildProfilePrompt();
    String sticker = '';
    try {
      sticker = await StickerService.buildStickerPrompt(
        characterId: characterId ?? 'default',
      );
    } catch (_) {}
    final parts = <String>[];
    if (profile.isNotEmpty) parts.add(profile);
    if (sticker.isNotEmpty) parts.add(sticker);
    final thresholdInfo = await TokenEstimator.cacheThresholdInfo();
    if (!mounted ||
        characterId != widget.characterId ||
        !_tokenGate.isCurrent(generation)) {
      return;
    }
    _fixedStaticText = parts.join('\n\n');
    _cacheThresholdInfo = thresholdInfo;
    _recalcTokens();
  }

  @override
  void didUpdateWidget(covariant CharacterCardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) {
      setState(() => _isLoading = true);
      _loadExisting();
      _initTokenCounter();
    }
  }

  void _recalcTokens() {
    if (!mounted) return;
    final desc = _descController.text;
    final all = _fixedStaticText.isEmpty ? desc : '$desc\n\n$_fixedStaticText';
    setState(() {
      _descTokens = TokenEstimator.estimate(desc);
      _staticTotalTokens = TokenEstimator.estimate(all);
    });
  }

  /// 輸入框上方的 token 徽章
  Widget _tokenBadge() {
    final ok = _cacheThresholdInfo.isEligibleAt(_staticTotalTokens);
    final thresholdLabel = TokenEstimator.localizedCacheThresholdLabel(
      _cacheThresholdInfo,
    );
    final label = L.pick(
      en: 'This card ≈$_descTokens · static total ≈$_staticTotalTokens / $thresholdLabel',
      zhTW: '本卡 ≈$_descTokens · 靜態總計 ≈$_staticTotalTokens / $thresholdLabel',
      zhCN: '本卡 ≈$_descTokens · 静态总计 ≈$_staticTotalTokens / $thresholdLabel',
    );
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.bolt_outlined : Icons.info_outline,
            size: 12,
            color: ok
                ? YanciTheme.accent
                : YanciTheme.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              style: YanciTheme.bodySmall.copyWith(
                fontSize: 10,
                color: ok
                    ? YanciTheme.accent.withValues(alpha: 0.8)
                    : YanciTheme.textSecondary.withValues(alpha: 0.6),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    unawaited(AppFileSafety.deleteOwnedFiles(_stagedAvatarPaths));
    _loadGate.invalidate();
    _tokenGate.invalidate();
    _descController.removeListener(_recalcTokens);
    for (final controller in _editableControllers) {
      controller.removeListener(_markDirty);
    }
    _nameController.dispose();
    _descController.dispose();
    _raceController.dispose();
    _skillController.dispose();
    _ageController.dispose();
    _heightController.dispose();
    _genderController.dispose();
    _drawAnchorUserCtrl.dispose();
    _drawAnchorCharCtrl.dispose();
    _drawStyleCtrl.dispose();
    _relationController.dispose();
    _bodyScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return PopScope(
      canPop: _allowPop || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestExit();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: GradientBackground(
            child: Stack(
              children: [
                Positioned.fill(
                  child: YanciTheme.starEnabled
                      ? const AmbientParticleField(
                          neuralCount: 16,
                          starCount: 12,
                        )
                      : const SizedBox.shrink(),
                ),
                SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: YanciTheme.spacingSm,
                          vertical: YanciTheme.spacingXs,
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              icon: Icon(
                                Icons.arrow_back_ios_rounded,
                                size: 20,
                                color: YanciTheme.textPrimary,
                              ),
                              onPressed: _requestExit,
                            ),
                            Expanded(
                              child: _isEditing
                                  ? const SizedBox.shrink()
                                  : Text(
                                      L.get('char_new_title'),
                                      textAlign: TextAlign.center,
                                      style: YanciTheme.headingMedium,
                                    ),
                            ),
                            // 已建立角色才有的次要操作，收進一個「更多」：
                            // 頁面上只留常改的東西（頭像、名字、檔案）。
                            if (widget.characterId != null)
                              PopupMenuButton<String>(
                                key: const ValueKey('character-card-more'),
                                tooltip: L.pick(
                                  en: 'More',
                                  zhTW: '更多',
                                  zhCN: '更多',
                                ),
                                position: PopupMenuPosition.under,
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: YanciTheme.textSecondary,
                                ),
                                onSelected: (action) {
                                  final id = widget.characterId!;
                                  switch (action) {
                                    case 'signature':
                                      unawaited(
                                        showCharacterSignatureHistory(
                                          context,
                                          id,
                                        ),
                                      );
                                    case 'x':
                                      unawaited(showXPostPanel(context, id));
                                    case 'share':
                                      unawaited(_shareCard());
                                    case 'delete':
                                      unawaited(_confirmDeleteCard());
                                  }
                                },
                                itemBuilder: (_) => [
                                  holtMenuItem(
                                    value: 'signature',
                                    icon: Icons.history_rounded,
                                    label: L.pick(
                                      en: 'Signature history',
                                      zhTW: '個性簽名歷史',
                                      zhCN: '个性签名历史',
                                    ),
                                  ),
                                  holtMenuItem(
                                    value: 'x',
                                    icon: Icons.alternate_email_rounded,
                                    label: L.pick(
                                      en: 'X account settings',
                                      zhTW: 'X 帳號設定',
                                      zhCN: 'X 账号设置',
                                    ),
                                  ),
                                  holtMenuItem(
                                    value: 'share',
                                    icon: Icons.ios_share_rounded,
                                    label: L.get('char_share_code'),
                                  ),
                                  holtMenuItem(
                                    value: 'delete',
                                    icon: Icons.delete_outline_rounded,
                                    label: L.get('delete'),
                                    danger: true,
                                  ),
                                ],
                              )
                            else
                              const SizedBox(width: 48),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ScrollEdgeFade(
                          controller: _bodyScrollController,
                          topExtent: 34,
                          bottomExtent: 28,
                          blurSigma: 0,
                          alwaysFadeTop: true,
                          alwaysFadeBottom: true,
                          child: SingleChildScrollView(
                            controller: _bodyScrollController,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: EdgeInsets.fromLTRB(
                              YanciTheme.spacingMd,
                              YanciTheme.spacingSm,
                              YanciTheme.spacingMd,
                              MediaQuery.viewInsetsOf(context).bottom +
                                  YanciTheme.spacingXl +
                                  16,
                            ),
                            child: Column(
                              children: [
                                _buildTopAutoEditHeader(),
                                // ═══ 頂部：圖片（左）+ 基本資訊（右）═══
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 220,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: YanciTheme.spacingMd,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // ── 2:3 人設圖片（帶模糊邊緣）──
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 24,
                                          ),
                                          child: GestureDetector(
                                            onTap: _pickAvatar,
                                            child: SizedBox(
                                              width: 130,
                                              height: 195,
                                              child:
                                                  _avatarPath != null &&
                                                      File(
                                                        _avatarPath!,
                                                      ).existsSync()
                                                  ? ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            16,
                                                          ),
                                                      child: Image.file(
                                                        File(_avatarPath!),
                                                        fit: BoxFit.cover,
                                                        width: 130,
                                                        height: 195,
                                                      ),
                                                    )
                                                  : Container(
                                                      decoration: BoxDecoration(
                                                        color: Colors.white
                                                            .withValues(
                                                              alpha: 0.08,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              16,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.white
                                                              .withValues(
                                                                alpha: 0.1,
                                                              ),
                                                        ),
                                                      ),
                                                      child: Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .center,
                                                        children: [
                                                          Icon(
                                                            Icons
                                                                .add_photo_alternate_outlined,
                                                            size: 36,
                                                            color: YanciTheme
                                                                .textSecondary
                                                                .withValues(
                                                                  alpha: 0.3,
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            height: 6,
                                                          ),
                                                          Text(
                                                            L.get(
                                                              'char_upload_hint',
                                                            ),
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              color: YanciTheme
                                                                  .textSecondary
                                                                  .withValues(
                                                                    alpha: 0.3,
                                                                  ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),

                                        // ── 右側：姓名 / 性別 / 關係 ──
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 24,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 16,
                                                    vertical: 20,
                                                  ),
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment
                                                        .spaceEvenly,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  _buildCompactField(
                                                    L.get('char_name_label'),
                                                    _nameController,
                                                    L.get('char_name'),
                                                  ),
                                                  _buildCompactField(
                                                    L.get('char_gender_label'),
                                                    _genderController,
                                                    L.get('char_gender_hint'),
                                                  ),
                                                  _buildCompactField(
                                                    L.get(
                                                      'char_relation_label',
                                                    ),
                                                    _relationController,
                                                    L.get('char_relation_hint'),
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
                                const SizedBox(height: YanciTheme.spacingMd),

                                // ═══ Token 計數（緩存門檻提示）═══
                                _tokenBadge(),

                                // ═══ 角色設定（透明氣泡圓角框）═══
                                Stack(
                                  children: [
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxHeight: 260,
                                      ),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: 0.06,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          border: Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.1,
                                            ),
                                            width: 0.5,
                                          ),
                                        ),
                                        child: TextField(
                                          key: const ValueKey(
                                            'character-description-collapsed',
                                          ),
                                          controller: _descController,
                                          maxLines: null,
                                          minLines: 6,
                                          style: YanciTheme.bodyText.copyWith(
                                            fontSize: 13,
                                          ),
                                          decoration: InputDecoration(
                                            hintText: L.get('char_desc_hint'),
                                            hintStyle: YanciTheme.bodySmall
                                                .copyWith(
                                                  color: YanciTheme
                                                      .textSecondary
                                                      .withValues(alpha: 0.3),
                                                ),
                                            border: InputBorder.none,
                                            contentPadding:
                                                const EdgeInsets.all(14),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 6,
                                      right: 6,
                                      child: GestureDetector(
                                        onTap: () => _showExpandedEditor(),
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: YanciTheme.accent.withValues(
                                              alpha: 0.1,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.open_in_full_rounded,
                                            size: 14,
                                            color: YanciTheme.accent.withValues(
                                              alpha: 0.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: YanciTheme.spacingMd),

                                // 擴展欄位
                                GestureDetector(
                                  onTap: () => setState(
                                    () => _showExtras = !_showExtras,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        _showExtras
                                            ? Icons.check_box
                                            : Icons.check_box_outline_blank,
                                        size: 18,
                                        color: YanciTheme.accent,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        L.get('char_more_attr'),
                                        style: YanciTheme.bodySmall.copyWith(
                                          color: YanciTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_showExtras) ...[
                                  const SizedBox(height: YanciTheme.spacingMd),
                                  _buildField(
                                    L.get('char_race'),
                                    _raceController,
                                    L.get('char_race_hint'),
                                  ),
                                  const SizedBox(height: YanciTheme.spacingSm),
                                  _buildField(
                                    L.get('char_skill_label'),
                                    _skillController,
                                    L.get('char_skill_hint'),
                                  ),
                                  const SizedBox(height: YanciTheme.spacingSm),
                                  _buildField(
                                    L.get('char_age'),
                                    _ageController,
                                    '',
                                  ),
                                  const SizedBox(height: YanciTheme.spacingSm),
                                  _buildField(
                                    L.get('char_height_label'),
                                    _heightController,
                                    '',
                                  ),
                                ],
                                const SizedBox(height: YanciTheme.spacingMd),

                                // ═══ 畫畫設定：次要入口，錨點在底部面板編輯 ═══
                                _buildDrawAnchorEntry(),

                                if (widget.characterId != null &&
                                    EmotionPanel.kVisible) ...[
                                  const SizedBox(height: YanciTheme.spacingLg),
                                  EmotionPanel(
                                    key: ValueKey(
                                      'emotion-inside-character-card-${widget.characterId}',
                                    ),
                                    characterId: widget.characterId!,
                                    initiallyCollapsed: true,
                                  ),
                                ],

                                const SizedBox(height: YanciTheme.spacingLg),
                                _buildSaveButton(),

                                const SizedBox(height: YanciTheme.spacingXl),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSaveButton() {
    return SizedBox(
      width: double.infinity,
      child: TextButton(
        onPressed: _isSaving ? null : () => _save(),
        style: TextButton.styleFrom(
          backgroundColor: YanciTheme.accent.withValues(alpha: 0.15),
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
          ),
        ),
        child: _isSaving
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: YanciTheme.accent,
                ),
              )
            : Text(
                _nameController.text.isNotEmpty
                    ? L.fmt('char_ready_named', [_nameController.text])
                    : L.get('char_ready'),
                style: YanciTheme.bodyText.copyWith(color: YanciTheme.accent),
              ),
      ),
    );
  }

  Future<void> _requestExit() async {
    if (!_dirty) {
      _allowAndPop();
      return;
    }
    final action = await showHoltDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
        ),
        title: Text(
          L.pick(en: 'Unsaved changes', zhTW: '尚未儲存修改', zhCN: '尚未保存修改'),
        ),
        content: Text(
          L.pick(
            en: 'Save this character card before leaving?',
            zhTW: '離開前要儲存這張人設卡嗎？',
            zhCN: '离开前要保存这张人设卡吗？',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'cancel'),
            child: Text(L.get('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'discard'),
            child: Text(
              L.pick(en: 'Discard', zhTW: '捨棄修改', zhCN: '放弃修改'),
              style: TextStyle(color: Colors.red.withValues(alpha: 0.78)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'save'),
            child: Text(
              L.pick(en: 'Save and leave', zhTW: '儲存並離開', zhCN: '保存并离开'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || action == null || action == 'cancel') return;
    if (action == 'save') {
      await _save(closeAfterSave: true);
    } else {
      await AppFileSafety.deleteOwnedFiles(_stagedAvatarPaths);
      _stagedAvatarPaths.clear();
      _allowAndPop();
    }
  }

  void _allowAndPop([Object? result]) {
    if (!mounted) return;
    setState(() {
      _allowPop = true;
      _dirty = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  Widget _buildField(
    String label,
    TextEditingController controller,
    String hint,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 50,
          child: Text(
            label,
            style: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildGlassCard(
            child: TextField(
              controller: controller,
              style: YanciTheme.bodyText.copyWith(fontSize: 14),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.4),
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 右側緊湊型欄位（label + 下劃線輸入）
  Widget _buildCompactField(
    String label,
    TextEditingController controller,
    String hint,
  ) {
    return Row(
      children: [
        Text(
          '$label${L.get('char_colon')}',
          style: TextStyle(
            fontSize: 13,
            color: YanciTheme.textSecondary.withValues(alpha: 0.7),
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        Expanded(
          child: TextField(
            controller: controller,
            style: YanciTheme.bodyText.copyWith(fontSize: 13),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                fontSize: 12,
                color: YanciTheme.textSecondary.withValues(alpha: 0.3),
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.15),
                ),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(
                  color: YanciTheme.accent.withValues(alpha: 0.3),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 全螢幕編輯器
  void _showExpandedEditor() {
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
        return AnimatedPadding(
          duration: MediaQuery.disableAnimationsOf(ctx)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.only(bottom: bottomInset),
          child: DraggableScrollableSheet(
            initialChildSize: 0.9,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            builder: (ctx, scrollCtrl) => Container(
              decoration: BoxDecoration(
                color: YanciTheme.overlaySurface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(YanciTheme.radiusLg),
                ),
              ),
              child: Column(
                children: [
                  const SizedBox(height: YanciTheme.spacingMd),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: YanciTheme.textSecondary.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(YanciTheme.spacingMd),
                    child: Row(
                      children: [
                        Text(
                          L.get('char_settings'),
                          style: YanciTheme.headingMedium,
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () => Navigator.pop(ctx),
                          child: Icon(
                            Icons.close_fullscreen_rounded,
                            size: 20,
                            color: YanciTheme.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: YanciTheme.spacingMd,
                      ),
                      child: TextField(
                        controller: _descController,
                        maxLines: null,
                        expands: true,
                        scrollPadding: EdgeInsets.only(
                          bottom: bottomInset + YanciTheme.spacingXl,
                        ),
                        textAlignVertical: TextAlignVertical.top,
                        style: YanciTheme.bodyText.copyWith(fontSize: 14),
                        decoration: InputDecoration(
                          hintText: L.get('char_desc_hint_short'),
                          hintStyle: YanciTheme.bodySmall.copyWith(
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.4,
                            ),
                          ),
                          border: InputBorder.none,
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
    );
  }

  Widget _buildGlassCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YanciTheme.spacingMd,
        vertical: YanciTheme.spacingXs,
      ),
      decoration: BoxDecoration(
        color: YanciTheme.glassInputBg,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
        border: Border.all(color: YanciTheme.glassBorder, width: 0.5),
      ),
      child: child,
    );
  }

  Future<void> _pickAvatar() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 90,
    );
    if (picked == null) return;

    final appDir = await getAppDocumentsDirectory();
    final avatarDir = Directory('${appDir.path}/avatars');
    if (!avatarDir.existsSync()) avatarDir.createSync(recursive: true);

    final fileName = 'avatar_${DateTime.now().millisecondsSinceEpoch}.png';
    final outputPath = '${avatarDir.path}/$fileName';

    if (!mounted) return;
    final croppedPath = await AvatarCropperScreen.show(
      context,
      imageFile: File(picked.path),
      outputPath: outputPath,
    );

    if (croppedPath != null) {
      if (!mounted) return;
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
  }

  int get _configuredDrawAnchorCount => [
    _drawAnchorUserCtrl,
    _drawAnchorCharCtrl,
    _drawStyleCtrl,
  ].where((controller) => controller.text.trim().isNotEmpty).length;

  String get _drawAnchorStatus {
    final count = _configuredDrawAnchorCount;
    if (count == 0) {
      return L.pick(en: 'Not set', zhTW: '未設定', zhCN: '未设置');
    }
    return L.pick(en: '$count set', zhTW: '已設定 $count 項', zhCN: '已设置 $count 项');
  }

  /// 畫畫角色錨點的輕量入口；三個欄位在底部面板內編輯。
  Widget _buildDrawAnchorEntry() {
    final title = L.pick(en: 'Drawing settings', zhTW: '畫畫設定', zhCN: '画画设置');
    final status = _drawAnchorStatus;
    return Semantics(
      button: true,
      label: title,
      value: status,
      child: InkWell(
        key: const ValueKey('draw-anchor-entry'),
        onTap: _showDrawAnchorEditor,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.brush_outlined,
                  size: 18,
                  color: YanciTheme.accent.withValues(alpha: 0.72),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 13,
                      color: YanciTheme.textSecondary,
                    ),
                  ),
                ),
                Text(
                  status,
                  key: const ValueKey('draw-anchor-status'),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11,
                    color: YanciTheme.textSecondary.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: YanciTheme.textSecondary.withValues(alpha: 0.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showDrawAnchorEditor() async {
    await showAdaptiveSheet<void>(
      context: context,
      builder: (sheetContext) => ManagedTextControllers(
        initialValues: <String>[
          _drawAnchorUserCtrl.text,
          _drawAnchorCharCtrl.text,
          _drawStyleCtrl.text,
        ],
        builder: (sheetContext, controllers) {
          final media = MediaQuery.of(sheetContext);
          return AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: media.size.height * 0.82),
              child: AdaptiveSheetFrame(
                colors: AdaptiveSheetColors(null),
                preset: null,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.3,
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.brush_outlined,
                            size: 19,
                            color: YanciTheme.accent.withValues(alpha: 0.75),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              L.pick(
                                en: 'Drawing settings',
                                zhTW: '畫畫設定',
                                zhCN: '画画设置',
                              ),
                              style: YanciTheme.headingMedium,
                            ),
                          ),
                          IconButton(
                            tooltip: L.pick(
                              en: 'Close',
                              zhTW: '關閉',
                              zhCN: '关闭',
                            ),
                            onPressed: () => Navigator.pop(sheetContext),
                            icon: Icon(
                              Icons.close_rounded,
                              color: YanciTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        L.pick(
                          en: 'Automatically included only when drawing.',
                          zhTW: '只在畫圖時自動注入，不影響普通對話。',
                          zhCN: '只在画图时自动注入，不影响普通对话。',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 11,
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.58,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      _buildAnchorField(
                        label: L.pick(
                          en: 'User appearance',
                          zhTW: '使用者外觀',
                          zhCN: '使用者外观',
                        ),
                        controller: controllers[0],
                        hint: L.pick(
                          en: 'e.g. short black hair, Asian male, 165cm, casual outfit',
                          zhTW: '例如：黑色短髮、亞洲男性、165cm、休閒穿搭',
                          zhCN: '例如：黑色短发、亚洲男性、165cm、休闲穿搭',
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildAnchorField(
                        label: L.pick(
                          en: 'Character appearance',
                          zhTW: '角色外觀',
                          zhCN: '角色外观',
                        ),
                        controller: controllers[1],
                        hint: L.pick(
                          en: 'e.g. tall woman, dark hair bun, white hoodie, 172cm',
                          zhTW: '例如：高挑女性、黑髮髮髻、白色連帽衫、172cm',
                          zhCN: '例如：高挑女性、黑发发髻、白色连帽衫、172cm',
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildAnchorField(
                        label: L.pick(en: 'Art style', zhTW: '畫風', zhCN: '画风'),
                        controller: controllers[2],
                        hint: L.pick(
                          en: 'e.g. soft anime, watercolor illustration',
                          zhTW: '例如：柔和日系動畫、水彩插畫',
                          zhCN: '例如：柔和日系动画、水彩插画',
                        ),
                      ),
                      const SizedBox(height: 18),
                      Center(
                        child: SheetPill(
                          key: const ValueKey('draw-anchor-apply'),
                          color: YanciTheme.accent,
                          strong: true,
                          onTap: () {
                            _drawAnchorUserCtrl.text = controllers[0].text;
                            _drawAnchorCharCtrl.text = controllers[1].text;
                            _drawStyleCtrl.text = controllers[2].text;
                            _markDirty();
                            Navigator.pop(sheetContext);
                            showThemedPillNotice(
                              context,
                              L.pick(
                                en: 'Applied. Save the character card to keep these changes.',
                                zhTW: '已套用，請保存角色卡以保留變更。',
                                zhCN: '已应用，请保存角色卡以保留更改。',
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 13,
                            ),
                            child: Text(
                              L.pick(
                                en: 'Apply to card',
                                zhTW: '套用到人設卡',
                                zhCN: '应用到人设卡',
                              ),
                              style: YanciTheme.bodyText.copyWith(
                                fontSize: 14,
                                color: YanciTheme.accent,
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
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _buildAnchorField({
    required String label,
    required TextEditingController controller,
    required String hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: YanciTheme.accent,
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: 2,
          minLines: 1,
          style: TextStyle(
            fontSize: 13,
            color: YanciTheme.textPrimary,
            fontFamily: YanciTheme.fontFamily,
          ),
          decoration: YanciTheme.themedInputDecoration(
            hintText: hint,
            radius: 22,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 13,
            ),
          ),
        ),
      ],
    );
  }

  Future<bool> _save({bool closeAfterSave = true}) async {
    if (_isSaving) return false;
    final name = _nameController.text.trim();
    if (name.isEmpty && !_autoProfileEditDaily && !_autoProfileEditRp) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
          content: Text(L.get('char_name_required')),
        ),
      );
      return false;
    }
    setState(() => _isSaving = true);

    final id = widget.characterId ?? const Uuid().v4();

    // Sync active mode controllers back to their draft map before persisting.
    final activeValues = _readModeFieldsFromControllers();
    if (_editingMode == ContextMode.daily) {
      _dailyProfileDraft = activeValues;
    } else if (_rpProfileCustomized) {
      _rpProfileDraft = activeValues;
    }

    // Only fields owned by this form belong in an edit. In particular, do not
    // rebuild the whole row: characters also contain runtime-managed fields
    // (self_notes, bio_clock, spider-web settings, and future migrations).
    final editableData = <String, dynamic>{
      'name': name,
      'gender': (_dailyProfileDraft['gender'] ?? '').trim(),
      'relationship': (_dailyProfileDraft['relationship'] ?? '').trim(),
      'description': (_dailyProfileDraft['description'] ?? '').trim(),
      'race': (_dailyProfileDraft['race'] ?? '').trim(),
      'skill': (_dailyProfileDraft['skill'] ?? '').trim(),
      'age': (_dailyProfileDraft['age'] ?? '').trim(),
      'height': (_dailyProfileDraft['height'] ?? '').trim(),
      'auto_profile_edit_daily': _autoProfileEditDaily ? 1 : 0,
      'auto_profile_edit_rp': _autoProfileEditRp ? 1 : 0,
      'rp_profile_customized': _rpProfileCustomized ? 1 : 0,
      'rp_gender': (_rpProfileDraft['gender'] ?? '').trim(),
      'rp_relationship': (_rpProfileDraft['relationship'] ?? '').trim(),
      'rp_description': (_rpProfileDraft['description'] ?? '').trim(),
      'rp_race': (_rpProfileDraft['race'] ?? '').trim(),
      'rp_skill': (_rpProfileDraft['skill'] ?? '').trim(),
      'rp_age': (_rpProfileDraft['age'] ?? '').trim(),
      'rp_height': (_rpProfileDraft['height'] ?? '').trim(),
      'avatar_path': _avatarPath ?? '',
      'draw_anchor_user': _drawAnchorUserCtrl.text.trim(),
      'draw_anchor_char': _drawAnchorCharCtrl.text.trim(),
      'draw_style': _drawStyleCtrl.text.trim(),
    };
    try {
      if (_isEditing) {
        await DatabaseHelper.updateCharacter(id, editableData);
      } else {
        final now = DateTime.now().toIso8601String();
        await DatabaseHelper.insertCharacter({
          'id': id,
          ...editableData,
          // 新角色預設啟用蛛網；它只在日常模式生效，記憶保底與閃回都靠它。
          'is_spider_web_enabled': 1,
          'created_at': now,
          'updated_at': now,
        });
      }
      final activeCharacterId = await UserSettings.getActiveCharacterId();
      if (!_isEditing || activeCharacterId == id) {
        await UserSettings.saveCharacterName(name);
        await UserSettings.saveActiveCharacterId(id);
      }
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

      if (mounted) {
        setState(() {
          _dirty = false;
          _allowPop = closeAfterSave;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L.pick(en: 'Saved ✓', zhTW: '已保存 ✓')),
            duration: const Duration(milliseconds: 800),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.only(bottom: 80, left: 16, right: 16),
          ),
        );
        if (closeAfterSave) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop(id);
          });
        }
      }
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: Colors.red.withValues(alpha: 0.7),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ═══════════════════════════════════
  // 分享（分享碼）＋ 刪除 —— 從角色列表卡片移入
  // ═══════════════════════════════════

  Future<void> _shareCard() async {
    final id = widget.characterId;
    if (id == null) return;
    if (_dirty && !await _save(closeAfterSave: false)) return;
    final c = await DatabaseHelper.getCharacter(id);
    if (c == null || !mounted) return;
    File? exportedFile;
    try {
      final file = exportedFile = await CharacterCardPngService.export(c);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path, mimeType: 'image/png')],
          title: L.pick(
            en: 'Share character card',
            zhTW: '分享人設卡',
            zhCN: '分享人设卡',
          ),
          sharePositionOrigin: Rect.fromLTWH(
            MediaQuery.sizeOf(context).width / 2,
            MediaQuery.sizeOf(context).height / 2,
            1,
            1,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not create the PNG character card',
              zhTW: '無法建立 PNG 人設卡',
              zhCN: '无法建立 PNG 人设卡',
            ),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      debugPrint('Character card PNG export failed: $error');
    } finally {
      try {
        if (exportedFile != null && await exportedFile.exists()) {
          await exportedFile.delete();
        }
      } catch (_) {
        // The platform may keep the share file open briefly; temp cleanup is
        // best effort and the cache screen remains able to clear it later.
      }
    }
  }

  Future<void> _confirmDeleteCard() async {
    final id = widget.characterId;
    if (id == null) return;
    final c = await DatabaseHelper.getCharacter(id);
    final name = (c?['name'] as String?) ?? '';
    if (!mounted) return;

    final result = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: const <String>[''],
        builder: (ctx, controllers) => StatefulBuilder(
          builder: (ctx, setState) {
            final ctrl = controllers.single;
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(L.fmt('char_delete_confirm', [name])),
                  const SizedBox(height: 16),
                  TextField(
                    controller: ctrl,
                    onChanged: (v) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: L.pick(
                        en: 'Type "$name" to confirm',
                        zhTW: '請輸入 $name 以確認',
                      ),
                      hintStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(
                    L.get('cancel'),
                    style: TextStyle(color: YanciTheme.textSecondary),
                  ),
                ),
                TextButton(
                  onPressed: ctrl.text.trim() == name.trim()
                      ? () => Navigator.pop(ctx, true)
                      : null,
                  child: Text(
                    L.get('delete'),
                    style: TextStyle(
                      color: ctrl.text.trim() == name.trim()
                          ? Colors.red.withValues(alpha: 0.7)
                          : Colors.grey,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (result == true) {
      await DatabaseHelper.deleteCharacter(id);
      await SpiderWebStateService.clearCharacterState(id);
      // 刪的是活躍角色時回退 default（沿用列表頁的原邏輯）
      final activeId = await UserSettings.getActiveCharacterId();
      if (id == activeId) {
        await UserSettings.saveActiveCharacterId('default');
      }
      if (!mounted) return;
      Navigator.pop(context); // 返回列表，列表 await 後自動 _load()
    }
  }
}
