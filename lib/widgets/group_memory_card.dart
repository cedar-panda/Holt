import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../memory/database.dart';
import '../models/background_preset.dart';
import '../models/group_chat.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'adaptive_sheet.dart';
import 'managed_text_controllers.dart';
import '../theme/holt_page_transitions.dart';

/// 記憶卡上可點的一個人（群成員，含已退出的）。
class GroupMemoryPerson {
  const GroupMemoryPerson({
    required this.id,
    required this.name,
    this.avatarPath = '',
    this.departed = false,
  });

  final String id;
  final String name;
  final String avatarPath;
  final bool departed;

  /// 這個群目前的成員＋已退出的成員。
  static List<GroupMemoryPerson> forGroup(
    GroupChat group,
    Map<String, Map<String, dynamic>> charactersById,
    Set<String> departedIds,
  ) {
    GroupMemoryPerson build(String id, {required bool departed}) {
      final row = charactersById[id];
      final name = (row?['name']?.toString() ?? '').trim();
      return GroupMemoryPerson(
        id: id,
        name: name.isEmpty ? '?' : name,
        avatarPath: (row?['avatar_path']?.toString() ?? '').trim(),
        departed: departed,
      );
    }

    return <GroupMemoryPerson>[
      for (final m in group.members) build(m.characterId, departed: false),
      for (final id in departedIds)
        if (group.memberFor(id) == null) build(id, departed: true),
    ];
  }
}

/// 小圓頭像；沒圖就放名字第一個字。群記憶相關畫面共用。
class GroupPersonAvatar extends StatelessWidget {
  const GroupPersonAvatar({
    super.key,
    required this.person,
    this.radius = 13,
    this.dimmed = false,
  });

  final GroupMemoryPerson person;
  final double radius;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final hasImage =
        person.avatarPath.isNotEmpty && File(person.avatarPath).existsSync();
    return Opacity(
      opacity: dimmed ? 0.35 : 1,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: YanciTheme.accent.withValues(alpha: 0.16),
        backgroundImage: hasImage ? FileImage(File(person.avatarPath)) : null,
        child: hasImage
            ? null
            : Text(
                person.name.characters.first,
                style: YanciTheme.bodySmall.copyWith(
                  fontSize: radius * 0.85,
                  color: YanciTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

/// 一條群記憶：內容點開就能改；「關於誰」「誰記得」各一排頭像，點一下加入或移除。
/// 群聊裡的群記憶頁和角色記憶頁的圈狀圖展開後都用這張。
class GroupMemoryCard extends StatefulWidget {
  const GroupMemoryCard({
    super.key,
    required this.memory,
    required this.people,
    this.onChanged,
    this.onDelete,
    this.colors,
    this.preset,
  });

  final GroupMemory memory;
  final List<GroupMemoryPerson> people;
  final ValueChanged<GroupMemory>? onChanged;
  final VoidCallback? onDelete;

  /// 放在自訂背景的面板上時給；不給照主題。
  final AdaptiveSheetColors? colors;
  final BackgroundPreset? preset;

  @override
  State<GroupMemoryCard> createState() => _GroupMemoryCardState();
}

class _GroupMemoryCardState extends State<GroupMemoryCard> {
  late GroupMemory _memory = widget.memory;
  late final AdaptiveSheetColors _colors =
      widget.colors ?? AdaptiveSheetColors(null);

  @override
  void didUpdateWidget(covariant GroupMemoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.memory != widget.memory) _memory = widget.memory;
  }

  Future<void> _save(GroupMemory next) async {
    setState(() => _memory = next);
    await DatabaseGroupChatsExtension.updateGroupMemory(next);
    widget.onChanged?.call(next);
  }

  Future<void> _editContent() async {
    final text = await showHoltDialog<String>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[_memory.content],
        builder: (ctx, controllers) => AdaptiveDialog(
          colors: _colors,
          preset: widget.preset,
          title: L.pick(en: 'Edit memory', zhTW: '修改記憶', zhCN: '修改记忆'),
          content: TextField(
            controller: controllers.single,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            style: _colors.on(YanciTheme.bodyText),
            cursorColor: _colors.palette?.primary,
            decoration: _colors.field(),
          ),
          actions: [
            AdaptiveDialogAction(
              color: _colors.primary,
              label: L.get('cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
            AdaptiveDialogAction(
              color: _colors.accent,
              label: L.get('confirm_ok'),
              strong: true,
              onTap: () {
                final value = controllers.single.text.trim();
                if (value.isNotEmpty) Navigator.pop(ctx, value);
              },
            ),
          ],
        ),
      ),
    );
    if (text == null || text == _memory.content) return;
    await _save(_memory.copyWith(content: text));
  }

  void _toggle({required bool about, required String id}) {
    HapticFeedback.selectionClick();
    final current = about ? _memory.aboutIds : _memory.rememberedBy;
    final next = current.contains(id)
        ? current.where((x) => x != id).toList()
        : <String>[...current, id];
    unawaited(
      _save(
        about
            ? _memory.copyWith(aboutIds: next)
            : _memory.copyWith(rememberedBy: next),
      ),
    );
  }

  Widget _peopleRow({required bool about}) {
    final selected = about ? _memory.aboutIds : _memory.rememberedBy;
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(
            about
                ? L.pick(en: 'About', zhTW: '關於誰', zhCN: '关于谁')
                : L.pick(en: 'Knows', zhTW: '誰記得', zhCN: '谁记得'),
            style: YanciTheme.bodySmall.copyWith(
              fontSize: 11,
              color: _colors.secondary.withValues(alpha: 0.75),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final person in widget.people)
                  Semantics(
                    button: true,
                    selected: selected.contains(person.id),
                    label: person.name,
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _toggle(about: about, id: person.id),
                      // 頭像 26，熱區 40。
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Center(
                          child: Tooltip(
                            message: person.departed
                                ? L.pick(
                                    en: '${person.name} (left)',
                                    zhTW: '${person.name}（已退出）',
                                    zhCN: '${person.name}（已退出）',
                                  )
                                : person.name,
                            child: Container(
                              padding: const EdgeInsets.all(1.5),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: selected.contains(person.id)
                                      ? _colors.accent
                                      : Colors.transparent,
                                  width: 1.4,
                                ),
                              ),
                              child: GroupPersonAvatar(
                                person: person,
                                radius: 12,
                                dimmed: !selected.contains(person.id),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editable = widget.memory.id != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
      decoration: BoxDecoration(
        color:
            _colors.palette?.primary.withValues(alpha: 0.07) ??
            YanciTheme.glassWhite.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color:
              _colors.palette?.primary.withValues(alpha: 0.16) ??
              YanciTheme.glassBorder,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: editable ? () => unawaited(_editContent()) : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      _memory.content,
                      style: YanciTheme.bodySmall.copyWith(
                        color: _colors.primary,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.onDelete != null)
                IconButton(
                  tooltip: L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: _colors.secondary.withValues(alpha: 0.65),
                  ),
                  onPressed: widget.onDelete,
                ),
            ],
          ),
          if (editable && widget.people.isNotEmpty) ...[
            _peopleRow(about: true),
            _peopleRow(about: false),
          ],
        ],
      ),
    );
  }
}
