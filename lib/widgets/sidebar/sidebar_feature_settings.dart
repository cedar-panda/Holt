import 'package:flutter/material.dart';

import '../../main.dart' show themeNotifier;

import '../../services/ios_callkit_service.dart';
import '../../services/ios_eventkit_service.dart';
import '../../services/locale_strings.dart';
import '../../services/mood_glow_service.dart';
import '../../services/reply_notification_service.dart';
import '../../services/settings/tts_settings.dart';
import '../../services/settings/user_settings.dart';
import '../../services/sticker_service.dart';
import '../../services/weather_sense_service.dart';
import '../../theme/app_theme.dart';
import 'sidebar_visual_tokens.dart';
import '../help_switch_tile.dart';
import '../holt_switch.dart';

/// 原地切換的開關。每一格放在它管的那件事旁邊（聲音、表情、App……），
/// 所以一個實例只畫一格。
enum SidebarFeatureSection {
  replyNotifications,
  phone,
  weather,
  stickerCollect,
  voicePreload,
  moodGlow,
}

class SidebarFeatureSettings extends StatefulWidget {
  const SidebarFeatureSettings({
    super.key,
    required this.section,
    this.onChatAvatarEnabled,
  });

  final SidebarFeatureSection section;

  /// 開啟心情流光會連帶打開聊天頭像；讓同頁的「頭像顯示」開關跟著更新。
  final VoidCallback? onChatAvatarEnabled;

  @override
  State<SidebarFeatureSettings> createState() => _SidebarFeatureSettingsState();
}

class _SidebarFeatureSettingsState extends State<SidebarFeatureSettings> {
  SidebarInk get ink => SidebarInk.of(context);

  /// 膠囊外觀不變，只把可點高度補到一般建議的最小觸控尺寸。
  static const double _moodPillMinTouchHeight = 44;

  bool? _replyNotifications;
  bool _savingReplyNotifications = false;
  bool? _iosCallKitEnabled;
  bool _savingIosCallKit = false;
  bool? _iosEventKitEnabled;
  bool _savingIosEventKit = false;
  bool? _globalWeatherEnabled;
  bool _savingGlobalWeather = false;
  bool? _globalStickerCollectEnabled;
  bool _savingGlobalStickerCollect = false;
  bool? _voiceBubblePreloadEnabled;
  bool _savingVoiceBubblePreload = false;
  MoodGlowScope? _moodScope;

  @override
  void initState() {
    super.initState();
    L.localeNotifier.addListener(_handleLocaleChanged);
    themeNotifier.addListener(_handleLocaleChanged);
    _loadFeatureSettings();
  }

