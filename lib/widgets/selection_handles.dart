import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show cupertinoTextSelectionHandleControls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

final TextSelectionControls _ios = _SteadyHandleControls(
  cupertinoTextSelectionHandleControls,
);
final TextSelectionControls _android = _SteadyHandleControls(
  materialTextSelectionHandleControls,
);

/// 選取光標按住就跟手。桌面沒有光標，回 null 用系統預設。
///
/// Flutter 原本的光標只有畫出來的那一小條會擋住手指，外圈會漏到底下：
/// 橫拖 18px 就被右滑引用／側邊欄搶走，光標自己要 36px 才肯動。
TextSelectionControls? get steadySelectionControls =>
    switch (defaultTargetPlatform) {
      TargetPlatform.iOS => _ios,
      TargetPlatform.android || TargetPlatform.fuchsia => _android,
      _ => null,
    };

class _SteadyHandleControls extends TextSelectionControls
    with TextSelectionHandleControls {
  _SteadyHandleControls(this._base);

  /// 往選取範圍內側只多接這麼寬，否則只選一個字時兩個光標會互相蓋住。
  static const double _inwardReach = 10;

  final TextSelectionControls _base;

  @override
  Size getHandleSize(double textLineHeight) {
    final size = _base.getHandleSize(textLineHeight);
    return Size(
      math.max(size.width, kMinInteractiveDimension),
      math.max(size.height, kMinInteractiveDimension),
    );
  }

  /// 原本的光標放在加大後的範圍正中間。
  Offset _inset(double textLineHeight) {
    final outer = getHandleSize(textLineHeight);
    final inner = _base.getHandleSize(textLineHeight);
    return Offset(
      (outer.width - inner.width) / 2,
      (outer.height - inner.height) / 2,
    );
  }

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      _base.getHandleAnchor(type, textLineHeight) + _inset(textLineHeight);

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) {
    final size = getHandleSize(textLineHeight);
    final inset = _inset(textLineHeight);
    final inwardEdge = size.width / 2 - _inwardReach;
    return SizedBox.fromSize(
      size: size,
      child: Stack(
        children: [
          // 沒選字時的游標不擋，點游標附近仍要點得到輸入框。
          if (type != TextSelectionHandleType.collapsed)
            Positioned(
              top: 0,
              bottom: 0,
              left: type == TextSelectionHandleType.left ? 0 : inwardEdge,
              right: type == TextSelectionHandleType.right ? 0 : inwardEdge,
              child: const AbsorbPointer(),
            ),
          Positioned(
            left: inset.dx,
            top: inset.dy,
            child: _base.buildHandle(context, type, textLineHeight, onTap),
          ),
        ],
      ),
    );
  }
}
