import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/locale_strings.dart';
import '../services/sticker_service.dart';
import '../theme/app_theme.dart';
import 'holt_switch.dart';
import 'managed_text_controllers.dart';
import 'sticker_preview_quality.dart';
import '../theme/holt_page_transitions.dart';

/// 對話框裡的 user 表情包選擇器，單聊與群聊共用。
///
/// 新增後馬上能寫描述，長按既有的也能改：沒有描述的表情不會寫進提示詞，
/// 角色收到時只看得到編號。
Future<StickerInfo?> showStickerPicker(
  BuildContext context, {
  required String? userPersonaId,
  String characterName = '',
  bool modelCollectEnabled = false,
  Future<void> Function()? onToggleModelCollect,
}) => showModalBottomSheet<StickerInfo>(
  sheetAnimationStyle: holtSheetMotion,
  context: context,
  backgroundColor: YanciTheme.surfacePanel,
  showDragHandle: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (_) => _StickerPickerSheet(
    userPersonaId: userPersonaId,
    characterName: characterName,
    modelCollectEnabled: modelCollectEnabled,
    onToggleModelCollect: onToggleModelCollect,
  ),
);

class _StickerPickerSheet extends StatefulWidget {
  const _StickerPickerSheet({
    required this.userPersonaId,
    required this.characterName,
    required this.modelCollectEnabled,
    required this.onToggleModelCollect,
  });

  final String? userPersonaId;
  final String characterName;
  final bool modelCollectEnabled;
  final Future<void> Function()? onToggleModelCollect;

  @override
  State<_StickerPickerSheet> createState() => _StickerPickerSheetState();
}

