import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';

/// 捲動時懸浮的 Thinking 膠囊：
/// 一條回覆還在畫面裡、但它的思考已經捲出頂部，就在頂欄下黏一顆小膠囊；
/// 捲回原位就收起。同時只黏一顆——正穿過頂部那條回覆說了算。
class ThinkingStickyController extends ChangeNotifier {
  /// 膠囊的位置：氣泡用它算「頂部那條線」在哪。
  final GlobalKey anchorKey = GlobalKey();
  Object? _owner;
  VoidCallback? _onTap;

  /// 多氣泡回覆的每一顆（同一條回覆共用一個 key）：思考只掛第一顆，
  /// 但「這條回覆還在畫面裡」要看到最後一顆。
  final Map<Object, Set<BuildContext>> _parts = <Object, Set<BuildContext>>{};

  void registerPart(Object reply, BuildContext part) =>
      _parts.putIfAbsent(reply, () => <BuildContext>{}).add(part);

  void unregisterPart(Object reply, BuildContext part) {
    final set = _parts[reply];
    if (set == null) return;
    set.remove(part);
    if (set.isEmpty) _parts.remove(reply);
  }

  /// 這條回覆目前排在畫面上的各顆裡，最低的那條邊（全域 y）。
  double? replyBottom(Object reply) {
    double? bottom;
    for (final part in _parts[reply] ?? const <BuildContext>{}) {
      final box = part.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset(0, box.size.height)).dy;
      if (bottom == null || y > bottom) bottom = y;
    }
    return bottom;
  }

  bool get visible => _owner != null;

  /// 頂部那條線（全域 y）；膠囊還沒排版就是 null。
  double? get lineY {
    final box = anchorKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  void claim(Object owner, VoidCallback onTap) {
    _onTap = onTap;
    if (identical(_owner, owner)) return;
    _owner = owner;
    _notify();
  }

  void release(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _onTap = null;
    _notify();
  }

  /// 捲動可能在排版中途觸發、氣泡也可能在拆樹時放開：
  /// 這時候不能重建膠囊，排到這一幀之後再通知。
  void _notify() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      notifyListeners();
      return;
    }
    scheduler.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  void open() => _onTap?.call();

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class ThinkingStickyScope extends InheritedWidget {
  const ThinkingStickyScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final ThinkingStickyController controller;

  static ThinkingStickyController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ThinkingStickyScope>()?.controller;

  @override
  bool updateShouldNotify(ThinkingStickyScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}

/// 放在訊息區 Stack 最上方（頂欄正下方）。沒有要黏的時候不佔點擊。
class ThinkingStickyCapsule extends StatelessWidget {
  const ThinkingStickyCapsule({super.key, required this.controller});

  final ThinkingStickyController controller;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scope = ChatBackgroundPresetScope.of(context);
    final preset = scope?.preset;
    final palette = scope?.palette;
    final backdrop =
        scope != null && scope.hasCustomImage && palette != null ? preset : null;
    final color = backdrop == null
        ? YanciTheme.accent
        : backdrop.chatThinkingTextColor == null
        ? palette!.thinkingText
        : Color(backdrop.chatThinkingTextColor!);
    return KeyedSubtree(
      key: controller.anchorKey,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final visible = controller.visible;
          return IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: Center(
                child: Semantics(
                  button: true,
                  label: L.pick(
                    en: 'Thinking. Open details.',
                    zhTW: 'Thinking，開啟詳細內容。',
                    zhCN: 'Thinking，打开详细内容。',
                  ),
                  child: GestureDetector(
                    key: const ValueKey('thinking-sticky-capsule'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      controller.open();
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(15),
                      child: Stack(
                        children: [
                          if (backdrop != null)
                            Positioned.fill(
                              child: ChatBackdropBlur(
                                preset: backdrop,
                                tint: palette!.aiBubble,
                              ),
                            ),
                          Container(
                      constraints: const BoxConstraints(minHeight: 30),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: backdrop == null
                            ? YanciTheme.surfacePanel.withValues(alpha: 0.86)
                            : null,
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: backdrop == null
                              ? YanciTheme.glassBorder.withValues(alpha: 0.6)
                              : color.withValues(alpha: 0.24),
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            L.get('chat_thinking_tree'),
                            style: TextStyle(
                              fontSize: 11,
                              color: color,
                              fontFamily: YanciTheme.fontFamily,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_right_rounded,
                            size: 15,
                            color: color,
                          ),
                        ],
                      ),
                    ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
