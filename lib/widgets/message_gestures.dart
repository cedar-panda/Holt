import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'message_quote_line.dart';

/// 包在整則訊息外面：右滑引用（頭像跟著一起走）、雙擊切換時間。
///
/// 雙擊用 [Listener] 自己數，不進手勢競技場：用 onDoubleTap 的話，氣泡裡的
/// 播放鍵、連結每次單擊都得多等 300ms 才有反應。
class MessageGestures extends StatefulWidget {
  const MessageGestures({
    super.key,
    required this.onReply,
    required this.onDoubleTap,
    required this.child,
    this.arrowColor,
  });

  final VoidCallback? onReply;
  final VoidCallback onDoubleTap;
  final Widget child;

  /// 右滑時露出的箭頭；null＝主題字色。
  final Color? arrowColor;

  @override
  State<MessageGestures> createState() => _MessageGesturesState();
}

class _MessageGesturesState extends State<MessageGestures>
    with SingleTickerProviderStateMixin {
  static const double _maxShift = 76;
  static const double _triggerShift = 52;
  static const double _tapSlop = 18;
  static const Duration _maxTapHold = Duration(milliseconds: 260);

  /// 數值就是位移的像素；多數氣泡從沒被滑過，滑了才建立。
  AnimationController? _shift;
  bool _armed = false;

  Offset? _downAt;
  Duration _downTime = Duration.zero;
  Offset? _lastTapAt;
  Duration _lastTapTime = Duration.zero;

  @override
  void dispose() {
    _shift?.dispose();
    super.dispose();
  }

  void _onPointerUp(PointerUpEvent event) {
    final downAt = _downAt;
    if (downAt == null) return;
    final isTap =
        (event.position - downAt).distance < _tapSlop &&
        event.timeStamp - _downTime < _maxTapHold;
    final lastTapAt = _lastTapAt;
    if (isTap &&
        lastTapAt != null &&
        (event.position - lastTapAt).distance < _tapSlop * 2 &&
        event.timeStamp - _lastTapTime < kDoubleTapTimeout) {
      _lastTapAt = null;
      HapticFeedback.selectionClick();
      widget.onDoubleTap();
      return;
    }
    _lastTapAt = isTap ? event.position : null;
    _lastTapTime = event.timeStamp;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final shift = _shift ??= AnimationController(
      vsync: this,
      upperBound: _maxShift,
      duration: const Duration(milliseconds: 200),
    )..addListener(() => setState(() {}));
    shift.value += details.delta.dx;
    final armed = shift.value >= _triggerShift;
    if (armed && !_armed) HapticFeedback.lightImpact();
    _armed = armed;
  }

  void _onDragEnd() {
    if (_armed) widget.onReply!();
    _armed = false;
    if (MediaQuery.disableAnimationsOf(context)) {
      _shift?.value = 0;
    } else {
      _shift?.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shift = _shift?.value ?? 0;
    final canReply = widget.onReply != null;
    return Listener(
      onPointerDown: (event) {
        _downAt = event.position;
        _downTime = event.timeStamp;
      },
      onPointerUp: _onPointerUp,
      child: GestureDetector(
        onHorizontalDragUpdate: canReply ? _onDragUpdate : null,
        onHorizontalDragEnd: canReply ? (_) => _onDragEnd() : null,
        onHorizontalDragCancel: canReply
            ? () {
                _armed = false;
                _onDragEnd();
              }
            : null,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Transform.translate(offset: Offset(shift, 0), child: widget.child),
            if (shift > 0)
              Positioned(
                left: 14,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Opacity(
                      opacity: (shift / _triggerShift).clamp(0.0, 1.0),
                      child: ReplyArrow(
                        size: 20,
                        color: (widget.arrowColor ?? YanciTheme.textPrimary)
                            .withValues(alpha: _armed ? 1 : 0.6),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
