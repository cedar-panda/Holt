import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 全 app 的頁面轉場：新頁從手指點的地方長出來，返回時縮回同一處，
/// 後面那頁同時從稍微退遠、壓暗的位置靠回來。
/// 掛在 ThemeData.pageTransitionsTheme，所有 MaterialPageRoute 自動套用。
///
/// iOS 右滑返回時整張頁面變成圓角卡片跟著手指走。
/// 要保持一致，頁面一律用 MaterialPageRoute，不要用 CupertinoPageRoute。
class HoltPageTransitionsBuilder extends PageTransitionsBuilder {
  const HoltPageTransitionsBuilder();

  static const PageTransitionsTheme theme = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: HoltPageTransitionsBuilder(),
      TargetPlatform.macOS: HoltPageTransitionsBuilder(),
      TargetPlatform.windows: HoltPageTransitionsBuilder(),
      TargetPlatform.linux: HoltPageTransitionsBuilder(),
      TargetPlatform.iOS: HoltPageTransitionsBuilder(),
    },
  );

  @override
  Duration get transitionDuration => const Duration(milliseconds: 380);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 420);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    var page = child;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final swiping =
        Theme.of(context).platform == TargetPlatform.iOS &&
        route.popGestureInProgress;
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      // 系統元件只負責右滑手勢，動作由 _GrowFromTouch 畫；餵固定值它就不動。
      // 減少動態時才用系統原本的平移。
      final systemSlide = swiping && reduceMotion;
      page = CupertinoRouteTransitionMixin.buildPageTransitions<T>(
        route,
        context,
        systemSlide ? animation : kAlwaysCompleteAnimation,
        systemSlide ? secondaryAnimation : kAlwaysDismissedAnimation,
        child,
      );
    }
    if (reduceMotion) return page;
    return _GrowFromTouch(
      animation: animation,
      covered: secondaryAnimation,
      swiping: swiping,
      hold: route is PreparedPageRoute<T> ? route._hold : null,
      child: page,
    );
  }
}

/// 內容要先載入的頁面（聊天）用這個：推進來後先停在幾乎透明的狀態，
/// 頁面自己呼叫 [revealPreparedPage] 才開始長出來，背景和內容一起到。
/// 超過 [_EntranceHold.longest] 還沒備好就照常進場，不讓點擊像沒反應。
class PreparedPageRoute<T> extends MaterialPageRoute<T> {
  PreparedPageRoute({required super.builder, super.settings});

  final _EntranceHold _hold = _EntranceHold();

  @override
  Simulation? createSimulation({required bool forward}) =>
      forward ? _HeldEntrance(_hold, transitionDuration) : null;
}

const bool _logHoldTime = bool.fromEnvironment(
  'HOLT_ENABLE_DEVELOPER_DIAGNOSTICS',
  defaultValue: kDebugMode,
);

class _EntranceHold {
  static const Duration longest = Duration(milliseconds: 450);

  bool released = false;
}

class _HeldEntrance extends Simulation {
  _HeldEntrance(this._hold, Duration duration)
    : _seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;

  static final double _longestSeconds =
      _EntranceHold.longest.inMicroseconds / Duration.microsecondsPerSecond;

  final _EntranceHold _hold;
  final double _seconds;
  double? _startedAt;

  @override
  double x(double time) {
    if (!_hold.released && time < _longestSeconds) return 0;
    _hold.released = true;
    // 從放行後的第一幀起算：備內容時掉的幀不會吃掉動畫開頭。
    if (_startedAt == null && _logHoldTime) {
      debugPrint('Page prepared in ${(time * 1000).round()} ms');
    }
    final startedAt = _startedAt ??= time;
    return ((time - startedAt) / _seconds).clamp(0.0, 1.0);
  }

  @override
  double dx(double time) => 0;

  @override
  bool isDone(double time) {
    final startedAt = _startedAt;
    return startedAt != null && time - startedAt >= _seconds;
  }
}

_EntranceHold? _holdOf(BuildContext context) =>
    context.findAncestorWidgetOfExactType<_GrowFromTouch>()?.hold;

/// 內容已經 setState 之後呼叫：等它排好版、捲到底，再讓頁面長出來。
/// 不在等候中的頁面只等排版完成。
Future<void> revealPreparedPage(BuildContext context) async {
  final hold = _holdOf(context);
  final binding = WidgetsBinding.instance;
  await binding.endOfFrame;
  if (hold == null || hold.released) return;
  // 長訊息的高度要再一兩幀才穩定，捲到底也跟著補跳。
  await binding.endOfFrame;
  await binding.endOfFrame;
  hold.released = true;
}

