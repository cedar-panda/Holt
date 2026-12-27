import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/custom_font_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'themed_notice.dart';
import '../theme/holt_page_transitions.dart';

/// 字體庫面板：選字體、導入新字體、刪除庫裡的字體。「我的-設置」與手帳共用。
///
/// 回傳選中的 family；[offerFollowApp] 為 true 時多一項「跟 App 字體」，
/// 選它回傳空字串。關掉面板沒選回傳 null。導入成功會直接選中新字體。
Future<String?> showFontLibrarySheet(
  BuildContext context, {
  required String selectedFamily,
  bool offerFollowApp = false,
}) {
  return showModalBottomSheet<String>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: YanciTheme.surfacePanel,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _FontLibrarySheet(
      selectedFamily: selectedFamily,
      offerFollowApp: offerFollowApp,
    ),
  );
}

String customFontErrorText(CustomFontFailure failure) {
  return switch (failure) {
    CustomFontFailure.unsupportedFormat => L.pick(
      en: 'Choose a TTF or OTF font',
      zhTW: '請選擇 TTF 或 OTF 字體',
      zhCN: '请选择 TTF 或 OTF 字体',
    ),
    CustomFontFailure.tooLarge => L.pick(
      en: 'Font files must be 50 MB or smaller',
      zhTW: '字體檔不可超過 50 MB',
      zhCN: '字体文件不可超过 50 MB',
    ),
    CustomFontFailure.emptyFile || CustomFontFailure.invalidFont => L.pick(
      en: 'This is not a valid TTF or OTF font',
      zhTW: '這不是有效的 TTF 或 OTF 字體',
      zhCN: '这不是有效的 TTF 或 OTF 字体',
    ),
    CustomFontFailure.missingFile || CustomFontFailure.loadFailed => L.pick(
      en: 'The font could not be read or loaded',
      zhTW: '無法讀取或載入這個字體',
      zhCN: '无法读取或载入这个字体',
    ),
  };
}

class _FontLibrarySheet extends StatefulWidget {
  const _FontLibrarySheet({
    required this.selectedFamily,
    required this.offerFollowApp,
  });

  final String selectedFamily;
  final bool offerFollowApp;

  @override
  State<_FontLibrarySheet> createState() => _FontLibrarySheetState();
}

class _FontLibrarySheetState extends State<_FontLibrarySheet> {
  List<CustomFontInfo>? _fonts;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final fonts = await CustomFontService.listFonts();
    // 先載入，清單裡每一行才能用它自己的字體預覽；載不起來的不列。
    final usable = <CustomFontInfo>[
      for (final font in fonts)
        if (await CustomFontService.ensureLoaded(font.family)) font,
    ];
    if (mounted) setState(() => _fonts = usable);
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
        withData: false,
      );
      final picked = selection?.files.single;
      final path = picked?.path;
      if (picked == null) return;
      if (path == null || path.isEmpty) {
        throw const CustomFontException(CustomFontFailure.missingFile);
      }
      final font = await CustomFontService.importFont(
        sourcePath: path,
        originalName: picked.name,
      );
      if (mounted) Navigator.of(context).pop(font.family);
    } on CustomFontException catch (error) {
      if (mounted) {
        showThemedPillNotice(
          context,
          customFontErrorText(error.failure),
          tone: ThemedNoticeTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _delete(CustomFontInfo font) async {
    final confirmed = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          L.pick(
            en: 'Remove "${font.displayName}"?',
            zhTW: '從字體庫移除「${font.displayName}」？',
            zhCN: '从字体库移除「${font.displayName}」？',
          ),
          style: YanciTheme.headingMedium,
        ),
        content: Text(
          L.pick(
            en: 'Anything using it falls back to the default font.',
            zhTW: '正在用它的地方會換回預設字體。',
            zhCN: '正在用它的地方会换回默认字体。',
          ),
          style: YanciTheme.bodyText,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              L.pick(en: 'Remove', zhTW: '移除', zhCN: '移除'),
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await CustomFontService.deleteFont(font);
    await _reload();
  }

  Widget _option({
    required String family,
    required String label,
    required String previewFamily,
    Widget? trailing,
  }) {
    final selected = family == widget.selectedFamily;
    return ListTile(
      minTileHeight: 48,
      onTap: () => Navigator.of(context).pop(family),
      title: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: previewFamily,
          fontSize: 16,
          color: selected ? YanciTheme.accent : YanciTheme.textPrimary,
        ),
      ),
      subtitle: Text(
        L.pick(
          en: 'Moonlight, tea, and you',
          zhTW: '月光、熱茶，還有你',
          zhCN: '月光、热茶，还有你',
        ),
        style: TextStyle(
          fontFamily: previewFamily,
          fontSize: 12.5,
          color: YanciTheme.textSecondary,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected) Icon(Icons.check_rounded, color: YanciTheme.accent),
          ?trailing,
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(
      text,
      style: YanciTheme.bodySmall.copyWith(
        color: YanciTheme.textSecondary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final fonts = _fonts;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L.pick(en: 'Fonts', zhTW: '字體', zhCN: '字体'),
                    style: YanciTheme.headingMedium.copyWith(fontSize: 17),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('font-library-import'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _importing ? null : _import,
                  icon: _importing
                      ? SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: YanciTheme.accent,
                          ),
                        )
                      : const Icon(Icons.font_download_outlined, size: 18),
                  label: Text(L.pick(en: 'Import', zhTW: '導入字體', zhCN: '导入字体')),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                if (widget.offerFollowApp)
                  _option(
                    family: '',
                    label: L.pick(
                      en: 'Same as the app',
                      zhTW: '跟 App 字體',
                      zhCN: '跟 App 字体',
                    ),
                    previewFamily: YanciTheme.fontFamily,
                  ),
                _sectionLabel(L.pick(en: 'Built-in', zhTW: '內建', zhCN: '内置')),
                for (final family in YanciTheme.fontPairings.keys)
                  _option(
                    family: family,
                    label: YanciTheme.fontDisplayNames[family] ?? family,
                    previewFamily: family,
                  ),
                _sectionLabel(
                  L.pick(en: 'My library', zhTW: '我的字體庫', zhCN: '我的字体库'),
                ),
                if (fonts == null)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (fonts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(
                      L.pick(
                        en: 'No fonts yet. Import a TTF or OTF (up to 50 MB).',
                        zhTW: '還沒有字體。可導入 TTF、OTF（最大 50 MB）。',
                        zhCN: '还没有字体。可导入 TTF、OTF（最大 50 MB）。',
                      ),
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    ),
                  )
                else
                  for (final font in fonts)
                    _option(
                      family: font.family,
                      label: font.displayName,
                      previewFamily: font.family,
                      trailing: IconButton(
                        tooltip: L.pick(en: 'Remove', zhTW: '移除', zhCN: '移除'),
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: YanciTheme.textSecondary,
                        ),
                        onPressed: () => _delete(font),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
