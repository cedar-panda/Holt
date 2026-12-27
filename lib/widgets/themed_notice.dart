import 'dart:async';

import 'package:flutter/material.dart';

import '../services/background_foreground_service.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';
import 'orbit_loading_indicator.dart';

enum ThemedNoticeTone { neutral, error }

class ThemedNoticeAction {
  const ThemedNoticeAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;
}

class ThemedNoticeAnchorScope extends InheritedWidget {
  const ThemedNoticeAnchorScope({
    super.key,
    required this.link,
    required super.child,
  });

  final LayerLink link;

  static LayerLink? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ThemedNoticeAnchorScope>()?.link;

  @override
  bool updateShouldNotify(ThemedNoticeAnchorScope oldWidget) =>
      oldWidget.link != link;
}

class _ThemedNoticeHandle {
  _ThemedNoticeHandle({required this.entry, required this.remove});

  final OverlayEntry entry;
  final VoidCallback remove;
}

final Map<OverlayState, _ThemedNoticeHandle> _activeNotices =
    Map<OverlayState, _ThemedNoticeHandle>.identity();

/// 在有自訂背景的聊天窗口裡，底和字跟著背景走。[context] 在背景範圍底下時
/// 會自己找到；頁面 State 自己的 context 在範圍外面，要從 [colors] 給。
/// [busy]＝事情還在做，文字前面帶一顆轉動的加載。
/// [emphasized]：訊息裡要用重點色標出來的字（依出現順序，例如人名）。
VoidCallback showThemedPillNotice(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 2600),
  ThemedNoticeTone tone = ThemedNoticeTone.neutral,
  ThemedNoticeAction? action,
  LayerLink? anchorLink,
  ChatAdaptiveColors? colors,
  bool busy = false,
  List<String> emphasized = const <String>[],
}) {
  final resolvedColors =
      colors ??
      context
          .getInheritedWidgetOfExactType<ChatBackgroundPresetScope>()
          ?.adaptiveColors;
  final overlay = Overlay.of(context, rootOverlay: true);
  final resolvedAnchor = anchorLink ?? ThemedNoticeAnchorScope.maybeOf(context);
  _activeNotices[overlay]?.remove();

  final stateKey = GlobalKey<_ThemedNoticeOverlayState>();
  late final OverlayEntry entry;
  late final Timer timer;
  late final Timer failsafeTimer;
  var removed = false;

  void removeEntry() {
    if (removed) return;
    removed = true;
    timer.cancel();
    failsafeTimer.cancel();
    final current = _activeNotices[overlay];
    if (current?.entry == entry) {
      _activeNotices.remove(overlay);
    }
    // 不能先看 entry.mounted：插入後還沒畫過第一幀（例如 App 在後台）時它是
    // false，跳過移除的話，回到前台才畫出來，而計時器都已經停了，永遠不退場。
    entry.remove();
  }

  void dismissEntry() {
    final state = stateKey.currentState;
    if (state == null) {
      removeEntry();
    } else {
      unawaited(state.dismiss());
    }
  }

  entry = OverlayEntry(
    builder: (overlayContext) => _ThemedNoticeOverlay(
      key: stateKey,
      message: message,
      tone: tone,
      action: action,
      anchorLink: resolvedAnchor,
      colors: resolvedColors,
      busy: busy,
      emphasized: emphasized,
      onDismissed: removeEntry,
    ),
  );
  overlay.insert(entry);
  timer = Timer(duration, dismissEntry);
  // 保底移除：即使退場動畫被中斷或 Ticker 暫停，也能保證膠囊一定會消散，絕不殘留。
  failsafeTimer = Timer(
    duration + const Duration(milliseconds: 900),
    removeEntry,
  );
  _activeNotices[overlay] = _ThemedNoticeHandle(
    entry: entry,
    remove: removeEntry,
  );
  return dismissEntry;
}

class _ThemedNoticeOverlay extends StatefulWidget {
  const _ThemedNoticeOverlay({
    super.key,
    required this.message,
    required this.tone,
    required this.action,
    required this.anchorLink,
    required this.colors,
    required this.busy,
    required this.emphasized,
    required this.onDismissed,
  });

  final String message;
  final ThemedNoticeTone tone;
  final ThemedNoticeAction? action;
  final LayerLink? anchorLink;
  final ChatAdaptiveColors? colors;
  final bool busy;
  final List<String> emphasized;
  final VoidCallback onDismissed;

  @override
  State<_ThemedNoticeOverlay> createState() => _ThemedNoticeOverlayState();
}

