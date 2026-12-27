import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/kaomoji_store.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'managed_text_controllers.dart';
import 'scroll_edge_fade.dart';
import 'themed_notice.dart';
import '../theme/holt_page_transitions.dart';

/// 加號工具盒裡第二層頁面的標題列：左邊返回，右邊可放一個動作。
class ComposerPanelHeader extends StatelessWidget {
  const ComposerPanelHeader({
    super.key,
    required this.title,
    required this.color,
    required this.onBack,
    this.trailing,
  });

  final String title;
  final Color color;
  final VoidCallback onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Semantics(
          button: true,
          child: InkWell(
            key: const ValueKey('composer-panel-back'),
            onTap: onBack,
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.chevron_left_rounded, size: 22, color: color),
                  Text(
                    title,
                    style: TextStyle(
                      color: color,
                      fontFamily: YanciTheme.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        ?trailing,
      ],
    ),
  );
}

/// 顏文字：收起時是一排可左右滑的快捷列，展開後可新增、排序、拖進垃圾桶。
class KaomojiPanel extends StatefulWidget {
  const KaomojiPanel({
    super.key,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onPick,
    required this.foreground,
    required this.accent,
  });

  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;
  final ValueChanged<String> onPick;
  final Color foreground;
  final Color accent;

  @override
  State<KaomojiPanel> createState() => _KaomojiPanelState();
}

class _KaomojiPanelState extends State<KaomojiPanel> {
  static const double _gridHeight = 208;

  /// 比系統長按（500ms）短：空白處也聽長按，按在顏文字上時要讓拖曳先成立。
  static const Duration _liftDelay = Duration(milliseconds: 320);

  static const double _facePadding = 12;

  /// 比半排還寬的顏文字自己佔一整排。
  static const double _longFaceShare = 0.5;

