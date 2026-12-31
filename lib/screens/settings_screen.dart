import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../services/legal_document.dart';
import '../services/feature_hint_service.dart';
import '../services/settings_manager.dart';
import '../services/settings/guide_settings.dart';
import '../widgets/themed_notice.dart';
import 'storage_screen.dart';
import '../widgets/font_settings_card.dart';
import '../widgets/section_title.dart';
import '../widgets/settings_page_scaffold.dart';
import '../widgets/help_switch_tile.dart';
import '../widgets/sidebar/sidebar_feature_settings.dart';
import '../widgets/yanci_sprite_overlay.dart';
import '../widgets/selection_handles.dart';
import '../theme/holt_page_transitions.dart';

/// 側邊欄「App 設定」的四頁。
enum SettingsSection {
  notifications,
  language,
  guide,
  storage;

  String get title => switch (this) {
    SettingsSection.notifications => L.pick(
      en: 'Alerts',
      zhTW: '通知',
      zhCN: '通知',
    ),
    SettingsSection.language => L.pick(
      en: 'Language & font',
      zhTW: '語言字體',
      zhCN: '语言字体',
    ),
    SettingsSection.guide => L.pick(en: 'Guide', zhTW: '引導', zhCN: '引导'),
    SettingsSection.storage => L.pick(
      en: 'Storage',
      zhTW: '儲存空間',
      zhCN: '储存空间',
    ),
  };
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.section});

  final SettingsSection section;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
    title: section.title,
    child: SettingsSectionBody(section: section),
  );
}

/// 一個子項的內容本體，不含頁面外殼：可以自成一頁，也可以在側邊欄直接展開。
class SettingsSectionBody extends StatefulWidget {
  const SettingsSectionBody({super.key, required this.section});

  final SettingsSection section;

  @override
  State<SettingsSectionBody> createState() => _SettingsSectionBodyState();
}

class _SettingsSectionBodyState extends State<SettingsSectionBody> {
  static const double _rowInset = 18;

