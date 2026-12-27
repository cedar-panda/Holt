import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';

/// Compact model controls for the primary API settings page.
///
/// The fetched catalogue is shown by the screen in a one-shot dialog, keeping
/// the ordinary settings flow focused on the current model and explicit load.
///
/// 打字時只從已載入的 [modelIds] 彈出候選，點選才套用；回車不會把打到一半的
/// 文字當成模型 ID。只有拉不到模型列表的來源（[allowManualEntry]）才允許
/// 回車手動輸入。
class ApiModelPicker extends StatefulWidget {
  final TextEditingController searchController;
  final bool isFetchingModels;
  final ValueChanged<String> onFilter;
  final ValueChanged<String> onSelectModel;
  final VoidCallback onLoadModels;

  /// 已載入的模型 id，用來彈出候選。
  final List<String> modelIds;

  /// 這個來源沒有模型列表可拉時為 true：回車直接套用輸入的 id。
  final bool allowManualEntry;

  static const int maxSuggestions = 30;

  const ApiModelPicker({
    super.key,
    required this.searchController,
    required this.isFetchingModels,
    required this.onFilter,
    required this.onSelectModel,
    required this.onLoadModels,
    this.modelIds = const <String>[],
    this.allowManualEntry = true,
  });

  @override
  State<ApiModelPicker> createState() => _ApiModelPickerState();
}

class _ApiModelPickerState extends State<ApiModelPicker> {
  final FocusNode _focusNode = FocusNode();

  TextEditingController get searchController => widget.searchController;
  bool get isFetchingModels => widget.isFetchingModels;
  ValueChanged<String> get onFilter => widget.onFilter;
  VoidCallback get onLoadModels => widget.onLoadModels;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Iterable<String> _suggestions(String raw) {
    final query = raw.trim().toLowerCase();
    if (query.isEmpty) return const <String>[];
    return widget.modelIds
        .where((id) => id.toLowerCase().contains(query))
        .take(ApiModelPicker.maxSuggestions);
  }

  void _select(String modelId) {
    _focusNode.unfocus();
    widget.onSelectModel(modelId);
  }

  void _submit(String value) {
    final model = value.trim();
    if (model.isEmpty) return;
    if (widget.modelIds.contains(model) || widget.allowManualEntry) {
      _select(model);
      return;
    }
    // 不是完整的已載入模型 id：打開完整列表（帶著目前文字當篩選）讓人選。
    onLoadModels();
  }

  @override
  Widget build(BuildContext context) {
    final query = searchController.text.trim();
    final borderColor = Color.lerp(
      YanciTheme.textSecondary,
      YanciTheme.accent,
      YanciTheme.isDark ? 0.38 : 0.28,
    )!.withValues(alpha: 0.41);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: YanciTheme.spacingXs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Semantics(
              textField: true,
              label: L.pick(
                en: 'Search or enter model ID',
                zhTW: '搜尋或輸入模型 ID',
                zhCN: '搜索或输入模型 ID',
              ),
              child: RawAutocomplete<String>(
                textEditingController: searchController,
                focusNode: _focusNode,
                optionsBuilder: (value) => _suggestions(value.text),
                onSelected: _select,
                optionsViewBuilder: (context, onSelected, options) {
                  return Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      key: const Key('api_settings_model_suggestions'),
                      color: YanciTheme.surfacePanel,
                      elevation: 4,
                      borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxHeight: 240,
                          maxWidth: 360,
                        ),
                        child: ListView(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          shrinkWrap: true,
                          children: <Widget>[
                            for (final id in options)
                              InkWell(
                                onTap: () => onSelected(id),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Text(
                                    id,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: YanciTheme.bodyText.copyWith(
                                      fontSize: 13,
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
                fieldViewBuilder:
                    (
                      context,
                      controller,
                      focusNode,
                      onFieldSubmitted,
                    ) => TextField(
                      key: const Key('api_settings_model_search_field'),
                      controller: controller,
                      focusNode: focusNode,
                      style: YanciTheme.bodyText.copyWith(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: L.pick(
                          en: 'Search or enter model ID',
                          zhTW: '搜尋或輸入模型 ID',
                          zhCN: '搜索或输入模型 ID',
                        ),
                        hintStyle: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.52,
                          ),
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: YanciTheme.textSecondary,
                        ),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                tooltip: L.pick(
                                  en: 'Clear search',
                                  zhTW: '清除搜尋',
                                  zhCN: '清除搜索',
                                ),
                                onPressed: () {
                                  searchController.clear();
                                  onFilter('');
                                },
                              ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            YanciTheme.radiusSm,
                          ),
                          borderSide: BorderSide(color: borderColor, width: 1),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            YanciTheme.radiusSm,
                          ),
                          borderSide: BorderSide(color: borderColor, width: 1),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            YanciTheme.radiusSm,
                          ),
                          borderSide: BorderSide(
                            color: YanciTheme.accent.withValues(alpha: 0.5),
                            width: 1,
                          ),
                        ),
                      ),
                      onChanged: (value) {
                        onFilter(value);
                        setState(() {});
                      },
                      onSubmitted: _submit,
                    ),
              ),
            ),
          ),
          const SizedBox(width: YanciTheme.spacingSm),
          TextButton.icon(
            key: const Key('api_settings_model_refresh_button'),
            onPressed: isFetchingModels ? null : onLoadModels,
            icon: isFetchingModels
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded, size: 18),
            label: Text(L.pick(en: 'Load', zhTW: '載入', zhCN: '载入')),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 46),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              foregroundColor: YanciTheme.accent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
