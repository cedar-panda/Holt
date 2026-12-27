import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/message_extras.dart';
import '../services/kaomoji_store.dart';
import '../services/locale_strings.dart';
import '../services/stamp_emoji_store.dart';
import '../theme/app_theme.dart';
import 'scroll_edge_fade.dart';

/// 貼紙本人：emoji 直接放大，顏文字墊一張小紙片，壓在字上也看得清楚。
class StampFace extends StatelessWidget {
  const StampFace(this.face, {super.key});

  final String face;

  static bool isEmoji(String face) =>
      face.characters.length <= 2 &&
      face.runes.any(
        (rune) =>
            (rune >= 0x1F000 && rune <= 0x1FAFF) ||
            (rune >= 0x2300 && rune <= 0x23FF) ||
            (rune >= 0x2600 && rune <= 0x27BF) ||
            (rune >= 0x2B00 && rune <= 0x2BFF) ||
            // 後面跟著「用彩色畫」的記號，或數字鍵帽。
            rune == 0xFE0F ||
            rune == 0x20E3,
      );

  @override
  Widget build(BuildContext context) {
    if (isEmoji(face)) {
      return Text(face, style: const TextStyle(fontSize: 26, height: 1.15));
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: YanciTheme.surfacePanel.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(9),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 5,
            offset: const Offset(0, 1.5),
          ),
        ],
      ),
      child: Text(
        face,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 13,
          height: 1.2,
          color: YanciTheme.textPrimary,
          fontFamily: YanciTheme.fontFamily,
        ),
      ),
    );
  }
}

/// 在 [child]（氣泡本體）上面貼貼紙。長按某一張把它撕掉。
class StampLayer extends StatelessWidget {
  const StampLayer({
    super.key,
    required this.stamps,
    required this.onRemove,
    required this.child,
  });

  final List<MessageStamp> stamps;
  final ValueChanged<MessageStamp>? onRemove;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    // 氣泡在 IntrinsicWidth 裡拿到的是撐滿的寬度，原樣傳下去。
    fit: StackFit.passthrough,
    clipBehavior: Clip.none,
    children: [
      child,
      for (final stamp in stamps)
        Positioned.fill(
          key: ValueKey<int>(stamp.id),
          child: CustomSingleChildLayout(
            delegate: _CenterAt(Offset(stamp.x, stamp.y)),
            child: _StampView(
              stamp: stamp,
              onRemove: onRemove == null ? null : () => onRemove!(stamp),
            ),
          ),
        ),
    ],
  );
}

class _CenterAt extends SingleChildLayoutDelegate {
  const _CenterAt(this.fraction);

  final Offset fraction;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    size.width * fraction.dx - childSize.width / 2,
    size.height * fraction.dy - childSize.height / 2,
  );

  @override
  bool shouldRelayout(_CenterAt oldDelegate) =>
      oldDelegate.fraction != fraction;
}

class _StampView extends StatefulWidget {
  const _StampView({required this.stamp, required this.onRemove});

  final MessageStamp stamp;
  final VoidCallback? onRemove;

  @override
  State<_StampView> createState() => _StampViewState();
}

class _StampViewState extends State<_StampView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 150),
    value: 1,
  );

  /// 放大著砸下來，壓扁一點再彈回。
  static final Animatable<double> _slap = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 2.2,
        end: 0.9,
      ).chain(CurveTween(curve: Curves.easeInCubic)),
      weight: 62,
    ),
    TweenSequenceItem(tween: Tween<double>(begin: 0.9, end: 1), weight: 38),
  ]);

  bool _peeling = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.stamp.isFresh || MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _controller.forward(from: 0);
    HapticFeedback.mediumImpact();
  }

  bool _started = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _peel() async {
    if (_peeling) return;
    _peeling = true;
    HapticFeedback.lightImpact();
    await _controller.reverse();
    if (mounted) widget.onRemove!();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPress: widget.onRemove == null ? null : _peel,
    child: AnimatedBuilder(
      animation: _controller,
      builder: (_, child) {
        final t = _controller.value;
        return Opacity(
          opacity: _peeling ? t : (t * 3).clamp(0.0, 1.0),
          child: Transform.rotate(
            angle: widget.stamp.angle,
            child: Transform.scale(
              scale: _peeling ? 1 + (1 - t) * 0.4 : _slap.transform(t),
              child: child,
            ),
          ),
        );
      },
      child: StampFace(widget.stamp.face),
    ),
  );
}

