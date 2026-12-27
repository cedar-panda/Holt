import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../memory/database.dart';
import '../models/group_chat.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../widgets/gradient_background.dart';
import '../widgets/group_memory_card.dart';

/// 角色記憶頁 → 群聊記憶：以這個角色為中心，周圍是跟他有共同群記憶的人。
/// 點人 → 一起待過的群（只有一個就跳過）→ 那個群裡關於他們的記憶。
/// 點中心 → 跟群有關、但沒牽扯到特定成員的記憶。
/// 只看這個角色自己記得的；沒有共同記憶的人不畫，免得點進去是空的。
class GroupMemoryCircleScreen extends StatefulWidget {
  const GroupMemoryCircleScreen({super.key, required this.characterId});

  final String characterId;

  @override
  State<GroupMemoryCircleScreen> createState() =>
      _GroupMemoryCircleScreenState();
}

/// 中心那個人的選取鍵；其他人用自己的角色 ID。
const String _selfKey = '';

class _GroupMemoryCircleScreenState extends State<GroupMemoryCircleScreen>
    with SingleTickerProviderStateMixin {
  /// 連線上流動的光點：一圈 3.2 秒。
  late final AnimationController _flow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  /// 人多時拆成內外兩圈，名字才不會互相擠。
  static const int _singleRingMax = 6;
  static const double _labelWidth = 100;

  /// 外圈頭像中心到邊界：半個熱區＋兩行名字。
  static const double _outerMargin = 62;
  bool _loading = true;
  List<GroupMemory> _memories = const <GroupMemory>[];
  Map<String, GroupChat> _groupsById = const <String, GroupChat>{};
  Map<String, Set<String>> _departures = const <String, Set<String>>{};
  Map<String, Map<String, dynamic>> _charById =
      const <String, Map<String, dynamic>>{};
  String? _selected;
  String? _selectedGroupId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final memories =
        await DatabaseGroupChatsExtension.getGroupMemoriesRememberedBy(
          widget.characterId,
        );
    final groups = await DatabaseGroupChatsExtension.getGroupChats();
    final departures = await DatabaseGroupChatsExtension.getGroupDepartures();
    final chars = await DatabaseHelper.getCharacters();
    if (!mounted) return;
    setState(() {
      _memories = memories;
      _groupsById = {for (final g in groups) g.id: g};
      _departures = departures;
      _charById = {for (final c in chars) (c['id']?.toString() ?? ''): c};
      _loading = false;
    });
  }

  /// 一條記憶牽涉到的其他人（關於誰＋誰記得，去掉中心自己）。
  Set<String> _othersIn(GroupMemory m) =>
      <String>{...m.aboutIds, ...m.rememberedBy}..remove(widget.characterId);

  Map<String, List<GroupMemory>> get _byPeer {
    final result = <String, List<GroupMemory>>{};
    for (final m in _memories) {
      if (!_groupsById.containsKey(m.groupId)) continue;
      for (final id in _othersIn(m)) {
        result.putIfAbsent(id, () => <GroupMemory>[]).add(m);
      }
    }
    return result;
  }

  List<GroupMemory> _memoriesFor(String key) => key == _selfKey
      ? _memories
            .where(
              (m) => _groupsById.containsKey(m.groupId) && _othersIn(m).isEmpty,
            )
            .toList()
      : _byPeer[key] ?? const <GroupMemory>[];

  GroupMemoryPerson _person(String id) {
    final row = _charById[id];
    final name = (row?['name']?.toString() ?? '').trim();
    return GroupMemoryPerson(
      id: id,
      name: name.isEmpty ? '?' : name,
      avatarPath: (row?['avatar_path']?.toString() ?? '').trim(),
    );
  }

  void _select(String key) {
    HapticFeedback.selectionClick();
    final groups = _memoriesFor(key).map((m) => m.groupId).toSet();
    setState(() {
      _selected = key;
      // 只有一個群就跳過群名那層，少點一次。
      _selectedGroupId = groups.length == 1 ? groups.single : null;
    });
  }

  Widget _buildCircle(Map<String, List<GroupMemory>> byPeer) {
    final peers = byPeer.keys.toList()
      ..sort((a, b) => byPeer[b]!.length.compareTo(byPeer[a]!.length));
    final maxCount = peers.isEmpty
        ? 1
        : peers.map((p) => byPeer[p]!.length).reduce(math.max);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = math.min(constraints.maxWidth, 340.0);
        final center = Offset(size / 2, size / 2);
        // 外圈留出名字的位置（名字在頭像外側）。
        final radius = size / 2 - _outerMargin;
        final twoRings = peers.length > _singleRingMax;
        final positions = <String, Offset>{
          for (var i = 0; i < peers.length; i++)
            peers[i]:
                center +
                Offset.fromDirection(
                  -math.pi / 2 + 2 * math.pi * i / peers.length,
                  twoRings && i.isOdd ? radius * 0.62 : radius,
                ),
        };
        return Center(
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _LinkPainter(
                      center: center,
                      centerRadius: 34,
                      endRadius: 24,
                      ends: {
                        for (final p in peers)
                          positions[p]!: byPeer[p]!.length / maxCount,
                      },
                      color: YanciTheme.accent,
                      flow: _flow,
                    ),
                  ),
                ),
                _node(
                  key: _selfKey,
                  person: _person(widget.characterId),
                  at: center,
                  canvasSize: size,
                  radius: 30,
                  labelAbove: false,
                ),
                for (final p in peers)
                  _node(
                    key: p,
                    person: _person(p),
                    at: positions[p]!,
                    canvasSize: size,
                    radius: 20,
                    count: byPeer[p]!.length,
                    // 名字放在離中心遠的那一側：線從中心來，就不會劃過名字。
                    labelAbove: positions[p]!.dy < center.dy - 1,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _node({
    required String key,
    required GroupMemoryPerson person,
    required Offset at,
    required double canvasSize,
    required double radius,
    required bool labelAbove,
    int? count,
  }) {
    final selected = _selected == key;
    final hit = math.max(radius * 2 + 8, 44.0);
    final width = math.max(hit, _labelWidth);
    final avatar = SizedBox(
      width: hit,
      height: hit,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? YanciTheme.accent : Colors.transparent,
                width: 1.6,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: YanciTheme.accent.withValues(alpha: 0.45),
                        blurRadius: 12,
                      ),
                    ]
                  : null,
            ),
            child: GroupPersonAvatar(person: person, radius: radius),
          ),
          if (count != null)
            Positioned(
              right: 0,
              top: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: YanciTheme.accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 10,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    // 不給固定高度：自選字體的行高不一，壓死高度會把字削掉一截。
    final label = Text(
      person.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: YanciTheme.bodySmall.copyWith(
        fontSize: 11,
        color: selected ? YanciTheme.accent : null,
      ),
    );
    return Positioned(
      left: at.dx - width / 2,
      // 固定頭像那一端，名字往外長，頭像就一直停在連線的端點上。
      top: labelAbove ? null : at.dy - hit / 2,
      bottom: labelAbove ? canvasSize - at.dy - hit / 2 : null,
      width: width,
      child: Semantics(
        button: true,
        selected: selected,
        label: person.name,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _select(key),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: labelAbove
                ? [label, const SizedBox(height: 2), avatar]
                : [avatar, const SizedBox(height: 2), label],
          ),
        ),
      ),
    );
  }

  Widget _buildDetail() {
    final key = _selected;
    if (key == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          L.pick(
            en: 'Tap someone to see what you both remember from group chats.',
            zhTW: '點一個人，看看你們在群裡一起留下的記憶。點中間是跟群有關、沒牽扯特定成員的事。',
            zhCN: '点一个人，看看你们在群里一起留下的记忆。点中间是跟群有关、没牵扯特定成员的事。',
          ),
          textAlign: TextAlign.center,
          style: YanciTheme.bodySmall,
        ),
      );
    }
    final memories = _memoriesFor(key);
    final groupIds = <String>{for (final m in memories) m.groupId};
    final groupId = _selectedGroupId;
    if (groupId == null) {
      return Column(
        children: [
          for (final id in groupIds)
            ListTile(
              leading: Icon(Icons.groups_rounded, color: YanciTheme.accent),
              title: Text(
                _groupsById[id]?.name ?? '',
                style: YanciTheme.bodyText,
              ),
              trailing: Text(
                '${memories.where((m) => m.groupId == id).length}',
                style: YanciTheme.bodySmall,
              ),
              onTap: () => setState(() => _selectedGroupId = id),
            ),
        ],
      );
    }
    final group = _groupsById[groupId];
    if (group == null) return const SizedBox.shrink();
    final people = GroupMemoryPerson.forGroup(
      group,
      _charById,
      _departures[groupId] ?? const <String>{},
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (groupIds.length > 1)
              IconButton(
                tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                onPressed: () => setState(() => _selectedGroupId = null),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
              ),
            Expanded(
              child: Text(
                group.name,
                style: YanciTheme.bodyText.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final m in memories.where((m) => m.groupId == groupId))
          GroupMemoryCard(
            key: ValueKey<int?>(m.id),
            memory: m,
            people: people,
            // 改了「誰記得」可能讓中心角色不再記得、或連線變了，重讀一次。
            onChanged: (_) => unawaited(_load()),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final byPeer = _byPeer;
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_ios_rounded, size: 20),
                    ),
                    Expanded(
                      child: Text(
                        L.pick(
                          en: 'Group memories',
                          zhTW: '群聊記憶',
                          zhCN: '群聊记忆',
                        ),
                        textAlign: TextAlign.center,
                        style: YanciTheme.headingMedium,
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _memories.isEmpty
                    ? Center(
                        child: Text(
                          L.pick(
                            en: 'No group memories this character remembers yet.',
                            zhTW: '這個角色還沒有記得的群聊記憶。',
                            zhCN: '这个角色还没有记得的群聊记忆。',
                          ),
                          style: YanciTheme.bodySmall,
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: [_buildCircle(byPeer), _buildDetail()],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 中心到每個人的連線：主題色發光、微彎，上面有光點往外流。
/// 越多共同記憶越粗越亮。線在頭像邊緣就停，不穿過頭像與名字。
class _LinkPainter extends CustomPainter {
  _LinkPainter({
    required this.center,
    required this.centerRadius,
    required this.endRadius,
    required this.ends,
    required this.color,
    required this.flow,
  }) : super(repaint: flow);

  final Offset center;
  final double centerRadius;
  final double endRadius;

  /// 端點 → 0～1 的相對數量。
  final Map<Offset, double> ends;
  final Color color;
  final Animation<double> flow;

  /// 彎曲程度：垂直方向偏移佔線長的比例。
  static const double _bend = 0.12;

  @override
  void paint(Canvas canvas, Size size) {
    var i = 0;
    for (final entry in ends.entries) {
      final delta = entry.key - center;
      final length = delta.distance;
      if (length <= centerRadius + endRadius) continue;
      final dir = delta / length;
      final start = center + dir * centerRadius;
      final end = entry.key - dir * endRadius;
      final normal = Offset(-dir.dy, dir.dx);
      final control =
          (start + end) / 2 + normal * (length * _bend * (i.isEven ? 1 : -1));
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
      final w = entry.value;
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4 + 6 * w
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.10 + 0.18 * w)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 + 1.8 * w
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.45 + 0.45 * w),
      );
      // 每條線的光點錯開出發，不會整齊劃一。
      final t = (flow.value + i * 0.17) % 1.0;
      final u = 1 - t;
      final dot = start * (u * u) + control * (2 * u * t) + end * (t * t);
      canvas.drawCircle(
        dot,
        5,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(dot, 2, Paint()..color = color);
      i++;
    }
  }

  @override
  bool shouldRepaint(covariant _LinkPainter old) =>
      old.ends != ends || old.color != color || old.center != center;
}
