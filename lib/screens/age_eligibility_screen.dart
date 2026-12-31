import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show CupertinoPicker, CupertinoPickerDefaultSelectionOverlay;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/legal_document.dart';
import '../services/locale_strings.dart';
import '../services/settings/user_settings.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/bundled_document_dialog.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/themed_notice.dart';
import 'home_screen.dart' show exportHoltBackup;
import 'splash_screen.dart';

/// Adult eligibility and current legal consent precede all interactive use.
/// Declining preserves access to encrypted export and system uninstall.
class AgeEligibilityScreen extends StatefulWidget {
  const AgeEligibilityScreen({super.key});

  @override
  State<AgeEligibilityScreen> createState() => _AgeEligibilityScreenState();
}

class _AgeEligibilityScreenState extends State<AgeEligibilityScreen> {
  static const _channel = MethodChannel('com.yanci.holt/age_eligibility');
  final _scrollController = ScrollController(keepScrollOffset: false);
  final _ageWheelController = FixedExtentScrollController(
    keepScrollOffset: false,
  );

  AgeEligibility? _eligibility;
  int? _age;
  List<String>? _documents;
  bool _busy = false;
  bool _ageWheelMoving = false;
  bool _loadFailed = false;
  bool _declined = false;
  bool _returningUser = false;
  bool _readToEnd = false;
  bool _termsAccepted = false;
  bool _disclaimerAcknowledged = false;

