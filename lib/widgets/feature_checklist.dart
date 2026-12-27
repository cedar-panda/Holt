import 'package:flutter/material.dart';

import '../services/body_sense_service.dart';
import '../services/ios_eventkit_service.dart';
import '../services/locale_strings.dart';
import '../services/tool_feature_settings.dart';
import '../services/weather_sense_service.dart';
import '../theme/app_theme.dart';

typedef FeatureUpdate = ToolFeatureState Function(ToolFeatureState state);

enum _RpUse { always, withDailyTools, never }

/// 「預設開關」與「存成預設」共用的一張清單。[forRp] 時把 RP 用不到的變灰。
class FeatureChecklist extends StatelessWidget {
  const FeatureChecklist({
    super.key,
    required this.state,
    required this.onChanged,
    this.forRp = false,
  });

  final ToolFeatureState state;

  /// null＝還在讀設定，先不給點。
  final ValueChanged<FeatureUpdate>? onChanged;
  final bool forRp;

  Widget _item(
    String id,
    String label,
    bool value,
    ToolFeatureState Function(ToolFeatureState state, bool value) update, {
    String? hint,
    _RpUse rp = _RpUse.always,
  }) {
    final blocked = !forRp
        ? null
        : switch (rp) {
            _RpUse.always => null,
            _RpUse.never => L.pick(
              en: 'Not used in RP',
              zhTW: 'RP 不使用',
              zhCN: 'RP 不使用',
            ),
            _RpUse.withDailyTools =>
              state.rpDailyLifeToolsEnabled
                  ? null
                  : L.pick(
                      en: 'Turn on Daily-life tools in RP first',
                      zhTW: '需先開「RP 中使用日常工具」',
                      zhCN: '需先开“RP 中使用日常工具”',
                    ),
          };
    final note = blocked ?? hint;
    final enabled = blocked == null && onChanged != null;
    return CheckboxListTile(
      key: ValueKey<String>('feature-check-$id'),
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
      enabled: enabled,
      title: Text(
        label,
        style: YanciTheme.bodyText.copyWith(
          fontSize: 14,
          color: blocked == null
              ? YanciTheme.textPrimary
              : YanciTheme.textSecondary.withValues(alpha: 0.5),
        ),
      ),
      subtitle: note == null
          ? null
          : Text(
              note,
              style: YanciTheme.bodySmall.copyWith(
                fontSize: 11,
                color: YanciTheme.textSecondary.withValues(alpha: 0.7),
              ),
            ),
      value: value && blocked == null,
      activeColor: YanciTheme.accent,
      onChanged: enabled
          ? (next) => onChanged!((f) => update(f, next ?? false))
          : null,
    );
  }