  final GlobalKey _trashKey = GlobalKey();
  List<String>? _items;
  bool _dragging = false;
  bool _swallowing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final items = await KaomojiStore.load();
    if (mounted) setState(() => _items = items);
  }

  void _commit(List<String> items) {
    setState(() => _items = items);
    unawaited(KaomojiStore.save(items));
  }

  void _pick(String face) {
    HapticFeedback.selectionClick();
    widget.onPick(face);
  }

  void _add(String text) {
    final items = _items;
    if (items == null) return;
    final parsed = KaomojiStore.parse(text);
    final fresh = parsed.where((face) => !items.contains(face)).toList();
    if (fresh.isEmpty) {
      showThemedPillNotice(
        context,
        parsed.isEmpty
            ? L.pick(
                en: 'Nothing here to save',
                zhTW: '沒有可以存的顏文字',
                zhCN: '没有可以存的颜文字',
              )
            : L.pick(
                en: 'Already in your list',
                zhTW: '庫裡已經有了',
                zhCN: '库里已经有了',
              ),
      );
      return;
    }
    HapticFeedback.lightImpact();
    _commit(<String>[...fresh, ...items]);
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted) _add(data?.text ?? '');
  }

  Future<void> _openAddDialog() async {
    final text = await showHoltDialog<String>(
      context: context,
      builder: (dialogContext) => ManagedTextControllers(
        initialValues: const <String>[''],
        builder: (_, controllers) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          title: Text(
            L.pick(en: 'Add kaomoji', zhTW: '新增顏文字', zhCN: '新增颜文字'),
            style: YanciTheme.headingMedium,
          ),
          content: TextField(
            key: const ValueKey('kaomoji-add-field'),
            controller: controllers.single,
            autofocus: true,
            minLines: 1,
            maxLines: 5,
            style: YanciTheme.bodyText,
            decoration: YanciTheme.themedInputDecoration(
              hintText: L.pick(
                en: 'Paste here, one per line',
                zhTW: '貼在這裡，一行一個',
                zhCN: '贴在这里，一行一个',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(L.get('cancel')),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controllers.single.text),
              child: Text(L.get('save')),
            ),
          ],
        ),
      ),
    );
    if (text != null && mounted) _add(text);
  }

  void _moveTo(String face, String target) {
    final items = List<String>.of(_items!);
    final index = items.indexOf(target);
    items
      ..remove(face)
      ..insert(index, face);
    _commit(items);
  }

  void _throwAway(String face, Offset from) {
    final index = _items!.indexOf(face);
    HapticFeedback.mediumImpact();
    final trash = _trashKey.currentContext?.findRenderObject();
    if (trash is RenderBox && !MediaQuery.disableAnimationsOf(context)) {
      _swallowing = true;
      _flyIntoTrash(
        face,
        from: from,
        to: trash.localToGlobal(trash.size.center(Offset.zero)),
      );
    }
    _commit(List<String>.of(_items!)..removeAt(index));
    showThemedPillNotice(
      context,
      L.pick(en: 'Deleted', zhTW: '已刪除', zhCN: '已删除'),
      action: ThemedNoticeAction(
        label: L.pick(en: 'Undo', zhTW: '復原', zhCN: '撤销'),
        onPressed: () => unawaited(_restore(face, index)),
      ),
    );
  }

  /// 提示還在時工具盒可能已收起，所以從存檔讀，不依賴這個 widget 還活著。
  Future<void> _restore(String face, int index) async {
    final items = await KaomojiStore.load();
    if (items.contains(face)) return;
    items.insert(math.min(index, items.length), face);
    await KaomojiStore.save(items);
    if (mounted) setState(() => _items = items);
  }

  void _flyIntoTrash(String face, {required Offset from, required Offset to}) {
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeInCubic,
        onEnd: () {
          entry.remove();
          if (mounted) setState(() => _swallowing = false);
        },
        builder: (_, t, child) {
          final position = Offset.lerp(from, to, t)!;
          return Positioned(
            left: position.dx,
            top: position.dy,
            child: IgnorePointer(
              child: FractionalTranslation(
                translation: Offset(-0.5 * t, -0.5 * t),
                child: Transform.scale(scale: 1 - t, child: child),
              ),
            ),
          );
        },
        child: _floatingFace(face),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  TextStyle _faceStyle(Color color) => TextStyle(
    color: color,
    fontFamily: YanciTheme.fontFamily,
    fontSize: 13.5,
    height: 1.2,
  );

  Widget _faceBody(String face, {required Color color, Color? background}) =>
      Container(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: _facePadding),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          // 比一整排還長就縮小，不截掉半張臉。
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(face, maxLines: 1, style: _faceStyle(color)),
          ),
        ),
      );

  Widget _floatingFace(String face) => Material(
    color: YanciTheme.surfacePanel,
    elevation: 6,
    shadowColor: Colors.black.withValues(alpha: 0.3),
    borderRadius: BorderRadius.circular(14),
    child: _faceBody(face, color: YanciTheme.textPrimary),
  );

  Widget _faceButton(String face, {bool highlighted = false}) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: () => _pick(face),
      borderRadius: BorderRadius.circular(14),
      child: _faceBody(
        face,
        color: widget.foreground,
        background: highlighted
            ? widget.accent.withValues(alpha: 0.24)
            : widget.foreground.withValues(alpha: 0.07),
      ),
    ),
  );

  Widget _draggableFace(String face) => DragTarget<String>(
    key: ValueKey<String>('kaomoji-$face'),
    onWillAcceptWithDetails: (details) => details.data != face,
    onAcceptWithDetails: (details) => _moveTo(details.data, face),
    builder: (_, candidates, _) => LongPressDraggable<String>(
      data: face,
      delay: _liftDelay,
      onDragStarted: () => setState(() => _dragging = true),
      onDragEnd: (_) {
        if (mounted) setState(() => _dragging = false);
      },
      feedback: _floatingFace(face),
      childWhenDragging: Opacity(opacity: 0.28, child: _faceButton(face)),
      child: _faceButton(face, highlighted: candidates.isNotEmpty),
    ),
  );

  bool _isLong(String face, double rowWidth) {
    final width = TextPainter.computeMaxIntrinsicWidth(
      text: TextSpan(text: face, style: _faceStyle(widget.foreground)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    return width + _facePadding * 2 > rowWidth * _longFaceShare;
  }

  Widget _buildCorner() {
    if (!_dragging && !_swallowing) {
      return SizedBox(
        width: 44,
        height: 44,
        child: IconButton(
          key: const ValueKey('kaomoji-add'),
          tooltip: L.pick(en: 'Add kaomoji', zhTW: '新增顏文字', zhCN: '新增颜文字'),
          onPressed: _openAddDialog,
          padding: EdgeInsets.zero,
          icon: Icon(Icons.add_rounded, size: 22, color: widget.accent),
        ),
      );
    }
    return DragTarget<String>(
      key: const ValueKey('kaomoji-trash'),
      onAcceptWithDetails: (details) =>
          _throwAway(details.data, details.offset),
      builder: (_, candidates, _) => SizedBox(
        key: _trashKey,
        width: 60,
        height: 44,
        child: _TrashCan(
          lidOpen: candidates.isNotEmpty || _swallowing,
          color: widget.accent,
        ),
      ),
    );
  }

  Widget _buildExpanded(List<String> items) => Column(
    children: [
      ComposerPanelHeader(
        title: L.pick(en: 'Kaomoji', zhTW: '顏文字', zhCN: '颜文字'),
        color: widget.foreground,
        onBack: () => widget.onExpandedChanged(false),
        trailing: _buildCorner(),
      ),
      SizedBox(
        height: _gridHeight,
        width: double.infinity,
        child: GestureDetector(
          key: const ValueKey('kaomoji-blank'),
          behavior: HitTestBehavior.opaque,
          onLongPress: () => unawaited(_pasteFromClipboard()),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (_, constraints) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final face in items)
                        if (_isLong(face, constraints.maxWidth))
                          SizedBox(
                            width: constraints.maxWidth,
                            child: _draggableFace(face),
                          )
                        else
                          _draggableFace(face),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                  child: Text(
                    L.pick(
                      en: 'Long-press empty space to paste',
                      zhTW: '長按空白處貼上',
                      zhCN: '长按空白处粘贴',
                    ),
                    style: _faceStyle(
                      widget.foreground.withValues(alpha: 0.45),
                    ).copyWith(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  Widget _buildStrip(List<String> items) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Semantics(
          button: true,
          label: L.pick(en: 'All kaomoji', zhTW: '全部顏文字', zhCN: '全部颜文字'),
          excludeSemantics: true,
          child: InkWell(
            key: const ValueKey('kaomoji-open'),
            onTap: () => widget.onExpandedChanged(true),
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 6),
                  Text(
                    L.pick(en: 'Kaomoji', zhTW: '顏文字', zhCN: '颜文字'),
                    style: _faceStyle(
                      widget.accent,
                    ).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: widget.accent,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: EdgeFade(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 2),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) => _faceButton(items[index]),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = _items ?? const <String>[];
    return Material(
      type: MaterialType.transparency,
      child: widget.expanded ? _buildExpanded(items) : _buildStrip(items),
    );
  }
}

/// 有東西被拎起來時的垃圾桶：每隔一陣子抖一下，拖到上方就掀蓋不抖。
class _TrashCan extends StatefulWidget {
  const _TrashCan({required this.lidOpen, required this.color});

  final bool lidOpen;
  final Color color;

  @override
  State<_TrashCan> createState() => _TrashCanState();
}

class _TrashCanState extends State<_TrashCan>
    with SingleTickerProviderStateMixin {
  /// 一輪 1.3 秒，只有開頭這一段在抖，其餘靜止。
  static const double _trembleShare = 0.3;

  late final AnimationController _tremble = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTremble();
  }

  @override
  void didUpdateWidget(covariant _TrashCan oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTremble();
  }

  void _syncTremble() {
    if (widget.lidOpen || MediaQuery.disableAnimationsOf(context)) {
      _tremble
        ..stop()
        ..value = 0;
    } else if (!_tremble.isAnimating) {
      _tremble.repeat();
    }
  }

  @override
  void dispose() {
    _tremble.dispose();
    super.dispose();
  }

  double get _angle {
    final t = _tremble.value / _trembleShare;
    if (t >= 1) return 0;
    return math.sin(t * math.pi * 6) * 0.11 * (1 - t);
  }

  @override
  Widget build(BuildContext context) => Center(
    child: AnimatedBuilder(
      animation: _tremble,
      builder: (_, child) => Transform.rotate(
        angle: _angle,
        alignment: Alignment.bottomCenter,
        child: child,
      ),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: widget.lidOpen ? 1 : 0),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        builder: (_, lid, _) => CustomPaint(
          size: const Size(24, 26),
          painter: _TrashCanPainter(lid: lid, color: widget.color),
        ),
      ),
    ),
  );
}

class _TrashCanPainter extends CustomPainter {
  const _TrashCanPainter({required this.lid, required this.color});

  final double lid;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(
        Path()
          ..moveTo(5, 9)
          ..lineTo(6.2, 22)
          ..quadraticBezierTo(6.4, 24, 8.4, 24)
          ..lineTo(15.6, 24)
          ..quadraticBezierTo(17.6, 24, 17.8, 22)
          ..lineTo(19, 9),
        line,
      )
      ..drawLine(const Offset(10, 13), const Offset(10.3, 20), line)
      ..drawLine(const Offset(14, 13), const Offset(13.7, 20), line)
      // 蓋子以左端為軸掀開。
      ..save()
      ..translate(3, 7)
      ..rotate(-0.72 * lid)
      ..drawLine(Offset.zero, const Offset(18, 0), line)
      ..drawPath(
        Path()
          ..moveTo(6, 0)
          ..lineTo(6.6, -2.6)
          ..lineTo(11.4, -2.6)
          ..lineTo(12, 0),
        line,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_TrashCanPainter oldDelegate) =>
      oldDelegate.lid != lid || oldDelegate.color != color;
}
