import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/background_preset.dart';
import '../services/locale_strings.dart';
import '../services/stamp_emoji_store.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'kaomoji_panel.dart';
import 'message_stamps.dart';

/// 貼貼那兩排的加號。顏文字用輸入框加號裡同一個庫（新增、拖曳排序、拖進
/// 垃圾桶），在裡面點一個就直接拿去貼，會回傳它；emoji 只換六個常用的。
Future<String?> showStampFacesSheet(
  BuildContext context, {
  required bool emoji,
  required AdaptiveSheetColors colors,
  required BackgroundPreset? preset,
}) => showAdaptiveSheet<String>(
  context: context,
  builder: (sheetContext) => Padding(
    padding: EdgeInsets.only(
      bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
    ),
    child: AdaptiveSheetFrame(
      colors: colors,
      preset: preset,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        child: emoji
            ? _EmojiSlotsEditor(colors: colors)
            : KaomojiPanel(
                expanded: true,
                onExpandedChanged: (_) => Navigator.pop(sheetContext),
                onPick: (face) => Navigator.pop(sheetContext, face),
                foreground: colors.primary,
                accent: colors.accent,
              ),
      ),
    ),
  ),
);

/// 先點上面要換的那一格，再點下面的 emoji，或用鍵盤打任何一個。
class _EmojiSlotsEditor extends StatefulWidget {
  const _EmojiSlotsEditor({required this.colors});

  final AdaptiveSheetColors colors;

  @override
  State<_EmojiSlotsEditor> createState() => _EmojiSlotsEditorState();
}

class _EmojiSlotsEditorState extends State<_EmojiSlotsEditor> {
  static const double _gridHeight = 236;
  static const int _columns = 8;

  static final List<String> _choices =
      ('❤️ 🧡 💛 💚 🩵 💙 💜 🖤 🤍 🩷 💕 💞 💓 💗 💖 💘 💔 ❤️‍🔥 '
              '😂 🤣 😆 😊 🥰 😍 😘 😗 😚 😋 😛 😜 🤪 🤭 🤫 🤔 😏 😌 '
              '😳 🫣 🥺 🥹 😢 😭 😤 😡 🤬 😱 😨 😰 😴 🥱 🤤 😵‍💫 🫠 🫥 '
              '😑 😐 🙄 😬 😮‍💨 😒 😔 🥲 😇 🤓 😎 🥳 🤗 🤡 👻 💀 👀 🫦 '
              '💋 👍 👎 👌 ✌️ 🤞 🫰 🤟 👏 🙌 🙏 💪 🫶 🤝 👋 ✋ 👉 👈 '
              '💢 💥 💦 💨 💤 💯 ✨ ⭐ 🌟 🔥 ⚡ ☀️ 🌙 ☁️ 🌧️ ❄️ 🌈 🌊 '
              '🌸 🌹 🌻 🍀 🍁 🦦 🐱 🐶 🐰 🐻 🦊 🐷 🐟 🦋 🍓 🍑 🍰 🍜 '
              '☕ 🍵 🍺 🎂 🎁 🎉 🎵 📌 ✅ ❌ ❓ ❗ 🏆 💍 👑 🗿 💊 🚀')
          .split(' ');

  final TextEditingController _typed = TextEditingController();
  List<String> _slots = StampEmojiStore.defaults;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final slots = await StampEmojiStore.load();
    if (mounted) setState(() => _slots = slots);
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  /// 已經在排上的就對調，不會出現兩個一樣的。
  void _put(String emoji) {
    HapticFeedback.selectionClick();
    final next = List<String>.of(_slots);
    final existing = next.indexOf(emoji);
    if (existing >= 0) next[existing] = next[_selected];
    next[_selected] = emoji;
    setState(() {
      _slots = next;
      _selected = (_selected + 1) % next.length;
    });
    unawaited(StampEmojiStore.save(next));
  }

  void _handleTyped(String text) {
    // 輸入法還在組字時不動它。
    if (_typed.value.composing.isValid || text.isEmpty) return;
    final emoji = text.characters.where(StampFace.isEmoji).lastOrNull;
    _typed.clear();
    if (emoji != null) _put(emoji);
  }

  Widget _slot(int index) {
    final selected = index == _selected;
    final ink = widget.colors.accent;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            key: ValueKey('stamp-emoji-slot-$index'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _selected = index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: ink.withValues(alpha: selected ? 0.18 : 0.06),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: ink.withValues(alpha: selected ? 0.55 : 0.12),
                  width: selected ? 1.2 : 0.8,
                ),
              ),
              child: Text(_slots[index], style: const TextStyle(fontSize: 24)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ComposerPanelHeader(
          title: L.pick(
            en: 'Favourite emoji',
            zhTW: '常用 emoji',
            zhCN: '常用 emoji',
          ),
          color: colors.primary,
          onBack: () => Navigator.pop(context),
        ),
        const SizedBox(height: 6),
        Row(children: [for (var i = 0; i < _slots.length; i++) _slot(i)]),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('stamp-emoji-field'),
          controller: _typed,
          onChanged: _handleTyped,
          style: colors.on(YanciTheme.bodyText),
          decoration: colors.field(
            hintText: L.pick(
              en: 'Or type any emoji from your keyboard',
              zhTW: '也可以用鍵盤打任何 emoji',
              zhCN: '也可以用键盘打任何 emoji',
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: _gridHeight,
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(vertical: 6),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _columns,
            ),
            itemCount: _choices.length,
            itemBuilder: (_, index) => InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _put(_choices[index]),
              child: Center(
                child: Text(
                  _choices[index],
                  style: const TextStyle(fontSize: 23),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
