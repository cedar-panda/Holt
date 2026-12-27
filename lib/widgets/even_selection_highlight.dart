import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 選字的底色與光標顏色。
///
/// Flutter 預設照每一段字型各自的高度畫底色；中文手寫體缺韓文、標點時會換
/// 字型，同一行就高高低低。這裡關掉它的底色，改成整行同高、同一行接成一塊。
/// 要放在 [SelectionArea] 外面（光標才吃得到顏色），[highlight] 包住裡面的字。
class SelectionInk extends StatelessWidget {
  const SelectionInk({super.key, required this.ink, required this.child});

  final Color ink;
  final Widget child;

  static Widget highlight({required Color ink, required Widget child}) =>
      _EvenHighlight(color: ink.withValues(alpha: 0.26), child: child);

  @override
  Widget build(BuildContext context) => CupertinoTheme(
    data: CupertinoThemeData(primaryColor: ink, selectionHandleColor: ink),
    child: TextSelectionTheme(
      data: TextSelectionThemeData(
        selectionColor: Colors.transparent,
        selectionHandleColor: ink,
        cursorColor: ink,
      ),
      child: child,
    ),
  );
}

class _EvenHighlight extends SingleChildRenderObjectWidget {
  const _EvenHighlight({required this.color, required super.child});

  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderEvenHighlight(color);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderEvenHighlight renderObject,
  ) => renderObject.color = color;
}

class _RenderEvenHighlight extends RenderProxyBox {
  _RenderEvenHighlight(this._color);

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paint = Paint()..color = _color;
    void visit(RenderObject node) {
      if (node is RenderParagraph) {
        // 段落的選取範圍只有這個 getter 拿得到，框架標成測試用但沒有別的路。
        // ignore: invalid_use_of_visible_for_testing_member
        final selections = node.selections;
        if (selections.isNotEmpty) {
          final toHere = node.getTransformTo(this);
          for (final selection in selections) {
            for (final rect in evenSelectionRects(
              node.getBoxesForSelection(
                selection,
                boxHeightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
              ),
            )) {
              context.canvas.drawRect(
                MatrixUtils.transformRect(toHere, rect).shift(offset),
                paint,
              );
            }
          }
        }
      }
      node.visitChildren(visit);
    }

    final child = this.child;
    if (child != null) visit(child);
    super.paint(context, offset);
  }
}

/// 同一行相鄰的框接成一塊；不接的話半透明底色在交界會疊出一條深線。
@visibleForTesting
List<Rect> evenSelectionRects(List<ui.TextBox> boxes) {
  const tolerance = 1.0;
  final rects = <Rect>[];
  for (final box in boxes) {
    final rect = box.toRect();
    if (rect.isEmpty) continue;
    final last = rects.isEmpty ? null : rects.last;
    final sameLine =
        last != null &&
        (rect.top - last.top).abs() < tolerance &&
        (rect.bottom - last.bottom).abs() < tolerance;
    final touching =
        last != null &&
        rect.left - last.right < tolerance &&
        last.left - rect.right < tolerance;
    if (sameLine && touching) {
      rects.last = last.expandToInclude(rect);
    } else {
      rects.add(rect);
    }
  }
  return rects;
}
