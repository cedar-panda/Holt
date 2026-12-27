import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 頁面右上角選單的一列：圖示用重點色、字用主題字色。選單的底色、圓角、
/// 細邊在 [YanciTheme.themeData] 的 popupMenuTheme，不用各自再給。
PopupMenuItem<String> holtMenuItem({
  required String value,
  required IconData icon,
  required String label,
  bool danger = false,
  bool muted = false,
}) {
  final color = danger
      ? YanciTheme.redThread
      : muted
      ? YanciTheme.textSecondary
      : null;
  return PopupMenuItem<String>(
    value: value,
    height: 44,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color ?? YanciTheme.accent),
        const SizedBox(width: 10),
        Text(
          label,
          style: YanciTheme.bodyText.copyWith(
            fontSize: 14,
            color: color ?? YanciTheme.textPrimary,
          ),
        ),
        const SizedBox(width: 6),
      ],
    ),
  );
}
