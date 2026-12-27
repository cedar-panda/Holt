import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

class HoltQrCode extends StatefulWidget {
  const HoltQrCode({super.key, required this.data, this.size = 232});

  final String data;
  final double size;

  @override
  State<HoltQrCode> createState() => _HoltQrCodeState();
}

class _HoltQrCodeState extends State<HoltQrCode> {
  late QrImage _image = _encode(widget.data);

  static QrImage _encode(String data) => QrImage(
    QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    ),
  );

  @override
  void didUpdateWidget(covariant HoltQrCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _image = _encode(widget.data);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'QR code',
      image: true,
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _QrPainter(_image, widget.data),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image, this.data);

  final QrImage image;
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    const quietZone = 4;
    final cell = size.shortestSide / (image.moduleCount + quietZone * 2);
    final paint = Paint()..color = Colors.black;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (column + quietZone) * cell,
            (row + quietZone) * cell,
            cell.ceilToDouble(),
            cell.ceilToDouble(),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.data != data;
}
