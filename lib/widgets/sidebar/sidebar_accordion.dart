import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../reveal_when_grown.dart';
import 'sidebar_visual_tokens.dart';

// ─────────────────────────────────────────────────────────────
//  SidebarAccordionCoordinator
//  Tracks the active relationGroup. Sections in the same group
//  can stay open simultaneously; opening a section from a
//  *different* group auto-collapses the old group.
// ─────────────────────────────────────────────────────────────

class SidebarAccordionCoordinator extends ValueNotifier<String?> {
  SidebarAccordionCoordinator() : super(null);

  String? _activeId;
  String? _activeGroup;
  bool _exclusive = false;

  void activate(String group, {required String id, bool exclusive = false}) {
    _activeId = id;
    _activeGroup = group;
    _exclusive = exclusive;
    if (value != group) {
      value = group;
    } else {
      notifyListeners();
    }
  }

  bool shouldCollapse({required String id, required String group}) {
    if (_activeGroup != group) return true;
    return _exclusive && _activeId != id;
  }
}

// ─────────────────────────────────────────────────────────────
//  SidebarAccordionScope  (InheritedNotifier)
// ─────────────────────────────────────────────────────────────

class SidebarAccordionScope
    extends InheritedNotifier<SidebarAccordionCoordinator> {
  const SidebarAccordionScope({
    super.key,
    required SidebarAccordionCoordinator coordinator,
    required super.child,
  }) : super(notifier: coordinator);

  static SidebarAccordionCoordinator? of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<SidebarAccordionScope>()
        ?.notifier;
  }
}

// ─────────────────────────────────────────────────────────────
//  SidebarAccordionSection
//  Custom expandable replacing ExpansionTile.
//  Keeps the same constructor API for drop-in compatibility.
// ─────────────────────────────────────────────────────────────

class SidebarAccordionSection extends StatefulWidget {
  const SidebarAccordionSection({
    super.key,
    required this.id,
    required this.relationGroup,
    this.title,
    this.subtitle,
    required this.children,
    this.childrenPadding,
    this.initiallyExpanded = false,
    this.trailing,
    this.showChevron = true,
    this.isActive = false,
    this.exclusiveWithinGroup = false,
    this.outlined = false,
    this.previewSubtitle = false,
  });

  final String id;
  final String relationGroup;

  /// 不給＝這一頁只有這一塊、頁面標題已經說了，不畫標題列，內容固定攤開。
  final Widget? title;
  final Widget? subtitle;
  final List<Widget> children;
  final EdgeInsetsGeometry? childrenPadding;
  final bool initiallyExpanded;
  final Widget? trailing;
  final bool showChevron;

  /// Keeps the title visually active even when the accordion body is
  /// collapsed. This represents the feature switch state, not disclosure.
  final bool isActive;
  final bool exclusiveWithinGroup;

  /// 描邊卡片樣式：無底色、1px 跟隨主題色的邊框，每個功能自成一張卡。
  final bool outlined;

  /// 副標只是「裡面選了什麼」的預覽：展開後欄位自己會顯示，副標收起來。
  final bool previewSubtitle;

  @override
  State<SidebarAccordionSection> createState() =>
      _SidebarAccordionSectionState();
}

