import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/character_diary_entry.dart';
import '../services/custom_font_service.dart';
import '../services/locale_strings.dart';
import '../services/mood_calendar_service.dart';
import '../theme/app_theme.dart';
import '../widgets/font_library_sheet.dart';
import '../widgets/gradient_background.dart';
import '../widgets/mood_stamp.dart';
import '../widgets/paper_grain.dart';
import 'mood_calendar_screen.dart' show shareBoundaryToChat;
import '../widgets/selection_handles.dart';

/// 手帳上一個可以擺弄的東西：位置（以紙寬為 1 的比例）、縮放、旋轉。
class _Placement {
  _Placement({this.dx = 0, this.dy = 0, this.scale = 1, this.rotation = 0});

  factory _Placement.fromJson(Object? raw, _Placement fallback) {
    if (raw is! List || raw.length != 4) return fallback;
    final values = raw.map((v) => v is num ? v.toDouble() : 0.0).toList();
    return _Placement(
      dx: values[0],
      dy: values[1],
      scale: values[2],
      rotation: values[3],
    );
  }

  double dx;
  double dy;
  double scale;
  double rotation;

  List<double> toJson() => [dx, dy, scale, rotation];
}

/// 手指現在動的是哪一個；null＝看手帳（頁面可以上下捲）。
enum _Target { photo, stamp }

/// 手帳：以角色當天的日記為正文，你在上面貼相片、蓋印章、回她一句。
/// 正文用手帳字體（字體庫裡選，不影響全域）；她沒寫日記的日子，
/// 只寫一句沒有日記，不讓模型補寫。當天收藏在日曆的日卡上看（這裡不重複列）。
/// 版面每個角色每天存一份；「給 TA 看」把整張紙拍下來掛到聊天輸入框上方。
class MoodJournalScreen extends StatefulWidget {
  const MoodJournalScreen({
    super.key,
    required this.characterId,
    required this.characterName,
    required this.date,
    required this.color,
    required this.stampId,
    this.diary,
    this.moodLabel = '',
  });

  final String characterId;
  final String characterName;
  final DateTime date;
  final Color color;
  final String stampId;
  final CharacterDiaryEntry? diary;
  final String moodLabel;

  @override
  State<MoodJournalScreen> createState() => _MoodJournalScreenState();
}

class _MoodJournalScreenState extends State<MoodJournalScreen> {
  static const double _frameWidthFraction = 0.72;
  static const double _frameAspect = 4 / 3;
  static const double _stampFraction = 0.22;
  static const double _minScale = 0.4;
  static const double _maxScale = 4;
  static const double _quarterTurn = pi / 2;

  /// 印章預設蓋在右上角（以紙寬為單位，從紙的左上角量）。
  static _Placement _defaultStamp() =>
      _Placement(dx: 0.7, dy: 0.04, rotation: -0.2);

  final GlobalKey _paperKey = GlobalKey();
  final TextEditingController _note = TextEditingController();

  String? _photoPath;
  _Placement _photo = _Placement();
  _Placement _stamp = _defaultStamp();
  _Target? _target;
  double _startScale = 1;
  double _startRotation = 0;

  /// 手帳字體的 family；空字串＝跟 App 字體。
  String _fontFamily = '';

  String get _day => MoodCalendarService.dayKey(widget.date);
  _Placement? get _active => switch (_target) {
    _Target.photo => _photo,
    _Target.stamp => _stamp,
    null => null,
  };

