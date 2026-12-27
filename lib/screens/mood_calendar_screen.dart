import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';

import '../memory/database.dart';
import '../models/character_diary_entry.dart';
import '../models/context_mode.dart';
import '../services/character_diary_service.dart';
import '../services/locale_strings.dart';
import '../services/mood_calendar_service.dart';
import '../services/settings/context_mode_settings.dart';
import '../services/settings_manager.dart';
import '../services/solar_term.dart';
import '../theme/app_theme.dart';
import '../widgets/gradient_background.dart';
import '../widgets/mood_stamp.dart';
import '../widgets/paper_grain.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/themed_notice.dart';
import 'mood_journal_screen.dart';
import 'saved_messages_screen.dart';
import '../widgets/selection_handles.dart';
import '../theme/holt_page_transitions.dart';

/// 把一個 RepaintBoundary 拍成 PNG，放進聊天輸入框上方的待發列。
Future<void> shareBoundaryToChat(BuildContext context, GlobalKey key) async {
  final boundary =
      key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) return;
  final image = await boundary.toImage(pixelRatio: 2);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) return;
  await MoodCalendarService.shareImage(data.buffer.asUint8List());
  if (!context.mounted) return;
  showThemedPillNotice(
    context,
    L.pick(
      en: 'Attached above the chat input. Open the chat to send it.',
      zhTW: '已掛在聊天輸入框上方，回到聊天就能發給 TA',
      zhCN: '已挂在聊天输入框上方，回到聊天就能发给 TA',
    ),
  );
}

/// 心情日曆：每天一枚角色當天心情流光顏色的印章，並串聯對話、角色日記、手帳與紀念日。
/// 一個月一張紙感卡片，左右滑換月；點選任一日期可在下方預覽當日拾光或補蓋心情章。
class MoodCalendarScreen extends StatefulWidget {
  const MoodCalendarScreen({super.key});

  @override
  State<MoodCalendarScreen> createState() => _MoodCalendarScreenState();
}

