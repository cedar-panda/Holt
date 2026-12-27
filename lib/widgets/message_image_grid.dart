import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'neural_generation_box.dart';

/// 已發送訊息的圖片（縮略圖，點開看原圖）。
/// 1 張：方形縮略圖；2 張：並排；3 張：一排三張；
/// 4 張以上：2×2，第 4 格若還有更多，蓋一層 `+N`。
/// `'generating'` 是生成中的佔位路徑，顯示動畫、不可點。
class MessageImageGrid extends StatelessWidget {
  static const double _gap = 4;
  static const double _radius = 14;
  static const double _singleDefaultRadius = 18;

  /// 單張縮略圖預設邊長與舒適上限（避免巨幅截圖撐滿半個螢幕）。
  static const double singleSize = 164;
  static const double _singleMaxWidth = 212;
  static const double _singleMaxScreenFraction = 0.54;
  static const double _singleMaxHeight = 256;
  static const double _singleMinSide = 104;

  /// 多張時每格的最大邊長。
  static const double cellSize = 72;

  /// 多張整組圖最多佔螢幕寬的比例。
  static const double _maxScreenFraction = 0.72;

  final List<String> paths;
  final ValueChanged<String>? onTap;
  final ValueChanged<String>? onLongPress;

  const MessageImageGrid({
    super.key,
    required this.paths,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();
    // ChatBubble 在 IntrinsicWidth 內量測：寬度必須是有限的固定值，
    // 不能用 LayoutBuilder（它不支援 intrinsic 量測）。
    final media = MediaQuery.of(context);
    final maxWidth = media.size.width * _maxScreenFraction;
    final dpr = media.devicePixelRatio;

    if (paths.length == 1) {
      final singleMaxW = math.min(
        _singleMaxWidth,
        media.size.width * _singleMaxScreenFraction,
      );
      final singleMaxH = math.min(_singleMaxHeight, media.size.height * 0.34);
      final cornerRadius = YanciTheme.bubbleRadius.clamp(
        14.0,
        _singleDefaultRadius + 4.0,
      );
      return _SingleMessageImageTile(
        path: paths.first,
        maxWidth: singleMaxW,
        maxHeight: singleMaxH,
        cornerRadius: cornerRadius,
        devicePixelRatio: dpr,
        onTap: onTap,
        onLongPress: onLongPress,
      );
    }

    final columns = paths.length == 3 ? 3 : 2;
    final shown = math.min(paths.length, 4);
    final cell = math.min(
      cellSize,
      (maxWidth - _gap * (columns - 1)) / columns,
    );
    final width = cell * columns + _gap * (columns - 1);
    final rowCount = (shown / columns).ceil();
    final more = paths.length - shown;
    final decodeWidth = (cell * dpr).round();

    final rows = <Widget>[];
    for (var r = 0; r < rowCount; r++) {
      final cells = <Widget>[];
      for (var c = 0; c < columns; c++) {
        final i = r * columns + c;
        if (i >= shown) break;
        if (c > 0) cells.add(const SizedBox(width: _gap));
        cells.add(
          SizedBox(
            width: cell,
            height: cell,
            child: _tile(
              paths[i],
              i,
              decodeWidth: decodeWidth,
              moreCount: (i == shown - 1 && more > 0) ? more : null,
            ),
          ),
        );
      }
      if (r > 0) rows.add(const SizedBox(height: _gap));
      rows.add(Row(mainAxisSize: MainAxisSize.min, children: cells));
    }

    return SizedBox(
      width: width,
      height: rowCount * cell + (rowCount - 1) * _gap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _tile(
    String path,
    int index, {
    required int decodeWidth,
    int? moreCount,
  }) {
    final generating = path == 'generating';
    Widget image = generating
        ? const NeuralGenerationBox()
        : Image.file(
            File(path),
            fit: BoxFit.cover,
            // 只按縮略圖尺寸解碼，九張大圖不會整張進記憶體。
            cacheWidth: decodeWidth,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => SizedBox(
              width: 96,
              height: 96,
              child: Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: YanciTheme.textSecondary.withValues(alpha: 0.45),
                ),
              ),
            ),
          );
    image = SizedBox.expand(child: image);
    if (moreCount != null) {
      // 不再整格壓黑＋大粗字：圖照常顯示，右下角一顆小膠囊標剩幾張。
      image = Stack(
        fit: StackFit.expand,
        children: [
          image,
          Positioned(
            right: 5,
            bottom: 5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.22),
                  width: 0.5,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  '+$moreCount',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.94),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.3,
                    height: 1.2,
                    fontFamily: YanciTheme.fontFamily,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: !generating && onTap != null,
      label: 'Image ${index + 1} of ${paths.length}',
      child: GestureDetector(
        key: ValueKey<String>('message-image-$index'),
        behavior: HitTestBehavior.opaque,
        onTap: generating || onTap == null ? null : () => onTap!(path),
        onLongPress: generating || onLongPress == null
            ? null
            : () => onLongPress!(path),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: image,
        ),
      ),
    );
  }
}

/// A single generated image keeps its decoded aspect ratio instead of being
/// forced into the square multi-image tile.
class _SingleMessageImageTile extends StatefulWidget {
  const _SingleMessageImageTile({
    required this.path,
    required this.maxWidth,
    required this.maxHeight,
    required this.cornerRadius,
    required this.devicePixelRatio,
    this.onTap,
    this.onLongPress,
  });

