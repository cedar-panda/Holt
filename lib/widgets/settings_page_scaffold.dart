import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'page_ink.dart';
import 'faded_scroll_body.dart';
import 'gradient_background.dart';

/// 側邊欄各設定頁共用的外殼：置中標題、返回鍵、頂部漸隱，底下還有內容時
/// 浮一顆往下的箭頭。
class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: YanciTheme.spacingSm,
                  vertical: YanciTheme.spacingXs,
                ),
                child: SizedBox(
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: YanciTheme.headingMedium,
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          icon: Icon(
                            Icons.arrow_back_ios_rounded,
                            size: 20,
                            color: YanciTheme.textPrimary,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: FadedScrollBody(
                  showMoreHint: true,
                  // 不用 ListView：滑出畫面的卡會被回收，展開狀態與填到一半的
                  // 欄位跟著不見，回來又要重讀設定。
                  builder: (controller) => SingleChildScrollView(
                    controller: controller,
                    padding: const EdgeInsets.fromLTRB(2, 10, 2, 72),
                    child: child,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 設定列之間的主題色細線。
class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key, this.indent = 18});

  final double indent;

  @override
  Widget build(BuildContext context) => Divider(
    height: 13,
    thickness: 0.8,
    indent: indent,
    endIndent: indent,
    color: PageInk.of(context).accent.withValues(alpha: 0.2),
  );
}
