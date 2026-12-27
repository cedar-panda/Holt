import 'package:flutter/material.dart';

import '../models/message_extras.dart';
import '../theme/app_theme.dart';

/// 「回覆」的彎箭頭。用畫的：字型裡的 ⤶ 只有細的一種，加粗沒有作用。
class ReplyArrow extends StatelessWidget {
  const ReplyArrow({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _ReplyArrowPainter(color));
}

class _ReplyArrowPainter extends CustomPainter {
  const _ReplyArrowPainter(this.color);

  static const double _strokeRatio = 0.12;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final path = Path()
      ..moveTo(unit * 0.84, unit * 0.16)
      ..lineTo(unit * 0.84, unit * 0.42)
      ..quadraticBezierTo(unit * 0.84, unit * 0.64, unit * 0.62, unit * 0.64)
      ..lineTo(unit * 0.16, unit * 0.64)
      ..moveTo(unit * 0.38, unit * 0.42)
      ..lineTo(unit * 0.16, unit * 0.64)
      ..lineTo(unit * 0.38, unit * 0.86);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * _strokeRatio
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_ReplyArrowPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 引用的那一句：彎箭頭＋一行小字。輸入框上方與已送出的氣泡上方共用。
class MessageQuoteLine extends StatelessWidget {
  const MessageQuoteLine({super.key, required this.quote, this.color});

  final MessageQuote quote;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? YanciTheme.textSecondary.withValues(alpha: 0.72);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ReplyArrow(size: 12, color: ink),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            quote.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: YanciTheme.bodySmall.copyWith(fontSize: 11.5, color: ink),
          ),
        ),
      ],
    );
  }
}
