import 'dart:async';

import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../services/settings/api_settings.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';

/// 手寫思考鏈的 prompt 編輯。給 [characterId] ＝改這個角色自己的（沒改過就顯示
/// 通用那份，存下來才綁到角色身上）；不給＝改通用那份。
/// 回傳 true 代表內容真的變了（呼叫端據此提示會重建緩存）。
Future<bool> showHandwrittenThinkingPromptSheet(
  BuildContext context, {
  String? characterId,
}) async {
  final changed = await showModalBottomSheet<bool>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _HandwrittenThinkingPromptSheet(characterId: characterId),
  );
  return changed ?? false;
}

class _HandwrittenThinkingPromptSheet extends StatefulWidget {
  const _HandwrittenThinkingPromptSheet({this.characterId});

  final String? characterId;

  @override
  State<_HandwrittenThinkingPromptSheet> createState() =>
      _HandwrittenThinkingPromptSheetState();
}

class _HandwrittenThinkingPromptSheetState
    extends State<_HandwrittenThinkingPromptSheet> {
  final TextEditingController _controller = TextEditingController();
  String _original = '';
  bool _hasOwn = false;
  bool _loaded = false;

  String get _characterId => (widget.characterId ?? '').trim();
  bool get _forCharacter => _characterId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final text = await ApiSettings.getHandwrittenThinkingPrompt(
      characterId: widget.characterId,
    );
    final hasOwn =
        _forCharacter &&
        await ApiSettings.hasCharacterHandwrittenThinkingPrompt(_characterId);
    if (!mounted) return;
    setState(() {
      _original = text;
      _controller.text = text;
      _hasOwn = hasOwn;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    await ApiSettings.setHandwrittenThinkingPrompt(
      _controller.text,
      characterId: widget.characterId,
    );
    if (mounted) {
      Navigator.pop(context, _controller.text.trim() != _original.trim());
    }
  }

  Future<void> _restoreShared() async {
    await ApiSettings.clearCharacterHandwrittenThinkingPrompt(_characterId);
    final shared = await ApiSettings.getHandwrittenThinkingPrompt();
    if (mounted) Navigator.pop(context, shared.trim() != _original.trim());
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final secondary = YanciTheme.textSecondary.withValues(alpha: 0.72);
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: YanciTheme.themedOverlaySurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: YanciTheme.themedOverlayBorder, width: 0.6),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L.pick(
                    en: 'Handwritten thinking',
                    zhTW: '手寫思考鏈',
                    zhCN: '手写思考链',
                  ),
                  style: YanciTheme.headingMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  _forCharacter
                      ? (_hasOwn
                            ? L.pick(
                                en: 'This character has its own version.',
                                zhTW: '這個角色用的是自己改過的版本。',
                                zhCN: '这个角色用的是自己改过的版本。',
                              )
                            : L.pick(
                                en: 'Using the shared version. Saving a change makes it this character\'s own.',
                                zhTW: '目前跟著通用那份；改了存下來就變成這個角色自己的。',
                                zhCN: '目前跟着通用那份；改了存下来就变成这个角色自己的。',
                              ))
                      : L.pick(
                          en: 'Characters that have not been changed use this version.',
                          zhTW: '沒有自己改過的角色都用這份。',
                          zhCN: '没有自己改过的角色都用这份。',
                        ),
                  style: YanciTheme.bodySmall.copyWith(color: secondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _controller,
                  enabled: _loaded,
                  minLines: 4,
                  maxLines: 10,
                  decoration: YanciTheme.themedInputDecoration(
                    hintText: L.pick(
                      en: 'Write what you want to see in their mind',
                      zhTW: '寫寫想看到TA心裡想的什麼',
                      zhCN: '写写想看到TA心里想的什么',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  L.pick(
                    en: 'The character writes an extra inner monologue, which uses more output tokens. Saving a change rebuilds the cache once on the next reply.',
                    zhTW: '角色會多寫一段心聲，額外消耗輸出 tokens；改動後下一次回覆會重建一次緩存。',
                    zhCN: '角色会多写一段心声，额外消耗输出 tokens；改动后下一次回复会重建一次缓存。',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: secondary,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (_hasOwn)
                      TextButton(
                        onPressed: _restoreShared,
                        child: Text(
                          L.pick(
                            en: 'Use shared version',
                            zhTW: '恢復通用',
                            zhCN: '恢复通用',
                          ),
                        ),
                      ),
                    const Spacer(),
                    FilledButton(
                      onPressed: _loaded ? _save : null,
                      child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
