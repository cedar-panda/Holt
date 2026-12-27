import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'page_ink.dart';
import '../theme/holt_page_transitions.dart';

class PickerOption<T> {
  const PickerOption(this.value, this.label, {this.caption});

  final T value;
  final String label;

  /// 第二行小字，例如模型的來源。搜尋時一起比對。
  final String? caption;
}

/// Holt 樣式的單選欄位：平常只佔一行，點開是一張圓角卡片。
/// 選模型的地方把 [searchable] 打開，搜尋框固定在頂端，只有清單會捲。
class OptionPickerField<T> extends StatelessWidget {
  const OptionPickerField({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.searchable = false,
  });

  /// 卡片頂端的標題，也是讀屏念的欄位名稱。
  final String title;
  final List<PickerOption<T>> options;
  final T selected;

  /// null＝只有一個選擇，不能換。
  final ValueChanged<T>? onChanged;
  final bool searchable;

  Future<void> _open(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showHoltDialog<PickerOption<T>>(
      context: context,
      builder: (_) => _OptionPickerDialog<T>(
        title: title,
        options: options,
        selected: selected,
        searchable: searchable,
      ),
    );
    if (picked != null && picked.value != selected) onChanged!(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final palette = PageInk.of(context).palette;
    final current = options.where((o) => o.value == selected).firstOrNull;
    final text = current == null
        ? L.pick(en: 'Choose', zhTW: '請選擇', zhCN: '请选择')
        : <String>[current.label, ?current.caption].join(' · ');
    final radius = BorderRadius.circular(YanciTheme.radiusInput);
    return Semantics(
      button: true,
      enabled: onChanged != null,
      label: title,
      child: Material(
        color: palette != null
            ? Colors.transparent
            : YanciTheme.glassInputBg.withValues(alpha: 0.46),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color:
                palette?.primary.withValues(alpha: 0.28) ??
                YanciTheme.glassBorder,
            width: 0.7,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onChanged == null ? null : () => _open(context),
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YanciTheme.bodyText.copyWith(
                      fontSize: 13,
                      color: palette?.primary,
                    ),
                  ),
                ),
                if (onChanged != null)
                  Icon(
                    Icons.unfold_more_rounded,
                    size: 17,
                    color: palette?.primary ?? YanciTheme.accent,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionPickerDialog<T> extends StatefulWidget {
  const _OptionPickerDialog({
    required this.title,
    required this.options,
    required this.selected,
    required this.searchable,
  });

  final String title;
  final List<PickerOption<T>> options;
  final T selected;
  final bool searchable;

  @override
  State<_OptionPickerDialog<T>> createState() => _OptionPickerDialogState<T>();
}

class _OptionPickerDialogState<T> extends State<_OptionPickerDialog<T>> {
  static const double _maxHeightFactor = 0.62;

  String _query = '';

  /// 目前用的排最前面，清單再長也不用找。
  List<PickerOption<T>> get _visible {
    final words = _query.trim().toLowerCase().split(RegExp(r'\s+'));
    bool matches(PickerOption<T> option) {
      final text = '${option.label} ${option.caption ?? ''}'.toLowerCase();
      return words.every(text.contains);
    }

    final found = widget.options.where(matches);
    if (!widget.searchable) return found.toList();
    return [
      ...found.where((o) => o.value == widget.selected),
      ...found.where((o) => o.value != widget.selected),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Dialog(
      backgroundColor: YanciTheme.surfacePanel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: MediaQuery.sizeOf(context).height * _maxHeightFactor,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: Text(
                widget.title,
                textAlign: TextAlign.center,
                style: YanciTheme.bodyText.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (widget.searchable)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _buildSearchField(),
              ),
            Flexible(
              child: visible.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        L.pick(en: 'No match', zhTW: '沒有符合的', zhCN: '没有符合的'),
                        textAlign: TextAlign.center,
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: visible.length,
                      itemBuilder: (_, index) => _buildOption(visible[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    OutlineInputBorder border([BorderSide side = BorderSide.none]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: side,
        );
    return TextField(
      key: const ValueKey('option-picker-search'),
      onChanged: (value) => setState(() => _query = value),
      textInputAction: TextInputAction.search,
      autocorrect: false,
      style: YanciTheme.bodyText.copyWith(fontSize: 14),
      decoration: InputDecoration(
        isDense: true,
        hintText: L.pick(en: 'Search', zhTW: '搜尋', zhCN: '搜索'),
        prefixIcon: const Icon(Icons.search_rounded, size: 19),
        filled: true,
        fillColor: YanciTheme.textPrimary.withValues(alpha: 0.035),
        border: border(),
        enabledBorder: border(),
        focusedBorder: border(
          BorderSide(
            color: YanciTheme.accent.withValues(alpha: 0.32),
            width: 0.8,
          ),
        ),
      ),
    );
  }

  Widget _buildOption(PickerOption<T> option) {
    final selected = option.value == widget.selected;
    return Semantics(
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(YanciTheme.radiusInput),
        onTap: () => Navigator.pop(context, option),
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: YanciTheme.bodyText.copyWith(
                        fontSize: 14,
                        color: selected
                            ? YanciTheme.accent
                            : YanciTheme.textPrimary,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    if (option.caption case final caption?)
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 11,
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.check_rounded, size: 18, color: YanciTheme.accent),
            ],
          ),
        ),
      ),
    );
  }
}
