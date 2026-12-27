import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'scroll_edge_fade.dart';

/// 長頁共用：內容滑到標題列下方時頂部漸隱，不硬切。
/// 自己持有 ScrollController，交給 [builder] 掛到可捲動元件上。
/// 需要有界高度（放在 Expanded 之類裡面）。
class FadedScrollBody extends StatefulWidget {
  const FadedScrollBody({
    super.key,
    required this.builder,
    this.topExtent = defaultTopExtent,
    this.showMoreHint = false,
  });

  static const double defaultTopExtent = 36;

  final Widget Function(ScrollController controller) builder;
  final double topExtent;

  /// 下面還有內容時，底部浮一顆往下的箭頭；滑到底就消失。
  final bool showMoreHint;

  @override
  State<FadedScrollBody> createState() => _FadedScrollBodyState();
}

class _FadedScrollBodyState extends State<FadedScrollBody> {
  /// 剩這麼一點就當作到底了，不為了幾像素留白叫人往下滑。
  static const double _hintThreshold = 48;

  final ScrollController _controller = ScrollController();
  bool _hasMore = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _syncHint(ScrollMetrics metrics) {
    final hasMore = metrics.extentAfter > _hintThreshold;
    if (metrics.axis == Axis.vertical && hasMore != _hasMore) {
      setState(() => _hasMore = hasMore);
    }
    return false;
  }

  void _scrollDown() {
    final position = _controller.position;
    final target = (position.pixels + position.viewportDimension * 0.75).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(target);
      return;
    }
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = ScrollEdgeFade(
      controller: _controller,
      topExtent: widget.topExtent,
      // 有箭頭時底部跟著淡掉，內容不會壓在箭頭後面；沒有就只淡頂部。
      bottomExtent: widget.showMoreHint ? 64 : 0,
      blurSigma: 0, // 純 alpha 漸隱，自訂背景圖上不留色塊。
      child: widget.builder(_controller),
    );
    if (!widget.showMoreHint) return body;
    // 內容展開收合時不會有捲動事件，尺寸變化要另外聽。
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) =>
          notification.depth == 0 && _syncHint(notification.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) =>
            notification.depth == 0 && _syncHint(notification.metrics),
        child: Stack(
          fit: StackFit.expand,
          children: [
            body,
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: _MoreBelowButton(visible: _hasMore, onTap: _scrollDown),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreBelowButton extends StatelessWidget {
  const _MoreBelowButton({required this.visible, required this.onTap});

  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: Center(
            child: Material(
              color: Color.alphaBlend(
                YanciTheme.accent.withValues(alpha: 0.14),
                YanciTheme.surfacePanel,
              ),
              shape: CircleBorder(
                side: BorderSide(
                  color: YanciTheme.accent.withValues(alpha: 0.4),
                  width: 0.8,
                ),
              ),
              child: IconButton(
                key: const ValueKey('settings-more-below'),
                tooltip: L.pick(en: 'More below', zhTW: '下面還有', zhCN: '下面还有'),
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                padding: EdgeInsets.zero,
                onPressed: onTap,
                icon: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 26,
                  color: YanciTheme.accent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