  void _handleLocaleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    L.localeNotifier.removeListener(_handleLocaleChanged);
    themeNotifier.removeListener(_handleLocaleChanged);
    super.dispose();
  }

  Future<void> _loadFeatureSettings() async {
    final results = await Future.wait<Object>([
      MoodGlowService.getScope(),
      ReplyNotificationService.isEnabled(),
      IosCallKitService.isEnabled(),
      IosEventKitService.isEnabled(),
      WeatherSenseService.isGlobalEnabled(),
      StickerService.isGlobalModelCollectEnabled(),
      TtsSettings.getVoiceBubblePreloadEnabled(),
    ]);
    if (mounted) {
      setState(() {
        _moodScope = results[0] as MoodGlowScope;
        _replyNotifications = results[1] as bool;
        _iosCallKitEnabled = results[2] as bool;
        _iosEventKitEnabled = results[3] as bool;
        _globalWeatherEnabled = results[4] as bool;
        _globalStickerCollectEnabled = results[5] as bool;
        _voiceBubblePreloadEnabled = results[6] as bool;
      });
    }
  }

  Future<void> _setVoiceBubblePreloadEnabled(bool value) async {
    if (_savingVoiceBubblePreload) return;
    setState(() {
      _savingVoiceBubblePreload = true;
      _voiceBubblePreloadEnabled = value;
    });
    await TtsSettings.setVoiceBubblePreloadEnabled(value);
    if (!mounted) return;
    setState(() => _savingVoiceBubblePreload = false);
  }

  Future<void> _setGlobalStickerCollectEnabled(bool value) async {
    if (_savingGlobalStickerCollect) return;
    setState(() {
      _savingGlobalStickerCollect = true;
      _globalStickerCollectEnabled = value;
    });
    await StickerService.setGlobalModelCollectEnabled(value);
    if (!mounted) return;
    setState(() => _savingGlobalStickerCollect = false);
  }

  Future<void> _setIosCallKitEnabled(bool value) async {
    if (_savingIosCallKit) return;
    setState(() {
      _savingIosCallKit = true;
      _iosCallKitEnabled = value;
    });
    await IosCallKitService.setEnabled(value);
    if (!mounted) return;
    setState(() => _savingIosCallKit = false);
  }

  Future<void> _setIosEventKitEnabled(bool value) async {
    if (_savingIosEventKit) return;
    setState(() {
      _savingIosEventKit = true;
      _iosEventKitEnabled = value;
    });
    await IosEventKitService.setEnabled(value);
    if (!mounted) return;
    setState(() => _savingIosEventKit = false);
  }

  Future<void> _setGlobalWeatherEnabled(bool value) async {
    if (_savingGlobalWeather) return;
    setState(() {
      _savingGlobalWeather = true;
      _globalWeatherEnabled = value;
    });
    await WeatherSenseService.setGlobalEnabled(value);
    if (!mounted) return;
    setState(() => _savingGlobalWeather = false);
  }

  Future<void> _setReplyNotifications(bool value) async {
    final previous = _replyNotifications;
    setState(() {
      _replyNotifications = value;
      _savingReplyNotifications = true;
    });
    try {
      await ReplyNotificationService.setEnabled(value);
    } catch (_) {
      if (mounted) setState(() => _replyNotifications = previous);
    } finally {
      if (mounted) setState(() => _savingReplyNotifications = false);
    }
  }

  Future<void> _setMoodScope(MoodGlowScope scope) async {
    setState(() => _moodScope = scope);
    await MoodGlowService.saveScope(scope);
    if (scope != MoodGlowScope.off && !await UserSettings.getShowChatAvatar()) {
      await UserSettings.saveShowChatAvatar(true);
      if (!mounted) return;
      widget.onChatAvatarEnabled?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Chat avatars were enabled so Mood glow can be shown.',
              zhTW: '已自動開啟聊天頭像，讓心情流光可以顯示。',
              zhCN: '已自动开启聊天头像，让心情流光可以显示。',
            ),
          ),
        ),
      );
    }
    // 關掉時立刻收起目前窗口的光；重新開啟時下次進窗口再載入。
    if (scope == MoodGlowScope.off) MoodGlowService.activeColor.value = null;
  }

  /// 心情流光範圍（關／日常／RP／全部），放在主題工坊「頭像與流光」。
  /// 關閉＝聊天頭像與通話流光都不顯示，模型也不會被要求輸出顏色。
  Widget _moodGlowRow() {
    final current = _moodScope;
    String label(MoodGlowScope scope) => switch (scope) {
      MoodGlowScope.off => L.pick(en: 'Off', zhTW: '關', zhCN: '关'),
      MoodGlowScope.daily => L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常'),
      MoodGlowScope.rp => 'RP',
      MoodGlowScope.all => L.pick(en: 'All', zhTW: '全部', zhCN: '全部'),
    };
    return _moodSubRow(
      key: const ValueKey('sidebar-mood-glow-scope'),
      title: L.pick(en: 'Mood glow', zhTW: '心情流光', zhCN: '心情流光'),
      pills: [
        for (final scope in MoodGlowScope.values)
          _moodPill(
            key: ValueKey('mood-glow-scope-${scope.storageValue}'),
            text: label(scope),
            semantics:
                '${L.pick(en: 'Mood glow', zhTW: '心情流光', zhCN: '心情流光')} ${label(scope)}',
            selected: current == scope,
            onTap: current == null || current == scope
                ? null
                : () => _setMoodScope(scope),
          ),
      ],
    );
  }

  Widget _moodSubRow({
    required Key key,
    required String title,
    required List<Widget> pills,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: YanciTheme.bodySmall.copyWith(
                color: ink.itemTitle,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          ...pills,
        ],
      ),
    );
  }

  Widget _moodPill({
    required Key key,
    required String text,
    required String semantics,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    final accent = ink.accent;
    final secondary = ink.secondary;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: semantics,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: _moodPillMinTouchHeight,
            ),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: selected
                      ? accent.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: selected
                        ? accent.withValues(alpha: 0.5)
                        : secondary.withValues(alpha: 0.22),
                    width: 0.6,
                  ),
                ),
                child: Text(
                  text,
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? accent : ink.itemSubtitle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _replyNotificationTile() {
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-reply-notifications'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(en: 'Reply notifications', zhTW: '回覆通知', zhCN: '回复通知'),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('reply-notification-switch'),
            value: _replyNotifications ?? true,
            onChanged: _replyNotifications == null || _savingReplyNotifications
                ? null
                : _setReplyNotifications,
          ),
        ),
        onTap: _replyNotifications == null || _savingReplyNotifications
            ? null
            : () => _setReplyNotifications(!_replyNotifications!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (widget.section) {
      SidebarFeatureSection.replyNotifications => _replyNotificationTile(),
      SidebarFeatureSection.phone => Column(
        children: [
          if (IosEventKitService.isSupported) _iosEventKitTile(),
          if (IosCallKitService.isSupported) _iosCallKitTile(),
        ],
      ),
      SidebarFeatureSection.weather => _globalWeatherTile(),
      SidebarFeatureSection.stickerCollect => _globalStickerCollectTile(),
      SidebarFeatureSection.voicePreload => _voiceBubblePreloadTile(),
      SidebarFeatureSection.moodGlow => _moodGlowRow(),
    };
  }

  Widget _iosCallKitTile() {
    final enabled = _iosCallKitEnabled ?? false;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-ios-callkit'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(
            en: 'iOS native incoming calls',
            zhTW: 'iOS 原生來電畫面',
            zhCN: 'iOS 原生来电界面',
          ),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          L.pick(
            en: 'Use system CallKit screen when characters call you',
            zhTW: '角色來電時彈出系統通話畫面（會寫入系統通話紀錄）',
            zhCN: '角色来电时弹出系统通话界面（会写入系统通话记录）',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: ink.itemSubtitle,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('ios-callkit-switch'),
            value: enabled,
            onChanged: _iosCallKitEnabled == null || _savingIosCallKit
                ? null
                : _setIosCallKitEnabled,
          ),
        ),
        onTap: _iosCallKitEnabled == null || _savingIosCallKit
            ? null
            : () => _setIosCallKitEnabled(!enabled),
      ),
    );
  }

  Widget _iosEventKitTile() {
    final enabled = _iosEventKitEnabled ?? false;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-ios-eventkit'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(
            en: 'iPhone Reminders & Calendar',
            zhTW: '寫入提醒事項與行事曆',
            zhCN: '写入提醒事项与日历',
          ),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          L.pick(
            en: 'Let characters add agreed plans to iOS Reminders or Calendar',
            zhTW: '約好事情時，允許角色幫你加入系統提醒或行程',
            zhCN: '约好事情时，允许角色帮你加入系统提醒或日程',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: ink.itemSubtitle,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('ios-eventkit-switch'),
            value: enabled,
            onChanged: _iosEventKitEnabled == null || _savingIosEventKit
                ? null
                : _setIosEventKitEnabled,
          ),
        ),
        onTap: _iosEventKitEnabled == null || _savingIosEventKit
            ? null
            : () => _setIosEventKitEnabled(!enabled),
      ),
    );
  }

  Widget _voiceBubblePreloadTile() {
    final enabled = _voiceBubblePreloadEnabled ?? true;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-voice-bubble-preload'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(
            en: 'Auto-preload voice strips',
            zhTW: '語音條自動預合成',
            zhCN: '语音条自动预合成',
          ),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          L.pick(
            en: 'Synthesize in background for instant play; turn off to save TTS quota',
            zhTW: '收到語音條時背景預載音檔（點開秒播）；關閉可省 TTS 額度，點擊再合成',
            zhCN: '收到语音条时后台预载音频（点开秒播）；关闭可省 TTS 额度，点击再合成',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: ink.itemSubtitle,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('voice-bubble-preload-switch'),
            value: enabled,
            onChanged:
                _voiceBubblePreloadEnabled == null || _savingVoiceBubblePreload
                ? null
                : _setVoiceBubblePreloadEnabled,
          ),
        ),
        onTap: _voiceBubblePreloadEnabled == null || _savingVoiceBubblePreload
            ? null
            : () => _setVoiceBubblePreloadEnabled(!enabled),
      ),
    );
  }

  Widget _globalStickerCollectTile() {
    final enabled = _globalStickerCollectEnabled ?? false;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-global-sticker-collect'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(
            en: 'AI sticker collection (global)',
            zhTW: '模型自主收藏表情包（全域）',
            zhCN: '模型自主收藏表情包（全局）',
          ),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          L.pick(
            en: 'Default for all characters unless overridden per character',
            zhTW: '所有角色預設跟隨此開關，可於角色表情庫或對話 ＋ 單獨覆寫',
            zhCN: '所有角色默认跟随此开关，可于角色表情库或对话 ＋ 单独覆写',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: ink.itemSubtitle,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('global-sticker-collect-switch'),
            value: enabled,
            onChanged:
                _globalStickerCollectEnabled == null ||
                    _savingGlobalStickerCollect
                ? null
                : _setGlobalStickerCollectEnabled,
          ),
        ),
        onTap:
            _globalStickerCollectEnabled == null || _savingGlobalStickerCollect
            ? null
            : () => _setGlobalStickerCollectEnabled(!enabled),
      ),
    );
  }

  Widget _globalWeatherTile() {
    final enabled = _globalWeatherEnabled ?? false;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: const ValueKey('sidebar-global-weather'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        title: Text(
          L.pick(
            en: 'Weather sense (global)',
            zhTW: '天氣感知（全域，隱藏地區）',
            zhCN: '天气感知（全局，隐藏地区）',
          ),
          style: YanciTheme.bodyText.copyWith(
            color: ink.itemTitle,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          L.pick(
            en:
                'The character receives sensory weather only, with no place or coordinates, and must not infer them',
            zhTW: '角色只收到體感天氣，不含地名或座標，也不得由天氣推測所在地',
            zhCN: '角色只收到体感天气，不含地名或坐标，也不得由天气推测所在地',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: ink.itemSubtitle,
          ),
        ),
        trailing: Transform.scale(
          scale: HelpSwitchTile.switchScale,
          child: HoltSwitch(
            key: const ValueKey('global-weather-switch'),
            value: enabled,
            onChanged: _globalWeatherEnabled == null || _savingGlobalWeather
                ? null
                : _setGlobalWeatherEnabled,
          ),
        ),
        onTap: _globalWeatherEnabled == null || _savingGlobalWeather
            ? null
            : () => _setGlobalWeatherEnabled(!enabled),
      ),
    );
  }
}