class _SidebarAccordionSectionState extends State<SidebarAccordionSection>
    with SingleTickerProviderStateMixin {
  SidebarInk get ink => SidebarInk.of(context);

  // ── animation ──
  late final AnimationController _animCtrl;
  late final CurvedAnimation _expandCurve;
  late final CurvedAnimation _fadeCurve;
  late final Animation<double> _chevronTurns;

  // ── state ──
  bool _expanded = false;
  bool _reduceMotion = false;
  SidebarAccordionCoordinator? _coordinator;

  // ── lifecycle ──

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded || widget.title == null;

    _animCtrl = AnimationController(
      duration: const Duration(milliseconds: 260),
      vsync: this,
      value: _expanded ? 1.0 : 0.0,
    );

    _expandCurve = CurvedAnimation(
      parent: _animCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    _fadeCurve = CurvedAnimation(
      parent: _animCtrl,
      curve: const Interval(0.15, 1.0, curve: Curves.easeOut),
      reverseCurve: const Interval(0.0, 0.85, curve: Curves.easeIn),
    );

    _chevronTurns = Tween<double>(begin: 0.0, end: 0.5).animate(_expandCurve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final newCoordinator = SidebarAccordionScope.of(context);
    if (_coordinator != newCoordinator) {
      _coordinator?.removeListener(_syncGroup);
      _coordinator = newCoordinator;
      _coordinator?.addListener(_syncGroup);
    }
  }

  @override
  void dispose() {
    _coordinator?.removeListener(_syncGroup);
    _fadeCurve.dispose();
    _expandCurve.dispose();
    _animCtrl.dispose();
    super.dispose();
  }

  // ── coordinator sync ──

  void _syncGroup() {
    if (!_expanded ||
        _coordinator == null ||
        !_coordinator!.shouldCollapse(
          id: widget.id,
          group: widget.relationGroup,
        )) {
      return;
    }
    _collapse();
  }

  @override
  void didUpdateWidget(covariant SidebarAccordionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initiallyExpanded == widget.initiallyExpanded) {
      return;
    }
    final shouldExpand = widget.initiallyExpanded;
    // didUpdateWidget runs inside the parent's build. Expanding synchronously
    // notifies SidebarAccordionScope while that inherited widget is still
    // building, which trips "markNeedsBuild called during build" in Debug.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.initiallyExpanded != shouldExpand) return;
      if (shouldExpand && !_expanded) {
        // External state restoration must not collapse another relation
        // group. Only a deliberate user expansion coordinates siblings.
        _expand(notifyCoordinator: false);
      } else if (!shouldExpand && _expanded) {
        _collapse();
      }
    });
  }

  // ── expand / collapse ──

  void _toggle() {
    if (_expanded) {
      _collapse();
    } else {
      _expand();
    }
  }

  void _expand({bool notifyCoordinator = true}) {
    setState(() => _expanded = true);
    if (_reduceMotion) {
      _animCtrl.value = 1;
    } else {
      _animCtrl.forward();
    }
    if (notifyCoordinator) {
      _coordinator?.activate(
        widget.relationGroup,
        id: widget.id,
        exclusive: widget.exclusiveWithinGroup,
      );
    }
  }

  void _collapse() {
    // Collapsed children remain mounted during the reverse animation. Explicit
    // unfocus prevents a hidden numeric field from keeping the iOS keyboard
    // and global viewInsets alive after another section is opened.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _expanded = false);
    if (_reduceMotion) {
      _animCtrl.value = 0;
    } else {
      _animCtrl.reverse();
    }
  }

  // ── build ──

  @override
  Widget build(BuildContext context) {
    final accent = ink.accent;
    final itemTitle = ink.itemTitle;
    final itemSubtitle = ink.itemSubtitle;

    final section = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── header ──
        if (widget.title != null)
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              key: ValueKey('sidebar-section-header-${widget.id}'),
              borderRadius: BorderRadius.circular(10),
              splashColor: accent.withValues(alpha: 0.06),
              highlightColor: accent.withValues(alpha: 0.04),
              // A toggle-only row has no accordion body. Disabling the header
              // tap prevents an invisible expand state from being activated.
              onTap: widget.children.isEmpty ? null : _toggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    // title + subtitle
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DefaultTextStyle.merge(
                            style: YanciTheme.bodyText.copyWith(
                              color: itemTitle,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                            ),
                            child: widget.title!,
                          ),
                          if (widget.subtitle != null)
                            SizeTransition(
                              sizeFactor: widget.previewSubtitle
                                  ? ReverseAnimation(_expandCurve)
                                  : kAlwaysCompleteAnimation,
                              alignment: AlignmentDirectional.topStart,
                              child: ExcludeSemantics(
                                excluding: widget.previewSubtitle && _expanded,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: DefaultTextStyle.merge(
                                    style: YanciTheme.bodySmall.copyWith(
                                      color: itemSubtitle,
                                      fontSize: 11,
                                      height: 1.3,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    child: widget.subtitle!,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),

                    if (widget.showChevron)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 2),
                        child: RotationTransition(
                          turns: _chevronTurns,
                          child: Icon(
                            Icons.expand_more_rounded,
                            size: 18,
                            color: ink.chevron,
                          ),
                        ),
                      ),
                    if (widget.trailing != null) widget.trailing!,
                  ],
                ),
              ),
            ),
          ),

        // ── body ──
        RevealWhenGrown(
          trigger: _expanded ? widget.id : null,
          child: SizeTransition(
            sizeFactor: _expandCurve,
            alignment: AlignmentDirectional.topStart,
            child: FadeTransition(
              opacity: _fadeCurve,
              child: ExcludeSemantics(
                excluding: !_expanded,
                child: IgnorePointer(
                  ignoring: !_expanded,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding:
                            widget.childrenPadding ??
                            const EdgeInsets.fromLTRB(22, 4, 14, 10),
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            listTileTheme: Theme.of(context).listTileTheme
                                .copyWith(
                                  titleTextStyle: YanciTheme.bodySmall.copyWith(
                                    color: itemTitle,
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                  subtitleTextStyle: YanciTheme.bodySmall
                                      .copyWith(
                                        color: itemSubtitle,
                                        fontSize: 10.5,
                                        height: 1.3,
                                      ),
                                ),
                          ),
                          child: DefaultTextStyle.merge(
                            // Expanded controls belong to the subtitle hierarchy,
                            // not the main settings-row/body hierarchy.
                            style: YanciTheme.bodySmall.copyWith(
                              color: itemTitle,
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: widget.children,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    if (!widget.outlined) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: section,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: DecoratedBox(
        key: ValueKey('sidebar-outlined-card-${widget.id}'),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          border: Border.all(color: accent.withValues(alpha: 0.55), width: 1),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          child: section,
        ),
      ),
    );
  }
}