/// 這一頁是不是還在長出來。動畫後段肉眼已經看不出在動，不用等到最後一幀。
bool _isEntering(Animation<double> animation) =>
    animation.status == AnimationStatus.forward && animation.value < 0.6;

/// 不用 ModalRoute.of：那會讓整頁在每次開關彈窗時跟著重建。
Animation<double>? _entranceOf(BuildContext context) =>
    context.findAncestorWidgetOfExactType<_GrowFromTouch>()?.animation;

/// 等這一頁進場看起來到位。第一次排版很重的內容（整串訊息）等這個再放上來，
/// 才不會卡在動畫中間。沒有進場動畫、已經到位、或頁面還在等內容
/// （[PreparedPageRoute]）就立刻完成。
Future<void> pageEntranceSettled(BuildContext context) {
  final animation = _entranceOf(context);
  if (animation == null ||
      !_isEntering(animation) ||
      _holdOf(context)?.released == false) {
    return Future<void>.value();
  }
  final settled = Completer<void>();
  void check() {
    if (_isEntering(animation)) return;
    animation.removeListener(check);
    settled.complete();
  }

  animation.addListener(check);
  return settled.future;
}

/// 頁面到位後還沒載完才出現的轉圈，進場途中不閃一下。
class PageLoadingIndicator extends StatelessWidget {
  const PageLoadingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    const indicator = Center(child: CircularProgressIndicator());
    final animation = _entranceOf(context);
    if (animation == null) return indicator;
    return AnimatedBuilder(
      animation: animation,
      child: indicator,
      builder: (context, child) =>
          _isEntering(animation) ? const SizedBox.shrink() : child!,
    );
  }
}

/// 最後一次按下的位置。進頁面的動作幾乎都由點按觸發，記在這裡就不用
/// 每個按鈕各自把座標傳進路由。
abstract final class _LastTouch {
  /// 超過這個時間就不算是這次點出來的（例如通知帶進來的頁面）。
  static const Duration _freshFor = Duration(seconds: 2);

  static bool _listening = false;
  static Offset _position = Offset.zero;
  static DateTime? _at;

  static void listen() {
    if (_listening) return;
    _listening = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is! PointerDownEvent) return;
      _position = event.position;
      _at = DateTime.now();
    });
  }

  static Alignment alignmentIn(Size size) {
    final at = _at;
    if (at == null ||
        size.isEmpty ||
        DateTime.now().difference(at) > _freshFor) {
      return Alignment.center;
    }
    return Alignment(
      (_position.dx / size.width * 2 - 1).clamp(-1.0, 1.0),
      (_position.dy / size.height * 2 - 1).clamp(-1.0, 1.0),
    );
  }
}

class _GrowFromTouch extends StatefulWidget {
  const _GrowFromTouch({
    required this.animation,
    required this.covered,
    required this.swiping,
    required this.hold,
    required this.child,
  });

  final Animation<double> animation;

  /// 上面又蓋了一頁：1＝完全蓋住。那頁離開時這裡從 1 回到 0。
  final Animation<double> covered;
  final bool swiping;
  final _EntranceHold? hold;
  final Widget child;

  @override
  State<_GrowFromTouch> createState() => _GrowFromTouchState();
}

class _GrowFromTouchState extends State<_GrowFromTouch> {
  static const double _startScale = 0.9;
  static const double _startRadius = 36;

  /// 透明度 0 會整個跳過繪製；留這一點點，第一次繪製就在動畫開始前做完。
  static const double _startOpacity = 1 / 255;
  static const Curve _curve = Cubic(0.2, 0.8, 0.2, 1);

  /// 返回：先看得出頁面在縮，走到一半才開始淡，不是一下就不見。
  static const Curve _leaveCurve = Cubic(0.3, 0.55, 0.2, 1);
  static const double _leaveScale = 0.84;
  static const double _fadeFrom = 0.32;

  /// 右滑：卡片略縮，圓角在剛離開邊緣時就長滿。
  static const double _swipeShrink = 0.05;
  static const double _swipeRadius = 44;
  static const double _swipeRadiusBy = 0.06;

  /// 被蓋住的那頁退多遠、壓多暗、右滑時往左讓多少。
  static const double _behindScale = 0.95;
  static const double _behindDim = 0.16;
  static const double _behindShift = 0.16;

  Alignment? _origin;
  late CurvedAnimation _curved;

