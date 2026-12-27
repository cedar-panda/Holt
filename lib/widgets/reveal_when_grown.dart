import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 可捲動清單裡的內容展開後，讓清單跟著捲，直到展開的部分完整露出來。
///
/// [trigger] 從 null 變成別的值（或換成另一個值）就開始追，內容的高度每長一點
/// 就補捲一點，所以非同步才讀到的內容也追得到。使用者自己滑動就停止，不搶手。
class RevealWhenGrown extends StatefulWidget {
  const RevealWhenGrown({
    super.key,
    required this.trigger,
    required this.child,
  });

  final Object? trigger;
  final Widget child;

  @override
  State<RevealWhenGrown> createState() => _RevealWhenGrownState();
}

class _RevealWhenGrownState extends State<RevealWhenGrown> {
  /// 展開動畫加上讀設定的時間；過了就不再動清單。
  static const Duration _trackFor = Duration(milliseconds: 1200);

  /// 展開內容下方留的空間（長頁底部有往下的箭頭，不能壓到）。
  static const double _bottomGap = 64;

  /// 內容比畫面還高時改對齊頂端，上面留一行讓人看得到自己點了哪一項。
  static const double _headerGap = 48;

  Timer? _timer;
  bool _scheduled = false;

  bool get _tracking => _timer?.isActive ?? false;

  @override
  void didUpdateWidget(covariant RevealWhenGrown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger == oldWidget.trigger) return;
    _timer?.cancel();
    if (widget.trigger == null) return;
    _timer = Timer(_trackFor, () {});
    _scheduleReveal();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _scheduleReveal() {
    if (_scheduled || !_tracking) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _tracking) _reveal();
    });
  }

  void _reveal() {
    final position = Scrollable.maybeOf(context)?.position;
    final box = context.findRenderObject();
    if (position == null || box is! RenderBox || !box.hasSize) return;
    if (position.userScrollDirection != ScrollDirection.idle) {
      _timer?.cancel();
      return;
    }
    final viewport = RenderAbstractViewport.of(box);
    final showBottom = viewport.getOffsetToReveal(box, 1).offset + _bottomGap;
    final showTop = viewport.getOffsetToReveal(box, 0).offset - _headerGap;
    final target = math
        .min(showBottom, showTop)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    // 只往下追；本來就看得到的不動。
    if (target > position.pixels) position.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _scheduleReveal();
          return false;
        },
        child: SizeChangedLayoutNotifier(child: widget.child),
      );
}
