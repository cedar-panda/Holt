import 'package:flutter/material.dart';

import '../models/context_mode.dart';
import '../services/character_profile_auto_edit_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';

/// Displays a bottom sheet showing the exact fields modified by an autonomous
/// character profile edit, highlighting every newly added or changed clause
/// with the active theme's accent color (`YanciTheme.accent`), and optionally
/// letting the user revert the change with one tap.
Future<bool?> showCharacterProfileDiffSheet(
  BuildContext context, {
  required CharacterProfileRevision revision,
  required String characterDisplayName,
  Future<bool> Function()? onRevert,
}) {
  return showModalBottomSheet<bool>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CharacterProfileDiffSheet(
      revision: revision,
      characterDisplayName: characterDisplayName,
      onRevert: onRevert,
    ),
  );
}

class _CharacterProfileDiffSheet extends StatefulWidget {
  const _CharacterProfileDiffSheet({
    required this.revision,
    required this.characterDisplayName,
    this.onRevert,
  });

  final CharacterProfileRevision revision;
  final String characterDisplayName;
  final Future<bool> Function()? onRevert;

  @override
  State<_CharacterProfileDiffSheet> createState() =>
      _CharacterProfileDiffSheetState();
}

class _CharacterProfileDiffSheetState
    extends State<_CharacterProfileDiffSheet> {
  bool _reverting = false;

  Future<void> _handleRevert() async {
    final callback = widget.onRevert;
    if (_reverting || callback == null) return;
    setState(() => _reverting = true);
    try {
      final ok = await callback();
      if (mounted) Navigator.pop(context, ok);
    } finally {
      if (mounted) setState(() => _reverting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rev = widget.revision;
    final modeTag = rev.contextMode == ContextMode.rp
        ? L.pick(en: 'RP Profile', zhTW: 'RP 檔案', zhCN: 'RP 档案')
        : L.pick(en: 'Daily Profile', zhTW: '日常檔案', zhCN: '日常档案');
    final accent = YanciTheme.accent;

    // 底色鋪到螢幕底，安全區留在裡面，手勢條那段才不會透出後面的聊天。
    return Container(
      constraints: BoxConstraints(
        maxHeight:
            MediaQuery.sizeOf(context).height * 0.78 +
            MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: YanciTheme.surfacePanel,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: accent.withValues(alpha: 0.16), width: 0.7),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: YanciTheme.textSecondary.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          L.pick(
                            en: '${widget.characterDisplayName} · Profile Update',
                            zhTW: '「${widget.characterDisplayName}」的檔案更改',
                            zhCN: '「${widget.characterDisplayName}」的档案更改',
                          ),
                          style: YanciTheme.headingMedium.copyWith(
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rev.isReverted
                              ? L.pick(
                                  en: '$modeTag · Reverted',
                                  zhTW: '$modeTag · 已撤銷',
                                  zhCN: '$modeTag · 已撤销',
                                )
                              : L.pick(
                                  en: '$modeTag · Highlighted text marks this update',
                                  zhTW: '$modeTag · 主題重點色標註本次新增或改寫的字句',
                                  zhCN: '$modeTag · 主题重点色标注本次新增或改写的字句',
                                ),
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 12,
                            color: YanciTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: YanciTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: YanciTheme.textSecondary.withValues(alpha: 0.12),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                itemCount: rev.changedFields.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, index) {
                  final field = rev.changedFields[index];
                  final before = rev.before[field] ?? '';
                  final after = rev.after[field] ?? '';
                  final segments =
                      CharacterProfileAutoEditService.diffTextSegments(
                        before,
                        after,
                      );
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: YanciTheme.surfacePanel.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.14),
                        width: 0.7,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          CharacterProfileAutoEditService.fieldLabel(field),
                          style: YanciTheme.bodySmall.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        if (before.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            before,
                            style: YanciTheme.bodySmall.copyWith(
                              fontSize: 12.5,
                              height: 1.45,
                              color: YanciTheme.textSecondary.withValues(
                                alpha: 0.72,
                              ),
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        ProfileAccentDiffText(
                          segments: segments,
                          baseStyle: YanciTheme.bodySmall.copyWith(
                            fontSize: 14,
                            height: 1.55,
                            color: YanciTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (!rev.isReverted && widget.onRevert != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('profile-revision-revert-btn'),
                    onPressed: _reverting ? null : _handleRevert,
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: accent,
                      side: BorderSide(color: accent.withValues(alpha: 0.4)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    label: Text(
                      L.pick(
                        en: 'Undo this profile update',
                        zhTW: '撤銷此次更改',
                        zhCN: '撤销此次更改',
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Renders text with changed/added segments highlighted in the active theme's
/// accent color (`YanciTheme.accent`).
class ProfileAccentDiffText extends StatelessWidget {
  const ProfileAccentDiffText({
    super.key,
    required this.segments,
    required this.baseStyle,
  });

  final List<ProfileDiffSegment> segments;
  final TextStyle baseStyle;

  @override
  Widget build(BuildContext context) {
    final accent = YanciTheme.accent;
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final segment in segments)
            TextSpan(
              text: segment.text,
              style: segment.highlighted
                  ? baseStyle.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w600,
                      backgroundColor: accent.withValues(alpha: 0.13),
                    )
                  : baseStyle,
            ),
        ],
      ),
    );
  }
}