  /// 進場走完過；還沒到位就返回時沿用進場的樣子倒著走，中途不跳。
  bool _settled = false;

  @override
  void initState() {
    super.initState();
    _LastTouch.listen();
    _curved = _curvedFrom(widget.animation);
  }

  static CurvedAnimation _curvedFrom(Animation<double> parent) =>
      CurvedAnimation(
        parent: parent,
        curve: _curve,
        reverseCurve: _leaveCurve.flipped,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 只取進場那一次，返回才會縮回原來的按鈕。
    _origin ??= _LastTouch.alignmentIn(MediaQuery.sizeOf(context));
  }

  @override
  void didUpdateWidget(_GrowFromTouch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation == widget.animation) return;
    _curved.dispose();
    _curved = _curvedFrom(widget.animation);
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  /// 這一頁自己進出時的樣子。
  ({double opacity, double scale, double radius, double shift, double lift})
  _own() {
    if (widget.swiping) {
      final gone = 1 - widget.animation.value;
      return (
        opacity: 1,
        scale: 1 - _swipeShrink * gone,
        radius: _swipeRadius * (gone / _swipeRadiusBy).clamp(0.0, 1.0),
        shift: gone,
        lift: gone > 0 ? 1 - gone : 0,
      );
    }
    final t = _curved.value;
    if (_settled && widget.animation.status == AnimationStatus.reverse) {
      final gone = 1 - t;
      return (
        opacity: 1 - ((gone - _fadeFrom) / (1 - _fadeFrom)).clamp(0.0, 1.0),
        scale: 1 - (1 - _leaveScale) * gone,
        radius: _startRadius * (gone * 3).clamp(0.0, 1.0),
        shift: 0,
        lift: gone > 0 ? 1 - gone : 0,
      );
    }
    return (
      opacity: t.clamp(_startOpacity, 1.0),
      scale: _startScale + (1 - _startScale) * t,
      radius: _startRadius * (1 - t),
      shift: 0,
      lift: 0,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_curved, widget.covered]),
    child: widget.child,
    builder: (context, child) {
      if (widget.animation.isCompleted) _settled = true;
      final own = _own();
      final covered = widget.swiping
          ? widget.covered.value
          // 前後對稱的曲線：蓋上去到一半就返回也不會跳。
          : Curves.easeInOut.transform(widget.covered.value);
      final width = MediaQuery.sizeOf(context).width;
      final scale = own.scale * (1 - (1 - _behindScale) * covered);
      final moving = own.shift > 0 || covered > 0;
      // 層數固定不變：中途換結構會讓整頁重建，捲動位置和輸入框都會掉。
      return Opacity(
        opacity: own.opacity,
        child: Transform(
          alignment: moving ? Alignment.center : _origin,
          transform: Matrix4.translationValues(
            own.shift * width -
                (widget.swiping ? _behindShift * covered * width : 0),
            0,
            0,
          )..scaleByDouble(scale, scale, 1, 1),
          child: DecoratedBox(
            decoration: own.lift == 0
                ? const BoxDecoration()
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(own.radius),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.22 * own.lift),
                        blurRadius: 28,
                      ),
                    ],
                  ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(own.radius),
              clipBehavior: own.radius == 0 ? Clip.none : Clip.antiAlias,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: covered == 0
                    ? const BoxDecoration()
                    : BoxDecoration(
                        color: Colors.black.withValues(
                          alpha: _behindDim * covered,
                        ),
                      ),
                child: child,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 底部面板的進退場，跟 [showHoltDialog] 同一個節奏。
const AnimationStyle holtSheetMotion = AnimationStyle(
  duration: Duration(milliseconds: 380),
  reverseDuration: Duration(milliseconds: 300),
);

/// 全 app 的置中彈窗：略縮著浮出來，關掉時縮回去淡掉。
/// 系統預設只有 150ms 的淡入淡出，關的那一下像直接被切掉。
Future<T?> showHoltDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  bool useRootNavigator = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor,
  useRootNavigator: useRootNavigator,
  animationStyle: const AnimationStyle(
    duration: Duration(milliseconds: 260),
    reverseDuration: Duration(milliseconds: 240),
  ),
  builder: (context) => _DialogSettle(child: Builder(builder: builder)),
);

class _DialogSettle extends StatelessWidget {
  const _DialogSettle({required this.child});

  static const double _startScale = 0.93;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return ScaleTransition(
      scale: animation.drive(
        Tween<double>(
          begin: _startScale,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      child: child,
    );
  }
}
