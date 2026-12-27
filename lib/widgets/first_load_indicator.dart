import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_error_log_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';

/// 頁面第一次讀資料：失敗就記進錯誤紀錄並回傳錯誤，交給 [FirstLoadIndicator]。
Future<Object?> catchFirstLoad(
  Future<void> Function() load, {
  required String trigger,
}) async {
  try {
    await load();
    return null;
  } catch (error) {
    _record(error, trigger);
    return error;
  }
}

void _record(Object error, String trigger) => unawaited(
  AppErrorLogService.record(
    error: error,
    trigger: trigger,
    source: 'storage',
  ).catchError((Object _) {
    // 紀錄寫不進去不影響畫面，畫面上本來就有錯誤原文。
  }),
);

/// 第一次讀資料時的加載。讀取失敗或等太久就改成說明加重試，不會永遠轉圈。
class FirstLoadIndicator extends StatefulWidget {
  const FirstLoadIndicator({
    super.key,
    required this.error,
    required this.onRetry,
    this.showSpinner = true,
    this.color,
  });

  static const Duration slowAfter = Duration(seconds: 15);

  final Object? error;
  final VoidCallback onRetry;

  /// false＝等待時留白，只在出問題時才顯示。
  final bool showSpinner;

  /// 壓在自訂背景上時的字色。
  final Color? color;

  @override
  State<FirstLoadIndicator> createState() => _FirstLoadIndicatorState();
}

class _FirstLoadIndicatorState extends State<FirstLoadIndicator> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _startWaiting();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startWaiting() {
    _timer?.cancel();
    _timer = Timer(FirstLoadIndicator.slowAfter, () {
      if (widget.error != null) return;
      _record(
        TimeoutException('First load did not finish'),
        'first_load_stalled',
      );
      setState(() => _slow = true);
    });
  }

  void _retry() {
    setState(() => _slow = false);
    _startWaiting();
    widget.onRetry();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    if (error == null && !_slow) {
      return widget.showSpinner
          ? const Center(child: CircularProgressIndicator())
          : const SizedBox.shrink();
    }
    final color = widget.color ?? YanciTheme.textSecondary;
    final detail = error?.toString() ?? '';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              error == null
                  ? L.pick(
                      en: 'Still opening your data. If this stays, fully close the app and open it again.',
                      zhTW: '資料還沒打開。一直停在這裡的話，請把 App 完全關掉再開一次。',
                      zhCN: '数据还没打开。一直停在这里的话，请把 App 完全关掉再开一次。',
                    )
                  : L.pick(
                      en: 'Could not read your data.',
                      zhTW: '資料讀不出來。',
                      zhCN: '数据读不出来。',
                    ),
              textAlign: TextAlign.center,
              style: YanciTheme.bodySmall.copyWith(color: color),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 6),
              SelectableText(
                detail,
                maxLines: 4,
                textAlign: TextAlign.center,
                style: YanciTheme.bodySmall.copyWith(
                  color: color.withValues(alpha: 0.7),
                  fontSize: 11,
                ),
              ),
            ],
            TextButton(
              onPressed: _retry,
              style: TextButton.styleFrom(foregroundColor: YanciTheme.accent),
              child: Text(L.pick(en: 'Try again', zhTW: '再試一次', zhCN: '再试一次')),
            ),
          ],
        ),
      ),
    );
  }
}