  bool get _blocked => _eligibility == AgeEligibility.underage;
  bool get _selectedUnderage =>
      _eligibility == AgeEligibility.unconfirmed &&
      _age != null &&
      _age! < UserSettings.minimumAge;
  bool get _canContinue {
    if (_busy || _ageWheelMoving || _loadFailed || _blocked || _declined) {
      return false;
    }
    if (_selectedUnderage) return true;
    final adultSelected =
        _eligibility == AgeEligibility.adult ||
        (_age != null && _age! >= UserSettings.minimumAge);
    return adultSelected &&
        _documents != null &&
        _readToEnd &&
        _termsAccepted &&
        _disclaimerAcknowledged;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_checkAfterLayout);
    _load();
  }

  @override
  void dispose() {
    _ageWheelController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _checkReadEnd() {
    if (!mounted ||
        _readToEnd ||
        _documents == null ||
        _blocked ||
        _declined ||
        _ageWheelMoving ||
        _selectedUnderage ||
        !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (position.hasContentDimensions && position.extentAfter <= 1) {
      setState(() => _readToEnd = true);
    }
  }

  void _checkAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkReadEnd());
  }

  Future<void> _load() async {
    try {
      final eligibility = await UserSettings.getAgeEligibility();
      final consent = await UserSettings.getLegalConsent();
      final returningUser = !await UserSettings.shouldShowInitialSetup();
      if (!mounted) return;
      if (eligibility == AgeEligibility.adult &&
          consent == LegalConsent.accepted) {
        await _enterApp();
        return;
      }
      setState(() {
        _eligibility = eligibility;
        _returningUser = returningUser;
        _declined = consent == LegalConsent.declined;
        _loadFailed = false;
        if (eligibility == AgeEligibility.unconfirmed) _age = null;
      });
      if (!_blocked && !_declined) await _loadDocuments();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _loadDocuments() async {
    final documents = await Future.wait(
      LegalDocument.values.map((doc) => doc.load()),
    );
    if (!mounted) return;
    setState(() => _documents = documents);
    _checkAfterLayout();
  }

  Future<void> _enterApp() async {
    if (!await UserSettings.canUseHolt()) return;
    final needsSetup = await UserSettings.shouldShowInitialSetup();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      needsSetup ? '/initial_setup' : '/home',
      (_) => false,
    );
    SplashScreen.markFinished();
  }

  Future<void> _continue() async {
    if (!_canContinue) return;
    setState(() => _busy = true);
    try {
      if (_eligibility == AgeEligibility.unconfirmed) {
        final age = _age!;
        final confirmed = await showAdaptiveConfirm(
          context: context,
          colors: AdaptiveSheetColors(null),
          preset: null,
          title: L.pick(en: 'Confirm age', zhTW: '確認年齡', zhCN: '确认年龄'),
          message: L.pick(
            en: 'You entered $age. Your answer cannot be changed after submitting.',
            zhTW: '你選擇了 $age 歲。送出後無法在 App 內更改。',
            zhCN: '你选择了 $age 岁。提交后无法在 App 内更改。',
          ),
          cancelLabel: L.get('cancel'),
          confirmLabel: L.pick(en: 'Confirm', zhTW: '確認', zhCN: '确认'),
        );
        if (!confirmed || !mounted) return;
        final eligibility = await UserSettings.confirmAge(age);
        if (!mounted) return;
        setState(() => _eligibility = eligibility);
        if (eligibility != AgeEligibility.adult) return;
      }
      await UserSettings.setLegalConsent(accepted: true);
      if (mounted) await _enterApp();
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSaveError() {
    if (!mounted) return;
    showThemedPillNotice(
      context,
      L.pick(
        en: 'Unable to save your answer.',
        zhTW: '無法儲存確認結果。',
        zhCN: '无法保存确认结果。',
      ),
      tone: ThemedNoticeTone.error,
    );
  }

  Future<void> _decline() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await UserSettings.setLegalConsent(accepted: false);
      if (!mounted) return;
      setState(() {
        _declined = true;
        _age = null;
        _ageWheelMoving = false;
        _readToEnd = false;
        _termsAccepted = false;
        _disclaimerAcknowledged = false;
      });
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewAgain() async {
    setState(() {
      _declined = false;
      _loadFailed = false;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    try {
      await _loadDocuments();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await exportHoltBackup(
        context,
        share: false,
        colors: AdaptiveSheetColors(null),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uninstall() async {
    if (_busy) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _channel.invokeMethod<void>('requestUninstall');
        return;
      } on PlatformException {
        // The device may disallow app removal by policy.
      } on MissingPluginException {
        // Fall back to manual instructions on an unsupported build.
      }
    }
    if (!mounted) return;
    await showAdaptiveConfirm(
      context: context,
      colors: AdaptiveSheetColors(null),
      preset: null,
      title: L.pick(en: 'Uninstall Holt', zhTW: '卸載 Holt', zhCN: '卸载 Holt'),
      message: L.pick(
        en: 'Remove Holt using your device’s app management controls. On iPhone or iPad, touch and hold Holt on the Home Screen, then choose Remove App and Delete App.',
        zhTW:
            '請使用裝置的 App 管理功能移除 Holt。iPhone 或 iPad 可在主畫面長按 Holt，選擇「移除 App」，再選擇「刪除 App」。',
        zhCN:
            '请使用设备的 App 管理功能移除 Holt。iPhone 或 iPad 可在主屏幕长按 Holt，选择“移除 App”，再选择“删除 App”。',
      ),
      confirmLabel: L.pick(en: 'OK', zhTW: '知道了', zhCN: '知道了'),
      cancelLabel: L.get('cancel'),
    );
  }

  List<Widget> _exitContent() => [
    Text(
      _blocked
          ? L.pick(
              en: 'You do not meet the age requirement',
              zhTW: '未符合使用年齡資格',
              zhCN: '未符合使用年龄资格',
            )
          : L.pick(en: 'Terms not accepted', zhTW: '尚未同意條款', zhCN: '尚未同意条款'),
      style: YanciTheme.headingMedium,
    ),
    const SizedBox(height: 12),
    Text(
      _blocked
          ? L.pick(
              en: 'Holt is for users aged 18 and above. Chat and model requests are unavailable.',
              zhTW: 'Holt 僅供年滿 18 歲者使用。聊天與模型請求已停用。',
              zhCN: 'Holt 仅供年满 18 岁者使用。聊天与模型请求已停用。',
            )
          : L.pick(
              en: 'Chat and model requests remain unavailable until you accept the current terms. You can review them again at any time.',
              zhTW: '同意目前的條款前，聊天與模型請求皆無法使用。你可以隨時重新閱讀。',
              zhCN: '同意当前的条款前，聊天与模型请求均无法使用。你可以随时重新阅读。',
            ),
      style: YanciTheme.bodyText,
    ),
    const SizedBox(height: 24),
    OutlinedButton(
      onPressed: _busy ? null : _export,
      child: Text(
        L.pick(en: 'Export local data', zhTW: '匯出本機資料', zhCN: '导出本机数据'),
      ),
    ),
    OutlinedButton(
      onPressed: _busy ? null : _uninstall,
      child: Text(
        L.pick(en: 'Uninstall Holt', zhTW: '卸載 Holt', zhCN: '卸载 Holt'),
      ),
    ),
    if (!_blocked)
      TextButton(
        onPressed: _busy ? null : _reviewAgain,
        child: Text(
          L.pick(en: 'Review terms again', zhTW: '重新閱讀條款', zhCN: '重新阅读条款'),
        ),
      ),
    const SizedBox(height: 8),
    Text(
      L.pick(
        en: 'Uninstalling removes data stored in the app. Save a backup first if you need to keep it.',
        zhTW: '卸載會移除 App 內的資料。如有需要，請先保存備份。',
        zhCN: '卸载会移除 App 内的数据。如有需要，请先保存备份。',
      ),
      style: YanciTheme.bodyText,
    ),
  ];

  Widget _ageWheel() {
    final style = YanciTheme.bodyText.copyWith(
      fontSize: (YanciTheme.bodyText.fontSize ?? 15) + 5,
      height: 1.2,
    );
    final itemExtent = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(style.fontSize!) * 1.2 + 20,
    );
    return Center(
      child: SizedBox(
        width: 224,
        height: itemExtent * 3.6,
        child: Semantics(
          label: L.pick(en: 'Age', zhTW: '年齡', zhCN: '年龄'),
          child: IgnorePointer(
            ignoring: _busy,
            child: EdgeFade(
              axis: Axis.vertical,
              extent: 30,
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0) {
                    if (notification is ScrollStartNotification &&
                        !_ageWheelMoving) {
                      setState(() => _ageWheelMoving = true);
                    } else if (notification is ScrollEndNotification &&
                        _ageWheelMoving) {
                      setState(() => _ageWheelMoving = false);
                      _checkAfterLayout();
                    }
                  }
                  return false;
                },
                child: CupertinoPicker.builder(
                  key: const ValueKey('eligibility-age-wheel'),
                  scrollController: _ageWheelController,
                  itemExtent: itemExtent,
                  diameterRatio: 1.5,
                  changeReportingBehavior: ChangeReportingBehavior.onScrollEnd,
                  selectionOverlay: CupertinoPickerDefaultSelectionOverlay(
                    background: YanciTheme.accent.withValues(alpha: 0.10),
                  ),
                  childCount: UserSettings.maximumAge + 2,
                  itemBuilder: (_, index) => Center(
                    child: Text(
                      index == 0
                          ? L.pick(en: 'Select age', zhTW: '請選擇', zhCN: '请选择')
                          : L.pick(
                              en: '${index - 1} years',
                              zhTW: '${index - 1} 歲',
                              zhCN: '${index - 1} 岁',
                            ),
                      style: style,
                    ),
                  ),
                  onSelectedItemChanged: (index) {
                    if (_busy || _declined) return;
                    setState(() => _age = index == 0 ? null : index - 1);
                    _checkAfterLayout();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _formContent() => [
    Text(
      _eligibility == AgeEligibility.adult
          ? L.pick(en: 'Confirm eligibility', zhTW: '使用資格確認', zhCN: '使用资格确认')
          : _returningUser
          ? L.pick(
              en: 'Hello! So glad to see you again!',
              zhTW: '你好！很高興又見到你！',
              zhCN: '你好！很高兴又见到你！',
            )
          : L.pick(
              en: 'Hello! So glad you came to try Holt!',
              zhTW: '你好！很高興你來嘗試 Holt！',
              zhCN: '你好！很高兴你来尝试 Holt！',
            ),
      style: YanciTheme.headingMedium,
    ),
    const SizedBox(height: 12),
    if (_eligibility == AgeEligibility.adult)
      Text(
        L.pick(
          en: 'Age eligibility confirmed.',
          zhTW: '已確認成年資格。',
          zhCN: '已确认成年资格。',
        ),
        style: YanciTheme.bodyText,
      )
    else ...[
      Text(
        L.pick(
          en: 'Before we start, please fill in your age~\nHolt does not record your age. It is currently for adults only ( *｀ω´)',
          zhTW: '在這之前需要補充一下你的年齡～\nHolt 不會記錄你的年齡，目前只給成年人使用 ( *｀ω´)',
          zhCN: '在这之前需要补充一下你的年龄～\nHolt 不会记录你的年龄，目前只给成年人使用 ( *｀ω´)',
        ),
        style: YanciTheme.bodyText,
      ),
      if (_returningUser) ...[
        const SizedBox(height: 8),
        Text(
          L.pick(
            en: 'Your companions and memories are all still here!',
            zhTW: '你的夥伴和記憶都還在！',
            zhCN: '你的伙伴和记忆都还在！',
          ),
          style: YanciTheme.bodyText,
        ),
      ],
      const SizedBox(height: 8),
      Text(
        _returningUser
            ? L.pick(
                en: 'Next, let’s look at our new little agreements ^^',
                zhTW: '接下來我們來看看新的小約定^^',
                zhCN: '接下来我们来看看新的小约定^^',
              )
            : L.pick(
                en: 'Next, please have a look at a few little agreements of ours.',
                zhTW: '接下來有些我們的小約定還麻煩你看看',
                zhCN: '接下来有些我们的小约定还麻烦你看看',
              ),
        style: YanciTheme.bodyText,
      ),
      const SizedBox(height: 16),
      _ageWheel(),
    ],
    if (!_selectedUnderage) ...[
      const SizedBox(height: 24),
      Text(
        L.pick(
          en: 'Read to the end to tick the boxes.',
          zhTW: '看到底，就能勾選確認。',
          zhCN: '看到底，就能勾选确认。',
        ),
        style: YanciTheme.bodyText,
      ),
      if (_documents == null)
        const Center(child: CircularProgressIndicator())
      else ...[
        for (var i = 0; i < LegalDocument.values.length; i++) ...[
          const SizedBox(height: 24),
          Text(LegalDocument.values[i].title, style: YanciTheme.headingMedium),
          const SizedBox(height: 12),
          Text(_documents![i], style: YanciTheme.bodyText),
        ],
        const SizedBox(height: 16),
        TextButton(
          key: const ValueKey('privacy-notes-link'),
          onPressed: () => showBundledDocument(
            context,
            asset: PrivacyNotes.asset,
            title: PrivacyNotes.title,
          ),
          child: Text(
            L.pick(en: 'View Privacy notes', zhTW: '查看《隱私說明》', zhCN: '查看《隐私说明》'),
          ),
        ),
        const SizedBox(height: 16),
        CheckboxListTile(
          key: const ValueKey('legal-terms-checkbox'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _termsAccepted,
          onChanged: _readToEnd && !_busy
              ? (value) => setState(() => _termsAccepted = value ?? false)
              : null,
          title: Text(
            L.pick(
              en: 'I have read and agree to the Terms of use.',
              zhTW: '我已閱讀並同意《使用條款》。',
              zhCN: '我已阅读并同意《使用条款》。',
            ),
          ),
        ),
        CheckboxListTile(
          key: const ValueKey('legal-disclaimer-checkbox'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _disclaimerAcknowledged,
          onChanged: _readToEnd && !_busy
              ? (value) =>
                    setState(() => _disclaimerAcknowledged = value ?? false)
              : null,
          title: Text(
            L.pick(
              en: 'I have read and understand the Disclaimer.',
              zhTW: '我已閱讀並理解《免責聲明》。',
              zhCN: '我已阅读并理解《免责声明》。',
            ),
          ),
        ),
      ],
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final showActions = !_blocked && !_declined && _eligibility != null;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _checkAfterLayout();
              return false;
            },
            child: Align(
              alignment: showActions ? Alignment.topCenter : Alignment.center,
              child: Scrollbar(
                controller: _scrollController,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Holt',
                          style: YanciTheme.headingMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 24),
                        if (_blocked || _declined)
                          ..._exitContent()
                        else if (_loadFailed) ...[
                          Text(
                            L.pick(
                              en: 'Unable to check eligibility or load the terms.',
                              zhTW: '無法確認使用資格或載入條款。',
                              zhCN: '无法确认使用资格或加载条款。',
                            ),
                            style: YanciTheme.bodyText,
                          ),
                          TextButton(
                            onPressed: _load,
                            child: Text(
                              L.pick(en: 'Retry', zhTW: '重試', zhCN: '重试'),
                            ),
                          ),
                        ] else if (_eligibility == null)
                          const Center(child: CircularProgressIndicator())
                        else
                          ..._formContent(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: showActions
            ? SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _decline,
                          child: Text(
                            L.pick(
                              en: 'Do not agree',
                              zhTW: '不同意',
                              zhCN: '不同意',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _canContinue ? _continue : null,
                          child: Text(
                            L.pick(en: 'Continue', zhTW: '繼續', zhCN: '继续'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
    );
  }
}
