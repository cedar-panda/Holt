import 'package:flutter/material.dart';

import '../services/feature_hint_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'gradient_background.dart';

class FirstVisitHint extends StatefulWidget {
  const FirstVisitHint({
    super.key,
    required this.id,
    required this.body,
    this.guideQuestion,
    this.visibleKey,
  });

  final String id;
  final String body;
  final String? guideQuestion;
  final Key? visibleKey;

  @override
  State<FirstVisitHint> createState() => _FirstVisitHintState();
}

class _FirstVisitHintState extends State<FirstVisitHint> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FirstVisitHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _load();
  }

  Future<void> _load() async {
    final visible = await FeatureHintService.shouldShow(widget.id);
    if (mounted) setState(() => _visible = visible);
  }

  Future<void> _dismiss() async {
    await FeatureHintService.markSeen(widget.id);
    if (mounted) setState(() => _visible = false);
  }

  Future<void> _askGuide() async {
    final navigator = Navigator.of(context);
    await FeatureHintService.markSeen(widget.id);
    if (!mounted) return;
    setState(() => _visible = false);
    await navigator.pushNamed('/guide', arguments: widget.guideQuestion);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final colors = ChatBackgroundPresetScope.of(context)?.adaptiveColors;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      foregroundColor: colors?.text,
    );
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: !_visible
          ? const SizedBox.shrink(key: ValueKey('first-visit-hint-hidden'))
          : Semantics(
              key:
                  widget.visibleKey ??
                  ValueKey('first-visit-hint-${widget.id}'),
              container: true,
              label: widget.body,
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
                decoration: BoxDecoration(
                  color:
                      colors?.surface.withValues(alpha: 1) ??
                      YanciTheme.solidNoticeSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: (colors?.text ?? YanciTheme.accent).withValues(
                      alpha: YanciTheme.isDark ? 0.34 : 0.24,
                    ),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: YanciTheme.isDark ? 0.28 : 0.08,
                      ),
                      blurRadius: 16,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      widget.body,
                      style: YanciTheme.bodySmall.copyWith(
                        color: colors?.text ?? YanciTheme.textPrimary,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        if (widget.guideQuestion != null) ...<Widget>[
                          TextButton(
                            key: ValueKey(
                              'first-visit-hint-guide-${widget.id}',
                            ),
                            onPressed: _askGuide,
                            style: buttonStyle,
                            child: Text(
                              L.pick(en: 'Ask Guide', zhTW: '問嚮導', zhCN: '问向导'),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        TextButton(
                          key: ValueKey(
                            'first-visit-hint-dismiss-${widget.id}',
                          ),
                          onPressed: _dismiss,
                          style: buttonStyle,
                          child: Text(
                            L.pick(en: 'Got it', zhTW: '知道了', zhCN: '知道了'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
