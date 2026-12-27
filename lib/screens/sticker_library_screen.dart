import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../widgets/gradient_background.dart';
import '../widgets/holt_switch.dart';
import '../widgets/sticker_preview_quality.dart';
import '../widgets/managed_text_controllers.dart';
import '../services/sticker_service.dart';
import '../services/app_error_log_service.dart';
import '../services/settings/user_settings.dart';
import '../memory/database.dart';
import '../utils/latest_request_gate.dart';
import '../widgets/themed_notice.dart';
import '../theme/holt_page_transitions.dart';

@visibleForTesting
String stickerLibraryTitle({
  required String characterId,
  String? characterName,
}) {
  if (StickerService.isUserBucket(characterId)) return L.get('me_sticker');
  final ownerName = characterName?.trim().isNotEmpty == true
      ? characterName!.trim()
      : L.pick(en: 'Character', zhTW: '角色', zhCN: '角色');
  return L.pick(
    en: "$ownerName's Stickers",
    zhTW: '$ownerName的表情庫',
    zhCN: '$ownerName的表情库',
  );
}

/// 表情包庫管理頁 — 上傳 + 三種描述方式 + Vision API
class StickerLibraryScreen extends StatefulWidget {
  final String characterId;

  const StickerLibraryScreen({super.key, this.characterId = 'default'});

  @override
  State<StickerLibraryScreen> createState() => _StickerLibraryScreenState();
}

class _StickerLibraryScreenState extends State<StickerLibraryScreen> {
  List<StickerInfo> _stickers = [];
  bool _isLoading = true;
  bool _modelCollectEnabled = false;
  bool? _modelCollectOverride;
  int _modelCollectLimit = StickerService.defaultModelCollectLimit;
  String _libraryTitle = L.get('me_sticker');
  final _picker = ImagePicker();
  final LatestRequestGate _loadGate = LatestRequestGate();

  bool get _supportsModelCollect =>
      !StickerService.isUserBucket(widget.characterId) &&
      widget.characterId.trim() != StickerService.legacyDefaultBucket;

  @override
  void initState() {
    super.initState();
    _loadStickers();
  }

  Future<void> _loadStickers() async {
    final generation = _loadGate.begin();
    final characterId = widget.characterId;
    final isUserLibrary = StickerService.isUserBucket(characterId);
    final results = await Future.wait<Object?>([
      isUserLibrary
          ? characterId == StickerService.userBucket
                ? StickerService.getUserStickers()
                : StickerService.getStickers(characterId: characterId)
          : StickerService.getStickers(characterId: characterId),
      if (isUserLibrary)
        Future<Map<String, dynamic>?>.value(null)
      else
        DatabaseHelper.getCharacter(characterId),
      _supportsModelCollect
          ? StickerService.isModelCollectEnabled(characterId)
          : Future<bool>.value(false),
      _supportsModelCollect
          ? StickerService.getModelCollectLimit(characterId)
          : Future<int>.value(StickerService.defaultModelCollectLimit),
      _supportsModelCollect
          ? StickerService.getCharacterModelCollectOverride(characterId)
          : Future<bool?>.value(null),
    ]);
    final stickers = results[0] as List<StickerInfo>;
    final character = results[1] as Map<String, dynamic>?;
    final collectEnabled = results[2] as bool;
    final collectLimit = results[3] as int;
    final collectOverride = results[4] as bool?;
    final characterName = character?['name']?.toString().trim();
    final title = stickerLibraryTitle(
      characterId: characterId,
      characterName: characterName,
    );
    if (!mounted ||
        characterId != widget.characterId ||
        !_loadGate.isCurrent(generation)) {
      return;
    }
    setState(() {
      _stickers = stickers;
      _libraryTitle = title;
      _modelCollectEnabled = collectEnabled;
      _modelCollectOverride = collectOverride;
      _modelCollectLimit = collectLimit;
      _isLoading = false;
    });
  }

