import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 清單項目被刪掉時：字散成細塵飄走，空出來的位置收起，下面的頂上來。
///
/// 資料由呼叫端在 [duration] 之後拿掉；項目可能正好捲在畫面外沒有建立，
/// 不能靠這裡回呼。
class DissolveOut extends StatefulWidget {
  const DissolveOut({super.key, required this.dissolving, required this.child});

  static const Duration duration = Duration(milliseconds: 820);

  final bool dissolving;
  final Widget child;

  @override
  State<DissolveOut> createState() => _DissolveOutState();
}

class _DissolveOutState extends State<DissolveOut>
    with SingleTickerProviderStateMixin {
  static const Interval _collapse = Interval(
    0.58,
    1,
    curve: Curves.easeInOutCubic,
  );

  final GlobalKey _boundaryKey = GlobalKey();
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: DissolveOut.duration,
    value: widget.dissolving ? 1 : 0,
  );
  _Dust? _dust;

  @override
  void didUpdateWidget(DissolveOut oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.dissolving == oldWidget.dissolving) return;
    if (!widget.dissolving) {
      _controller.value = 0;
      _clearDust();
      return;
    }
    // 等這一幀畫完再拍，畫面才是乾淨的。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.dissolving) return;
      final boundary = _boundaryKey.currentContext?.findRenderObject();
      if (boundary is RenderRepaintBoundary &&
          !MediaQuery.disableAnimationsOf(context)) {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        try {
          final image = boundary.toImageSync(pixelRatio: ratio);
          final boundarySize = Size(boundary.size.width, boundary.size.height);
          setState(
            () => _dust = _Dust(
              image: image,
              size: boundarySize,
              pixelRatio: ratio,
            ),
          );
        } catch (_) {
          // 清單預先建好、還沒畫過的項目沒有畫面可拍；反正看不到，只收起位置。
        }
      }
      _controller.forward(from: 0);
    });
  }

  void _clearDust() {
    _dust?.image.dispose();
    _dust = null;
  }

  @override
  void dispose() {
    _controller.dispose();
    _clearDust();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dust = _dust;
    return AnimatedBuilder(
      animation: _controller,
      child: RepaintBoundary(key: _boundaryKey, child: widget.child),
      builder: (context, child) {
        if (_controller.isDismissed) return child!;
        return IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1 - _collapse.transform(_controller.value),
            child: dust == null
                ? Opacity(opacity: 1 - _controller.value, child: child)
                : SizedBox.fromSize(
                    size: dust.size,
                    child: CustomPaint(
                      painter: _DustPainter(dust, _controller),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// 把截圖切成小格，每格各有自己的飄散方向。
class _Dust {
  _Dust({required this.image, required this.size, required this.pixelRatio}) {
    // 長記憶放大格子，格數封頂，才不會一次畫上萬片。
    final cell = math.max(
      _minCell,
      math.sqrt(size.width * size.height / _maxCells),
    );
    final columns = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    final random = math.Random(7);
    count = columns * rows;
    origins = Float32List(count * 2);
    drift = Float32List(count * 3);
    rects = Float32List(count * 4);
    var i = 0;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++, i++) {
        final x = column * cell;
        final y = row * cell;
        origins[i * 2] = x;
        origins[i * 2 + 1] = y;
        rects[i * 4] = x * pixelRatio;
        rects[i * 4 + 1] = y * pixelRatio;
        rects[i * 4 + 2] = math.min((x + cell) * pixelRatio, image.width * 1.0);
        rects[i * 4 + 3] = math.min(
          (y + cell) * pixelRatio,
          image.height * 1.0,
        );
        drift[i * 3] = 10 + random.nextDouble() * 34;
        drift[i * 3 + 1] = -(6 + random.nextDouble() * 26);
        // 從左往右散，摻一點隨機才不會像一道直線掃過去。
        drift[i * 3 + 2] = x / size.width * 0.32 + random.nextDouble() * 0.16;
      }
    }
  }

  static const double _minCell = 2.4;
  static const double _maxCells = 5200;

  final ui.Image image;
  final Size size;
  final double pixelRatio;
  late final int count;
  late final Float32List origins;
  late final Float32List drift;
  late final Float32List rects;
}

class _DustPainter extends CustomPainter {
  _DustPainter(this.dust, this.progress) : super(repaint: progress);

  /// 一格從開始飄到完全消失佔的比例；加上最晚起飛的 0.48 剛好在 0.9 前散完。
  static const double _lifetime = 0.42;

  final _Dust dust;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final transforms = Float32List(dust.count * 4);
    final colors = Int32List(dust.count);
    for (var i = 0; i < dust.count; i++) {
      final local = ((progress.value - dust.drift[i * 3 + 2]) / _lifetime)
          .clamp(0.0, 1.0);
      final travel = local * local;
      transforms[i * 4] = (1 - local * 0.5) / dust.pixelRatio;
      transforms[i * 4 + 2] = dust.origins[i * 2] + dust.drift[i * 3] * travel;
      transforms[i * 4 + 3] =
          dust.origins[i * 2 + 1] + dust.drift[i * 3 + 1] * travel;
      colors[i] = ((1 - local) * 255).round() << 24 | 0x00FFFFFF;
    }
    canvas.drawRawAtlas(
      dust.image,
      transforms,
      dust.rects,
      colors,
      BlendMode.modulate,
      null,
      Paint(),
    );
  }

  @override
  bool shouldRepaint(_DustPainter oldDelegate) => oldDelegate.dust != dust;
}
