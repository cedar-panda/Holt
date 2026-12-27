import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../main.dart' show themeNotifier;
import '../../theme/app_theme.dart';
import '../../desktop/desktop_layout.dart';
import '../adaptive_sheet.dart';
import 'sidebar_visual_tokens.dart';

// ═══════════════════════════════════════════════════════════════════
// HoltSidebarShell — Claude-mobile-style sidebar
//
// Layer stack (bottom → top):
//   0  Background    — fixed while app chrome moves with the drawer gesture
//   1  Sidebar       — translucent blurred panel; warmed before first drag
//   2  Content       — shifts right to reveal sidebar; rounded corners appear
//   3  Scrim         — darkened overlay on content; tap / drag to close
//   4  Edge strip    — invisible 36 px left-edge area to swipe-open
//
// Performance notes:
//   · PopScope.canPop driven by AnimationStatus, not per-frame value
//   · Sidebar uses Offstage (stays in tree; no construction spike on open)
//   · Content child cached via AnimatedBuilder.child parameter
//   · Edge strip always present; opacity-gated, not conditionally built
// ═══════════════════════════════════════════════════════════════════

class HoltSidebarShell extends StatefulWidget {
  /// 側邊欄寬＝螢幕寬的 78%；歷史抽屜也用這個寬度，兩邊看起來一樣大。
  static const double widthRatio = 0.78;

  /// Main screen content (Scaffold etc.) — shifts right when sidebar opens.
  final Widget child;

  /// Sidebar content widget (accordion settings etc.).
  final Widget sidebar;

  /// Theme/background layer. It stays fixed while [child] moves.
  final Widget background;

  /// 有自訂背景時側邊欄的底色與字色；null＝主題。
  final AdaptiveSheetColors? colors;

  const HoltSidebarShell({
    required this.child,
    required this.sidebar,
    required this.background,
    this.colors,
    super.key,
  });

  // ── ancestor access ──

  static HoltSidebarShellState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<HoltSidebarShellState>();

  static HoltSidebarShellState of(BuildContext context) => maybeOf(context)!;

  @override
  HoltSidebarShellState createState() => HoltSidebarShellState();
}

