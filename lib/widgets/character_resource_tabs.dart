import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';

/// 角色卡底部那排入口：聲音、表情、記憶、作息、收藏。
///
/// RP 沒有作息：切到 RP 時作息原地縮掉、其餘四個靠攏；切回日常時它從
/// 原位彈出來（先比現在大一成再縮回），其餘讓開。
class CharacterResourceTabs extends StatefulWidget {
  const CharacterResourceTabs({
    super.key,
    required this.showRhythm,
    required this.onVoice,
    required this.onSticker,
    required this.onMemory,
    required this.onRhythm,
    required this.onSaved,
  });

  final bool showRhythm;
  final VoidCallback onVoice;
  final VoidCallback onSticker;
  final VoidCallback onMemory;
  final VoidCallback onRhythm;
  final VoidCallback onSaved;

  @override
  State<CharacterResourceTabs> createState() => _CharacterResourceTabsState();
}

class _CharacterResourceTabsState extends State<CharacterResourceTabs>
    with SingleTickerProviderStateMixin {
  static const double _box = 44;
  static const double _overshoot = 1.1;

  /// 前六成長到最大並把位置讓好，剩下的時間縮回原大小。
  static const double _growShare = 0.6;

  static final Animatable<double> _popIn = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 0,
        end: _overshoot,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: _growShare,
    ),
    TweenSequenceItem(
      tween: Tween<double>(
        begin: _overshoot,
        end: 1,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 1 - _growShare,
    ),
  ]);
  static const Interval _makeRoom = Interval(
    0,
    _growShare,
    curve: Curves.easeOutCubic,
  );

  late final AnimationController _rhythm = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
    reverseDuration: const Duration(milliseconds: 260),
    value: widget.showRhythm ? 1 : 0,
  );

  @override
  void didUpdateWidget(CharacterResourceTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showRhythm == widget.showRhythm) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _rhythm.value = widget.showRhythm ? 1 : 0;
    } else {
      widget.showRhythm ? _rhythm.forward() : _rhythm.reverse();
    }
  }

  @override
  void dispose() {
    _rhythm.dispose();
    super.dispose();
  }

  Widget _tab(IconData icon, String label, VoidCallback onTap) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: _box,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: _box,
              height: _box,
              decoration: BoxDecoration(
                color: Colors.white.withValues(
                  alpha: YanciTheme.isDark ? 0.06 : 0.6,
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: YanciTheme.isDark ? 0.08 : 0.7,
                  ),
                  width: 0.5,
                ),
              ),
              child: Icon(
                icon,
                size: 22,
                color: YanciTheme.accent.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 4),
            // 極淡小字標籤：平常不搶眼，需要時找得到。英文較長就縮進同寬。
            ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.0,
                    letterSpacing: 1,
                    color: YanciTheme.accent.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final voice = _tab(
      Icons.graphic_eq_rounded,
      L.get('char_tab_voice'),
      widget.onVoice,
    );
    final sticker = _tab(
      Icons.emoji_emotions_outlined,
      L.get('char_tab_sticker'),
      widget.onSticker,
    );
    final memory = _tab(
      Icons.bubble_chart_outlined,
      L.get('char_tab_memory'),
      widget.onMemory,
    );
    // 生活節律是他的作息，跟他的記憶、收藏住在一起（原在側邊欄深處）。
    final rhythm = _tab(
      Icons.schedule_rounded,
      L.pick(en: 'Rhythm', zhTW: '作息', zhCN: '作息'),
      widget.onRhythm,
    );
    final saved = _tab(
      Icons.bookmark_border_rounded,
      L.get('char_tab_saved'),
      widget.onSaved,
    );

    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: _rhythm,
        builder: (context, _) {
          final t = _rhythm.value;
          // 倒著放會先鼓起來才縮；收掉時直接縮就好。
          final shrinking = _rhythm.status == AnimationStatus.reverse;
          final scale = shrinking
              ? Curves.easeInOut.transform(t)
              : _popIn.transform(t);
          final room = shrinking
              ? Curves.easeInOut.transform(t)
              : _makeRoom.transform(t);
          // 等同 spaceEvenly，只是作息佔的寬度和它那份間距跟著 room 走。
          final gap = ((constraints.maxWidth - _box * (4 + room)) / (5 + room))
              .clamp(0.0, double.infinity);
          final space = SizedBox(width: gap);
          return Row(
            children: [
              space,
              voice,
              space,
              sticker,
              space,
              memory,
              if (t > 0) ...[
                SizedBox(width: gap * room),
                Align(
                  widthFactor: room,
                  heightFactor: 1,
                  child: IgnorePointer(
                    ignoring: !widget.showRhythm,
                    child: Opacity(
                      opacity: scale.clamp(0.0, 1.0),
                      child: Transform.scale(scale: scale, child: rhythm),
                    ),
                  ),
                ),
              ],
              space,
              saved,
            ],
          );
        },
      ),
    );
  }
}
