import 'dart:async';

import 'package:flutter/material.dart';

import '../main.dart'; // changeFont, changeCustomFont, changeFontScale, previewFontScale
import '../services/custom_font_service.dart';
import '../services/locale_strings.dart';
import '../services/settings_manager.dart';
import '../theme/app_theme.dart';
import 'font_library_sheet.dart';

/// 字體、字體庫、字體大小。放在側邊欄「語言字體」頁。
class FontSettingsCard extends StatefulWidget {
  const FontSettingsCard({super.key});

  @override
  State<FontSettingsCard> createState() => _FontSettingsCardState();
}

class _FontSettingsCardState extends State<FontSettingsCard> {
  double _fontScale = YanciTheme.fontScale;
  bool _fontScaleDirty = false;
  List<CustomFontInfo> _customFonts = const <CustomFontInfo>[];

  @override
  void initState() {
    super.initState();
    unawaited(_loadFontScale());
    unawaited(_loadCustomFonts());
  }

  @override
  void dispose() {
    if (_fontScaleDirty) {
      unawaited(ThemeSettings.saveFontSizeScale(_fontScale));
    }
    super.dispose();
  }

  Future<void> _loadFontScale() async {
    final scale = await ThemeSettings.getFontSizeScale();
    if (mounted && !_fontScaleDirty) setState(() => _fontScale = scale);
  }

  Future<void> _loadCustomFonts() async {
    final fonts = await CustomFontService.listFonts();
    if (mounted) setState(() => _customFonts = fonts);
  }

  List<String> get _fontFamilies => [
    ...YanciTheme.fontPairings.keys,
    for (final font in _customFonts) font.family,
  ];

  Map<String, String> get _fontLabels => {
    ...YanciTheme.fontDisplayNames,
    for (final font in _customFonts) font.family: font.displayName,
  };

  String get _selectedFontFamily =>
      _fontFamilies.contains(YanciTheme.fontFamily)
      ? YanciTheme.fontFamily
      : 'Lora';

  void _previewFontScale(double v) {
    setState(() {
      _fontScale = v;
      _fontScaleDirty = true;
    });
    previewFontScale(v);
  }

  Future<void> _saveFontScale(double v) async {
    _fontScaleDirty = false;
    await changeFontScale(v);
  }

  Future<void> _selectFont(String family) async {
    final custom = _customFonts.where((font) => font.family == family);
    if (custom.isNotEmpty) {
      await changeCustomFont(custom.first);
    } else {
      await changeFont(family);
    }
    if (mounted) setState(() {});
  }

  /// 字體庫：選字體會套用到全 App；導入會直接套用新字體。
  Future<void> _openFontLibrary() async {
    final picked = await showFontLibrarySheet(
      context,
      selectedFamily: YanciTheme.fontFamily,
    );
    await _loadCustomFonts();
    if (picked != null && picked.isNotEmpty) {
      await _selectFont(picked);
    } else if (!_fontFamilies.contains(YanciTheme.fontFamily)) {
      // 剛剛刪掉的正是全域字體：換回內建預設。
      await changeFont(_selectedFontFamily);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = YanciTheme.bodyText.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: YanciTheme.textPrimary,
    );
    final librarySubtitle = _customFonts.isEmpty
        ? L.pick(
            en: 'Import TTF or OTF · up to 50 MB',
            zhTW: '導入 TTF、OTF · 最大 50 MB',
            zhCN: '导入 TTF、OTF · 最大 50 MB',
          )
        : L.pick(
            en: '${_customFonts.length} imported · shared with the journal',
            zhTW: '已導入 ${_customFonts.length} 個 · 與手帳共用',
            zhCN: '已导入 ${_customFonts.length} 个 · 与手帐共用',
          );
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L.pick(en: 'Font', zhTW: '字體', zhCN: '字体'),
                    style: titleStyle,
                  ),
                ),
                DropdownButton<String>(
                  value: _selectedFontFamily,
                  underline: const SizedBox(),
                  dropdownColor: YanciTheme.overlaySurface,
                  icon: Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: YanciTheme.textSecondary,
                  ),
                  style: YanciTheme.bodyText.copyWith(
                    fontSize: 13,
                    color: YanciTheme.textPrimary,
                  ),
                  items: [
                    for (final family in _fontFamilies)
                      DropdownMenuItem(
                        value: family,
                        child: Text(_fontLabels[family] ?? family),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) unawaited(_selectFont(v));
                  },
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: L.pick(en: 'Font library', zhTW: '字體庫', zhCN: '字体库'),
            child: InkWell(
              key: const ValueKey('settings-font-library'),
              borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
              onTap: _openFontLibrary,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Icon(
                      Icons.font_download_outlined,
                      color: YanciTheme.accent,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            L.pick(
                              en: 'Font library',
                              zhTW: '字體庫',
                              zhCN: '字体库',
                            ),
                            style: titleStyle,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            librarySubtitle,
                            style: YanciTheme.bodySmall.copyWith(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: YanciTheme.textSecondary,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Text(
                  L.pick(en: 'Size', zhTW: '大小', zhCN: '大小'),
                  style: titleStyle,
                ),
                const SizedBox(width: 12),
                Text('A', style: YanciTheme.bodyText.copyWith(fontSize: 12)),
                Expanded(
                  child: Slider(
                    value: _fontScale,
                    min: 0.8,
                    max: 1.5,
                    divisions: 7,
                    activeColor: YanciTheme.accent,
                    inactiveColor: YanciTheme.glassBorder,
                    onChanged: _previewFontScale,
                    onChangeEnd: _saveFontScale,
                  ),
                ),
                Text('A', style: YanciTheme.bodyText.copyWith(fontSize: 18)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