class HoltSidebarShellState extends State<HoltSidebarShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _isDragging = false;
  bool _reduceMotion = false;
  double _dragStartValue = 0;

  /// Tracks whether the sidebar panel is visible.
  /// Updated only on AnimationStatus change — not per-frame.
  bool _sidebarVisible = false;
  final ValueNotifier<bool> _sidebarVisibility = ValueNotifier<bool>(false);

  /// Persistent left-edge gesture target. It stays mounted while a drag opens
  /// the sidebar, otherwise rebuilding it away on drag start cancels the
  /// gesture arena and makes the panel feel stuck.
  static const double _edgeSwipeWidth = 44.0;

  /// Extra drag strip width beyond Android's left system gesture inset so
  /// users can start pulling the sidebar just inside the system edge zone.
  static const double _edgeSwipeSystemClearance = 28.0;
  static const double _maxEdgeSwipeWidth = 72.0;

  static const MethodChannel _androidGestureChannel = MethodChannel(
    'com.yanci.holt/sidebar_gesture',
  );
  bool? _lastLeftEdgeExclusion;

  /// 模糊後的背景上再蓋多濃的底色：字讀得清楚，圖的顏色還看得出來。
  static const double _tintAlpha = 0.58;

  /// Corner radius on sidebar panel (right side) and content when shifted.
  static const double _radius = 30.0;

  /// Open / close animation duration.
  static const Duration _dur = Duration(milliseconds: 280);

  /// Windows 寬視窗：側邊欄釘在左邊，open/close 都不需要動。
  bool _docked = false;

  // 抽屜 ↔ 釘住切換時（拖動視窗寬度）沿用同一棵子樹，狀態不丟。
  final GlobalKey _childKey = GlobalKey(debugLabel: 'sidebar-shell-child');
  final GlobalKey _panelKey = GlobalKey(debugLabel: 'sidebar-shell-panel');
  final GlobalKey _backgroundKey = GlobalKey(
    debugLabel: 'sidebar-shell-background',
  );

  bool get isOpen => _docked || _ctrl.isCompleted;
  bool get isDocked => _docked;
  bool get isClosed => _ctrl.isDismissed;

  /// Notifies kept-alive sidebar children whenever the panel becomes visible.
  ValueListenable<bool> get sidebarVisibility => _sidebarVisibility;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: _dur);
    _ctrl.addStatusListener(_onStatus);
    themeNotifier.addListener(_handleThemeChanged);
  }

  void _handleThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_lastLeftEdgeExclusion == true) {
      _setAndroidLeftEdgeExclusion(false);
    }
    themeNotifier.removeListener(_handleThemeChanged);
    _ctrl.removeStatusListener(_onStatus);
    _ctrl.dispose();
    _sidebarVisibility.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    final visible = status != AnimationStatus.dismissed;
    _setSidebarVisible(visible);
  }

  // ── public API ──

  void _ensureSidebarVisible() {
    if (_sidebarVisible) return;
    _setSidebarVisible(true);
  }

  void _setSidebarVisible(bool visible) {
    if (_sidebarVisible == visible) return;
    setState(() => _sidebarVisible = visible);
    _sidebarVisibility.value = visible;
  }

  void open() {
    if (_docked) return;
    _ensureSidebarVisible();
    if (_reduceMotion) {
      _ctrl.value = 1;
      return;
    }
    _ctrl.animateTo(1.0, curve: Curves.easeOutCubic);
  }

  void close() {
    _dismissKeyboard();
    if (_docked) return;
    // 在左緣往左撥時，位移一直是 0，動畫狀態從沒離開 dismissed，_onStatus
    // 不會回呼；這裡要自己收，否則透明的關閉層會一直蓋住整頁。
    if (_ctrl.isDismissed) {
      _setSidebarVisible(false);
      return;
    }
    if (_reduceMotion) {
      _ctrl.value = 0;
      return;
    }
    // animateTo(0) finishes with AnimationStatus.completed, which leaves the
    // sidebar marked visible even though its value is zero. animateBack ends
    // in dismissed so Offstage and PopScope both return to the closed state.
    _ctrl.animateBack(0.0, curve: Curves.easeOutCubic);
  }

  void toggle() => isOpen ? close() : open();

  bool get _ownsSystemBack =>
      !kIsWeb && Theme.of(context).platform == TargetPlatform.android;

  void _syncAndroidLeftEdgeExclusion({required bool enabled}) {
    if (_lastLeftEdgeExclusion == enabled) return;
    _lastLeftEdgeExclusion = enabled;
    _setAndroidLeftEdgeExclusion(enabled);
  }

  void _setAndroidLeftEdgeExclusion(bool enabled) {
    unawaited(
      _androidGestureChannel
          .invokeMethod<void>('setLeftEdgeExclusion', <String, Object>{
            'enabled': enabled,
            'widthDp': _edgeSwipeWidth,
          })
          .catchError((Object _) {
            // Non-Android targets and widget tests without a platform handler
            // simply ignore the exclusion hint.
          }),
    );
  }

  void _handleBack() {
    if (!_sidebarVisible) {
      open();
    } else {
      close();
    }
  }

  void _dismissKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }

  // ── drag handling ──

  void _onDragStart(DragStartDetails _) {
    // A numeric field in the drawer uses the iOS number pad, which has no
    // built-in Done key. Release its focus as soon as either the drawer or the
    // main page starts moving so viewInsets cannot leak into the next page.
    _dismissKeyboard();
    _isDragging = true;
    _dragStartValue = _ctrl.value;
    _ctrl.stop();
    _ensureSidebarVisible();
  }

  void _onDragUpdate(DragUpdateDetails d, double sidebarW) {
    if (!_isDragging) _onDragStart(DragStartDetails());
    _ctrl.value += (d.primaryDelta ?? 0) / sidebarW;
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_isDragging) return;
    _isDragging = false;
    final v = d.primaryVelocity ?? 0;
    final bool toOpen;
    if (v.abs() > 280) {
      toOpen = v > 0;
    } else if (_dragStartValue >= 0.5) {
      toOpen = _ctrl.value >= _dragStartValue - 0.12;
    } else {
      toOpen = _ctrl.value > _dragStartValue + 0.12;
    }
    _settle(toOpen: toOpen, pixelsPerSecond: v);
  }

  /// 放手後接著手指的速度走完：快甩快到，輕推慢慢靠過去。
  void _settle({required bool toOpen, required double pixelsPerSecond}) {
    // 已經在兩端、或減少動態效果時沒有路程可走，交給原本的收尾。
    if (_reduceMotion || _ctrl.isDismissed || _ctrl.isCompleted) {
      toOpen ? open() : close();
      return;
    }
    final velocity =
        pixelsPerSecond / (context.size!.width * HoltSidebarShell.widthRatio);
    // fling 用速度的正負決定往哪邊；手指方向跟落點相反時只給一點起步。
    // 往回走時它會停在 dismissed，Offstage 與 PopScope 才會跟著收起。
    _ctrl.fling(
      velocity: toOpen ? math.max(velocity, 0.01) : math.min(velocity, -0.01),
    );
  }

  void _onDragCancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _dragStartValue >= 0.5 ? open() : close();
  }

  // ── build ──

  @override
  Widget build(BuildContext context) {
    final wasDocked = _docked;
    _docked = DesktopLayout.isDocked(context);
    if (_docked) {
      if (_ownsSystemBack) {
        _syncAndroidLeftEdgeExclusion(enabled: false);
      }
      if (!_sidebarVisible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _docked) _setSidebarVisible(true);
        });
      }
      if (_ctrl.value != 0) {
        // 抽屜開著時把視窗拉寬：收回抽屜狀態，縮窄回來時不會一打開就蓋住。
        // 不能在 build 裡動 controller（會觸發自己的 setState）。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _docked) _ctrl.value = 0;
        });
      }
      return DesktopDockedShell(
        background: KeyedSubtree(key: _backgroundKey, child: widget.background),
        sidebar: KeyedSubtree(
          key: _panelKey,
          child: _buildSidebarPanel(docked: true),
        ),
        child: KeyedSubtree(key: _childKey, child: widget.child),
      );
    }
    if (wasDocked && _sidebarVisible && _ctrl.isDismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_docked && _ctrl.isDismissed) {
          _setSidebarVisible(false);
        }
      });
    }
    final screenW = MediaQuery.of(context).size.width;
    final sidebarW = screenW * HoltSidebarShell.widthRatio;
    final systemLeftInset = MediaQuery.systemGestureInsetsOf(context).left;
    final edgeSwipeWidth = math.max(
      _edgeSwipeWidth,
      math.min(
        systemLeftInset + _edgeSwipeSystemClearance,
        _maxEdgeSwipeWidth,
      ),
    );
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    if (_ownsSystemBack) {
      _syncAndroidLeftEdgeExclusion(
        enabled: isCurrentRoute && !_sidebarVisible,
      );
    }

    return PopScope(
      // Only re-evaluated on setState (status change), not per-frame.
      // Android 的左緣右滑是系統返回，會比抽屜先拿到手勢；首頁若放行，
      // 想拉側邊欄就變成整個 App 退到後台。
      canPop: !_sidebarVisible && !_ownsSystemBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Stack(
        children: [
          // ── Layer 0: fixed theme/background image ──
          Positioned.fill(
            child: TickerMode(
              // The full-height sidebar blur otherwise forces an animated
              // background to be recomposited behind sigma-50 glass every
              // frame. Freeze ambient motion while the drawer is visible;
              // the last rendered frame remains as the visual backdrop.
              enabled: !_sidebarVisible,
              child: RepaintBoundary(
                child: KeyedSubtree(
                  key: _backgroundKey,
                  child: widget.background,
                ),
              ),
            ),
          ),

          // ── Layer 1: Sidebar panel ──
          // Stays in widget tree (Offstage); avoids construction jank on open.
          AnimatedBuilder(
            animation: _ctrl,
            builder: (context, child) {
              // Controller animation already applies the easing curve. Keep
              // this value linear so a live drag tracks the finger 1:1 and
              // the sidebar/content layers never drift apart.
              final t = _ctrl.value;
              return Positioned(
                left: -sidebarW * (1 - t),
                top: 0,
                bottom: 0,
                width: sidebarW,
                child: child!,
              );
            },
            child: Offstage(
              offstage: !_sidebarVisible,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: (d) => _onDragUpdate(d, sidebarW),
                onHorizontalDragEnd: _onDragEnd,
                onHorizontalDragCancel: _onDragCancel,
                child: KeyedSubtree(
                  key: _panelKey,
                  child: _buildSidebarPanel(),
                ),
              ),
            ),
          ),

          // ── Layer 2 + 3: Content (shifts right) + scrim ──
          AnimatedBuilder(
            animation: _ctrl,
            builder: (context, child) {
              final t = _ctrl.value;
              final shift = sidebarW * t;
              final cornerR = _radius * t;

              return Transform.translate(
                offset: Offset(shift, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(cornerR),
                  child: Stack(
                    children: [
                      child!,
                      // scrim — always in tree; alpha drives visibility
                      if (t > 0)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: 0.35 * t),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
            child: RepaintBoundary(
              child: KeyedSubtree(key: _childKey, child: widget.child),
            ),
          ),

          // ── Layer 3: exposed-content dismiss surface ──
          // Keep hit testing outside the translated content tree. Otherwise a
          // reverse drag can lose its recognizer while the content itself is
          // moving, leaving the drawer visually stuck open.
          if (_sidebarVisible)
            AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                return Positioned(
                  left: sidebarW * _ctrl.value,
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: GestureDetector(
                    key: const ValueKey<String>('sidebar-dismiss-surface'),
                    behavior: HitTestBehavior.opaque,
                    onTap: close,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: (d) => _onDragUpdate(d, sidebarW),
                    onHorizontalDragEnd: _onDragEnd,
                    onHorizontalDragCancel: _onDragCancel,
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                );
              },
            ),

          // ── Layer 4: Left-edge swipe strip ──
          // Keep the recognizer mounted for the whole gesture. IgnorePointer
          // only prevents it from covering sidebar controls after opening.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: edgeSwipeWidth,
            child: IgnorePointer(
              ignoring: _sidebarVisible,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: (d) => _onDragUpdate(d, sidebarW),
                onHorizontalDragEnd: _onDragEnd,
                onHorizontalDragCancel: _onDragCancel,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── sidebar panel: fixed-background blur with a restrained tint ──

  Widget _buildSidebarPanel({bool docked = false}) {
    // 釘在左邊時貼齊視窗邊，不需要抽屜的右側圓角。
    final radius = docked
        ? BorderRadius.zero
        : const BorderRadius.only(
            topRight: Radius.circular(_radius),
            bottomRight: Radius.circular(_radius),
          );
    // 釘住時底下沒有背景圖，照主題。
    final colors = docked ? null : widget.colors;
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: docked
            ? SidebarVisualTokens.dockedPanelSurface
            : colors?.surface?.withValues(alpha: _tintAlpha) ??
                  SidebarVisualTokens.panelSurface,
        border: docked
            ? null
            : Border(
                right: BorderSide(
                  color:
                      colors?.palette?.primary.withValues(alpha: 0.16) ??
                      SidebarVisualTokens.cardBorder,
                  width: 0.7,
                ),
              ),
      ),
      // The sidebar is a sibling of the main Scaffold. Give it its own
      // Material text environment so Text widgets never inherit the
      // WidgetsApp debug style (yellow double underline / wrong glyph
      // font) when a local style leaves a field unspecified.
      child: Material(
        type: MaterialType.transparency,
        textStyle: YanciTheme.bodyText.copyWith(
          color: colors?.palette?.primary ?? SidebarVisualTokens.itemTitle,
          decoration: TextDecoration.none,
        ),
        child: widget.sidebar,
      ),
    );
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: docked
            ? panel
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: panel,
              ),
      ),
    );
  }
}