class _MoodCalendarScreenState extends State<MoodCalendarScreen>
    with SingleTickerProviderStateMixin {
  // 手勢行程故意拉長：卡片只跟手指一半，要拖過卡寬的這個比例才換月。
  static const double _dragFollow = 0.5;
  static const double _switchFraction = 0.38;
  static const double _tiltRadians = 0.024; // 約 1.4°
  static const double _avatarSize = 56;
  static const int _daysPerWeek = 7;

  final GlobalKey _cardKey = GlobalKey();
  late final AnimationController _thread = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );

  List<Map<String, dynamic>> _characters = const [];
  String? _characterId;
  bool _loaded = false;
  final ScrollController _bodyScrollController = ScrollController();
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  MoodCalendarMonthData _data = const MoodCalendarMonthData();
  int _selectedDay = DateTime.now().day;
  String _stampId = MoodCalendarService.defaultStampId;
  double _dragDx = 0;
  bool _dragging = false;
  int _slideDirection = 0; // -1 往前一個月、1 往後、0 直接跳（不滑）

  Map<int, Color> get _days => _data.moodDays;

  @override
  void initState() {
    super.initState();
    MoodCalendarService.revision.addListener(_reloadMonth);
    CharacterDiaryService.revision.addListener(_reloadMonth);
    _load();
  }

  @override
  void dispose() {
    MoodCalendarService.revision.removeListener(_reloadMonth);
    CharacterDiaryService.revision.removeListener(_reloadMonth);
    _thread.dispose();
    _bodyScrollController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _character {
    for (final character in _characters) {
      if (character['id'] == _characterId) return character;
    }
    return null;
  }

  int _defaultSelectedDayFor(DateTime month, MoodCalendarMonthData data) {
    final now = DateTime.now();
    final dayCount = DateTime(month.year, month.month + 1, 0).day;
    if (month.year == now.year && month.month == now.month) {
      return now.day.clamp(1, dayCount);
    }
    final activeDays = <int>{
      ...data.moodDays.keys,
      ...data.diaries.keys,
      ...data.milestones.keys,
      ...data.messageCounts.keys,
    }.toList()..sort();
    if (activeDays.isNotEmpty) {
      return activeDays.last.clamp(1, dayCount);
    }
    return 1;
  }

  Future<void> _load() async {
    // RP 是平行時空，不進心情日曆；只列目前開著日常模式的角色。
    final globalRp = await ContextModeSettings.getGlobalRpEnabled();
    final characters = (await DatabaseHelper.getCharacters())
        .where(
          (row) =>
              ContextModeSettings.modeOf(row, globalRp: globalRp) ==
              ContextMode.daily,
        )
        .toList(growable: false);
    final active = await UserSettings.getActiveCharacterId();
    final stampId = await MoodCalendarService.getStampId();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _characters = characters;
      _characterId = characters.any((c) => c['id'] == active)
          ? active
          : (characters.isEmpty ? null : characters.first['id'] as String?);
      _stampId = stampId;
    });
    await _reloadMonth(resetSelection: true);
  }

  Future<void> _reloadMonth({bool resetSelection = false}) async {
    final characterId = _characterId;
    if (characterId == null) return;
    final month = _month;
    final richData = await MoodCalendarService.loadMonthRichData(
      characterId,
      month.year,
      month.month,
    );
    final stampId = await MoodCalendarService.getStampId();
    if (!mounted || month != _month || characterId != _characterId) return;
    final dayCount = DateTime(month.year, month.month + 1, 0).day;
    setState(() {
      _data = richData;
      _stampId = stampId;
      if (resetSelection || _selectedDay < 1 || _selectedDay > dayCount) {
        _selectedDay = _defaultSelectedDayFor(month, richData);
      }
    });
  }

  void _goTo(DateTime month, {required int direction}) {
    final normalized = DateTime(month.year, month.month);
    final now = DateTime.now();
    setState(() {
      _month = normalized;
      _slideDirection = direction;
      _data = const MoodCalendarMonthData();
      _selectedDay =
          (normalized.year == now.year && normalized.month == now.month)
          ? now.day
          : 1;
      _dragDx = 0;
      _dragging = false;
    });
    _reloadMonth(resetSelection: true);
  }

  void _onDragEnd(double cardWidth) {
    if (_dragDx.abs() > cardWidth * _switchFraction) {
      // 往左拖＝看下一個月。
      final step = _dragDx < 0 ? 1 : -1;
      _goTo(DateTime(_month.year, _month.month + step), direction: step);
    } else {
      setState(() {
        _dragDx = 0;
        _dragging = false;
      });
    }
  }

  /// 每個月的卡片歪不歪由月份決定：同一個月每次打開都是同一個角度。
  double _tiltFor(DateTime month) {
    final pick = Random(month.year * 12 + month.month).nextInt(3);
    return (pick - 1) * _tiltRadians;
  }

  Future<void> _pickMonth() async {
    final picked = await showModalBottomSheet<DateTime>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _MonthPickerSheet(initial: _month),
    );
    if (picked == null || !mounted) return;
    _goTo(picked, direction: 0);
    // 直接跳的時候不滑動，讓紅線在卡片上過一遍。
    if (!MediaQuery.disableAnimationsOf(context)) _thread.forward(from: 0);
  }

  Future<void> _pickCharacter() async {
    final picked = await showModalBottomSheet<String>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ThemedSheetContainer(
        title: L.pick(en: 'Switch Companion', zhTW: '切換角色日曆', zhCN: '切换角色日历'),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.52,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final character in _characters)
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: _Avatar(
                      path: character['avatar_path'] as String?,
                      size: 38,
                    ),
                    title: Text(
                      '${character['name'] ?? ''}',
                      style: TextStyle(color: YanciTheme.textPrimary),
                    ),
                    trailing: character['id'] == _characterId
                        ? Icon(Icons.check_rounded, color: YanciTheme.accent)
                        : null,
                    onTap: () => Navigator.of(
                      sheetContext,
                    ).pop(character['id'] as String),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == _characterId || !mounted) return;
    setState(() {
      _characterId = picked;
      _data = const MoodCalendarMonthData();
    });
    await _reloadMonth(resetSelection: true);
  }

  Future<void> _pickStamp() async {
    final previewColor =
        _days[_selectedDay] ?? _data.dominantMoodColor ?? YanciTheme.accent;
    final picked = await showModalBottomSheet<String>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _StampPickerSheet(
        currentStampId: _stampId,
        previewColor: previewColor,
      ),
    );
    if (picked == null) return;
    if (picked.isNotEmpty) {
      if (mounted) {
        setState(() => _stampId = picked);
      }
      await MoodCalendarService.saveStampId(picked);
      return;
    }
    // 自訂：白色圖案、透明底的 PNG，顏色由每天的心情決定。
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file != null) await MoodCalendarService.adoptCustomStamp(file.path);
  }

  Future<void> _pickDayInkColor(
    int day, {
    bool openJournalAfter = false,
  }) async {
    final characterId = _characterId;
    if (characterId == null) return;
    final currentColor = _days[day];
    final result =
        await showModalBottomSheet<({Color color, bool openJournal})>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => _DayInkPickerSheet(
            date: DateTime(_month.year, _month.month, day),
            stampId: _stampId,
            currentColor: currentColor,
            defaultOpenJournal: openJournalAfter,
          ),
        );
    if (result == null || !mounted) return;
    setState(() {
      _data = MoodCalendarMonthData(
        moodDays: <int, Color>{..._data.moodDays, day: result.color},
        moodLabels: _data.moodLabels,
        messageCounts: _data.messageCounts,
        diaries: _data.diaries,
        journalNotes: _data.journalNotes,
        journalPhotoDays: _data.journalPhotoDays,
        savedQuotes: _data.savedQuotes,
        milestones: _data.milestones,
      );
    });
    await MoodCalendarService.record(
      characterId,
      result.color,
      at: DateTime(_month.year, _month.month, day),
    );
    if (!mounted) return;
    if (result.openJournal) {
      _openDay(day, result.color);
    }
  }

  void _onTapDayCell(int day) {
    final color = _days[day];
    if (_selectedDay == day && color != null) {
      _openDay(day, color);
      return;
    }
    setState(() {
      _selectedDay = day;
    });
  }

  void _openDay(int day, Color color) {
    final characterId = _characterId;
    if (characterId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MoodJournalScreen(
          characterId: characterId,
          characterName: '${_character?['name'] ?? ''}',
          date: DateTime(_month.year, _month.month, day),
          color: color,
          stampId: _stampId,
          diary: _data.diaries[day],
          moodLabel: _data.moodLabels[day] ?? '',
        ),
      ),
    );
  }

  Future<void> _showDiarySheet(CharacterDiaryEntry diary) async {
    final characterName = '${_character?['name'] ?? ''}'.trim();
    await showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ThemedSheetContainer(
        title: diary.title.isEmpty
            ? L.pick(en: 'Secret Diary', zhTW: 'TA 的日記', zhCN: 'TA 的日记')
            : diary.title,
        subtitle: characterName.isEmpty
            ? diary.diaryDate
            : '$characterName · ${diary.diaryDate}',
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.56,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              diary.body,
              style: YanciTheme.bodyText.copyWith(
                color: YanciTheme.textPrimary,
                height: 1.72,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final character = _character;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final compactHeader = screenHeight < 720;
    final avatarDimension = compactHeader ? 46.0 : _avatarSize;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              // 頂部導覽與角色頭像
              SizedBox(
                height: avatarDimension + (compactHeader ? 34 : 40),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: L.pick(en: 'Back', zhTW: '返回', zhCN: '返回'),
                            icon: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 18,
                              color: YanciTheme.textPrimary,
                            ),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          if (_characters.length > 1)
                            IconButton(
                              key: const ValueKey('mood-calendar-switch'),
                              tooltip: L.pick(
                                en: 'Switch character',
                                zhTW: '切換角色',
                                zhCN: '切换角色',
                              ),
                              icon: Icon(
                                Icons.swap_horiz_rounded,
                                color: YanciTheme.textSecondary,
                              ),
                              onPressed: _pickCharacter,
                            ),
                        ],
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Avatar(
                          path: character?['avatar_path'] as String?,
                          size: avatarDimension,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _loaded && character == null
                              ? L.pick(
                                  en: 'No character is in Daily mode',
                                  zhTW: '目前沒有開著日常模式的角色',
                                  zhCN: '目前没有开着日常模式的角色',
                                )
                              : '${character?['name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YanciTheme.bodySmall.copyWith(
                            color: YanciTheme.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, viewport) {
                    final horizontalPad = viewport.maxWidth < 360 ? 16.0 : 22.0;
                    final cardWidth = viewport.maxWidth - horizontalPad * 2;
                    return ScrollEdgeFade(
                      controller: _bodyScrollController,
                      topExtent: 34,
                      bottomExtent: 28,
                      blurSigma: 0,
                      alwaysFadeTop: true,
                      alwaysFadeBottom: true,
                      child: SingleChildScrollView(
                        controller: _bodyScrollController,
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          horizontalPad,
                          12,
                          horizontalPad,
                          12,
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: (viewport.maxHeight - 24).clamp(
                              0.0,
                              double.infinity,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _buildSwipeCard(cardWidth),
                              const SizedBox(height: 14),
                              _buildSelectedDayCard(),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _BottomActionPill(
                      buttonKey: const ValueKey('mood-calendar-stamp'),
                      onTap: _pickStamp,
                      leading: MoodStamp(
                        color:
                            _days[_selectedDay] ??
                            _data.dominantMoodColor ??
                            YanciTheme.accent,
                        stampId: _stampId,
                        size: 18,
                      ),
                      label: L.pick(en: 'Stamps', zhTW: '印章樣式', zhCN: '印章样式'),
                    ),
                    const SizedBox(width: 12),
                    _BottomActionPill(
                      buttonKey: const ValueKey('mood-calendar-share'),
                      onTap: () => shareBoundaryToChat(context, _cardKey),
                      leading: Icon(
                        Icons.ios_share_rounded,
                        size: 17,
                        color: YanciTheme.accent,
                      ),
                      label: L.pick(
                        en: 'Show them',
                        zhTW: '給 TA 看',
                        zhCN: '给 TA 看',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSwipeCard(double width) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final direction = _slideDirection;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => setState(() => _dragging = true),
      onHorizontalDragUpdate: (details) =>
          setState(() => _dragDx += details.delta.dx),
      onHorizontalDragEnd: (_) => _onDragEnd(width),
      onHorizontalDragCancel: () => _onDragEnd(double.infinity),
      child: RepaintBoundary(
        key: _cardKey,
        child: AnimatedSwitcher(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 320),
          switchInCurve: Curves.easeOutCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(direction * 0.3, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: TweenAnimationBuilder<double>(
            key: ValueKey('${_characterId}_${_month.year}_${_month.month}'),
            tween: Tween<double>(end: _dragDx),
            // 拖的時候緊跟手指；放手沒過門檻就滑回原位。
            duration: _dragging || reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (context, dx, child) => Transform.translate(
              offset: Offset(dx * _dragFollow, 0),
              child: Transform.rotate(
                angle: _tiltFor(_month) + dx / max(width, 1) * _tiltRadians,
                child: child,
              ),
            ),
            child: _buildCard(),
          ),
        ),
      ),
    );
  }

  String _buildMonthlySubtitle() {
    final activeDays = _data.accompaniedDayCount;
    final stampCount = _days.length;
    final diaryCount = _data.diaries.length;
    if (activeDays == 0 && diaryCount == 0) {
      return L.pick(
        en: 'Tap any date to revisit moments or stamp a mood',
        zhTW: '輕觸任一日期，拾起當日對話或補蓋心情章',
        zhCN: '轻触任一日期，拾起当日对话或补盖心情章',
      );
    }
    final parts = <String>[
      if (activeDays > 0)
        L.pick(
          en: '$activeDays days together',
          zhTW: '本月相伴 $activeDays 天',
          zhCN: '本月相伴 $activeDays 天',
        ),
      if (stampCount > 0)
        L.pick(
          en: '$stampCount stamps',
          zhTW: '蓋印 $stampCount 枚',
          zhCN: '盖印 $stampCount 枚',
        ),
      if (diaryCount > 0)
        L.pick(
          en: '$diaryCount diary notes',
          zhTW: '$diaryCount 篇 TA 的日記',
          zhCN: '$diaryCount 篇 TA 的日记',
        ),
    ];
    return parts.join(' · ');
  }

  Widget _buildCard() {
    final today = DateTime.now();
    final leadingBlanks =
        DateTime(_month.year, _month.month, 1).weekday % _daysPerWeek; // 週日開頭
    final dayCount = DateTime(_month.year, _month.month + 1, 0).day;
    final cellCount =
        ((leadingBlanks + dayCount) / _daysPerWeek).ceil() * _daysPerWeek;
    final weekdays = L
        .pick(en: 'S M T W T F S', zhTW: '日 一 二 三 四 五 六', zhCN: '日 一 二 三 四 五 六')
        .split(' ');
    final washColor = _data.dominantMoodColor ?? YanciTheme.accent;
    final radius = BorderRadius.circular(YanciTheme.radiusCard);

    return Container(
      decoration: BoxDecoration(
        color: YanciTheme.surfacePanel,
        borderRadius: radius,
        border: Border.all(color: YanciTheme.themedCardBorder(), width: 0.7),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: YanciTheme.isDark ? 0.28 : 0.075,
            ),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: PaperGrain(
          isDark: YanciTheme.isDark,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.88, -0.82),
                radius: 1.15,
                colors: [
                  washColor.withValues(alpha: YanciTheme.isDark ? 0.12 : 0.095),
                  washColor.withValues(alpha: 0.0),
                ],
              ),
            ),
            child: CustomPaint(
              foregroundPainter: _ThreadSweepPainter(_thread),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      key: const ValueKey('mood-calendar-month-title'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: _pickMonth,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${_month.year} · ${_month.month.toString().padLeft(2, '0')}',
                                    style: YanciTheme.numeralSerif.copyWith(
                                      fontSize: 25,
                                      color: YanciTheme.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 20,
                                    color: YanciTheme.textSecondary,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _buildMonthlySubtitle(),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 0.2,
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: 0.82,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final label in weekdays)
                          Expanded(
                            child: Center(
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: 0.68,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (var row = 0; row < cellCount ~/ _daysPerWeek; row++)
                      Row(
                        children: [
                          for (var column = 0; column < _daysPerWeek; column++)
                            Expanded(
                              child: _buildDayCell(
                                row * _daysPerWeek + column - leadingBlanks + 1,
                                dayCount,
                                today,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDayCell(int day, int dayCount, DateTime today) {
    if (day < 1 || day > dayCount) {
      return const AspectRatio(aspectRatio: 0.86);
    }
    final color = _days[day];
    final isToday =
        today.year == _month.year &&
        today.month == _month.month &&
        today.day == day;
    final isSelected = _selectedDay == day;
    final msgCount = _data.messageCounts[day] ?? 0;
    final hasDiary = _data.diaries.containsKey(day);
    final hasJournal = _data.hasJournalEntry(day);
    final hasMilestone = (_data.milestones[day]?.isNotEmpty ?? false);
    final solarTerm = SolarTerm.startingOn(
      DateTime(_month.year, _month.month, day),
    );

    final dayNumberColor = hasMilestone
        ? YanciTheme.redThread
        : isToday
        ? YanciTheme.accent
        : isSelected
        ? YanciTheme.textPrimary
        : YanciTheme.textSecondary;

    return AspectRatio(
      aspectRatio: 0.86,
      child: GestureDetector(
        key: ValueKey('mood-calendar-day-$day'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _onTapDayCell(day),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.only(top: 2, bottom: 3),
          decoration: BoxDecoration(
            color: isSelected
                ? (color ?? YanciTheme.accent).withValues(
                    alpha: YanciTheme.isDark ? 0.15 : 0.10,
                  )
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            border: isSelected
                ? Border.all(
                    color: (color ?? YanciTheme.accent).withValues(alpha: 0.42),
                    width: 0.85,
                  )
                : hasMilestone
                ? Border.all(
                    color: YanciTheme.redThread.withValues(alpha: 0.34),
                    width: 0.7,
                  )
                : null,
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: color != null
                        ? LayoutBuilder(
                            builder: (context, box) => Center(
                              child: MoodStamp(
                                color: color,
                                stampId: _stampId,
                                size: box.biggest.shortestSide * 0.84,
                              ),
                            ),
                          )
                        : msgCount > 0
                        ? Center(
                            child: Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: YanciTheme.accent.withValues(
                                  alpha: 0.42,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  // 節氣接在日期後面，不另佔一行，印章大小才不會跟旁邊不同。
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: (isToday || isSelected || hasMilestone)
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: dayNumberColor,
                          ),
                        ),
                        if (solarTerm != null) ...[
                          const SizedBox(width: 2),
                          _buildSolarTermMark(solarTerm),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (hasMilestone || hasDiary || hasJournal)
                Positioned(
                  top: 1,
                  right: 3,
                  child: Text(
                    hasMilestone
                        ? '♥'
                        : hasDiary
                        ? '☾'
                        : '✦',
                    style: TextStyle(
                      fontSize: 7.5,
                      height: 1.0,
                      color: hasMilestone
                          ? YanciTheme.redThread
                          : (color ?? YanciTheme.accent).withValues(
                              alpha: 0.88,
                            ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 英文節氣名太長，格子裡只放一片葉子，全名在下方日卡。
  Widget _buildSolarTermMark(SolarTerm term) {
    final color = YanciTheme.accent.withValues(alpha: 0.82);
    return L.locale == 'en'
        ? Icon(
            Icons.eco_outlined,
            size: 9,
            color: color,
            semanticLabel: term.label,
          )
        : Text(term.label, style: TextStyle(fontSize: 8.5, color: color));
  }

  String _weekdayLabel(DateTime date) {
    final index = date.weekday % 7;
    final names = L
        .pick(
          en: 'Sun|Mon|Tue|Wed|Thu|Fri|Sat',
          zhTW: '週日|週一|週二|週三|週四|週五|週六',
          zhCN: '周日|周一|周二|周三|周四|周五|周六',
        )
        .split('|');
    return names[index];
  }

  Widget _buildSelectedDayCard() {
    final dayCount = DateTime(_month.year, _month.month + 1, 0).day;
    final day = _selectedDay.clamp(1, dayCount);
    final date = DateTime(_month.year, _month.month, day);
    final dayColor = _days[day];
    final msgCount = _data.messageCounts[day] ?? 0;
    final diary = _data.diaries[day];
    final journalNote = _data.journalNotes[day];
    final hasPhoto = _data.journalPhotoDays.contains(day);
    final savedQuotes = _data.savedQuotes[day] ?? const <String>[];
    final moodLabel = _data.moodLabels[day] ?? '';
    final milestones = _data.milestones[day] ?? const <String>[];
    final solarTerm = SolarTerm.startingOn(date);

    final dateTitle =
        '${_month.month.toString().padLeft(2, '0')}.${day.toString().padLeft(2, '0')} · ${_weekdayLabel(date)}';

    String? snippetText;
    IconData snippetIcon = Icons.notes_rounded;
    if (journalNote != null && journalNote.isNotEmpty) {
      snippetIcon = Icons.auto_awesome_outlined;
      snippetText = journalNote;
    } else if (hasPhoto) {
      snippetIcon = Icons.photo_outlined;
      snippetText = L.pick(
        en: 'Saved a photo in this day’s mood journal.',
        zhTW: '這天的手帳裡珍藏了一張照片。',
        zhCN: '这天的手帐里珍藏了一张照片。',
      );
    }

    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: Container(
        key: ValueKey('mood-calendar-day-card-${_month.month}-$day'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(15, 12, 13, 12),
        decoration: BoxDecoration(
          color: YanciTheme.themedCardBackground(),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: (dayColor ?? YanciTheme.accent).withValues(
              alpha: YanciTheme.isDark ? 0.28 : 0.22,
            ),
            width: 0.75,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (dayColor != null) ...[
                  MoodStamp(color: dayColor, stampId: _stampId, size: 22),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        dateTitle,
                        style: YanciTheme.numeralSerif.copyWith(
                          fontSize: 16.5,
                          color: YanciTheme.textPrimary,
                        ),
                      ),
                      if (solarTerm != null)
                        _MiniTag(
                          text: solarTerm.label,
                          color: YanciTheme.accent,
                        ),
                      if (msgCount > 0)
                        _MiniTag(
                          text: L.pick(
                            en: '$msgCount msgs',
                            zhTW: '對話 $msgCount 句',
                            zhCN: '对话 $msgCount 句',
                          ),
                          color: YanciTheme.accent,
                        ),
                      if (savedQuotes.isNotEmpty)
                        _MiniTag(
                          text: L.pick(
                            en: '${savedQuotes.length} saved',
                            zhTW: '收藏 ${savedQuotes.length} 條',
                            zhCN: '收藏 ${savedQuotes.length} 条',
                          ),
                          color: YanciTheme.accent,
                        ),
                      for (final milestone in milestones)
                        _MiniTag(
                          text: '♥ $milestone',
                          color: YanciTheme.redThread,
                        ),
                    ],
                  ),
                ),
                if (dayColor != null) ...[
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: IconButton(
                      key: const ValueKey('mood-calendar-recolor-day'),
                      padding: EdgeInsets.zero,
                      tooltip: L.pick(
                        en: 'Change ink color',
                        zhTW: '更換印泥顏色',
                        zhCN: '更换印泥颜色',
                      ),
                      icon: Icon(
                        Icons.palette_outlined,
                        size: 18,
                        color: YanciTheme.textSecondary,
                      ),
                      onPressed: () => _pickDayInkColor(day),
                    ),
                  ),
                  _CompactCtaButton(
                    buttonKey: const ValueKey('mood-calendar-open-journal'),
                    color: dayColor,
                    icon: Icons.menu_book_rounded,
                    label: L.pick(en: 'Journal', zhTW: '翻開手帳', zhCN: '翻开手帐'),
                    onTap: () => _openDay(day, dayColor),
                  ),
                ] else
                  _CompactCtaButton(
                    buttonKey: const ValueKey('mood-calendar-stamp-day'),
                    color: YanciTheme.accent,
                    icon: Icons.approval_rounded,
                    label: L.pick(en: 'Stamp Day', zhTW: '蓋心情章', zhCN: '盖心情章'),
                    onTap: () => _pickDayInkColor(day),
                  ),
              ],
            ),
            if (moodLabel.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  top: 4,
                  left: dayColor == null ? 0 : 30,
                ),
                child: Text(
                  '「$moodLabel」',
                  key: const ValueKey('mood-calendar-mood-label'),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: dayColor ?? YanciTheme.accent,
                  ),
                ),
              ),
            if (diary != null) ...[
              const SizedBox(height: 6),
              InkWell(
                key: const ValueKey('mood-calendar-diary-preview'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => _showDiarySheet(diary),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: (dayColor ?? YanciTheme.accent).withValues(
                        alpha: YanciTheme.isDark ? 0.12 : 0.075,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '☾',
                          style: TextStyle(
                            fontSize: 13,
                            color: dayColor ?? YanciTheme.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            diary.title.isNotEmpty
                                ? '《${diary.title}》 · ${diary.body.replaceAll('\n', ' ')}'
                                : diary.body.replaceAll('\n', ' '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: YanciTheme.textPrimary.withValues(
                                alpha: 0.9,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: YanciTheme.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ] else if (snippetText != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    snippetIcon,
                    size: 14,
                    color: (dayColor ?? YanciTheme.accent).withValues(
                      alpha: 0.85,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      snippetText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: YanciTheme.textSecondary.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
              ),
            ] else if (dayColor == null &&
                msgCount == 0 &&
                milestones.isEmpty) ...[
              const SizedBox(height: 4),
              Text(
                L.pick(
                  en: 'A quiet blank page — stamp an ink mood or write a note anytime.',
                  zhTW: '這天還留著空白，隨時可以挑一抹印泥補蓋心情章。',
                  zhCN: '这天还留着空白，随时可以挑一抹印泥补盖心情章。',
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: YanciTheme.textSecondary.withValues(alpha: 0.75),
                ),
              ),
            ],
            if (savedQuotes.isNotEmpty)
              _SavedQuotesPreview(
                quotes: savedQuotes,
                color: dayColor ?? YanciTheme.accent,
                // 一天收藏很多時改開角色收藏頁（同一套卡片、搜尋），只篩這天。
                onOpenFull: _characterId == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SavedMessagesScreen(
                            characterId: _characterId!,
                            characterName: '${_character?['name'] ?? ''}',
                            initialQuery:
                                '${date.year}-${date.month.toString().padLeft(2, '0')}-'
                                '${date.day.toString().padLeft(2, '0')}',
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: YanciTheme.isDark ? 0.16 : 0.11),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}

class _CompactCtaButton extends StatelessWidget {
  const _CompactCtaButton({
    required this.buttonKey,
    required this.color,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Key buttonKey;
  final Color color;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: YanciTheme.isDark ? 0.20 : 0.13),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: color.withValues(alpha: 0.36),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: YanciTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomActionPill extends StatelessWidget {
  const _BottomActionPill({
    required this.buttonKey,
    required this.leading,
    required this.label,
    required this.onTap,
  });

  final Key buttonKey;
  final Widget leading;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              color: YanciTheme.themedCardBackground(),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: YanciTheme.themedCardBorder(),
                width: 0.75,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                leading,
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: YanciTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 共用溫潤主題底部面板外殼（拖曳橫桿＋標題＋副標＋SafeArea）。
class _ThemedSheetContainer extends StatelessWidget {
  const _ThemedSheetContainer({
    required this.title,
    this.subtitle,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: YanciTheme.themedOverlaySurface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(YanciTheme.radiusSheet),
        ),
        border: Border(
          top: BorderSide(color: YanciTheme.themedOverlayBorder, width: 0.8),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: YanciTheme.isDark ? 0.36 : 0.12,
            ),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            10,
            20,
            18 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: YanciTheme.textSecondary.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: YanciTheme.headingMedium.copyWith(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: YanciTheme.textPrimary,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: YanciTheme.textSecondary.withValues(alpha: 0.82),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// 重新設計的印章選擇面板：六款手作向量印章網格＋自訂白色透明 PNG 入口。
class _StampPickerSheet extends StatelessWidget {
  const _StampPickerSheet({
    required this.currentStampId,
    required this.previewColor,
  });

  final String currentStampId;
  final Color previewColor;

  @override
  Widget build(BuildContext context) {
    final isCustomSelected = currentStampId.startsWith(
      MoodCalendarService.customStampPrefix,
    );

    return _ThemedSheetContainer(
      title: L.pick(en: 'Choose Mood Stamp', zhTW: '選擇心情印章', zhCN: '选择心情印章'),
      subtitle: L.pick(
        en: 'Each stamp is tinted with the day’s mood glow',
        zhTW: '印泥色澤會隨每天的心情流光自動渲染',
        zhCN: '印泥色泽会随每天的心情流光自动渲染',
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  const columns = 3;
                  const spacing = 10.0;
                  final tileWidth =
                      (box.maxWidth - spacing * (columns - 1)) / columns;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final preset in MoodCalendarService.presets)
                        SizedBox(
                          width: tileWidth,
                          child: _StampPresetCard(
                            cardKey: ValueKey('mood-stamp-option-${preset.id}'),
                            label: preset.localizedLabel,
                            selected: preset.id == currentStampId,
                            accentColor: previewColor,
                            onTap: () => Navigator.of(context).pop(preset.id),
                            child: MoodStamp(
                              color: previewColor,
                              stampId: preset.id,
                              size: 40,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('mood-stamp-option-custom'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.of(context).pop(''),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isCustomSelected
                            ? previewColor.withValues(
                                alpha: YanciTheme.isDark ? 0.16 : 0.10,
                              )
                            : YanciTheme.surfacePanel.withValues(
                                alpha: YanciTheme.isDark ? 0.55 : 0.72,
                              ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isCustomSelected
                              ? previewColor
                              : YanciTheme.themedCardBorder(),
                          width: isCustomSelected ? 1.2 : 0.8,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: previewColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: isCustomSelected
                                ? MoodStamp(
                                    color: previewColor,
                                    stampId: currentStampId,
                                    size: 28,
                                  )
                                : Icon(
                                    Icons.add_photo_alternate_outlined,
                                    size: 21,
                                    color: previewColor,
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  L.pick(
                                    en: 'Custom White PNG Stamp',
                                    zhTW: '自訂透明底白色 PNG 印章',
                                    zhCN: '自定义透明底白色 PNG 印章',
                                  ),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: YanciTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  L.pick(
                                    en: 'Upload a white silhouette on transparent background',
                                    zhTW: '上傳白色剪影圖案，自動染上當日心情色',
                                    zhCN: '上传白色剪影图案，自动染上当日心情色',
                                  ),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: YanciTheme.textSecondary.withValues(
                                      alpha: 0.8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            isCustomSelected
                                ? Icons.check_circle_rounded
                                : Icons.chevron_right_rounded,
                            size: 19,
                            color: isCustomSelected
                                ? previewColor
                                : YanciTheme.textSecondary,
                          ),
                        ],
                      ),
                    ),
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

class _StampPresetCard extends StatelessWidget {
  const _StampPresetCard({
    required this.cardKey,
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
    required this.child,
  });

  final Key cardKey;
  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: cardKey,
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 92, minWidth: 44),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
            decoration: BoxDecoration(
              color: selected
                  ? accentColor.withValues(
                      alpha: YanciTheme.isDark ? 0.18 : 0.11,
                    )
                  : YanciTheme.surfacePanel.withValues(
                      alpha: YanciTheme.isDark ? 0.52 : 0.76,
                    ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? accentColor : YanciTheme.themedCardBorder(),
                width: selected ? 1.3 : 0.75,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    child,
                    const SizedBox(height: 8),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected
                            ? YanciTheme.textPrimary
                            : YanciTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                if (selected)
                  Positioned(
                    top: -2,
                    right: 0,
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 15,
                      color: accentColor,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 補蓋或更換單日心情印泥色的面板。
class _DayInkPickerSheet extends StatefulWidget {
  const _DayInkPickerSheet({
    required this.date,
    required this.stampId,
    required this.currentColor,
    required this.defaultOpenJournal,
  });

  final DateTime date;
  final String stampId;
  final Color? currentColor;
  final bool defaultOpenJournal;

  @override
  State<_DayInkPickerSheet> createState() => _DayInkPickerSheetState();
}

class _DayInkPickerSheetState extends State<_DayInkPickerSheet> {
  late Color _selectedColor =
      widget.currentColor ?? MoodCalendarService.manualInkPalette.first;

  @override
  Widget build(BuildContext context) {
    final dateStr =
        '${widget.date.year}.${widget.date.month.toString().padLeft(2, '0')}.${widget.date.day.toString().padLeft(2, '0')}';

    return _ThemedSheetContainer(
      title: L.pick(en: 'Stamp Mood Ink', zhTW: '挑一抹當日印泥', zhCN: '挑一抹当日印泥'),
      subtitle: dateStr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              for (
                var i = 0;
                i < MoodCalendarService.manualInkPalette.length;
                i++
              )
                _buildInkSwatch(i, MoodCalendarService.manualInkPalette[i]),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('mood-ink-save-only'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 46),
                    side: BorderSide(color: YanciTheme.themedCardBorder()),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop((color: _selectedColor, openJournal: false)),
                  child: Text(
                    L.pick(en: 'Stamp Only', zhTW: '只蓋上印章', zhCN: '只盖上印章'),
                    style: TextStyle(color: YanciTheme.textPrimary),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('mood-ink-save-and-journal'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 46),
                    backgroundColor: _selectedColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop((color: _selectedColor, openJournal: true)),
                  icon: const Icon(Icons.edit_note_rounded, size: 18),
                  label: Text(
                    L.pick(en: 'Stamp & Write', zhTW: '蓋章並寫手帳', zhCN: '盖章并写手帐'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInkSwatch(int index, Color ink) {
    final selected =
        (ink.toARGB32() & 0xFFFFFF) == (_selectedColor.toARGB32() & 0xFFFFFF);
    return GestureDetector(
      key: ValueKey('mood-ink-color-$index'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _selectedColor = ink),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 62,
        height: 62,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? ink.withValues(alpha: YanciTheme.isDark ? 0.22 : 0.14)
              : YanciTheme.surfacePanel.withValues(
                  alpha: YanciTheme.isDark ? 0.45 : 0.72,
                ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? ink : YanciTheme.themedCardBorder(),
            width: selected ? 1.5 : 0.75,
          ),
        ),
        child: MoodStamp(color: ink, stampId: widget.stampId, size: 36),
      ),
    );
  }
}

/// 一道紅線從卡片左邊掃到右邊，後面拖一段漸淡的尾巴。
class _ThreadSweepPainter extends CustomPainter {
  _ThreadSweepPainter(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  static const double _tailFraction = 0.28;

  @override
  void paint(Canvas canvas, Size size) {
    final value = progress.value;
    if (value <= 0 || value >= 1) return;
    final eased = Curves.easeInOutCubic.transform(value);
    final headX = eased * size.width * (1 + _tailFraction);
    final tail = size.width * _tailFraction;
    final rect = Rect.fromLTRB(headX - tail, 0, headX, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            YanciTheme.redThread.withValues(alpha: 0),
            YanciTheme.redThread.withValues(alpha: 0.16),
          ],
        ).createShader(rect),
    );
    canvas.drawLine(
      Offset(headX, 0),
      Offset(headX, size.height),
      Paint()
        ..color = YanciTheme.redThread.withValues(alpha: 0.85)
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _ThreadSweepPainter old) =>
      old.progress != progress;
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.path, required this.size});

  final String? path;
  final double size;

  @override
  Widget build(BuildContext context) {
    final file = path == null || path!.isEmpty ? null : File(path!);
    final hasImage = file != null && file.existsSync();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: YanciTheme.accent.withValues(alpha: 0.1),
        border: Border.all(
          color: YanciTheme.accent.withValues(alpha: 0.28),
          width: 1,
        ),
        image: hasImage
            ? DecorationImage(image: FileImage(file), fit: BoxFit.cover)
            : null,
      ),
      child: hasImage
          ? null
          : Icon(
              Icons.person_outline_rounded,
              size: size * 0.5,
              color: YanciTheme.accent,
            ),
    );
  }
}

/// 快捷選年月：上面調年份，下面十二個月，點了就跳。
class _MonthPickerSheet extends StatefulWidget {
  const _MonthPickerSheet({required this.initial});

  final DateTime initial;

  @override
  State<_MonthPickerSheet> createState() => _MonthPickerSheetState();
}

class _MonthPickerSheetState extends State<_MonthPickerSheet> {
  late int _year = widget.initial.year;

  @override
  Widget build(BuildContext context) {
    return _ThemedSheetContainer(
      title: L.pick(en: 'Jump to Month', zhTW: '跳轉年月', zhCN: '跳转年月'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: Icon(
                  Icons.chevron_left_rounded,
                  color: YanciTheme.textPrimary,
                ),
                onPressed: () => setState(() => _year--),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '$_year',
                  style: YanciTheme.numeralSerif.copyWith(
                    fontSize: 24,
                    color: YanciTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  Icons.chevron_right_rounded,
                  color: YanciTheme.textPrimary,
                ),
                onPressed: () => setState(() => _year++),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (var month = 1; month <= 12; month++) _monthChip(month),
            ],
          ),
        ],
      ),
    );
  }

  Widget _monthChip(int month) {
    final selected =
        _year == widget.initial.year && month == widget.initial.month;
    return GestureDetector(
      key: ValueKey('mood-calendar-pick-$month'),
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(DateTime(_year, month)),
      child: Container(
        width: 64,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? YanciTheme.accent.withValues(alpha: 0.15)
              : YanciTheme.surfacePanel.withValues(
                  alpha: YanciTheme.isDark ? 0.45 : 0.72,
                ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? YanciTheme.accent : YanciTheme.themedCardBorder(),
            width: selected ? 1.1 : 0.8,
          ),
        ),
        child: Text(
          '$month',
          style: YanciTheme.numeralSerif.copyWith(
            fontSize: 18,
            color: selected ? YanciTheme.accent : YanciTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// 當天收藏：先列兩條，多的點「看全部」開面板。
class _SavedQuotesPreview extends StatelessWidget {
  const _SavedQuotesPreview({
    required this.quotes,
    required this.color,
    this.onOpenFull,
  });

  static const int _inlineCount = 2;

  /// 超過這麼多條，「看全部」改開角色收藏頁，不擠在面板裡。
  static const int _fullPageThreshold = 10;

  final List<String> quotes;
  final Color color;
  final VoidCallback? onOpenFull;

  Widget _quote(String text, {int? maxLines}) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.bookmark_border_rounded,
              size: 14,
              color: color.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: maxLines,
              overflow: maxLines == null ? null : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: YanciTheme.textPrimary.withValues(alpha: 0.88),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAll(BuildContext context) {
    return showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: YanciTheme.surfacePanel,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(
              L.pick(
                en: 'Saved that day (${quotes.length})',
                zhTW: '這天的收藏（${quotes.length} 條）',
                zhCN: '这天的收藏（${quotes.length} 条）',
              ),
              style: YanciTheme.headingMedium.copyWith(fontSize: 16),
            ),
            for (final q in quotes)
              SelectionArea(
                selectionControls: steadySelectionControls,
                child: _quote(q),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hidden = quotes.length - _inlineCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final q in quotes.take(_inlineCount)) _quote(q, maxLines: 2),
        if (hidden > 0)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('mood-calendar-saved-all'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () {
                final openFull = onOpenFull;
                if (quotes.length > _fullPageThreshold && openFull != null) {
                  openFull();
                } else {
                  _showAll(context);
                }
              },
              child: Text(
                L.pick(
                  en: 'See all ${quotes.length}',
                  zhTW: '看全部 ${quotes.length} 條',
                  zhCN: '看全部 ${quotes.length} 条',
                ),
                style: TextStyle(fontSize: 12, color: color),
              ),
            ),
          ),
      ],
    );
  }
}