  bool _vibrationEnabled = true;
  bool _guideEnabled = true;
  bool _switchesLoaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSwitches());
  }

  Future<void> _loadSwitches() async {
    final vibration = await UserSettings.getEnableVibration();
    final guide = await GuideSettings.isEnabled();
    if (!mounted) return;
    setState(() {
      _vibrationEnabled = vibration;
      _guideEnabled = guide;
      _switchesLoaded = true;
    });
  }

  /// 版本號只有 pubspec.yaml 一個源頭，不另外寫一份。
  Future<void> _showLicenses() async {
    final pubspec = await rootBundle.loadString('pubspec.yaml');
    if (!mounted) return;
    showLicensePage(
      context: context,
      applicationName: 'Holt',
      applicationVersion: RegExp(
        r'^version:\s*([^\s+]+)',
        multiLine: true,
      ).firstMatch(pubspec)?.group(1),
    );
  }

  Future<void> _showBundledDocument(String asset, String title) async {
    final text = await rootBundle.loadString(asset);
    if (!mounted) return;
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
            child: Text(L.pick(en: 'Close', zhTW: '關閉')),
          ),
        ],
      ),
    );
  }

  Widget _legalRow({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: 48,
      leading: Icon(icon, color: YanciTheme.accent),
      title: Text(label, style: YanciTheme.bodyText.copyWith(fontSize: 14)),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: YanciTheme.textSecondary,
      ),
      onTap: onTap,
    );
  }

  /// [inset] 關掉時由內容自帶左右留白（SidebarFeatureSettings 的列是這樣）。
  Widget _rows(List<Widget> children, {bool inset = true}) => Material(
    type: MaterialType.transparency,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: inset ? _rowInset : 0),
      child: Column(children: children),
    ),
  );

  Widget _buildDropdownRow(
    String title,
    String currentValue,
    List<String> items,
    Function(String) onChanged, {
    Map<String, String>? labels,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: YanciTheme.bodyText.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: YanciTheme.textPrimary,
            ),
          ),
          DropdownButton<String>(
            value: currentValue,
            underline: const SizedBox(),
            dropdownColor: YanciTheme.overlaySurface,
            icon: Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: YanciTheme.textSecondary,
            ),
            style: YanciTheme.bodyText.copyWith(
              fontSize: 13,
              color: YanciTheme.textPrimary,
            ),
            items: items
                .map(
                  (e) =>
                      DropdownMenuItem(value: e, child: Text(labels?[e] ?? e)),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSection() => switch (widget.section) {
    SettingsSection.notifications => [
      _rows(inset: false, [
        const SidebarFeatureSettings(
          section: SidebarFeatureSection.replyNotifications,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: _rowInset),
          child: HelpSwitchTile(
            title: L.get('settings_vibration'),
            description: L.get('settings_vibration_on'),
            value: _vibrationEnabled,
            enabled: _switchesLoaded,
            onChanged: (value) {
              setState(() => _vibrationEnabled = value);
              unawaited(UserSettings.saveEnableVibration(value));
            },
          ),
        ),
        // 像素精靈已停用；只有還開著的舊用戶看得到，關掉就消失。
        ValueListenableBuilder<bool>(
          valueListenable: SpriteOverlaySettings.enabled,
          builder: (_, on, _) => !on
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _rowInset),
                  child: HelpSwitchTile(
                    title: L.pick(en: 'Pixel Companion', zhTW: '桌面像素精靈'),
                    description: L.pick(
                      en: 'Shows a tiny animated companion overlay.',
                      zhTW: '在畫面邊緣顯示一隻會動的像素小精靈。',
                    ),
                    value: on,
                    onChanged: (value) =>
                        unawaited(SpriteOverlaySettings.setEnabled(value)),
                  ),
                ),
        ),
      ]),
    ],
    SettingsSection.language => [
      _rows([
        _buildDropdownRow(
          L.pick(en: 'Language', zhTW: '語言'),
          L.locale,
          L.localeNames.keys.toList(),
          (v) async {
            await L.setLocale(v);
            if (mounted) setState(() {});
          },
          labels: L.localeNames,
        ),
        const SettingsDivider(indent: 0),
        // 換 key：切語言時字體那塊的文字也要跟著換。
        FontSettingsCard(key: ValueKey(L.locale)),
      ]),
    ],
    SettingsSection.guide => [
      _rows([
        HelpSwitchTile(
          title: L.pick(en: 'Show the Guide', zhTW: '顯示嚮導', zhCN: '显示向导'),
          description: L.pick(
            en: 'Show the Guide at the top of the sidebar. Opening it is local; sending an API reply may use credit.',
            zhTW: '在側邊欄頂部顯示嚮導。打開頁面不消耗額度，使用 API 回覆才可能消耗額度。',
            zhCN: '在侧边栏顶部显示向导。打开页面不消耗额度，使用 API 回复才可能消耗额度。',
          ),
          value: _guideEnabled,
          enabled: _switchesLoaded,
          onChanged: (value) {
            setState(() => _guideEnabled = value);
            unawaited(GuideSettings.setEnabled(value));
          },
        ),
        const SettingsDivider(indent: 0),
        _legalRow(
          icon: Icons.tune_rounded,
          label: L.pick(
            en: 'Choose your relationship mode again',
            zhTW: '再次選擇相處模式',
            zhCN: '再次选择相处模式',
          ),
          onTap: () async {
            final navigator = Navigator.of(context);
            final confirmed = await showHoltDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                backgroundColor: YanciTheme.surfacePanel,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
                ),
                title: Text(
                  L.pick(
                    en: 'Choose relationship mode again?',
                    zhTW: '重新選擇相處模式？',
                    zhCN: '重新选择相处模式？',
                  ),
                ),
                content: Text(
                  L.pick(
                    en: 'Your characters and conversations stay unchanged. New choices are applied only after you confirm them in the guide.',
                    zhTW: '角色與對話不會被刪除；只有在引導內正式確認後，新的相處設定才會套用。',
                    zhCN: '角色与对话不会被删除；只有在引导内正式确认后，新的相处设置才会应用。',
                  ),
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(L.get('cancel')),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(L.pick(en: 'Continue', zhTW: '繼續', zhCN: '继续')),
                  ),
                ],
              ),
            );
            if (confirmed != true || !mounted) return;
            await UserSettings.prepareInitialSetupReplay();
            await navigator.pushNamed('/initial_setup');
          },
        ),
        const SettingsDivider(indent: 0),
        _legalRow(
          icon: Icons.tips_and_updates_outlined,
          label: L.pick(
            en: 'Show all feature hints again',
            zhTW: '重新顯示所有提示',
            zhCN: '重新显示所有提示',
          ),
          onTap: () async {
            await FeatureHintService.resetAll();
            await UserSettings.saveWeakGuidanceEnabled(true);
            if (!mounted) return;
            showThemedPillNotice(
              context,
              L.pick(
                en: 'Feature hints will appear again.',
                zhTW: '功能提示會重新顯示。',
                zhCN: '功能提示会重新显示。',
              ),
            );
          },
        ),
      ]),
    ],
    SettingsSection.storage => [
      _rows([
        _legalRow(
          icon: Icons.storage_rounded,
          label: L.pick(en: 'Manage storage', zhTW: '查看與清理（圖片、語音、模型、暫存）'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const StorageScreen()),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SectionTitle(
          L.pick(en: 'Legal & open source', zhTW: '法律與開源', zhCN: '法律与开源'),
        ),
      ),
      _rows([
        for (final document in LegalDocument.values) ...[
          _legalRow(
            icon: Icons.description_outlined,
            label: document.title,
            onTap: () => _showBundledDocument(document.asset, document.title),
          ),
          const SettingsDivider(indent: 0),
        ],
        _legalRow(
          icon: Icons.article_outlined,
          label: L.pick(en: 'Open-source licenses', zhTW: '開源授權'),
          onTap: _showLicenses,
        ),
        const SettingsDivider(indent: 0),
        _legalRow(
          icon: Icons.fact_check_outlined,
          label: L.pick(en: 'Third-party notices', zhTW: '第三方聲明'),
          onTap: () => _showBundledDocument(
            'THIRD_PARTY_NOTICES.md',
            L.pick(en: 'Third-party notices', zhTW: '第三方聲明'),
          ),
        ),
        const SettingsDivider(indent: 0),
        _legalRow(
          icon: Icons.privacy_tip_outlined,
          label: L.pick(en: 'Privacy', zhTW: '隱私說明'),
          onTap: () => _showBundledDocument(
            L.pick(
              en: 'PRIVACY.md',
              zhTW: 'PRIVACY.zh-TW.md',
              zhCN: 'PRIVACY.zh-CN.md',
            ),
            L.pick(en: 'Privacy', zhTW: '隱私說明'),
          ),
        ),
      ]),
    ],
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _buildSection(),
  );
}