/// 長按面板最上面兩排：六個 emoji、可以左右滑的顏文字，點一個就準備貼。
/// 每排最右邊的加號打開編輯。
class StampPickRow extends StatefulWidget {
  const StampPickRow({
    super.key,
    required this.onPick,
    required this.onEdit,
    required this.ink,
  });

  static const double width = 268;
  static const double _editWidth = 40;

  final ValueChanged<String> onPick;

  /// true＝編輯 emoji 那排，false＝顏文字。
  final ValueChanged<bool> onEdit;

  /// 顏文字與加號的顏色，跟面板上其他字一樣。
  final Color ink;

  @override
  State<StampPickRow> createState() => _StampPickRowState();
}

class _StampPickRowState extends State<StampPickRow> {
  static final Listenable _changes = Listenable.merge([
    StampEmojiStore.revision,
    KaomojiStore.revision,
  ]);

  List<String> _emojis = StampEmojiStore.defaults;
  List<String> _kaomoji = const <String>[];

  @override
  void initState() {
    super.initState();
    _changes.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    _changes.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    final emojis = await StampEmojiStore.load();
    final kaomoji = await KaomojiStore.load();
    if (!mounted) return;
    setState(() {
      _emojis = emojis;
      _kaomoji = kaomoji;
    });
  }

  Widget _face(String face, {required double fontSize}) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: () => widget.onPick(face),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: Center(
        widthFactor: 1,
        child: Text(
          face,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.15,
            color: widget.ink,
            fontFamily: YanciTheme.fontFamily,
          ),
        ),
      ),
    ),
  );

  Widget _row({
    required Widget child,
    required bool emoji,
    required String editLabel,
  }) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Expanded(child: child),
        IconButton(
          key: ValueKey(emoji ? 'stamp-edit-emoji' : 'stamp-edit-kaomoji'),
          tooltip: editLabel,
          onPressed: () => widget.onEdit(emoji),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(
            width: StampPickRow._editWidth,
            height: 44,
          ),
          icon: Icon(
            Icons.add_rounded,
            size: 19,
            color: widget.ink.withValues(alpha: 0.72),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    width: StampPickRow.width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(
          emoji: true,
          editLabel: L.pick(
            en: 'Change emoji',
            zhTW: '更換常用 emoji',
            zhCN: '更换常用 emoji',
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Row(
              children: [
                for (final emoji in _emojis)
                  Expanded(child: _face(emoji, fontSize: 20)),
              ],
            ),
          ),
        ),
        _row(
          emoji: false,
          editLabel: L.pick(en: 'Edit kaomoji', zhTW: '編輯顏文字', zhCN: '编辑颜文字'),
          child: EdgeFade(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              itemCount: _kaomoji.length,
              itemBuilder: (context, index) =>
                  _face(_kaomoji[index], fontSize: 12.5),
            ),
          ),
        ),
      ],
    ),
  );
}

/// 讓選好的貼紙跟著手指走，放手回傳中心點（全域座標）；返回鍵取消。
Future<Offset?> pickStampPosition(
  BuildContext context, {
  required String face,
  required Rect bounds,
}) => showGeneralDialog<Offset>(
  context: context,
  barrierColor: Colors.transparent,
  transitionDuration: Duration.zero,
  pageBuilder: (_, _, _) => _StampPlacement(face: face, bounds: bounds),
);

class _StampPlacement extends StatefulWidget {
  const _StampPlacement({required this.face, required this.bounds});

  final String face;
  final Rect bounds;

  @override
  State<_StampPlacement> createState() => _StampPlacementState();
}

class _StampPlacementState extends State<_StampPlacement> {
  late Offset _center = _inside(
    Offset(widget.bounds.right - 16, widget.bounds.top),
  );

  Offset _inside(Offset point) => Offset(
    point.dx.clamp(widget.bounds.left, widget.bounds.right),
    point.dy.clamp(widget.bounds.top, widget.bounds.bottom),
  );

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: GestureDetector(
      key: const ValueKey('stamp-placement'),
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) =>
          setState(() => _center = _inside(_center + details.delta)),
      onPanEnd: (_) => Navigator.pop(context, _center),
      onTapUp: (details) =>
          Navigator.pop(context, _inside(details.globalPosition)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: _center.dx,
            top: _center.dy,
            child: FractionalTranslation(
              translation: const Offset(-0.5, -0.5),
              child: Transform.scale(scale: 1.7, child: StampFace(widget.face)),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.86),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: YanciTheme.themedOverlaySurface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Text(
                  L.pick(
                    en: 'Drag it into place, then let go',
                    zhTW: '拖到想貼的地方，放手',
                    zhCN: '拖到想贴的地方，放手',
                  ),
                  style: YanciTheme.bodySmall,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
