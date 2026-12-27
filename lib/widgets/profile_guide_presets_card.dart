import 'dart:async';

import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../services/profile_guide_preset_service.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';

/// 相處方式頁的「自定義預設方式」：日常/RP 切換下方的描邊卡片。
/// 點一則預設＝把它的內容套用到目前 user 角色、目前模式的交流指南。
class ProfileGuidePresetsCard extends StatefulWidget {
  const ProfileGuidePresetsCard({
    super.key,
    required this.currentContent,
    required this.onApply,
  });

  /// 目前交流指南的文字（用來判斷哪一則已勾選、新增時預填）。
  final String currentContent;

  /// 套用預設內容；由頁面寫入並保存。
  final Future<void> Function(ProfileGuidePreset preset) onApply;

  @override
  State<ProfileGuidePresetsCard> createState() =>
      _ProfileGuidePresetsCardState();
}

class _ProfileGuidePresetsCardState extends State<ProfileGuidePresetsCard> {
  List<ProfileGuidePreset> _presets = const <ProfileGuidePreset>[];
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final presets = await ProfileGuidePresetService.list();
    if (!mounted) return;
    setState(() => _presets = presets);
  }

  TextStyle get _neutralButton => TextStyle(
    color: YanciTheme.textSecondary,
    fontWeight: FontWeight.w500,
    fontFamily: YanciTheme.fontFamily,
  );

  Future<void> _apply(ProfileGuidePreset preset) async {
    final current = widget.currentContent.trim();
    final matching = ProfileGuidePresetService.matchingPresetId(
      _presets,
      current,
    );
    if (matching == preset.id) return;
    // 目前寫的內容不屬於任何預設：取代前問一聲，免得手打的內容不見。
    if (current.isNotEmpty && matching == null) {
      final ok = await showHoltDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          content: Text(
            L.pick(
              en: 'What you wrote here will be replaced by “${preset.name}”~',
              zhTW: '目前寫的內容會換成「${preset.name}」喔～',
              zhCN: '目前写的内容会换成「${preset.name}」哦～',
            ),
            style: YanciTheme.bodyText.copyWith(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                L.pick(en: 'Not yet', zhTW: '再等等', zhCN: '再等等'),
                style: _neutralButton,
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                L.pick(en: 'Replace', zhTW: '換掉', zhCN: '换掉'),
                style: _neutralButton,
              ),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await widget.onApply(preset);
  }

  Future<void> _edit({ProfileGuidePreset? preset}) async {
    final nameController = TextEditingController(text: preset?.name ?? '');
    final contentController = TextEditingController(
      text: preset?.content ?? widget.currentContent,
    );
    final saved = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          preset == null
              ? L.pick(en: 'New preset', zhTW: '新增預設方式', zhCN: '新增预设方式')
              : L.pick(en: 'Edit preset', zhTW: '編輯預設方式', zhCN: '编辑预设方式'),
          style: YanciTheme.headingMedium,
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('profile-preset-name'),
                controller: nameController,
                maxLength: ProfileGuidePresetService.maxNameLength,
                autofocus: preset == null,
                decoration: YanciTheme.themedInputDecoration(
                  hintText: L.pick(en: 'Name', zhTW: '名字', zhCN: '名字'),
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: TextField(
                  key: const Key('profile-preset-content'),
                  controller: contentController,
                  minLines: 4,
                  maxLines: null,
                  style: YanciTheme.bodyText.copyWith(fontSize: 13),
                  decoration: YanciTheme.themedInputDecoration(
                    hintText: L.pick(
                      en: 'How the character should get along with you…',
                      zhTW: '希望角色怎麼跟你相處…',
                      zhCN: '希望角色怎么跟你相处…',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消'),
              style: _neutralButton,
            ),
          ),
          TextButton(
            onPressed: () {
              if (ProfileGuidePresetService.normalizeName(
                nameController.text,
              ).isEmpty) {
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: Text(
              L.pick(en: 'Save', zhTW: '保存', zhCN: '保存'),
              style: TextStyle(
                color: YanciTheme.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    final name = nameController.text;
    final content = contentController.text;
    nameController.dispose();
    contentController.dispose();
    if (saved != true) return;
    if (preset == null) {
      await ProfileGuidePresetService.add(name: name, content: content);
    } else {
      await ProfileGuidePresetService.update(
        preset.copyWith(name: name, content: content),
      );
    }
    await _reload();
  }

  Future<void> _delete(ProfileGuidePreset preset) async {
    final ok = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: Text(
          L.pick(
            en: 'Delete “${preset.name}”? Roles already using it keep their text.',
            zhTW: '刪掉「${preset.name}」？已經套用的角色內容不會變。',
            zhCN: '删掉「${preset.name}」？已经套用的角色内容不会变。',
          ),
          style: YanciTheme.bodyText.copyWith(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              L.pick(en: 'Keep', zhTW: '留著', zhCN: '留着'),
              style: _neutralButton,
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              L.pick(en: 'Delete', zhTW: '刪掉', zhCN: '删掉'),
              style: _neutralButton,
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ProfileGuidePresetService.remove(preset.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final accent = YanciTheme.accent;
    final selectedId = ProfileGuidePresetService.matchingPresetId(
      _presets,
      widget.currentContent,
    );
    return DecoratedBox(
      key: const Key('profile-guide-presets-card'),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          L.pick(
                            en: 'Custom presets',
                            zhTW: '自定義預設方式',
                            zhCN: '自定义预设方式',
                          ),
                          style: YanciTheme.bodyText.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          L.pick(
                            en: 'Tick one to use it for this role',
                            zhTW: '勾選一個就套用到目前角色',
                            zhCN: '勾选一个就套用到当前角色',
                          ),
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 11,
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.65,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: YanciTheme.textSecondary.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            for (final preset in _presets)
              InkWell(
                key: ValueKey('profile-preset-${preset.id}'),
                onTap: () => unawaited(_apply(preset)),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8, right: 4),
                    child: Row(
                      children: [
                        Icon(
                          selectedId == preset.id
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: selectedId == preset.id
                              ? accent
                              : YanciTheme.textSecondary.withValues(alpha: 0.5),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            preset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YanciTheme.bodyText.copyWith(fontSize: 13.5),
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: L.pick(en: 'More', zhTW: '更多', zhCN: '更多'),
                          icon: Icon(
                            Icons.more_horiz_rounded,
                            size: 18,
                            color: YanciTheme.textSecondary.withValues(
                              alpha: 0.6,
                            ),
                          ),
                          color: YanciTheme.surfacePanel,
                          onSelected: (value) {
                            if (value == 'edit') {
                              unawaited(_edit(preset: preset));
                            } else if (value == 'delete') {
                              unawaited(_delete(preset));
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'edit',
                              child: Text(
                                L.pick(en: 'Edit', zhTW: '編輯', zhCN: '编辑'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(
                                L.pick(en: 'Delete', zhTW: '刪除', zhCN: '删除'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            TextButton.icon(
              key: const Key('profile-preset-add'),
              onPressed: () => unawaited(_edit()),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                L.pick(en: 'New preset', zhTW: '新增預設方式', zhCN: '新增预设方式'),
              ),
              style: TextButton.styleFrom(
                foregroundColor: YanciTheme.textSecondary,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size.fromHeight(44),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