  final String path;
  final double maxWidth;
  final double maxHeight;
  final double cornerRadius;
  final double devicePixelRatio;
  final ValueChanged<String>? onTap;
  final ValueChanged<String>? onLongPress;

  @override
  State<_SingleMessageImageTile> createState() =>
      _SingleMessageImageTileState();
}

class _SingleMessageImageTileState extends State<_SingleMessageImageTile> {
  late Future<Size?> _sizeFuture;

  @override
  void initState() {
    super.initState();
    _sizeFuture = _resolveSize(widget.path);
  }

  @override
  void didUpdateWidget(covariant _SingleMessageImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _sizeFuture = _resolveSize(widget.path);
    }
  }

  Future<Size?> _resolveSize(String path) async {
    if (path == 'generating') return null;
    final provider = FileImage(File(path));
    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<Size?>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) {
          completer.complete(
            Size(info.image.width.toDouble(), info.image.height.toDouble()),
          );
        }
        stream.removeListener(listener);
      },
      onError: (Object _, StackTrace? _) {
        if (!completer.isCompleted) completer.complete(null);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(widget.cornerRadius);
    if (widget.path == 'generating') {
      final side = math.min(
        MessageImageGrid.singleSize,
        math.min(widget.maxWidth, widget.maxHeight),
      );
      return SizedBox(
        width: side,
        height: side,
        child: ClipRRect(
          borderRadius: borderRadius,
          child: const NeuralGenerationBox(),
        ),
      );
    }
    return FutureBuilder<Size?>(
      future: _sizeFuture,
      builder: (context, snapshot) {
        final original = snapshot.data;
        final fallbackSide = math.min(
          MessageImageGrid.singleSize,
          math.min(widget.maxWidth, widget.maxHeight),
        );
        final size = original == null || original.isEmpty
            ? Size(fallbackSide, fallbackSide)
            : _fitBalanced(original, widget.maxWidth, widget.maxHeight);
        final decodeWidth = math.max(
          1,
          (size.width * widget.devicePixelRatio).round(),
        );
        return SizedBox(
          width: size.width,
          height: size.height,
          child: _gesture(
            borderRadius: borderRadius,
            image: Image.file(
              File(widget.path),
              width: size.width,
              height: size.height,
              cacheWidth: decodeWidth,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => ColoredBox(
                color: YanciTheme.glassInputBg,
                child: Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: YanciTheme.textSecondary.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Size _fitBalanced(Size original, double maxWidth, double maxHeight) {
    final scale = math.min(
      maxWidth / original.width,
      maxHeight / original.height,
    );
    // Do not blow tiny icons up past 1.5x, but fit large photos cleanly into
    // the comfortable chat thumbnail envelope and clamp ultra-thin strips so
    // all four rounded corners always look balanced.
    final effectiveScale = math.min(scale, 1.5);
    final minW = math.min(MessageImageGrid._singleMinSide, maxWidth);
    final minH = math.min(MessageImageGrid._singleMinSide, maxHeight);
    final w = (original.width * effectiveScale).clamp(minW, maxWidth);
    final h = (original.height * effectiveScale).clamp(minH, maxHeight);
    return Size(w.toDouble(), h.toDouble());
  }

  Widget _gesture({required BorderRadius borderRadius, required Widget image}) {
    final isDark = YanciTheme.isDark;
    final frameColor = isDark
        ? Colors.white.withValues(alpha: 0.15)
        : Colors.black.withValues(alpha: 0.08);
    return Semantics(
      button: widget.onTap != null,
      label: 'Image 1 of 1',
      child: GestureDetector(
        key: const ValueKey<String>('message-image-0'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap == null ? null : () => widget.onTap!(widget.path),
        onLongPress: widget.onLongPress == null
            ? null
            : () => widget.onLongPress!(widget.path),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                border: Border.all(color: frameColor, width: 0.7),
              ),
              child: image,
            ),
          ),
        ),
      ),
    );
  }
}

/// 全螢幕看圖：多張可左右滑，可縮放、可保存目前這張。
class ImageGalleryViewer extends StatefulWidget {
  final List<String> paths;
  final int initialIndex;
  final ValueChanged<String> onSave;

  const ImageGalleryViewer({
    super.key,
    required this.paths,
    required this.initialIndex,
    required this.onSave,
  });

  @override
  State<ImageGalleryViewer> createState() => _ImageGalleryViewerState();
}

class _ImageGalleryViewerState extends State<ImageGalleryViewer> {
  static const double _pageGap = 20;

  late final PageController _controller;
  late int _index;
  bool _zoomed = false;
  int _pointers = 0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.paths.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setPointers(int count) {
    final wasPinching = _pointers > 1;
    _pointers = math.max(0, count);
    if (wasPinching != _pointers > 1) setState(() {});
  }

  void _stepPage(int step) {
    final target = _index + step;
    if (target < 0 || target >= widget.paths.length) return;
    unawaited(
      _controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// 往下拖放手和點一下可能連著來，只退一次。
  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.pop(context);
  }

  Widget _roundButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: const BoxDecoration(
          color: Colors.black54,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white70, size: 20),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 兩側各超出一點，頁與頁之間才有縫，圖片本身仍貼齊螢幕邊。
          Positioned(
            left: -_pageGap / 2,
            right: -_pageGap / 2,
            top: 0,
            bottom: 0,
            child: Listener(
              onPointerDown: (_) => _setPointers(_pointers + 1),
              onPointerUp: (_) => _setPointers(_pointers - 1),
              onPointerCancel: (_) => _setPointers(_pointers - 1),
              child: PageView.builder(
                key: const ValueKey<String>('image-gallery-page-view'),
                controller: _controller,
                // 放大或兩指縮放時橫向手勢歸圖片，不翻頁。
                physics: _zoomed || _pointers > 1
                    ? const NeverScrollableScrollPhysics()
                    : null,
                allowImplicitScrolling: true,
                itemCount: widget.paths.length,
                onPageChanged: (i) => setState(() {
                  _index = i;
                  _zoomed = false;
                }),
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _pageGap / 2),
                  child: _GalleryPage(
                    path: widget.paths[i],
                    current: i == _index,
                    onZoomChanged: (zoomed) {
                      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                    },
                    onSwipePast: _stepPage,
                    onClose: _close,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: padding.top + 8,
            right: 16,
            child: Row(
              children: [
                _roundButton(
                  Icons.save_alt_rounded,
                  () => widget.onSave(widget.paths[_index]),
                ),
                const SizedBox(width: 12),
                _roundButton(Icons.close_rounded, _close),
              ],
            ),
          ),
          if (widget.paths.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: padding.bottom + 20,
              child: IgnorePointer(
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: Text(
                        '${_index + 1}/${widget.paths.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 看圖的一頁，手感照 iPhone 相簿：寬度貼齊螢幕、比螢幕長的可以上下捲，
/// 點兩下放大或還原，往下拖關掉，放大後拖過邊緣翻到下一張。
class _GalleryPage extends StatefulWidget {
  const _GalleryPage({
    required this.path,
    required this.current,
    required this.onZoomChanged,
    required this.onSwipePast,
    required this.onClose,
  });

  final String path;
  final bool current;
  final ValueChanged<bool> onZoomChanged;

  /// -1 上一張、1 下一張。
  final ValueChanged<int> onSwipePast;
  final VoidCallback onClose;

  @override
  State<_GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<_GalleryPage>
    with SingleTickerProviderStateMixin {
  static const double _doubleTapScale = 2.5;
  static const double _swipePastDistance = 60;
  static const double _dismissDistance = 110;
  static const double _dismissVelocity = 700;

  final TransformationController _transform = TransformationController();
  final GlobalKey _contentKey = GlobalKey();
  late final AnimationController _zoomCtrl;
  Animation<Matrix4>? _zoomAnimation;
  Offset _doubleTapAt = Offset.zero;

  /// 放大時已經在邊緣，還繼續往外拖了多少。
  double _past = 0;
  Offset _drag = Offset.zero;
  bool _dragging = false;

  double get _scale => _transform.value.getMaxScaleOnAxis();
  bool get _zoomed => _scale > 1.01;

  @override
  void initState() {
    super.initState();
    _zoomCtrl =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final animation = _zoomAnimation;
          if (animation != null) _transform.value = animation.value;
        });
    _transform.addListener(() {
      if (widget.current) widget.onZoomChanged(_zoomed);
    });
  }

  @override
  void didUpdateWidget(covariant _GalleryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 翻走之後還原，翻回來是原本大小。
    if (oldWidget.current && !widget.current) {
      _zoomCtrl.stop();
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _zoomCtrl.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final Matrix4 target;
    if (_zoomed) {
      target = Matrix4.identity();
    } else {
      final scene = _transform.toScene(_doubleTapAt);
      target = Matrix4.identity()
        ..translateByDouble(
          _doubleTapAt.dx - scene.dx * _doubleTapScale,
          _doubleTapAt.dy - scene.dy * _doubleTapScale,
          0,
          1,
        )
        ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
    }
    _zoomAnimation = Matrix4Tween(
      begin: _transform.value,
      end: target,
    ).animate(CurvedAnimation(parent: _zoomCtrl, curve: Curves.easeOutCubic));
    unawaited(_zoomCtrl.forward(from: 0));
  }

  void _onPanUpdate(ScaleUpdateDetails details, Size view) {
    final delta = details.focalPointDelta;
    if (details.pointerCount != 1) {
      _past = 0;
      return;
    }
    if (_zoomed) {
      final left = _transform.value.getTranslation().x;
      final atEdge = delta.dx > 0
          ? left >= -0.5
          : left <= view.width * (1 - _scale) + 0.5;
      _past = atEdge ? _past + delta.dx : 0;
      return;
    }
    // 比螢幕長的圖，上下拖是在看圖，不關。
    final contentHeight = _contentKey.currentContext?.size?.height ?? 0;
    if (contentHeight > view.height + 1) return;
    final next = _drag + delta;
    setState(() {
      _dragging = true;
      _drag = Offset(next.dx, math.max(0, next.dy));
    });
  }

  void _onPanEnd(ScaleEndDetails details) {
    if (_past.abs() > _swipePastDistance) {
      widget.onSwipePast(_past > 0 ? -1 : 1);
    }
    _past = 0;
    if (!_dragging) return;
    if (_drag.dy > _dismissDistance ||
        details.velocity.pixelsPerSecond.dy > _dismissVelocity) {
      widget.onClose();
      return;
    }
    setState(() {
      _dragging = false;
      _drag = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.file(
      File(widget.path),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, _, _) => const Icon(
        Icons.broken_image_outlined,
        color: Colors.white38,
        size: 48,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final view = constraints.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
          onDoubleTap: _toggleZoom,
          child: AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_drag.dx, _drag.dy, 0),
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: 1,
              maxScale: 6,
              onInteractionUpdate: (details) => _onPanUpdate(details, view),
              onInteractionEnd: _onPanEnd,
              child: KeyedSubtree(
                key: _contentKey,
                // 橫著的螢幕（桌面、平板橫放）貼寬會把直圖撐得太大，整張放進去。
                child: view.width > view.height
                    ? SizedBox.fromSize(size: view, child: image)
                    : ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: view.width,
                          maxWidth: view.width,
                          minHeight: view.height,
                        ),
                        child: Center(
                          child: SizedBox(width: view.width, child: image),
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
