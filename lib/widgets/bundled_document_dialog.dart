import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../utils/markdown_headings.dart';
import 'selection_handles.dart';

/// 隨 App 附帶的文件（條款、隱私說明、第三方聲明）。設定頁與資格確認頁共用。
Future<void> showBundledDocument(
  BuildContext context, {
  required String asset,
  required String title,
}) async {
  final text = await rootBundle.loadString(asset);
  if (!context.mounted) return;
  await showHoltDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: YanciTheme.surfacePanel,
      title: Text(title, style: YanciTheme.headingMedium),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: asset.endsWith('.md')
              ? _markdown(text)
              : SelectableText(
                  text,
                  style: YanciTheme.bodySmall,
                  selectionControls: steadySelectionControls,
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭')),
        ),
      ],
    ),
  );
}

Widget _markdown(String text) {
  final body = YanciTheme.bodySmall;
  return MarkdownBody(
    data: text,
    selectable: true,
    onTapLink: (_, href, _) {
      final uri = Uri.tryParse(href ?? '');
      if (uri == null || !uri.isScheme('https')) return;
      launchUrl(uri, mode: LaunchMode.externalApplication);
    },
    styleSheet: MarkdownStyleSheet(
      p: body,
      listBullet: body,
      strong: body.copyWith(fontWeight: FontWeight.w600),
      a: body.copyWith(color: YanciTheme.accent),
      code: body.copyWith(fontFamily: 'monospace', color: YanciTheme.accent),
      h1Padding: const EdgeInsets.only(bottom: 4),
      h2Padding: const EdgeInsets.only(top: 12),
      h3Padding: const EdgeInsets.only(top: 8),
    ).withCappedHeadings(body),
  );
}
