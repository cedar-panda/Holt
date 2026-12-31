import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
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
          child: SelectableText(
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