  @override
  void didUpdateWidget(covariant StickerLibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) {
      setState(() => _isLoading = true);
      _loadStickers();
    }
  }

  @override
  void dispose() {
    _loadGate.invalidate();
    super.dispose();
  }

  // ═══════════════════════════════════
  // 從相冊上傳
  // ═══════════════════════════════════

  Future<void> _pickAndAdd() async {
    final files = await _picker.pickMultiImage();
    if (files.isEmpty) return;

    for (final file in files) {
      final id = await StickerService.addSticker(
        filePath: file.path,
        characterId: widget.characterId,
      );
      // 上傳後立即打開描述對話框
      if (files.length == 1) {
        if (!mounted) return;
        _showDescribeDialog(id, file.path);
      }
    }

    if (files.length > 1) {
      // 多張上傳，先加入再統一描述
      if (!mounted) return;
      showThemedPillNotice(context, L.fmt('sticker_added_n', [files.length]));
    }
    _loadStickers();
  }

  /// 從檔案匯入 GIF／圖片原檔（避免 iOS 相簿重存把 GIF 壓成靜態圖）。
  Future<void> _pickGifOrFileAndAdd() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['gif', 'png', 'jpg', 'jpeg', 'webp'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;
    final paths = result.files
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (paths.isEmpty) return;
    for (final path in paths) {
      final id = await StickerService.addSticker(
        filePath: path,
        characterId: widget.characterId,
      );
      if (paths.length == 1 && mounted) {
        _showDescribeDialog(id, path);
      }
    }
    if (paths.length > 1 && mounted) {
      showThemedPillNotice(context, L.fmt('sticker_added_n', [paths.length]));
    }
    _loadStickers();
  }

  Future<void> _toggleModelCollect(bool enabled) async {
    await StickerService.setCharacterModelCollectOverride(
      widget.characterId,
      enabled,
    );
    if (!mounted) return;
    setState(() {
      _modelCollectEnabled = enabled;
      _modelCollectOverride = enabled;
    });
  }

  Future<void> _resetModelCollectToGlobal() async {
    await StickerService.setCharacterModelCollectOverride(
      widget.characterId,
      null,
    );
    final effective = await StickerService.isModelCollectEnabled(
      widget.characterId,
    );
    if (!mounted) return;
    setState(() {
      _modelCollectOverride = null;
      _modelCollectEnabled = effective;
    });
  }

  Future<void> _pickModelCollectLimit() async {
    final controller = TextEditingController(text: '$_modelCollectLimit');
    final chosen = await showModalBottomSheet<int>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: YanciTheme.surfacePanel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          24 + MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L.pick(
                  en: 'AI-collected sticker limit',
                  zhTW: '角色自收表情包上限',
                  zhCN: '角色自收表情包上限',
                ),
                style: YanciTheme.headingMedium,
              ),
              const SizedBox(height: 6),
              Text(
                L.pick(
                  en: 'Only applies to stickers saved by the model; your manually added stickers are always protected.',
                  zhTW: '只限制角色自己收藏的張數；你手動加的表情包永遠受保護不被刪改。',
                  zhCN: '只限制角色自己收藏的张数；你手动加的表情包永远受保护不被删改。',
                ),
                style: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in StickerService.modelCollectLimitPresets)
                    ChoiceChip(
                      label: Text('$preset'),
                      selected: _modelCollectLimit == preset,
                      onSelected: (_) => Navigator.pop(ctx, preset),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
                      decoration: YanciTheme.themedInputDecoration(
                        labelText: L.pick(
                          en: 'Custom (1–200)',
                          zhTW: '自訂數量（1～200）',
                          zhCN: '自定义数量（1～200）',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: () {
                      final n = int.tryParse(controller.text.trim());
                      if (n != null && n >= 1) {
                        Navigator.pop(ctx, n.clamp(1, 200));
                      }
                    },
                    child: Text(L.get('save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (chosen == null || !mounted) return;
    await StickerService.setModelCollectLimit(widget.characterId, chosen);
    if (!mounted) return;
    setState(() => _modelCollectLimit = chosen);
  }

  Future<void> _repairMissingImage(StickerInfo sticker) async {
    final file = await _picker.pickImage(source: ImageSource.gallery);
    if (file == null) return;
    final repaired = await StickerService.repairStickerImage(
      stickerId: sticker.id,
      sourcePath: file.path,
      sourceName: file.name,
    );
    if (!mounted) return;
    if (repaired) await _loadStickers();
  }

  // ═══════════════════════════════════
  // 三種描述方式對話框
  // ═══════════════════════════════════

  void _showDescribeDialog(int stickerId, String filePath) async {
    int selectedTab = 0; // 0=標籤 1=Vision 2=手動
    final selectedTags = <String>{};
    bool isVisionLoading = false;
    int visionCharacterLimit = 20;
    String? visionError;

    // 加載人設卡列表（Vision 用）
    List<Map<String, dynamic>> visionCharacters = [];
    String? visionSelectedCharId;

    // 找現有描述
    final existing = _stickers.where((s) => s.id == stickerId).toList();
    if (existing.isNotEmpty) {
      final s = existing.first;
      if (s.tags != null) {
        selectedTags.addAll(s.tags!.split(',').map((t) => t.trim()));
      }
    }

    // 預先載入人設卡
    visionCharacters = await DatabaseHelper.getCharacters();
    if (visionCharacters.isNotEmpty) {
      visionSelectedCharId = visionCharacters.first['id'] as String;
    }

    if (!mounted) return;
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[
          existing.isEmpty ? '' : existing.first.line ?? '',
          existing.isEmpty ? '' : existing.first.scene ?? '',
          existing.isEmpty ? '' : existing.first.mood ?? '',
        ],
        builder: (ctx, controllers) {
          final lineCtrl = controllers[0];
          final sceneCtrl = controllers[1];
          final moodCtrl = controllers[2];
          return AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: StatefulBuilder(
              builder: (ctx, setSheetState) => DraggableScrollableSheet(
                initialChildSize: 0.85,
                maxChildSize: 0.95,
                minChildSize: 0.5,
                builder: (ctx, scrollCtrl) => Container(
                  decoration: BoxDecoration(
                    color: YanciTheme.surfacePanel,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(YanciTheme.radiusLg),
                    ),
                  ),
                  child: ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.all(YanciTheme.spacingMd),
                    children: [
                      // 拖動條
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
                      const SizedBox(height: YanciTheme.spacingMd),

                      // 預覽圖
                      Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            YanciTheme.radiusMd,
                          ),
                          child: File(filePath).existsSync()
                              ? Image.file(
                                  File(filePath),
                                  width: 120,
                                  height: 120,
                                  cacheWidth:
                                      StickerPreviewQuality.cacheDimension(
                                        ctx,
                                        logicalSize: 120,
                                        previousMinimum: 160,
                                      ),
                                  cacheHeight:
                                      StickerPreviewQuality.cacheDimension(
                                        ctx,
                                        logicalSize: 120,
                                        previousMinimum: 160,
                                      ),
                                  fit: BoxFit.cover,
                                  filterQuality: FilterQuality.medium,
                                )
                              : Container(
                                  width: 120,
                                  height: 120,
                                  color: Colors.grey.withValues(alpha: 0.2),
                                  child: const Icon(Icons.broken_image),
                                ),
                        ),
                      ),
                      const SizedBox(height: YanciTheme.spacingMd),

                      // ═══ Tab 切換 ═══
                      Row(
                        children: [
                          _tabButton(
                            L.get('sticker_tab_label'),
                            0,
                            selectedTab,
                            (v) => setSheetState(() => selectedTab = v),
                          ),
                          const SizedBox(width: 8),
                          _tabButton(
                            'Vision AI',
                            1,
                            selectedTab,
                            (v) => setSheetState(() => selectedTab = v),
                          ),
                          const SizedBox(width: 8),
                          _tabButton(
                            L.get('sticker_tab_manual'),
                            2,
                            selectedTab,
                            (v) => setSheetState(() => selectedTab = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: YanciTheme.spacingMd),

                      // ═══ Tab 0：選標籤 ═══
                      if (selectedTab == 0) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: StickerService.presetLabels.map((label) {
                            final isSelected = selectedTags.contains(label);
                            return GestureDetector(
                              onTap: () {
                                setSheetState(() {
                                  isSelected
                                      ? selectedTags.remove(label)
                                      : selectedTags.add(label);
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? YanciTheme.accent.withValues(alpha: 0.2)
                                      : Colors.grey.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: isSelected
                                        ? YanciTheme.accent.withValues(
                                            alpha: 0.5,
                                          )
                                        : Colors.transparent,
                                  ),
                                ),
                                child: Text(
                                  StickerService.tagDisplay(label),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isSelected
                                        ? YanciTheme.accent
                                        : YanciTheme.textPrimary,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],

                      // ═══ Tab 1：Vision API ═══
                      if (selectedTab == 1) ...[
                        // 人設卡選擇
                        if (visionCharacters.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: YanciTheme.accent.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(
                                YanciTheme.radiusSm,
                              ),
                            ),
                            child: DropdownButton<String>(
                              value: visionSelectedCharId,
                              isExpanded: true,
                              underline: const SizedBox(),
                              hint: Text(
                                L.get('sticker_select_char'),
                                style: YanciTheme.bodySmall,
                              ),
                              dropdownColor: YanciTheme.surfacePanel,
                              style: YanciTheme.bodyText.copyWith(fontSize: 13),
                              items: visionCharacters.map((c) {
                                return DropdownMenuItem<String>(
                                  value: c['id'] as String,
                                  child: Text(c['name'] as String? ?? '?'),
                                );
                              }).toList(),
                              onChanged: (v) =>
                                  setSheetState(() => visionSelectedCharId = v),
                            ),
                          ),
                          const SizedBox(height: YanciTheme.spacingSm),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(
                                YanciTheme.radiusSm,
                              ),
                            ),
                            child: Text(
                              L.get('sticker_create_char'),
                              style: YanciTheme.bodySmall.copyWith(
                                color: Colors.orange.withValues(alpha: 0.7),
                              ),
                            ),
                          ),
                          const SizedBox(height: YanciTheme.spacingSm),
                        ],

                        // Token 數量
                        Row(
                          children: [
                            Text(
                              L.get('sticker_output_characters'),
                              style: YanciTheme.bodySmall,
                            ),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: YanciTheme.accent
                                      .withValues(alpha: 0.6),
                                  thumbColor: YanciTheme.accent,
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                ),
                                child: Slider(
                                  value: visionCharacterLimit.toDouble(),
                                  min: 20,
                                  max: 100,
                                  divisions: 80,
                                  onChanged: (v) => setSheetState(
                                    () => visionCharacterLimit = v.round(),
                                  ),
                                ),
                              ),
                            ),
                            Text(
                              '$visionCharacterLimit',
                              style: YanciTheme.bodySmall.copyWith(
                                color: YanciTheme.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: YanciTheme.spacingSm),

                        // 執行按鈕
                        Center(
                          child: TextButton(
                            onPressed:
                                (isVisionLoading ||
                                    visionSelectedCharId == null)
                                ? null
                                : () async {
                                    setSheetState(() {
                                      isVisionLoading = true;
                                      visionError = null;
                                    });
                                    try {
                                      // 讀取所選人設卡
                                      final char =
                                          await DatabaseHelper.getCharacter(
                                            visionSelectedCharId!,
                                          );
                                      final charName =
                                          char?['name'] as String? ??
                                          L.get('sticker_char_fallback');
                                      final charPrompt =
                                          char?['description'] as String? ?? '';

                                      final result =
                                          await StickerService.describeWithVision(
                                            imagePath: filePath,
                                            characterName: charName,
                                            characterPrompt: charPrompt,
                                            maxCharacters: visionCharacterLimit,
                                          );
                                      setSheetState(() {
                                        lineCtrl.text = result['line'] ?? '';
                                        sceneCtrl.text = result['scene'] ?? '';
                                        moodCtrl.text = result['mood'] ?? '';
                                        isVisionLoading = false;
                                      });
                                    } catch (e) {
                                      await AppErrorLogService.record(
                                        error: e,
                                        trigger:
                                            'functional_sticker_model_request',
                                        source: 'functional_model',
                                        provider:
                                            await UserSettings.getStickerVisionProvider(),
                                        model:
                                            await UserSettings.getStickerVisionModel(),
                                      );
                                      setSheetState(() {
                                        visionError = e.toString();
                                        isVisionLoading = false;
                                      });
                                    }
                                  },
                            style: TextButton.styleFrom(
                              backgroundColor: YanciTheme.accent.withValues(
                                alpha: 0.15,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  YanciTheme.radiusLg,
                                ),
                              ),
                            ),
                            child: isVisionLoading
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    L.get('sticker_vision_btn'),
                                    style: TextStyle(color: YanciTheme.accent),
                                  ),
                          ),
                        ),
                        if (visionError != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            visionError!,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.red.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                        const SizedBox(height: YanciTheme.spacingMd),

                        // 結果欄位（Vision 填完可手動修改）
                        _inputField(
                          L.get('sticker_line'),
                          lineCtrl,
                          L.get('sticker_line_hint'),
                        ),
                        const SizedBox(height: 8),
                        _inputField(
                          L.get('sticker_scene'),
                          sceneCtrl,
                          L.get('sticker_scene_hint'),
                        ),
                        const SizedBox(height: 8),
                        _inputField(
                          L.get('sticker_mood'),
                          moodCtrl,
                          L.get('sticker_mood_hint'),
                        ),
                      ],

                      // ═══ Tab 2：手動輸入 ═══
                      if (selectedTab == 2) ...[
                        _inputField(
                          L.get('sticker_line'),
                          lineCtrl,
                          L.get('sticker_line_manual_hint'),
                        ),
                        const SizedBox(height: 8),
                        _inputField(
                          L.get('sticker_scene'),
                          sceneCtrl,
                          L.get('sticker_scene_manual_hint'),
                        ),
                        const SizedBox(height: 8),
                        _inputField(
                          L.get('sticker_mood'),
                          moodCtrl,
                          L.get('sticker_mood_manual_hint'),
                        ),
                      ],

                      const SizedBox(height: YanciTheme.spacingLg),

                      // ═══ 儲存按鈕 ═══
                      Center(
                        child: TextButton(
                          onPressed: () async {
                            final method = [
                              'label',
                              'vision',
                              'manual',
                            ][selectedTab];
                            final tags = selectedTab == 0
                                ? selectedTags.join(',')
                                : null;

                            await StickerService.updateSticker(
                              stickerId,
                              line: lineCtrl.text.trim().isEmpty
                                  ? null
                                  : lineCtrl.text.trim(),
                              scene: sceneCtrl.text.trim().isEmpty
                                  ? null
                                  : sceneCtrl.text.trim(),
                              mood: moodCtrl.text.trim().isEmpty
                                  ? null
                                  : moodCtrl.text.trim(),
                              tags: tags,
                              descriptionMethod: method,
                            );
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            if (mounted) _loadStickers();
                          },
                          style: TextButton.styleFrom(
                            backgroundColor: YanciTheme.accent.withValues(
                              alpha: 0.15,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 32,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                YanciTheme.radiusLg,
                              ),
                            ),
                          ),
                          child: Text(
                            L.get('save'),
                            style: TextStyle(color: YanciTheme.accent),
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
  }

  Widget _tabButton(
    String label,
    int index,
    int current,
    ValueChanged<int> onTap,
  ) {
    final isActive = index == current;
    return Expanded(
      child: GestureDetector(
        onTap: () => onTap(index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isActive
                ? YanciTheme.accent.withValues(alpha: 0.15)
                : Colors.grey.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
              color: isActive ? YanciTheme.accent : YanciTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _inputField(String label, TextEditingController ctrl, String hint) {
    return TextField(
      controller: ctrl,
      style: YanciTheme.bodyText.copyWith(fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: YanciTheme.bodySmall,
        hintText: hint,
        hintStyle: YanciTheme.bodySmall.copyWith(
          color: YanciTheme.textSecondary.withValues(alpha: 0.3),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }

  // ═══════════════════════════════════
  // 主介面
  // ═══════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              // 頂部欄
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
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        _libraryTitle,
                        textAlign: TextAlign.center,
                        style: YanciTheme.headingMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: L.pick(
                        en: 'Import GIF / file',
                        zhTW: '匯入 GIF／檔案',
                        zhCN: '导入 GIF／文件',
                      ),
                      icon: Icon(
                        Icons.gif_box_outlined,
                        size: 22,
                        color: YanciTheme.accent,
                      ),
                      onPressed: _pickGifOrFileAndAdd,
                    ),
                    IconButton(
                      tooltip: L.pick(
                        en: 'Add from photos',
                        zhTW: '從相冊加入',
                        zhCN: '从相册加入',
                      ),
                      icon: Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 22,
                        color: YanciTheme.accent,
                      ),
                      onPressed: _pickAndAdd,
                    ),
                  ],
                ),
              ),
              if (_supportsModelCollect) _buildModelCollectBar(),
              // 表情包網格
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _stickers.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.emoji_emotions_outlined,
                              size: 48,
                              color: YanciTheme.textSecondary.withValues(
                                alpha: 0.3,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              L.get('sticker_empty_hint'),
                              textAlign: TextAlign.center,
                              style: YanciTheme.bodySmall.copyWith(
                                color: YanciTheme.textSecondary.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(YanciTheme.spacingMd),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                            ),
                        itemCount: _stickers.length,
                        itemBuilder: (ctx, i) {
                          final s = _stickers[i];
                          return GestureDetector(
                            // 正常圖點擊編輯描述；裂圖點擊選圖補回。
                            onTap: () => File(s.filePath).existsSync()
                                ? _showDescribeDialog(s.id, s.filePath)
                                : _repairMissingImage(s),
                            // 長按刪除
                            onLongPress: () async {
                              final del = await showHoltDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      YanciTheme.radiusMd,
                                    ),
                                  ),
                                  content: Text(
                                    L.get('sticker_delete_confirm'),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(c, false),
                                      child: Text(L.get('cancel')),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(c, true),
                                      child: Text(
                                        L.get('delete'),
                                        style: TextStyle(
                                          color: Colors.red.withValues(
                                            alpha: 0.7,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                              if (del == true) {
                                await StickerService.deleteSticker(s.id);
                                _loadStickers();
                              }
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                YanciTheme.radiusSm,
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  File(s.filePath).existsSync()
                                      ? (s.filePath.toLowerCase().endsWith(
                                              '.gif',
                                            )
                                            ? Image.file(
                                                File(s.filePath),
                                                fit: BoxFit.cover,
                                                filterQuality:
                                                    FilterQuality.medium,
                                              )
                                            : LayoutBuilder(
                                                builder: (context, constraints) {
                                                  final cacheDimension =
                                                      StickerPreviewQuality.cacheDimension(
                                                        context,
                                                        logicalSize: constraints
                                                            .biggest
                                                            .shortestSide,
                                                        previousMinimum: 128,
                                                      );
                                                  return Image.file(
                                                    File(s.filePath),
                                                    cacheWidth: cacheDimension,
                                                    cacheHeight: cacheDimension,
                                                    fit: BoxFit.cover,
                                                    filterQuality:
                                                        FilterQuality.medium,
                                                  );
                                                },
                                              ))
                                      : Container(
                                          color: YanciTheme.glassInputBg,
                                          child: Icon(
                                            Icons.broken_image,
                                            color: YanciTheme.textSecondary,
                                          ),
                                        ),
                                  if (s.isModelCollected)
                                    Positioned(
                                      top: 4,
                                      left: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: YanciTheme.surfacePanel
                                              .withValues(alpha: 0.88),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: YanciTheme.accent.withValues(
                                              alpha: 0.4,
                                            ),
                                            width: 0.6,
                                          ),
                                        ),
                                        child: Text(
                                          '✨ AI',
                                          style: TextStyle(
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w600,
                                            color: YanciTheme.accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  // 描述方式指示
                                  Positioned(
                                    top: 3,
                                    right: 3,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _methodColor(
                                          s.descriptionMethod,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 台詞預覽
                                  if (s.line != null && s.line!.isNotEmpty)
                                    Positioned(
                                      bottom: 0,
                                      left: 0,
                                      right: 0,
                                      child: Container(
                                        padding: const EdgeInsets.all(3),
                                        color: Colors.black.withValues(
                                          alpha: 0.4,
                                        ),
                                        child: Text(
                                          s.line!,
                                          style: const TextStyle(
                                            fontSize: 9,
                                            color: Colors.white,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModelCollectBar() {
    final modelUsed = _stickers.where((s) => s.isModelCollected).length;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        YanciTheme.spacingMd,
        4,
        YanciTheme.spacingMd,
        6,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: YanciTheme.themedCardBackground(),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: YanciTheme.themedCardBorder(), width: 0.6),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L.pick(
                    en: 'Allow character to collect chat images',
                    zhTW: '允許角色自收表情包',
                    zhCN: '允许角色自收表情包',
                  ),
                  style: YanciTheme.bodyText.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                if (_modelCollectOverride == null)
                  Text(
                    L.pick(
                      en: 'Following global sidebar setting',
                      zhTW: '目前跟隨側邊欄全域開關',
                      zhCN: '目前跟随侧边栏全局开关',
                    ),
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 11,
                      color: YanciTheme.textSecondary,
                    ),
                  )
                else
                  GestureDetector(
                    onTap: _resetModelCollectToGlobal,
                    child: Text(
                      L.pick(
                        en: 'Custom override · tap to follow global',
                        zhTW: '已單獨覆寫 · 點此恢復跟隨全域',
                        zhCN: '已单独覆写 · 点此恢复跟随全局',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        fontSize: 11,
                        color: YanciTheme.accent,
                      ),
                    ),
                  ),
                const SizedBox(height: 2),
                GestureDetector(
                  onTap: _pickModelCollectLimit,
                  child: Text(
                    L.pick(
                      en: 'AI limit: $modelUsed/$_modelCollectLimit (tap to change) · manual protected',
                      zhTW:
                          '自收上限 $modelUsed/$_modelCollectLimit（點此調整）· 手動表情受保護',
                      zhCN:
                          '自收上限 $modelUsed/$_modelCollectLimit（点此调整）· 手动表情受保护',
                    ),
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 11.5,
                      color: YanciTheme.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          HoltSwitch(
            value: _modelCollectEnabled,
            onChanged: _toggleModelCollect,
          ),
        ],
      ),
    );
  }

  Color _methodColor(String method) {
    switch (method) {
      case 'vision':
        return YanciTheme.accent;
      case 'manual':
        return Colors.blue.withValues(alpha: 0.6);
      default:
        return Colors.green.withValues(alpha: 0.6);
    }
  }
}
