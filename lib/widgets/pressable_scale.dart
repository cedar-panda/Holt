import 'package:flutter/material.dart';

/// 按下時微縮、放開回彈。只聽指標事件、不進手勢競技場，
/// 所以可以直接包住已有 InkWell／ListTile 的元件而不搶點擊。
/// 只動 transform；內容重的話在 child 外包 RepaintBoundary。
class PressableScale extends StatefulWidget {
  const PressableScale({super.key, required this.child});

  final Widget child;

  static const double pressedScale = 0.97;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  static const Duration _pressIn = Duration(milliseconds: 90);
  static const Duration _release = Duration(milliseconds: 220);

  /// 手指移動超過這段距離（邏輯像素，同系統觸控容差）就當作在捲動。
  static const double _cancelSlop = 18;

  bool _pressed = false;
  Offset? _downAt;

  void _set(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (event) {
        _downAt = event.position;
        _set(true);
      },
      // 手指一滑就是要捲動頁面，不是按鍵：立刻彈回，不要縮著跟著捲。
      onPointerMove: (event) {
        final start = _downAt;
        if (start != null && (event.position - start).distance > _cancelSlop) {
          _set(false);
        }
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? PressableScale.pressedScale : 1,
        duration: reduceMotion
            ? Duration.zero
            : (_pressed ? _pressIn : _release),
        curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
