import 'package:flutter/material.dart';

import '../models/email_draft.dart';
import '../services/email_draft_launcher.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import 'selection_handles.dart';
import '../theme/holt_page_transitions.dart';

class EmailDraftCard extends StatefulWidget {
  const EmailDraftCard({
    super.key,
    required this.draft,
    required this.onEdit,
    required this.onOpen,
    required this.onDelete,
    this.showAvatar = true,
  });

  final EmailDraft draft;
  final VoidCallback onEdit;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final bool showAvatar;

  @override
  State<EmailDraftCard> createState() => _EmailDraftCardState();
}

class _EmailDraftCardState extends State<EmailDraftCard>
    with TickerProviderStateMixin {
  bool _expanded = false;

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final recipient = widget.draft.to.isEmpty
        ? L.pick(en: 'Recipient not set', zhTW: '尚未填寫收件人', zhCN: '尚未填写收件人')
        : widget.draft.to;
    final subject = widget.draft.subject.isEmpty
        ? L.pick(en: 'No subject', zhTW: '無主旨', zhCN: '无主题')
        : widget.draft.subject;
    final surface = Color.alphaBlend(
      YanciTheme.accent.withValues(alpha: YanciTheme.isDark ? 0.12 : 0.08),
      YanciTheme.surfacePanel,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      container: true,
      label: L.pick(en: 'Local email draft', zhTW: '本機郵件草稿', zhCN: '本机邮件草稿'),
      expanded: _expanded,
      child: Padding(
        padding: EdgeInsets.only(
          left: widget.showAvatar ? 60 : YanciTheme.spacingMd,
          right: MediaQuery.sizeOf(context).width * 0.12,
          top: YanciTheme.spacingXs,
          bottom: YanciTheme.spacingXs,
        ),
        child: AnimatedSize(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _expanded
              ? _buildExpanded(surface, recipient, subject)
              : _buildCollapsed(surface, subject),
        ),
      ),
    );
  }

  Widget _buildCollapsed(Color surface, String subject) {
    return _card(
      surface: surface,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('email_draft_collapsed'),
          onTap: _toggleExpanded,
          borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: <Widget>[
                Icon(Icons.drafts_outlined, size: 17, color: YanciTheme.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    subject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YanciTheme.bodySmall.copyWith(
                      fontWeight: FontWeight.w700,
                      color: YanciTheme.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('email_draft_delete'),
                  tooltip: L.pick(
                    en: 'Delete draft',
                    zhTW: '刪除草稿',
                    zhCN: '删除草稿',
                  ),
                  onPressed: widget.onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  color: YanciTheme.textSecondary,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  padding: EdgeInsets.zero,
                ),
                Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: YanciTheme.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpanded(Color surface, String recipient, String subject) {
    return _card(
      surface: surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.drafts_outlined, size: 18, color: YanciTheme.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        L.pick(en: 'Email draft', zhTW: '郵件草稿', zhCN: '邮件草稿'),
                        style: YanciTheme.bodySmall.copyWith(
                          fontWeight: FontWeight.w700,
                          color: YanciTheme.textPrimary,
                        ),
                      ),
                      Text(
                        L.pick(
                          en: 'Local only · Not sent',
                          zhTW: '僅保存在本機 · 尚未寄出',
                          zhCN: '仅保存在本机 · 尚未发送',
                        ),
                        style: YanciTheme.bodySmall.copyWith(
                          fontSize: 10,
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('email_draft_delete'),
                  tooltip: L.pick(
                    en: 'Delete draft',
                    zhTW: '刪除草稿',
                    zhCN: '删除草稿',
                  ),
                  onPressed: widget.onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  color: YanciTheme.textSecondary,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  padding: EdgeInsets.zero,
                ),
                IconButton(
                  key: const ValueKey<String>('email_draft_collapse'),
                  tooltip: L.pick(en: 'Collapse', zhTW: '收起', zhCN: '收起'),
                  onPressed: _toggleExpanded,
                  icon: const Icon(Icons.expand_less_rounded, size: 20),
                  color: YanciTheme.textSecondary,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            _DraftLine(icon: Icons.alternate_email_rounded, text: recipient),
            const SizedBox(height: 7),
            Text(
              subject,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodyText.copyWith(
                fontWeight: FontWeight.w700,
                color: YanciTheme.textPrimary,
              ),
            ),
            if (widget.draft.body.isNotEmpty) ...<Widget>[
              const SizedBox(height: 7),
              SelectableText(
                widget.draft.body,
                maxLines: 6,
                style: YanciTheme.bodySmall.copyWith(
                  height: 1.45,
                  color: YanciTheme.textPrimary,
                ),
                selectionControls: steadySelectionControls,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const ValueKey<String>('email_draft_edit'),
                  onPressed: widget.onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: Text(L.pick(en: 'Edit', zhTW: '編輯', zhCN: '编辑')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: YanciTheme.accent,
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey<String>('email_draft_open'),
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: Text(
                    L.pick(
                      en: 'Choose email app',
                      zhTW: '選擇郵件 App',
                      zhCN: '选择邮件 App',
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: YanciTheme.accent,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Color surface, required Widget child}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
        border: Border.all(
          color: YanciTheme.accent.withValues(
            alpha: YanciTheme.isDark ? 0.30 : 0.22,
          ),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }
}

class _DraftLine extends StatelessWidget {
  const _DraftLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 15, color: YanciTheme.textSecondary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

Future<EmailDraftApp?> showEmailDraftAppPicker(
  BuildContext context, {
  required List<EmailDraftApp> availableApps,
  EmailDraftApp? lastApp,
}) {
  return showModalBottomSheet<EmailDraftApp>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    useSafeArea: true,
    backgroundColor: YanciTheme.surfacePanel,
    showDragHandle: true,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            L.pick(
              en: 'Choose an email app',
              zhTW: '選擇郵件 App',
              zhCN: '选择邮件 App',
            ),
            style: YanciTheme.headingMedium.copyWith(
              color: YanciTheme.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          for (final app in availableApps)
            ListTile(
              key: ValueKey<String>('email_app_${app.name}'),
              minTileHeight: 52,
              leading: Icon(
                app == EmailDraftApp.gmail
                    ? Icons.mark_email_unread_outlined
                    : Icons.mail_outline_rounded,
                color: YanciTheme.accent,
              ),
              title: Text(
                app == EmailDraftApp.gmail
                    ? 'Gmail'
                    : L.pick(en: 'System Mail', zhTW: '系統郵件', zhCN: '系统邮件'),
                style: YanciTheme.bodyText.copyWith(
                  color: YanciTheme.textPrimary,
                ),
              ),
              subtitle: app == lastApp
                  ? Text(
                      L.pick(en: 'Last used', zhTW: '上次使用', zhCN: '上次使用'),
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    )
                  : null,
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).pop(app),
            ),
        ],
      ),
    ),
  );
}

Future<EmailDraft?> showEmailDraftEditor(
  BuildContext context,
  EmailDraft draft,
) {
  return showModalBottomSheet<EmailDraft>(
    sheetAnimationStyle: holtSheetMotion,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: YanciTheme.surfacePanel,
    builder: (context) => _EmailDraftEditor(draft: draft),
  );
}

class _EmailDraftEditor extends StatefulWidget {
  const _EmailDraftEditor({required this.draft});

  final EmailDraft draft;

  @override
  State<_EmailDraftEditor> createState() => _EmailDraftEditorState();
}

class _EmailDraftEditorState extends State<_EmailDraftEditor> {
  late final TextEditingController _to = TextEditingController(
    text: widget.draft.to,
  );
  late final TextEditingController _subject = TextEditingController(
    text: widget.draft.subject,
  );
  late final TextEditingController _body = TextEditingController(
    text: widget.draft.body,
  );

  @override
  void dispose() {
    _to.dispose();
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  void _save() {
    final result = EmailDraft(
      to: _to.text,
      subject: _subject.text,
      body: _body.text,
    );
    if (result.isEmpty) return;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              L.pick(en: 'Edit email draft', zhTW: '編輯郵件草稿', zhCN: '编辑邮件草稿'),
              style: YanciTheme.headingMedium.copyWith(
                color: YanciTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey<String>('email_draft_to_field'),
              controller: _to,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: L.pick(
                  en: 'To (optional)',
                  zhTW: '收件人（可留空）',
                  zhCN: '收件人（可留空）',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('email_draft_subject_field'),
              controller: _subject,
              decoration: InputDecoration(
                labelText: L.pick(en: 'Subject', zhTW: '主旨', zhCN: '主题'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('email_draft_body_field'),
              controller: _body,
              minLines: 6,
              maxLines: 14,
              decoration: InputDecoration(
                alignLabelWithHint: true,
                labelText: L.pick(en: 'Message', zhTW: '正文', zhCN: '正文'),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _save,
                  child: Text(
                    L.pick(en: 'Save draft', zhTW: '儲存草稿', zhCN: '保存草稿'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
