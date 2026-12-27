import 'package:flutter/material.dart';

/// 跟 [IndexedStack] 一樣讓每一頁都活著，換頁跟開屏進首頁同一種感覺：
/// 舊頁原地淡掉、新頁原地浮現，誰都不位移。背景用同一個 [duration] 一起淡。
class TabTransitionStack extends StatefulWidget {
  const TabTransitionStack({
    super.key,
    required this.index,
    required this.children,
  });

  static const Duration duration = Duration(milliseconds: 520);

  final int index;
  final List<Widget> children;

  @override
  State<TabTransitionStack> createState() => _TabTransitionStackState();
}

class _TabTransitionStackState extends State<TabTransitionStack>
    with SingleTickerProviderStateMixin {
  /// 舊頁先退、新頁才亮，兩頁的字不會疊在一起糊掉。
  static const Interval _leaveFade = Interval(0, 0.42, curve: Curves.easeIn);
  static const Interval _enterFade = Interval(0.32, 1, curve: Curves.easeInOut);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: TabTransitionStack.duration,
    value: 1,
  )..addStatusListener(_onStatus);

  /// 正在退場的那頁；沒有在切換時是 null。
  int? _leaving;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _leaving != null) {
      setState(() => _leaving = null);
    }
  }

  @override
  void didUpdateWidget(TabTransitionStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    _leaving = null;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    _leaving = oldWidget.index;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildPage(int i) {
    final active = i == widget.index;
    final leaving = i == _leaving;
    return Offstage(
      offstage: !active && !leaving,
      child: IgnorePointer(
        ignoring: !active,
        child: ExcludeFocus(
          excluding: !active,
          child: AnimatedBuilder(
            animation: _controller,
            child: RepaintBoundary(child: widget.children[i]),
            builder: (context, child) {
              final t = _controller.value;
              return Opacity(
                opacity: leaving
                    ? 1 - _leaveFade.transform(t)
                    : _enterFade.transform(t),
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (var i = 0; i < widget.children.length; i++) _buildPage(i),
    ],
  );
}