class _ThemedNoticeOverlayState extends State<_ThemedNoticeOverlay>
    with SingleTickerProviderStateMixin {
  static const double _anchoredBottomGap = 13;
  late final AnimationController _controller;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 480),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  Future<void> dismiss() async {
    if (_dismissed) return;
    _dismissed = true;
    if (!mounted) {
      widget.onDismissed();
      return;
    }
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        await _controller.reverse().timeout(const Duration(milliseconds: 650));
      }
    } catch (_) {
      // Always remove the overlay entry even if reverse animation is canceled or stalls.
    } finally {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduceMotion = media.disableAnimations;
    final notice = Align(
      widthFactor: 1,
      heightFactor: 1,
      child: IgnorePointer(
        ignoring: widget.action == null,
        child: Semantics(
          container: true,
          liveRegion: true,
          label: widget.message,
          child: FadeTransition(
            opacity: _controller,
            child: SlideTransition(
              position: reduceMotion
                  ? const AlwaysStoppedAnimation<Offset>(Offset.zero)
                  : _controller.drive(
                      Tween<Offset>(
                        begin: const Offset(0, 0.12),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
              child: _ThemedNoticeSurface(
                message: widget.message,
                tone: widget.tone,
                colors: widget.colors,
                busy: widget.busy,
                emphasized: widget.emphasized,
                action: widget.action == null
                    ? null
                    : ThemedNoticeAction(
                        label: widget.action!.label,
                        onPressed: () {
                          final callback = widget.action!.onPressed;
                          dismiss();
                          callback();
                        },
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    final anchor = widget.anchorLink;
    if (anchor != null) {
      return CompositedTransformFollower(
        link: anchor,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topCenter,
        followerAnchor: Alignment.bottomCenter,
        offset: const Offset(0, -_anchoredBottomGap),
        // Give the follower a compact, deterministic footprint. Letting the
        // overlay's loose full-screen constraints reach the follower makes its
        // bottom-center alignment resolve against the whole screen, which can
        // visually strand the pill in the middle of the chat.
        child: SizedBox(
          width: media.size.width,
          height: 64,
          child: Align(alignment: Alignment.bottomCenter, child: notice),
        ),
      );
    }

    return Positioned(
      left: 16,
      right: 16,
      bottom: media.padding.bottom + 18,
      child: Center(child: notice),
    );
  }
}

class _ThemedNoticeSurface extends StatelessWidget {
  const _ThemedNoticeSurface({
    required this.message,
    required this.tone,
    required this.colors,
    required this.busy,
    required this.emphasized,
    required this.action,
  });

  static const Color _errorColor = Color(0xFFE0525F);

  final String message;
  final ThemedNoticeTone tone;

  /// null＝用主題色。
  final ChatAdaptiveColors? colors;
  final bool busy;
  final List<String> emphasized;
  final ThemedNoticeAction? action;

  /// 依序找每個要標的字，前面找過的不回頭，名字互相包含也不會標錯段。
  List<InlineSpan> _spans(Color highlight) {
    final spans = <InlineSpan>[];
    var from = 0;
    for (final word in emphasized) {
      final at = word.isEmpty ? -1 : message.indexOf(word, from);
      if (at < 0) continue;
      spans
        ..add(TextSpan(text: message.substring(from, at)))
        ..add(
          TextSpan(
            text: word,
            style: TextStyle(
              color: highlight,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      from = at + word.length;
    }
    return spans..add(TextSpan(text: message.substring(from)));
  }

  @override
  Widget build(BuildContext context) {
    final isError = tone == ThemedNoticeTone.error;
    final colors = this.colors;
    final accent = isError ? _errorColor : colors?.text ?? YanciTheme.accent;
    final Color surface;
    if (colors != null) {
      final base = colors.surface.withValues(alpha: 1);
      surface = isError ? Color.lerp(base, _errorColor, 0.16)! : base;
    } else {
      surface = isError
          ? YanciTheme.solidErrorNoticeSurface
          : YanciTheme.solidNoticeSurface;
    }

    return Material(
      key: const ValueKey('themed-pill-notice'),
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width - 32).clamp(0, 420),
        ),
        padding: EdgeInsets.fromLTRB(
          18,
          action == null ? 12 : 6,
          action == null ? 18 : 8,
          action == null ? 12 : 6,
        ),
        decoration: BoxDecoration(
          color: surface,
          // Errors carry more text and need a readable card shape; ordinary
          // notices retain the compact pill treatment.
          borderRadius: BorderRadius.circular(isError ? 16 : 999),
          border: Border.all(
            color: accent.withValues(alpha: YanciTheme.isDark ? .32 : .22),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: YanciTheme.isDark ? 0.30 : 0.09,
              ),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              OrbitLoadingIndicator(size: 16, color: accent),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: ExcludeSemantics(
                child: Text.rich(
                  TextSpan(
                    children: _spans(
                      BackgroundForegroundService.emphasisOn(
                        surface,
                        seed: YanciTheme.accent,
                        followSurface: colors != null,
                      ),
                    ),
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors?.text ?? YanciTheme.textPrimary,
                    fontFamily: YanciTheme.fontFamily,
                    fontSize: 12,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: 6),
              TextButton(
                onPressed: action!.onPressed,
                style: TextButton.styleFrom(
                  foregroundColor: colors?.text ?? accent,
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                child: Text(action!.label),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
