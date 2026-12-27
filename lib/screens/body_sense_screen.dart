import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/body_sense_service.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../widgets/gradient_background.dart';
import '../widgets/heartbeat_line.dart';
import '../widgets/help_switch_tile.dart';
import '../theme/holt_page_transitions.dart';

/// 身體頁：使用者自己的心跳、睡眠、活動，以及角色此刻感覺得到的那一句。
/// 沒有卡片框，段落之間只用漸隱分割線，跟「我的」頁同一套語言。
class BodySenseScreen extends StatefulWidget {
  const BodySenseScreen({super.key});

  @override
  State<BodySenseScreen> createState() => _BodySenseScreenState();
}

class _BodySenseScreenState extends State<BodySenseScreen>
    with SingleTickerProviderStateMixin {
  // 睡眠是夜裡的東西，用冷色跟心跳的主題色分開。
  /// 四個階段四種顏色（深→淺→亮→暖），一眼分得開。
  static const Map<String, Color> _stageColors = {
    'deep': Color(0xFF4B4FC4),
    'core': Color(0xFF3F8CFF),
    'asleep': Color(0xFF3F8CFF),
    'rem': Color(0xFF5FD4F4),
    'awake': Color(0xFFFF8A65),
  };

  late final AnimationController _beat;
  bool _loading = true;
  bool _enabled = false;
  List<String> _items = BodySenseService.allItems;
  BodySnapshot? _snapshot;
  List<BodyReadEntry> _log = const [];
  String _userName = '';

  @override
  void initState() {
    super.initState();
    _beat = AnimationController(vsync: this, duration: _beatDuration(null));
    BodySenseService.revision.addListener(_reload);
    unawaited(_reload());
  }

  @override
  void dispose() {
    BodySenseService.revision.removeListener(_reload);
    _beat.dispose();
    super.dispose();
  }

  /// 一拍的時間跟著真實心率；沒有新的心率就用 72 下／分的平常速度。
  Duration _beatDuration(BodySnapshot? s) {
    final bpm = s != null && s.heartFresh(DateTime.now()) ? s.heartRate! : 72.0;
    return Duration(milliseconds: (60000 / bpm.clamp(40, 180)).round());
  }

  Future<void> _reload() async {
    await BodySenseService.refreshAuthorizationOnce();
    final enabled = await BodySenseService.isEnabled();
    final items = await BodySenseService.items();
    final snapshot = enabled ? await BodySenseService.snapshot() : null;
    final log = await BodySenseService.readLog();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _items = items;
      _snapshot = snapshot;
      _log = log;
      _loading = false;
      _userName = L.pick(en: 'you', zhTW: '你');
    });
    _beat.duration = _beatDuration(snapshot);
    if (!MediaQuery.disableAnimationsOf(context)) _beat.repeat();
  }

  Future<void> _setEnabled(bool value, {List<String>? items}) async {
    final ok = await BodySenseService.setEnabled(value, items: items);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Health access was not granted. You can allow it in Settings › Health › Data Access.',
              zhTW: '沒有取得健康資料權限，可以到「設定 › 健康 › 資料取用」打開。',
              zhCN: '没有取得健康数据权限，可以到「设置 › 健康 › 数据访问」打开。',
            ),
          ),
        ),
      );
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Color.alphaBlend(
        YanciTheme.surfacePanel,
        YanciTheme.backgroundGradient.first,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(YanciTheme.radiusSheet),
        ),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          Future<void> toggleItem(String item, bool on) async {
            final next = [
              for (final i in BodySenseService.allItems)
                if (i == item ? on : _items.contains(i)) i,
            ];
            await _setEnabled(_enabled, items: next);
            setSheet(() {});
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HelpSwitchTile(
                    title: L.pick(en: 'Body sense', zhTW: '身體感知', zhCN: '身体感知'),
                    description: L.pick(
                      en: 'Lets characters feel your watch data in daily mode. Never in RP or group chats. Data stays on this phone.',
                      zhTW: '讓角色在日常模式感覺到你手錶的數據。RP 與群聊不會帶。資料只留在這台手機。',
                      zhCN: '让角色在日常模式感觉到你手表的数据。RP 与群聊不会带。数据只留在这台手机。',
                    ),
                    value: _enabled,
                    onChanged: (v) async {
                      await _setEnabled(v);
                      setSheet(() {});
                    },
                  ),
                  HelpSwitchTile(
                    title: L.pick(en: 'Heart', zhTW: '心跳', zhCN: '心跳'),
                    description: L.pick(
                      en: 'Heart rate, resting heart rate and HRV.',
                      zhTW: '心率、靜息心率與 HRV。',
                      zhCN: '心率、静息心率与 HRV。',
                    ),
                    value: _items.contains(BodySenseService.itemHeart),
                    enabled: _enabled,
                    onChanged: (v) => toggleItem(BodySenseService.itemHeart, v),
                  ),
                  HelpSwitchTile(
                    title: L.pick(en: 'Sleep', zhTW: '睡眠', zhCN: '睡眠'),
                    description: L.pick(
                      en: 'Your most recent sleep and its stages.',
                      zhTW: '最近一次睡眠的時長與階段。',
                      zhCN: '最近一次睡眠的时长与阶段。',
                    ),
                    value: _items.contains(BodySenseService.itemSleep),
                    enabled: _enabled,
                    onChanged: (v) => toggleItem(BodySenseService.itemSleep, v),
                  ),
                  HelpSwitchTile(
                    title: L.pick(en: 'Activity', zhTW: '活動', zhCN: '活动'),
                    description: L.pick(
                      en: 'Steps, active energy, exercise minutes and today\'s workouts.',
                      zhTW: '今天的步數、活動能量、運動分鐘與做了哪些運動。',
                      zhCN: '今天的步数、活动能量、运动分钟与做了哪些运动。',
                    ),
                    value: _items.contains(BodySenseService.itemActivity),
                    enabled: _enabled,
                    onChanged: (v) =>
                        toggleItem(BodySenseService.itemActivity, v),
                  ),
                  HelpSwitchTile(
                    title: L.pick(
                      en: 'Oxygen & breathing',
                      zhTW: '血氧與呼吸',
                      zhCN: '血氧与呼吸',
                    ),
                    description: L.pick(
                      en: 'Latest blood oxygen and breathing rate, with when they were measured.',
                      zhTW: '最近一次血氧與呼吸速率，附量到的時間。',
                      zhCN: '最近一次血氧与呼吸速率，附量到的时间。',
                    ),
                    value: _items.contains(BodySenseService.itemVitals),
                    enabled: _enabled,
                    onChanged: (v) =>
                        toggleItem(BodySenseService.itemVitals, v),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 背景要延伸到標題列後面：不然 AppBar 透明、底下沒東西，頂部是一整塊黑。
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          L.pick(en: 'Body', zhTW: '身體', zhCN: '身体'),
          style: YanciTheme.bodyText.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w500,
          ),
        ),
        actions: [
          IconButton(
            tooltip: L.pick(en: 'Settings', zhTW: '開關', zhCN: '开关'),
            icon: Icon(
              Icons.settings_outlined,
              color: YanciTheme.textSecondary,
            ),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: GradientBackground(
        child: SafeArea(
          child: _loading
              ? Center(
                  child: CircularProgressIndicator(color: YanciTheme.accent),
                )
              : !_enabled
              ? _buildOff()
              : _buildOn(),
        ),
      ),
    );
  }

  Widget _buildOff() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 56,
              width: 200,
              child: HeartbeatLine(color: YanciTheme.accent, progress: _beat),
            ),
            const SizedBox(height: 20),
            Text(
              L.pick(
                en: 'Let them feel your heartbeat, sleep and steps from your watch.',
                zhTW: '讓他感覺到你手錶上的心跳、睡眠和步數。',
                zhCN: '让他感觉到你手表上的心跳、睡眠和步数。',
              ),
              textAlign: TextAlign.center,
              style: YanciTheme.bodyText.copyWith(height: 1.6),
            ),
            const SizedBox(height: 8),
            Text(
              L.pick(
                en: 'Read-only. Stays on this phone.',
                zhTW: '只讀，只留在這台手機。',
                zhCN: '只读，只留在这台手机。',
              ),
              style: YanciTheme.bodySmall.copyWith(
                color: YanciTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: YanciTheme.accent,
                foregroundColor: Colors.white,
                minimumSize: const Size(160, 48),
              ),
              onPressed: () =>
                  _setEnabled(true, items: BodySenseService.allItems),
              child: Text(
                L.pick(en: 'Let them feel me', zhTW: '讓他感覺到我', zhCN: '让他感觉到我'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOn() {
    final s = _snapshot;
    final now = DateTime.now();
    final feel = s == null
        ? ''
        : BodySenseService.promptText(s, userName: _userName, forModel: false);
    return RefreshIndicator(
      color: YanciTheme.accent,
      onRefresh: () async {
        await BodySenseService.snapshot(force: true);
        await _reload();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
        children: [
          _hero(s, now),
          if (s != null && s.heartHourly.isNotEmpty) ...[
            _divider(dots: true),
            _heartChart(s, now),
          ],
          if (s?.sleepMinutes != null) ...[_divider(), _sleep(s!)],
          if (s != null && _hasActivity(s)) ...[_divider(), _activity(s)],
          if (s != null &&
              (s.restingHeartRate != null ||
                  s.hrvMs != null ||
                  s.spo2 != null ||
                  s.respiratoryRate != null)) ...[
            _divider(),
            _stats(s),
          ],
          if (feel.isNotEmpty) ...[
            _divider(redThread: true),
            _label(
              L.pick(
                en: 'What they can feel now',
                zhTW: '他現在感覺得到的',
                zhCN: '他现在感觉得到的',
              ),
              color: YanciTheme.redThread,
            ),
            const SizedBox(height: 10),
            Text(
              feel,
              textAlign: TextAlign.center,
              style: YanciTheme.bodyText.copyWith(fontSize: 14, height: 1.8),
            ),
          ],
          if (_log.isNotEmpty) ...[
            const SizedBox(height: 28),
            _label(
              L.pick(en: 'Recently felt by', zhTW: '最近碰過你的', zhCN: '最近碰过你的'),
            ),
            const SizedBox(height: 6),
            for (final entry in _log.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Text(
                      '${_dayLabel(entry.at, now)} ${BodySenseService.hm(entry.at)}',
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        entry.characterName,
                        textAlign: TextAlign.right,
                        style: YanciTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _hero(BodySnapshot? s, DateTime now) {
    final hr = s?.heartRate;
    final fresh = s?.heartFresh(now) ?? false;
    return Column(
      children: [
        const SizedBox(height: 8),
        Text(
          hr == null ? '—' : '${hr.round()}',
          style: TextStyle(
            fontFamily: YanciTheme.fontFamily,
            fontSize: 52,
            fontWeight: FontWeight.w700,
            height: 1.1,
            color: YanciTheme.accent,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          hr == null
              ? L.pick(en: 'No heart rate yet', zhTW: '還沒有心率', zhCN: '还没有心率')
              : L.pick(
                  en: 'bpm · ${BodySenseService.agoLabel(s!.heartRateAt!)}',
                  zhTW: '次／分 · ${BodySenseService.agoLabel(s.heartRateAt!)}',
                ),
          style: YanciTheme.bodySmall.copyWith(color: YanciTheme.textSecondary),
        ),
        const SizedBox(height: 10),
        Opacity(
          // 超過 20 分鐘沒新的心率：線還在跳，但退到背景，不假裝是此刻。
          opacity: fresh ? 1 : 0.4,
          child: SizedBox(
            height: 64,
            child: HeartbeatLine(color: YanciTheme.accent, progress: _beat),
          ),
        ),
      ],
    );
  }

  /// 健康 App 樣式：每小時一條最低～最高的範圍條，換成主題色；最新那筆是亮點。
  Widget _heartChart(BodySnapshot s, DateTime now) {
    final lows = s.heartHourly.map((h) => h.$2);
    final highs = s.heartHourly.map((h) => h.$3);
    final lo = lows.reduce(math.min).round();
    final hi = highs.reduce(math.max).round();
    return Column(
      children: [
        _label(L.pick(en: 'Today\'s heartbeat', zhTW: '今天的心跳', zhCN: '今天的心跳')),
        const SizedBox(height: 4),
        Text(
          L.pick(en: '$lo–$hi bpm', zhTW: '$lo–$hi 次／分', zhCN: '$lo–$hi 次／分'),
          style: YanciTheme.bodyText.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 140,
          child: CustomPaint(
            size: Size.infinite,
            painter: _HeartRangePainter(
              hours: s.heartHourly,
              latest: s.heartRate == null || s.heartRateAt == null
                  ? null
                  : (s.heartRateAt!, s.heartRate!),
              color: YanciTheme.accent,
              gridColor: YanciTheme.textSecondary.withValues(alpha: 0.16),
              labelStyle: YanciTheme.bodySmall.copyWith(
                fontSize: 10,
                color: YanciTheme.textSecondary,
              ),
              now: now,
            ),
          ),
        ),
      ],
    );
  }

  Widget _sleep(BodySnapshot s) {
    final shift = s.bedtimeShiftMinutes;
    final totals = s.stageMinutes;
    return Column(
      children: [
        _label(L.pick(en: 'Last sleep', zhTW: '最近一次睡眠', zhCN: '最近一次睡眠')),
        const SizedBox(height: 6),
        Text(
          BodySenseService.durationLabel(s.sleepMinutes!),
          style: TextStyle(
            fontFamily: YanciTheme.fontFamily,
            fontSize: 30,
            fontWeight: FontWeight.w700,
            color: YanciTheme.accent,
          ),
        ),
        if (shift != null && shift.abs() >= 10) ...[
          const SizedBox(height: 2),
          _caption(
            shift < 0
                ? L.pick(
                    en: '${BodySenseService.durationLabel(-shift)} earlier than the night before',
                    zhTW: '比前一晚早睡 ${BodySenseService.durationLabel(-shift)}',
                    zhCN: '比前一晚早睡 ${BodySenseService.durationLabel(-shift)}',
                  )
                : L.pick(
                    en: '${BodySenseService.durationLabel(shift)} later than the night before',
                    zhTW: '比前一晚晚睡 ${BodySenseService.durationLabel(shift)}',
                    zhCN: '比前一晚晚睡 ${BodySenseService.durationLabel(shift)}',
                  ),
          ),
        ],
        const SizedBox(height: 12),
        if (s.sleepSegments.isNotEmpty)
          SizedBox(
            height: 96,
            child: CustomPaint(
              size: Size.infinite,
              painter: _SleepStagesPainter(
                segments: s.sleepSegments,
                start: s.sleepStart!,
                end: s.sleepEnd!,
                colors: _stageColors,
                gridColor: YanciTheme.textSecondary.withValues(alpha: 0.12),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _caption(
              L.pick(
                en: 'asleep ${BodySenseService.hm(s.sleepStart!)}',
                zhTW: '${BodySenseService.hm(s.sleepStart!)} 睡著',
              ),
            ),
            _caption(
              L.pick(
                en: 'awake ${BodySenseService.hm(s.sleepEnd!)}',
                zhTW: '${BodySenseService.hm(s.sleepEnd!)} 醒來',
              ),
            ),
          ],
        ),
        if (totals.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 6,
            children: [
              for (final e in totals.entries)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _stageColors[e.key],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    _caption(
                      '${BodySenseService.stageLabel(e.key)} '
                      '${BodySenseService.durationLabel(e.value)}',
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }

  bool _hasActivity(BodySnapshot s) =>
      s.steps != null ||
      s.activeKcal != null ||
      s.exerciseMinutes != null ||
      s.workouts.isNotEmpty;

  Widget _activity(BodySnapshot s) {
    final cells = <(String, String)>[
      if (s.steps != null)
        ('${s.steps}', L.pick(en: 'Steps', zhTW: '步數', zhCN: '步数')),
      if (s.activeKcal != null)
        (
          '${s.activeKcal}',
          L.pick(en: 'Active kcal', zhTW: '活動大卡', zhCN: '活动大卡'),
        ),
      if (s.exerciseMinutes != null)
        (
          '${s.exerciseMinutes}',
          L.pick(en: 'Exercise min', zhTW: '運動分鐘', zhCN: '运动分钟'),
        ),
    ];
    return Column(
      children: [
        _label(L.pick(en: 'Today\'s activity', zhTW: '今天的活動', zhCN: '今天的活动')),
        const SizedBox(height: 10),
        if (cells.isNotEmpty) _cellRow(cells),
        for (final w in s.workouts)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                Icon(
                  Icons.directions_run_rounded,
                  size: 16,
                  color: YanciTheme.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    BodySenseService.workoutLabel(w.kind),
                    style: YanciTheme.bodyText,
                  ),
                ),
                _caption(
                  '${BodySenseService.hm(w.start)}–${BodySenseService.hm(w.end)}'
                  ' · ${w.end.difference(w.start).inMinutes}'
                  '${L.pick(en: ' min', zhTW: ' 分鐘', zhCN: ' 分钟')}'
                  '${w.kcal == null ? '' : ' · ${w.kcal} ${L.pick(en: 'kcal', zhTW: '大卡', zhCN: '大卡')}'}',
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _stats(BodySnapshot s) {
    final cells = <(String, String)>[
      if (s.restingHeartRate != null)
        (
          '${s.restingHeartRate!.round()}',
          L.pick(en: 'Resting', zhTW: '靜息心率', zhCN: '静息心率'),
        ),
      if (s.hrvMs != null) ('${s.hrvMs!.round()}ms', 'HRV'),
      if (s.spo2 != null && s.spo2At != null)
        (
          '${s.spo2!.round()}%',
          '${L.pick(en: 'SpO₂', zhTW: '血氧', zhCN: '血氧')} · ${BodySenseService.agoLabel(s.spo2At!)}',
        ),
      if (s.respiratoryRate != null && s.respiratoryRateAt != null)
        (
          s.respiratoryRate!.toStringAsFixed(1),
          '${L.pick(en: 'Breaths/min', zhTW: '呼吸／分', zhCN: '呼吸／分')} · ${BodySenseService.agoLabel(s.respiratoryRateAt!)}',
        ),
    ];
    // 一排最多三格，多的換行，免得字擠在一起。
    return Column(
      children: [
        for (var i = 0; i < cells.length; i += 3) ...[
          if (i > 0) const SizedBox(height: 16),
          _cellRow(cells.sublist(i, math.min(i + 3, cells.length))),
        ],
      ],
    );
  }

  Widget _cellRow(List<(String, String)> cells) {
    final line = YanciTheme.textSecondary.withValues(alpha: 0.18);
    return IntrinsicHeight(
      child: Row(
        children: [
          for (var i = 0; i < cells.length; i++) ...[
            if (i > 0) VerticalDivider(width: 1, thickness: 1, color: line),
            Expanded(
              child: Column(
                children: [
                  Text(
                    cells[i].$1,
                    style: YanciTheme.bodyText.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _caption(cells[i].$2),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _label(String text, {Color? color}) => Text(
    text,
    textAlign: TextAlign.center,
    style: YanciTheme.bodySmall.copyWith(
      color: color ?? YanciTheme.textSecondary,
    ),
  );

  Widget _caption(String text) => Text(
    text,
    style: YanciTheme.bodySmall.copyWith(
      fontSize: 11,
      color: YanciTheme.textSecondary,
    ),
  );

  /// 漸隱分割線；redThread 用在「他」的那一段之前。
  Widget _divider({bool dots = false, bool redThread = false}) {
    final base = redThread
        ? YanciTheme.redThread.withValues(alpha: 0.35)
        : YanciTheme.textSecondary.withValues(alpha: 0.2);
    final dotColor = redThread ? YanciTheme.redThread : YanciTheme.accent;
    Widget fade(List<Color> colors) => Expanded(
      child: Container(
        height: 1,
        decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 22),
      child: Row(
        children: [
          fade([Colors.transparent, base]),
          if (dots || redThread)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotColor.withValues(alpha: 0.7),
                  boxShadow: [
                    BoxShadow(
                      color: dotColor.withValues(alpha: 0.6),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
            ),
          fade([base, Colors.transparent]),
        ],
      ),
    );
  }

  String _dayLabel(DateTime at, DateTime now) {
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    return sameDay
        ? L.pick(en: 'Today', zhTW: '今天', zhCN: '今天')
        : '${at.month}/${at.day}';
  }
}

/// 健康 App 那種 24 小時心率圖：每小時一條圓頭範圍條（最低～最高），
/// 底下 0/6/12/18 時刻度、右邊三條參考線；最新那筆畫成亮點。
class _HeartRangePainter extends CustomPainter {
  _HeartRangePainter({
    required this.hours,
    required this.latest,
    required this.color,
    required this.gridColor,
    required this.labelStyle,
    required this.now,
  });

  final List<(DateTime, double, double)> hours;
  final (DateTime, double)? latest;
  final Color color;
  final Color gridColor;
  final TextStyle labelStyle;
  final DateTime now;

  static const double _axisHeight = 16;
  static const double _labelWidth = 28;

  @override
  void paint(Canvas canvas, Size size) {
    final start = now.subtract(const Duration(hours: 24));
    final chartW = size.width - _labelWidth;
    final chartH = size.height - _axisHeight;
    var lo = hours.map((h) => h.$2).reduce(math.min);
    var hi = hours.map((h) => h.$3).reduce(math.max);
    // 上下各留一點，並對齊到 10 的倍數，參考線才是整數。
    lo = ((lo - 5) / 10).floorToDouble() * 10;
    hi = ((hi + 5) / 10).ceilToDouble() * 10;
    if (hi - lo < 20) hi = lo + 20;
    double x(DateTime t) =>
        chartW * (t.difference(start).inSeconds / 86400).clamp(0.0, 1.0);
    double y(double bpm) => chartH * (1 - (bpm - lo) / (hi - lo));

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    for (final v in [lo, (lo + hi) / 2, hi]) {
      canvas.drawLine(Offset(0, y(v)), Offset(chartW, y(v)), grid);
      _text(canvas, '${v.round()}', Offset(chartW + 4, y(v) - 6));
    }
    for (var h = 0; h < 24; h += 6) {
      final tick = DateTime(now.year, now.month, now.day, h);
      for (final t in [tick, tick.subtract(const Duration(days: 1))]) {
        if (t.isBefore(start) || t.isAfter(now)) continue;
        canvas.drawLine(Offset(x(t), 0), Offset(x(t), chartH), grid);
        _text(
          canvas,
          h.toString().padLeft(2, '0'),
          Offset(x(t) + 2, chartH + 2),
        );
      }
    }

    final barWidth = math.max(3.0, chartW / 24 * 0.42);
    final bar = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = barWidth
      ..strokeCap = StrokeCap.round;
    for (final (at, minBpm, maxBpm) in hours) {
      final cx = x(at.add(const Duration(minutes: 30)));
      final top = y(maxBpm);
      // 只有一筆的小時：範圍是 0，畫成一顆點。
      final bottom = math.max(y(minBpm), top + 0.01);
      canvas.drawLine(Offset(cx, top), Offset(cx, bottom), bar);
    }
    final point = latest;
    if (point != null && !point.$1.isBefore(start)) {
      final o = Offset(x(point.$1), y(point.$2));
      canvas.drawCircle(o, 5.5, Paint()..color = color.withValues(alpha: 0.25));
      canvas.drawCircle(o, 3.5, Paint()..color = color);
    }
  }

  void _text(Canvas canvas, String text, Offset at) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_HeartRangePainter old) =>
      old.hours != hours || old.latest != latest || old.color != color;
}

/// 睡眠階段圖：清醒／REM／核心／深睡四條泳道，各自的顏色，按實際時間擺放。
class _SleepStagesPainter extends CustomPainter {
  _SleepStagesPainter({
    required this.segments,
    required this.start,
    required this.end,
    required this.colors,
    required this.gridColor,
  });

  final List<BodySleepSegment> segments;
  final DateTime start;
  final DateTime end;
  final Map<String, Color> colors;
  final Color gridColor;

  static const List<String> _lanes = ['awake', 'rem', 'core', 'deep'];

  @override
  void paint(Canvas canvas, Size size) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return;
    final laneH = size.height / _lanes.length;
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    for (var i = 1; i < _lanes.length; i++) {
      canvas.drawLine(
        Offset(0, laneH * i),
        Offset(size.width, laneH * i),
        grid,
      );
    }
    double x(DateTime t) =>
        size.width * (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
    for (final seg in segments) {
      final stage = seg.stage == 'asleep' ? 'core' : seg.stage;
      final lane = _lanes.indexOf(stage);
      if (lane < 0) continue;
      final rect = RRect.fromLTRBR(
        x(seg.start),
        laneH * lane + laneH * 0.18,
        math.max(x(seg.end), x(seg.start) + 2),
        laneH * (lane + 1) - laneH * 0.18,
        const Radius.circular(3),
      );
      canvas.drawRRect(rect, Paint()..color = colors[stage]!);
    }
  }

  @override
  bool shouldRepaint(_SleepStagesPainter old) =>
      old.segments != segments || old.colors != colors;
}
