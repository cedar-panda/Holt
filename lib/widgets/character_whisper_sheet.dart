import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/locale_strings.dart';
import '../services/whisper_service.dart';
import '../theme/app_theme.dart';
import 'managed_text_controllers.dart';
import 'holt_switch.dart';
import '../theme/holt_page_transitions.dart';

typedef CharacterWhisperPersistCallback =
    Future<CharacterWhisperState> Function({
      required String characterId,
      required String text,
      required bool modelOverrideEnabled,
      bool clearAll,
      String? rpStoryline,
    });

/// Per-character modal bottom sheet for viewing, editing, or turning off
/// composer whispers directly from the chat screen.
class CharacterWhisperSheet extends StatefulWidget {
  const CharacterWhisperSheet({
    super.key,
    required this.characterId,
    required this.characterName,
    required this.initialState,
    this.rpStoryline,
    this.onPersist = WhisperService.saveSettings,
  });

  final String characterId;
  final String characterName;
  final CharacterWhisperState initialState;
  final String? rpStoryline;
  final CharacterWhisperPersistCallback onPersist;

  static Future<CharacterWhisperState?> show(
    BuildContext context, {
    required String characterId,
    required String characterName,
    required CharacterWhisperState initialState,
    String? rpStoryline,
    CharacterWhisperPersistCallback onPersist = WhisperService.saveSettings,
  }) {
    return showModalBottomSheet<CharacterWhisperState>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CharacterWhisperSheet(
        characterId: characterId,
        characterName: characterName,
        initialState: initialState,
        rpStoryline: rpStoryline,
        onPersist: onPersist,
      ),
    );
  }

  @override
  State<CharacterWhisperSheet> createState() => _CharacterWhisperSheetState();
}