class _StickerPickerSheetState extends State<_StickerPickerSheet> {
  List<StickerInfo>? _stickers;
  late bool _modelCollectEnabled = widget.modelCollectEnabled;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final stickers = await StickerService.getUserStickers(
      userPersonaId: widget.userPersonaId,
    );
    if (mounted) setState(() => _stickers = stickers);
  }

  Future<void> _addFromAlbum() async {
    final files = await ImagePicker().pickMultiImage();
    await _addPaths(files.map((file) => file.path));
  }

  /// 走檔案而不是相簿：iOS 相簿重存會把 GIF 壓成靜態圖。
  Future<void> _addFromFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['gif', 'png', 'jpg', 'jpeg', 'webp'],
      allowMultiple: true,
    );
    await _addPaths(
      result?.files.map((file) => file.path).whereType<String>() ??
          const <String>[],
    );
  }

  Future<void> _addPaths(Iterable<String> paths) async {
    final bucket = StickerService.userBucketForPersona(widget.userPersonaId);
    final added = <int>{};
    for (final path in paths) {
      if (path.isEmpty) continue;
      added.add(
        await StickerService.addSticker(filePath: path, characterId: bucket),
      );
    }
    if (added.isEmpty) return;
    await _reload();
    final fresh = <StickerInfo>[
      for (final sticker in _stickers ?? const <StickerInfo>[])
        if (added.contains(sticker.id)) sticker,
    ];
    for (final sticker in fresh) {
      if (!mounted || !await _describe(sticker)) return;
    }
  }

  /// 回傳 false 代表描述頁被直接關掉，後面幾張不用再問。
  Future<bool> _describe(StickerInfo sticker) async {
    final line = sticker.line ?? '';
    final scene = sticker.scene ?? '';
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      backgroundColor: YanciTheme.surfacePanel,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) =>
          _buildDescribeSheet(sheetContext, sticker, line: line, scene: scene),
    );
    if (result == null) return false;
    final (newLine, newScene) = result;
    if (newLine != line || newScene != scene) {
      await StickerService.updateSticker(
        sticker.id,
        line: newLine,
        scene: newScene,
        descriptionMethod: 'manual',
      );
      await _reload();
    }
    return true;
  }

  Widget _buildDescribeSheet(
    BuildContext sheetContext,
    StickerInfo sticker, {
    required String line,
    required String scene,
  }) => ManagedTextControllers(
    initialValues: <String>[line, scene],
    builder: (_, controllers) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(dimension: 96, child: _thumbnail(sticker)),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('sticker-describe-line'),
              controller: controllers[0],
              style: YanciTheme.bodyText,
              decoration: YanciTheme.themedInputDecoration(
                labelText: L.pick(
                  en: 'Words on it, or what it says',
                  zhTW: '圖上的字，或它想說的話',
                  zhCN: '图上的字，或它想说的话',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('sticker-describe-scene'),
              controller: controllers[1],
              style: YanciTheme.bodyText,
              decoration: YanciTheme.themedInputDecoration(
                labelText: L.pick(
                  en: 'What it means, when you use it',
                  zhTW: '什麼意思、什麼時候會發',
                  zhCN: '什么意思、什么时候会发',
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(sheetContext, (line, scene)),
                  child: Text(L.pick(en: 'Skip', zhTW: '先不寫', zhCN: '先不写')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, (
                    controllers[0].text.trim(),
                    controllers[1].text.trim(),
                  )),
                  child: Text(L.get('save')),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _toggleModelCollect(bool enabled) async {
    setState(() => _modelCollectEnabled = enabled);
    await widget.onToggleModelCollect!();
  }

  Widget _thumbnail(StickerInfo sticker) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: LayoutBuilder(
      builder: (context, constraints) {
        // GIF 指定快取尺寸會只剩一格。
        final cache = sticker.filePath.toLowerCase().endsWith('.gif')
            ? null
            : StickerPreviewQuality.cacheDimension(
                context,
                logicalSize: constraints.biggest.shortestSide,
                previousMinimum: 128,
              );
        return Image.file(
          File(sticker.filePath),
          cacheWidth: cache,
          cacheHeight: cache,
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => ColoredBox(
            color: YanciTheme.glassInputBg,
            child: const Icon(Icons.broken_image, size: 20),
          ),
        );
      },
    ),
  );

  static bool _hasDescription(StickerInfo sticker) => <String?>[
    sticker.line,
    sticker.scene,
    sticker.mood,
    sticker.tags,
  ].any((value) => value != null && value.isNotEmpty);

  Widget _buildTile(StickerInfo sticker) => GestureDetector(
    onTap: () => Navigator.pop(context, sticker),
    onLongPress: () => unawaited(_describe(sticker)),
    child: Stack(
      fit: StackFit.expand,
      children: [
        _thumbnail(sticker),
        if (!_hasDescription(sticker))
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: YanciTheme.surfacePanel.withValues(alpha: 0.86),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.edit_outlined,
                size: 12,
                color: YanciTheme.accent,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _addButton(IconData icon, String label, VoidCallback onPressed) =>
      TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        ),
      );

  Widget _buildModelCollectRow() {
    final name = widget.characterName.isEmpty
        ? L.pick(en: 'Character', zhTW: '角色', zhCN: '角色')
        : widget.characterName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              L.pick(
                en: '$name collects stickers on their own',
                zhTW: '$name 自行收藏想要的表情包',
                zhCN: '$name 自行收藏想要的表情包',
              ),
              style: YanciTheme.bodySmall.copyWith(
                color: YanciTheme.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          HoltSwitch(
            key: const ValueKey('sticker-picker-model-collect'),
            value: _modelCollectEnabled,
            onChanged: (value) => unawaited(_toggleModelCollect(value)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stickers = _stickers;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.42,
        child: Column(
          children: [
            if (widget.onToggleModelCollect != null) _buildModelCollectRow(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L.pick(
                        en: 'Long-press to describe',
                        zhTW: '長按可以寫描述',
                        zhCN: '长按可以写描述',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    ),
                  ),
                  _addButton(
                    Icons.add_photo_alternate_outlined,
                    L.pick(en: 'Add', zhTW: '新增', zhCN: '新增'),
                    () => unawaited(_addFromAlbum()),
                  ),
                  _addButton(
                    Icons.gif_box_outlined,
                    'GIF',
                    () => unawaited(_addFromFiles()),
                  ),
                ],
              ),
            ),
            Expanded(
              child: stickers == null
                  ? const Center(child: CircularProgressIndicator())
                  : stickers.isEmpty
                  ? Center(
                      child: Text(
                        L.get('sticker_empty'),
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                      itemCount: stickers.length,
                      itemBuilder: (_, index) => _buildTile(stickers[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