  Widget _allButton(String id, String label, bool value) => TextButton(
    key: ValueKey<String>('feature-check-$id'),
    onPressed: onChanged == null
        ? null
        : () => onChanged!((f) => f.withAll(value)),
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    final permissionHint = L.pick(
      en: 'Needs phone permission; Turn all on leaves it alone',
      zhTW: '要手機權限，「全部打開」不會動到它',
      zhCN: '要手机权限，“全部打开”不会动到它',
    );
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.end,
            children: <Widget>[
              _allButton(
                'all-on',
                L.pick(en: 'Turn all on', zhTW: '全部打開', zhCN: '全部打开'),
                true,
              ),
              _allButton(
                'all-off',
                L.pick(en: 'Turn all off', zhTW: '全部關掉', zhCN: '全部关掉'),
                false,
              ),
            ],
          ),
          _item(
            'memory',
            L.pick(en: 'Memory', zhTW: '記憶', zhCN: '记忆'),
            state.memoryEnabled,
            (f, v) => f.copyWith(memoryEnabled: v),
            hint: L.pick(
              en: 'Lets TA note new things; how is set in Memory mode',
              zhTW: '讓 TA 記新的事；怎麼記在「記憶模式」選',
              zhCN: '让 TA 记新的事；怎么记在“记忆模式”选',
            ),
          ),
          _item(
            'emotion',
            L.pick(en: 'Emotion coordinates', zhTW: '情緒座標', zhCN: '情绪坐标'),
            state.emotionEnabled,
            (f, v) => f.copyWith(emotionEnabled: v),
          ),
          _item(
            'draw',
            L.pick(en: 'Draw', zhTW: '畫畫', zhCN: '画画'),
            state.imageGenerationEnabled,
            (f, v) => f.copyWith(imageGenerationEnabled: v),
          ),
          _item(
            'search',
            L.pick(en: 'Web search', zhTW: '網路搜尋', zhCN: '网络搜索'),
            state.webSearchEnabled,
            (f, v) => f.copyWith(webSearchEnabled: v),
          ),
          _item(
            'diary',
            L.pick(en: 'Diary', zhTW: '日記', zhCN: '日记'),
            state.diaryEnabled,
            (f, v) => f.copyWith(diaryEnabled: v),
            rp: _RpUse.never,
          ),
          _item(
            'stickers',
            L.pick(en: 'Stickers', zhTW: '表情', zhCN: '表情'),
            state.stickersEnabled,
            (f, v) => f.copyWith(stickersEnabled: v),
            rp: _RpUse.withDailyTools,
          ),
          _item(
            'voice-strip',
            L.pick(en: 'Voice strips', zhTW: '語音條', zhCN: '语音条'),
            state.voiceStripEnabled,
            (f, v) => f.copyWith(voiceStripEnabled: v),
          ),
          _item(
            'call',
            L.pick(en: 'Calling you', zhTW: '打電話給你', zhCN: '打电话给你'),
            state.voiceCallEnabled,
            (f, v) => f.copyWith(voiceCallEnabled: v),
            rp: _RpUse.never,
          ),
          _item(
            'shells',
            L.pick(en: 'Shells', zhTW: '貝殼虛擬幣', zhCN: '贝壳虚拟币'),
            state.shellEconomyEnabled,
            (f, v) => f.copyWith(shellEconomyEnabled: v),
            rp: _RpUse.withDailyTools,
          ),
          _item(
            'greeting',
            L.pick(en: 'Home greeting', zhTW: '首頁問候語', zhCN: '首页问候语'),
            state.modelGreetingEnabled,
            (f, v) => f.copyWith(modelGreetingEnabled: v),
            rp: _RpUse.withDailyTools,
          ),
          _item(
            'email',
            L.pick(en: 'Write email', zhTW: '撰寫郵件', zhCN: '撰写邮件'),
            state.emailDraftEnabled,
            (f, v) => f.copyWith(emailDraftEnabled: v),
            rp: _RpUse.withDailyTools,
          ),
          _item(
            'bioclock',
            L.pick(en: 'Bio Clock', zhTW: '生物鐘', zhCN: '生物钟'),
            state.bioclockEnabled,
            (f, v) => f.copyWith(bioclockEnabled: v),
            rp: _RpUse.never,
          ),
          _item(
            'character-tools',
            L.pick(
              en: 'Whispers, own profile, X posts',
              zhTW: '悄悄話、改自己的資料、發 X',
              zhCN: '悄悄话、改自己的资料、发 X',
            ),
            state.characterToolsEnabled,
            (f, v) => f.copyWith(characterToolsEnabled: v),
            hint: L.pick(
              en: 'Each character still has its own settings',
              zhTW: '各角色另有自己的設定',
              zhCN: '各角色另有自己的设置',
            ),
          ),
          if (BodySenseService.isSupported)
            _item(
              'body',
              L.pick(en: 'Body sense', zhTW: '身體感知', zhCN: '身体感知'),
              state.bodySenseEnabled,
              (f, v) => f.copyWith(bodySenseEnabled: v),
              hint: permissionHint,
              rp: _RpUse.never,
            ),
          if (WeatherSenseService.isSupported)
            _item(
              'weather',
              L.pick(en: 'Weather', zhTW: '天氣', zhCN: '天气'),
              state.weatherEnabled,
              (f, v) => f.copyWith(weatherEnabled: v),
              hint: L.pick(
                en: 'Needs phone permission; characters set on their own keep their choice',
                zhTW: '要手機權限；單獨設過的角色照自己的',
                zhCN: '要手机权限；单独设过的角色照自己的',
              ),
              rp: _RpUse.never,
            ),
          _item(
            'unhurried',
            L.pick(en: 'No nagging', zhTW: '不催你', zhCN: '不催你'),
            state.unhurriedEnabled,
            (f, v) => f.copyWith(unhurriedEnabled: v),
            hint: L.pick(
              en: '“Turn all off” leaves it alone; characters set on their own keep their choice',
              zhTW: '「全部關掉」不會動到它；單獨設過的角色照自己的',
              zhCN: '“全部关掉”不会动到它；单独设过的角色照自己的',
            ),
            rp: _RpUse.never,
          ),
          if (IosEventKitService.isSupported)
            _item(
              'reminders',
              L.pick(
                en: 'Reminders & calendar',
                zhTW: '提醒事項與行事曆',
                zhCN: '提醒事项与日历',
              ),
              state.remindersEnabled,
              (f, v) => f.copyWith(remindersEnabled: v),
              hint: permissionHint,
              rp: _RpUse.never,
            ),
        ],
      ),
    );
  }
}