class _CharacterWhisperSheetState extends State<CharacterWhisperSheet> {
  late bool _modelOverride;
  bool _clearRequested = false;
  bool _saving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _modelOverride = widget.initialState.modelOverrideEnabled;
  }

  Future<void> _submit(TextEditingController controller) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      final saved = await widget.onPersist(
        characterId: widget.characterId,
        text: controller.text,
        modelOverrideEnabled: _modelOverride,
        clearAll: _clearRequested,
        rpStoryline: widget.rpStoryline,
      );
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage = L.pick(
          en: 'Could not save whisper settings. Please try again.',
          zhTW: '無法儲存悄悄話設定，請再試一次。',
          zhCN: '无法保存悄悄话设置，请再试一次。',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final initialText = widget.initialState.activeWhisperText ?? '';
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final maxSheetHeight = math.max(
      220.0,
      media.size.height - bottomInset - media.padding.top - 24.0,
    );
    final displayName = widget.characterName.trim().isEmpty
        ? L.pick(en: 'TA', zhTW: 'TA', zhCN: 'TA')
        : widget.characterName.trim();

    return ManagedTextControllers(
      initialValues: <String>[initialText],
      builder: (context, controllers) {
        final controller = controllers.single;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxSheetHeight),
            child: Container(
              key: const ValueKey('character-whisper-sheet'),
              decoration: BoxDecoration(
                color: YanciTheme.themedOverlaySurface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(YanciTheme.radiusSheet),
                ),
                border: Border(
                  top: BorderSide(
                    color: YanciTheme.themedOverlayBorder,
                    width: 0.8,
                  ),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: YanciTheme.isDark ? 0.28 : 0.10,
                    ),
                    blurRadius: 18,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 34,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.24,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                L.pick(
                                  en: 'Whisper · $displayName',
                                  zhTW: '$displayName 的悄悄話',
                                  zhCN: '$displayName 的悄悄话',
                                ),
                                style: YanciTheme.headingMedium.copyWith(
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                L.pick(
                                  en: 'Shown in the input bar for this companion only.',
                                  zhTW: '僅綁定這位角色，顯示在聊天輸入框中。',
                                  zhCN: '仅绑定这位角色，显示在聊天输入框中。',
                                ),
                                style: YanciTheme.bodySmall.copyWith(
                                  fontSize: 12,
                                  color: YanciTheme.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                key: const ValueKey(
                                  'character-whisper-text-field',
                                ),
                                controller: controller,
                                enabled: !_saving,
                                maxLength: WhisperService.maxLatinLength,
                                maxLengthEnforcement: MaxLengthEnforcement.none,
                                minLines: WhisperService.maxLines,
                                maxLines: WhisperService.maxLines,
                                keyboardType: TextInputType.multiline,
                                style: YanciTheme.bodyText.copyWith(
                                  fontSize: 14,
                                ),
                                onChanged: (_) {
                                  if (_clearRequested ||
                                      _errorMessage != null) {
                                    setState(() {
                                      _clearRequested = false;
                                      _errorMessage = null;
                                    });
                                  }
                                },
                                decoration: InputDecoration(
                                  hintText: L.pick(
                                    en: 'Leave blank to use the default input hint',
                                    zhTW: '留空則顯示一般預設輸入提示',
                                    zhCN: '留空则显示一般默认输入提示',
                                  ),
                                  hintStyle: YanciTheme.bodySmall.copyWith(
                                    color: YanciTheme.textSecondary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                  helperText: L.pick(
                                    en: 'Up to ${WhisperService.maxLines} lines (${WhisperService.maxCjkLength} CJK / ${WhisperService.maxLatinLength} Latin chars)',
                                    zhTW:
                                        '最多 ${WhisperService.maxLines} 行（中日韓 ${WhisperService.maxCjkLength} 字／英文 ${WhisperService.maxLatinLength} 字內）',
                                    zhCN:
                                        '最多 ${WhisperService.maxLines} 行（中日韩 ${WhisperService.maxCjkLength} 字／英文 ${WhisperService.maxLatinLength} 字内）',
                                  ),
                                  helperMaxLines: 2,
                                  helperStyle: YanciTheme.bodySmall.copyWith(
                                    fontSize: 11,
                                    color: YanciTheme.textSecondary.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                  counterText: '',
                                  filled: true,
                                  fillColor: YanciTheme.glassInputBg,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: YanciTheme.glassBorder,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: YanciTheme.glassBorder,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: YanciTheme.accent.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            L.pick(
                                              en: 'Allow TA to update naturally',
                                              zhTW: '允許 TA 自然更換這句話',
                                              zhCN: '允许 TA 自然更换这句话',
                                            ),
                                            style: YanciTheme.bodyText.copyWith(
                                              fontSize: 13.5,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _modelOverride
                                                ? L.pick(
                                                    en: 'TA may refresh this whisper according to the mood.',
                                                    zhTW: 'TA 可依當下氣氛自然換一句短話。',
                                                    zhCN: 'TA 可依当下气氛自然换一句短话。',
                                                  )
                                                : L.pick(
                                                    en: 'TA will not overwrite it; clear text above to turn whisper off.',
                                                    zhTW:
                                                        'TA 不再自動改寫；若上方留空即關閉悄悄話回到預設提示。',
                                                    zhCN:
                                                        'TA 不再自动改写；若上方留空即关闭悄悄话回到默认提示。',
                                                  ),
                                            style: YanciTheme.bodySmall
                                                .copyWith(
                                                  fontSize: 11.5,
                                                  color:
                                                      YanciTheme.textSecondary,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    HoltSwitch(
                                      key: const ValueKey(
                                        'character-whisper-override-switch',
                                      ),
                                      value: _modelOverride,
                                      activeTrackColor: YanciTheme.accent
                                          .withValues(alpha: 0.6),
                                      onChanged: _saving
                                          ? null
                                          : (value) {
                                              setState(() {
                                                _modelOverride = value;
                                                _errorMessage = null;
                                              });
                                            },
                                    ),
                                  ],
                                ),
                              ),
                              if (_errorMessage != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  _errorMessage!,
                                  key: const ValueKey(
                                    'character-whisper-error',
                                  ),
                                  style: YanciTheme.bodySmall.copyWith(
                                    color: Colors.redAccent,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton(
                            key: const ValueKey('character-whisper-reset'),
                            onPressed: _saving
                                ? null
                                : () {
                                    setState(() {
                                      controller.clear();
                                      _clearRequested = true;
                                      _errorMessage = null;
                                    });
                                  },
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                            ),
                            child: Text(
                              L.pick(
                                en: 'Clear / Default',
                                zhTW: '清空／恢復預設',
                                zhCN: '清空／恢复默认',
                              ),
                              style: YanciTheme.bodySmall.copyWith(
                                color: YanciTheme.textSecondary,
                              ),
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: const ValueKey('character-whisper-cancel'),
                                onPressed: _saving
                                    ? null
                                    : () => Navigator.of(context).pop(),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                ),
                                child: Text(
                                  L.get('cancel'),
                                  style: YanciTheme.bodyText.copyWith(
                                    fontSize: 13.5,
                                    color: YanciTheme.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              FilledButton(
                                key: const ValueKey('character-whisper-save'),
                                onPressed: _saving
                                    ? null
                                    : () => _submit(controller),
                                style: FilledButton.styleFrom(
                                  backgroundColor: YanciTheme.accent,
                                  foregroundColor:
                                      YanciTheme.accent.computeLuminance() >
                                          0.179
                                      ? Colors.black
                                      : Colors.white,
                                  minimumSize: const Size(76, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: _saving
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Text(
                                        L.pick(
                                          en: 'Save',
                                          zhTW: '儲存',
                                          zhCN: '保存',
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
