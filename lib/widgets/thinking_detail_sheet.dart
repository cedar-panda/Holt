import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/background_preset.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';
import 'scroll_edge_fade.dart';
import '../theme/holt_page_transitions.dart';

/// 面板在另一個路由裡，拿不到聊天頁的背景範圍，由氣泡帶過來。
typedef ThinkingSheetBackdrop = ({BackgroundPreset preset, Color tint});

class ThinkingSheetCoordinator {
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  bool _open = false;
  bool _disposed = false;

  void notify() {
    if (_open && !_disposed) _revision.value++;
  }

  Future<void> show({
    required BuildContext context,
    required Color titleColor,
    required WidgetBuilder contentBuilder,
    String title = 'Thinking',
    ThinkingSheetBackdrop? backdrop,
  }) async {
    if (_open || _disposed) return;
    _open = true;
    _revision.value++;
    try {
      await showThinkingDetailSheet(
        context: context,
        revision: _revision,
        title: title,
        titleColor: titleColor,
        contentBuilder: contentBuilder,
        backdrop: backdrop,
      );
    } finally {
      _open = false;
      if (_disposed) {
        _revision.dispose();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!_open) {
      _revision.dispose();
    }
  }
}

Future<void> showThinkingDetailSheet({
  required BuildContext context,
  required ValueListenable<int> revision,
  required Color titleColor,
  required WidgetBuilder contentBuilder,
  String title = 'Thinking',
  ThinkingSheetBackdrop? backdrop,
}) {
  return showModalBottomSheet<void>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    // 靈動島／鏡頭那一段不給面板用，標題和關閉鍵才不會被擋。
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (_) => ThinkingDetailSheet(
      revision: revision,
      title: title,
      titleColor: titleColor,
      contentBuilder: contentBuilder,
      backdrop: backdrop,
    ),
  );
}

/// Thinking 的雙段式上拉面板：首次停在閱讀高度，再上拉到接近頂部，
/// 上面留一截看得到聊天。
class ThinkingDetailSheet extends StatelessWidget {
  static const double _readingSize = 0.58;
  static const double _tallSize = 0.94;

  const ThinkingDetailSheet({
    super.key,
    required this.revision,
    this.title = 'Thinking',
    required this.titleColor,
    required this.contentBuilder,
    this.backdrop,
  });

  final ValueListenable<int> revision;

  /// Thinking／Memory／Mood：三種詳情共用這個面板。
  final String title;
  final Color titleColor;
  final WidgetBuilder contentBuilder;
  final ThinkingSheetBackdrop? backdrop;

  @override
  Widget build(BuildContext context) {
    final backdrop = this.backdrop;
    return DraggableScrollableSheet(
      key: const ValueKey('thinking-detail-sheet'),
      initialChildSize: _readingSize,
      minChildSize: 0.32,
      maxChildSize: _tallSize,
      snap: true,
      snapSizes: const [_readingSize, _tallSize],
      expand: false,
      builder: (context, scrollController) {
        return Material(
          color: Colors.transparent,
          child: Container(
            key: const ValueKey('thinking-sheet-surface'),
            decoration: BoxDecoration(
              color: backdrop != null
                  ? backdrop.tint.withValues(alpha: 1)
                  : YanciTheme.overlaySurface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(32),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: YanciTheme.isDark ? 0.24 : 0.10,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                if (backdrop != null)
                  Positioned.fill(
                    child: ChatBackdropBlur(
                      preset: backdrop.preset,
                      tint: backdrop.tint,
                      // 長文要久讀，底色比輸入框濃。
                      tintAlpha: 0.78,
                      pinnedToBottom: true,
                    ),
                  ),
                SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 58,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              top: 8,
                              child: Container(
                                width: 42,
                                height: 4,
                                decoration: BoxDecoration(
                                  color:
                                      (backdrop == null
                                              ? YanciTheme.textSecondary
                                              : titleColor)
                                          .withValues(alpha: 0.24),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 8,
                              bottom: 2,
                              child: IconButton(
                                key: const ValueKey('thinking-sheet-close'),
                                tooltip: L.pick(
                                  en: 'Close $title',
                                  zhTW: '關閉 $title',
                                  zhCN: '关闭 $title',
                                ),
                                onPressed: () => Navigator.of(context).pop(),
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: titleColor,
                                  size: 22,
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: 14,
                              child: Text(
                                title,
                                key: const ValueKey('thinking-sheet-title'),
                                style: TextStyle(
                                  color: titleColor,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ValueListenableBuilder<int>(
                          valueListenable: revision,
                          builder: (context, _, _) {
                            return EdgeFade(
                              axis: Axis.vertical,
                              extent: 40,
                              child: ListView(
                                key: const ValueKey(
                                  'thinking-sheet-scroll-view',
                                ),
                                controller: scrollController,
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  14,
                                  18,
                                  28,
                                ),
                                children: [contentBuilder(context)],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
