import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/splash_screen.dart';
import '../services/locale_strings.dart';
import '../services/lunar_festival.dart';
import '../services/settings/theme_settings.dart';
import '../services/solar_term.dart';
import '../theme/app_theme.dart';
import 'context_mode_pill.dart';
import 'help_switch_tile.dart';

/// 主題工坊的「開屏」：先選、先看，按「使用」才換掉打開 App 時的畫面。
class SplashStyleCard extends StatefulWidget {
  const SplashStyleCard({super.key});

  @override
  State<SplashStyleCard> createState() => _SplashStyleCardState();
}

class _SplashStyleCardState extends State<SplashStyleCard> {
  /// 正在看的；跟 [_saved] 不同時右上角出現「使用」。
  SplashStyle _style = SplashStyle.classic;
  String _detail = '';

  /// 打開 App 時真正會放的。
  ({SplashStyle style, String detail}) _saved = (
    style: SplashStyle.classic,
    detail: '',
  );
  bool _followsFestivals = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final style = await ThemeSettings.getSplashStyle();
    final detail = await ThemeSettings.getSplashDetail();
    final followsFestivals = await ThemeSettings.getSplashFollowsFestivals();
    if (!mounted) return;
    setState(() {
      _style = style;
      _detail = detail.isEmpty ? _defaultDetail(style) : detail;
      _saved = (style: _style, detail: _detail);
      _followsFestivals = followsFestivals;
    });
  }

  /// 春節沒指定就是初一；節氣留空＝跟著當下的節氣走。
  static String _defaultDetail(SplashStyle style) =>
      style == SplashStyle.lunar ? LunarFestival.newYear.name : '';

  bool get _inUse => _saved == (style: _style, detail: _detail);

  void _select(SplashStyle style) => setState(() {
    _style = style;
    _detail = style == _saved.style ? _saved.detail : _defaultDetail(style);
  });

  void _pick(String detail) {
    setState(() => _detail = detail);
    _preview();
  }

  void _use() {
    setState(() => _saved = (style: _style, detail: _detail));
    unawaited(ThemeSettings.saveSplashChoice(_style, detail: _detail));
  }

  void _setFollowsFestivals(bool value) {
    setState(() => _followsFestivals = value);
    unawaited(ThemeSettings.saveSplashFollowsFestivals(value));
  }

  void _preview() => unawaited(
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) =>
            SplashScreen(
              previewStyle: _style,
              previewTerm: SolarTerm.values.asNameMap()[_detail],
              previewFestival: LunarFestival.values.asNameMap()[_detail],
            ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    ),
  );

  // 七格擠在一排，每個都要短。
  static String _label(SplashStyle style) => switch (style) {
    SplashStyle.classic => L.pick(en: 'Plain', zhTW: '平常', zhCN: '平常'),
    SplashStyle.blower => L.pick(en: 'Toot', zhTW: '喇叭', zhCN: '喇叭'),
    SplashStyle.solarTerm => L.pick(en: 'Terms', zhTW: '節氣', zhCN: '节气'),
    SplashStyle.code => L.pick(en: 'Code', zhTW: '代碼', zhCN: '代码'),
    SplashStyle.christmas => L.pick(en: 'Xmas', zhTW: '聖誕', zhCN: '圣诞'),
    SplashStyle.newYear => L.pick(en: 'NYE', zhTW: '跨年', zhCN: '跨年'),
    SplashStyle.lunar => L.pick(en: 'Lunar', zhTW: '春節', zhCN: '春节'),
  };

  /// 打開 App 時真正會放哪一個。
  String _inUseText() {
    final style = _label(_saved.style);
    final detail =
        SolarTerm.values.asNameMap()[_saved.detail]?.label ??
        LunarFestival.values.asNameMap()[_saved.detail]?.label ??
        (_saved.style == SplashStyle.solarTerm ? _followTermLabel : '');
    final name = detail.isEmpty || detail == style ? style : '$style · $detail';
    return L.pick(
      en: 'In use: $name',
      zhTW: '使用中：$name',
      zhCN: '使用中：$name',
    );
  }

  static String get _followTermLabel => L.pick(
    en: 'Current term',
    zhTW: '跟著當下節氣',
    zhCN: '跟着当下节气',
  );

  Widget _buildHint(String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontSize: 11,
      color: YanciTheme.textSecondary.withValues(alpha: 0.7),
      fontFamily: YanciTheme.fontFamily,
    ),
  );

  /// 點哪個就播哪個，並把它框起來；按「使用」才真的換上。
  Widget _buildOption(String detail, String label) {
    final selected = detail == _detail;
    return InkWell(
      key: ValueKey(
        'splash-preview-${detail.isEmpty ? 'follow-term' : detail}',
      ),
      borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
      onTap: () => _pick(detail),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
            color: selected
                ? YanciTheme.accent.withValues(alpha: 0.10)
                : Colors.transparent,
            border: Border.all(
              color: selected
                  ? YanciTheme.accent.withValues(alpha: 0.6)
                  : Colors.transparent,
              width: 0.8,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: selected ? YanciTheme.accent : YanciTheme.textSecondary,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOptionGrid(int columns, List<(String, String)> options) =>
      LayoutBuilder(
        builder: (context, constraints) => Wrap(
          children: [
            for (final (detail, label) in options)
              SizedBox(
                width: constraints.maxWidth / columns,
                child: _buildOption(detail, label),
              ),
          ],
        ),
      );

  Widget _buildTermOptions() => Column(
    children: [
      _buildOption('', _followTermLabel),
      // 中文一排六個剛好是一季；英文名長，一排放三個。
      _buildOptionGrid(L.locale == 'en' ? 3 : 6, [
        for (final term in SolarTerm.values) (term.name, term.label),
      ]),
    ],
  );

  Widget _buildFestivalOptions() =>
      _buildOptionGrid(LunarFestival.values.length, [
        for (final festival in LunarFestival.values)
          (festival.name, festival.label),
      ]);

  Widget _buildHeaderButton({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
    bool strong = false,
  }) => TextButton(
    key: key,
    onPressed: onPressed,
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
        color: onPressed == null
            ? YanciTheme.textSecondary.withValues(alpha: 0.6)
            : YanciTheme.accent,
        fontFamily: YanciTheme.fontFamily,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(YanciTheme.radiusCard),
      border: Border.all(
        color: YanciTheme.accent.withValues(alpha: 0.15),
        width: 0.8,
      ),
    ),
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 4),
            Icon(
              Icons.wb_twilight_rounded,
              size: 18,
              color: YanciTheme.textSecondary.withValues(alpha: 0.7),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                L.pick(en: 'Opening', zhTW: '開屏', zhCN: '开屏'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: YanciTheme.textPrimary,
                  fontFamily: YanciTheme.fontFamily,
                ),
              ),
            ),
            // 減少動態效果時開屏直接跳過，沒有東西可以預覽。
            if (!MediaQuery.disableAnimationsOf(context))
              _buildHeaderButton(
                key: const ValueKey('splash-style-preview'),
                label: L.pick(en: 'Preview', zhTW: '預覽', zhCN: '预览'),
                onPressed: _preview,
              ),
            _buildHeaderButton(
              key: const ValueKey('splash-style-use'),
              label: _inUse
                  ? L.pick(en: 'In use', zhTW: '使用中', zhCN: '使用中')
                  : L.pick(en: 'Use', zhTW: '使用', zhCN: '使用'),
              onPressed: _inUse ? null : _use,
              strong: true,
            ),
          ],
        ),
        SegmentedPill<SplashStyle>(
          key: const ValueKey('splash-style-pill'),
          values: SplashStyle.values,
          selected: _style,
          labelOf: _label,
          onChanged: _select,
        ),
        const SizedBox(height: 10),
        _buildHint(_inUseText()),
        if ((_style == SplashStyle.solarTerm || _style == SplashStyle.lunar) &&
            !MediaQuery.disableAnimationsOf(context)) ...[
          const SizedBox(height: 6),
          _style == SplashStyle.lunar
              ? _buildFestivalOptions()
              : _buildTermOptions(),
        ],
        const SizedBox(height: 8),
        HelpSwitchTile(
          key: const ValueKey('splash-follows-festivals'),
          title: L.pick(
            en: 'Switch on festivals',
            zhTW: '跟隨節日自動替換',
            zhCN: '跟随节日自动替换',
          ),
          description: L.pick(
            en: 'On Christmas, New Year, Lunar New Year, the Lantern Festival and each of the 24 solar terms, that day\'s opening plays instead. Other days use the one chosen above.',
            zhTW: '聖誕、跨年、除夕、春節、元宵和二十四節氣當天，換成那天的開屏；其他日子放上面選的。',
            zhCN: '圣诞、跨年、除夕、春节、元宵和二十四节气当天，换成那天的开屏；其他日子放上面选的。',
          ),
          value: _followsFestivals,
          onChanged: _setFollowsFestivals,
        ),
      ],
    ),
  );
}