  TextStyle _paperText({
    double fontSize = 15,
    double height = 1.75,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: _fontFamily.isEmpty ? null : _fontFamily,
      fontSize: fontSize,
      height: height,
      color: color ?? YanciTheme.textPrimary,
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// 內建字體隨 App 打包；字體庫裡的要先載入，載不起來就退回 App 字體。
  Future<String> _usableFamily(String family) async {
    if (family.isEmpty || YanciTheme.fontPairings.containsKey(family)) {
      return family;
    }
    return await CustomFontService.ensureLoaded(family) ? family : '';
  }

  Future<void> _load() async {
    final saved = await MoodCalendarService.loadJournal(
      widget.characterId,
      _day,
    );
    final family = await _usableFamily(
      await MoodCalendarService.getJournalFontFamily(),
    );
    if (!mounted) return;
    final photo = saved['photo'];
    setState(() {
      _fontFamily = family;
      _photoPath = photo is String && File(photo).existsSync() ? photo : null;
      _photo = _Placement.fromJson(saved['photo_at'], _photo);
      _stamp = _Placement.fromJson(saved['stamp_at'], _stamp);
      _note.text = '${saved['note'] ?? ''}';
    });
  }

  Future<void> _save() => MoodCalendarService.saveJournal(
    widget.characterId,
    _day,
    <String, dynamic>{
      'photo': _photoPath,
      'photo_at': _photo.toJson(),
      'stamp_at': _stamp.toJson(),
      'note': _note.text,
    },
  );

  Future<void> _pickFont() async {
    final picked = await showFontLibrarySheet(
      context,
      selectedFamily: _fontFamily,
      offerFollowApp: true,
    );
    // 沒選也要重驗：面板裡可能剛刪掉正在用的字體。
    final family = await _usableFamily(picked ?? _fontFamily);
    await MoodCalendarService.saveJournalFontFamily(family);
    if (mounted) setState(() => _fontFamily = family);
  }

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    final path = await MoodCalendarService.adoptJournalPhoto(
      file.path,
      characterId: widget.characterId,
      day: _day,
    );
    if (!mounted) return;
    setState(() {
      _photoPath = path;
      _photo = _Placement();
      _target = _Target.photo;
    });
    await _save();
  }

  void _rotateQuarter() {
    final active = _active;
    if (active == null) return;
    setState(() => active.rotation += _quarterTurn);
    _save();
  }

  void _reset() {
    if (_target == null) return;
    setState(() {
      if (_target == _Target.photo) {
        _photo = _Placement();
      } else {
        _stamp = _defaultStamp();
      }
    });
    _save();
  }

  String get _dateTitle => L.pick(
    en: '${widget.date.month}/${widget.date.day}',
    zhTW: '${widget.date.month} 月 ${widget.date.day} 日',
    zhCN: '${widget.date.month} 月 ${widget.date.day} 日',
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 返回時補存一次（不擋 iOS 右滑）。
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GradientBackground(
          child: SafeArea(
            child: Column(
              children: [
                _buildHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    // 正在擺弄相片或印章時，拖動交給它們，頁面不捲。
                    physics: _target == null
                        ? const BouncingScrollPhysics()
                        : const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: LayoutBuilder(
                      builder: (context, box) => _buildPaper(box.maxWidth),
                    ),
                  ),
                ),
                _buildTools(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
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
        Expanded(
          child: Center(
            child: Text(
              '${widget.date.month.toString().padLeft(2, '0')} · '
              '${widget.date.day.toString().padLeft(2, '0')}',
              style: YanciTheme.numeralSerif.copyWith(
                fontSize: 24,
                color: YanciTheme.textPrimary,
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('mood-journal-font'),
          tooltip: L.pick(en: 'Journal font', zhTW: '手帳字體', zhCN: '手帐字体'),
          icon: Icon(
            Icons.text_fields_rounded,
            size: 20,
            color: YanciTheme.accent,
          ),
          onPressed: _pickFont,
        ),
        IconButton(
          key: const ValueKey('mood-journal-share'),
          tooltip: L.pick(en: 'Show them', zhTW: '給 TA 看', zhCN: '给 TA 看'),
          icon: Icon(
            Icons.ios_share_rounded,
            size: 20,
            color: YanciTheme.accent,
          ),
          onPressed: () async {
            await _save();
            if (!mounted) return;
            setState(() => _target = null);
            await shareBoundaryToChat(context, _paperKey);
          },
        ),
      ],
    );
  }

  Widget _buildPaper(double width) {
    final active = _active;
    return GestureDetector(
      onScaleStart: active == null
          ? null
          : (_) {
              _startScale = active.scale;
              _startRotation = active.rotation;
            },
      onScaleUpdate: active == null
          ? null
          : (details) => setState(() {
              active
                ..dx += details.focalPointDelta.dx / width
                ..dy += details.focalPointDelta.dy / width
                ..scale = (_startScale * details.scale).clamp(
                  _minScale,
                  _maxScale,
                )
                ..rotation = _startRotation + details.rotation;
            }),
      onScaleEnd: active == null ? null : (_) => _save(),
      child: RepaintBoundary(
        key: _paperKey,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(YanciTheme.radiusCard),
          child: ColoredBox(
            color: YanciTheme.surfacePanel,
            child: PaperGrain(
              isDark: YanciTheme.isDark,
              child: Stack(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      width * 0.08,
                      width * 0.08,
                      width * 0.08,
                      width * 0.06,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _dateTitle,
                          style: _paperText(
                            fontSize: 13,
                            color: YanciTheme.textSecondary,
                          ),
                        ),
                        if (widget.moodLabel.isNotEmpty)
                          Text(
                            '「${widget.moodLabel}」',
                            style: _paperText(
                              fontSize: 16,
                              color: widget.color,
                            ),
                          ),
                        const SizedBox(height: 14),
                        ..._buildBody(),
                        if (_photoPath != null) ...[
                          const SizedBox(height: 18),
                          Center(child: _buildPhotoFrame(width)),
                        ],
                        const SizedBox(height: 18),
                        _buildReply(),
                      ],
                    ),
                  ),
                  // 印章蓋在紙上任何地方，從紙的左上角量。
                  Positioned(
                    left: _stamp.dx * width,
                    top: _stamp.dy * width,
                    child: IgnorePointer(
                      child: Transform.rotate(
                        angle: _stamp.rotation,
                        child: Transform.scale(
                          scale: _stamp.scale,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: _target == _Target.stamp
                                  ? Border.all(
                                      color: YanciTheme.accent.withValues(
                                        alpha: 0.5,
                                      ),
                                      width: 0.8,
                                    )
                                  : null,
                            ),
                            child: MoodStamp(
                              color: widget.color,
                              stampId: widget.stampId,
                              size: width * _stampFraction,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 正文：她那天的日記；沒有日記就寫一句沒有，不補寫。
  List<Widget> _buildBody() {
    final diary = widget.diary;
    return [
      if (diary != null) ...[
        if (diary.title.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '《${diary.title.trim()}》',
              style: _paperText(fontSize: 17, height: 1.5),
            ),
          ),
        SelectableText(
          diary.body.trim(),
          key: const ValueKey('mood-journal-diary'),
          style: _paperText(),
          selectionControls: steadySelectionControls,
        ),
      ] else
        Text(
          L.pick(
            en: '${widget.characterName} didn’t write a diary this day.',
            zhTW: '${widget.characterName}這天沒有寫日記。',
            zhCN: '${widget.characterName}这天没有写日记。',
          ),
          style: _paperText(fontSize: 13.5, color: YanciTheme.textSecondary),
        ),
    ];
  }

  Widget _buildPhotoFrame(double width) {
    final frameWidth = width * _frameWidthFraction;
    final frameHeight = frameWidth / _frameAspect;
    return Container(
      width: frameWidth,
      height: frameHeight,
      decoration: BoxDecoration(
        color: YanciTheme.accent.withValues(alpha: 0.06),
        border: Border.all(
          color: _target == _Target.photo
              ? YanciTheme.accent.withValues(alpha: 0.6)
              : YanciTheme.glassBorder,
          width: 0.8,
        ),
      ),
      // 相片在框裡拖、捏、轉＝裁剪構圖，框外的部分被裁掉。
      clipBehavior: Clip.hardEdge,
      child: Transform.translate(
        offset: Offset(_photo.dx * width, _photo.dy * width),
        child: Transform.rotate(
          angle: _photo.rotation,
          child: Transform.scale(
            scale: _photo.scale,
            child: Image.file(
              File(_photoPath!),
              width: frameWidth,
              height: frameHeight,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReply() {
    return TextField(
      key: const ValueKey('mood-journal-note'),
      controller: _note,
      minLines: 1,
      maxLines: null,
      onChanged: (_) => _save(),
      style: _paperText(height: 1.6, color: widget.color),
      decoration: InputDecoration(
        border: InputBorder.none,
        isDense: true,
        hintText: L.pick(
          en: 'Write back to them…',
          zhTW: '回 TA 一句…',
          zhCN: '回 TA 一句…',
        ),
        hintStyle: _paperText(
          color: YanciTheme.textSecondary.withValues(alpha: 0.55),
        ),
      ),
    );
  }

  Widget _buildTools() {
    Widget tool(IconData icon, String label, VoidCallback? onTap, {Key? key}) {
      return TextButton.icon(
        key: key,
        style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 選了相片或印章，手指就動它；再點一次放開，回到捲動閱讀。
          SegmentedButton<_Target>(
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: [
              ButtonSegment(
                value: _Target.photo,
                enabled: _photoPath != null,
                label: Text(L.pick(en: 'Move photo', zhTW: '動相片', zhCN: '动相片')),
              ),
              ButtonSegment(
                value: _Target.stamp,
                label: Text(L.pick(en: 'Move stamp', zhTW: '動印章', zhCN: '动印章')),
              ),
            ],
            selected: {?_target},
            onSelectionChanged: (value) =>
                setState(() => _target = value.isEmpty ? null : value.first),
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              tool(
                Icons.add_photo_alternate_outlined,
                L.pick(en: 'Photo', zhTW: '選相片', zhCN: '选相片'),
                _pickPhoto,
                key: const ValueKey('mood-journal-pick-photo'),
              ),
              tool(
                Icons.rotate_90_degrees_cw_outlined,
                L.pick(en: 'Rotate', zhTW: '轉 90°', zhCN: '转 90°'),
                _target == null ? null : _rotateQuarter,
              ),
              tool(
                Icons.restart_alt_rounded,
                L.pick(en: 'Reset', zhTW: '復原', zhCN: '复原'),
                _target == null ? null : _reset,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
