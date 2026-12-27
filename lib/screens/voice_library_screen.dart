import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path/path.dart' as p;
import '../memory/database.dart';
import '../services/locale_strings.dart';
import '../services/saved_voice_clip.dart';
import '../services/settings/tts_settings.dart';
import '../services/voice_recovery_service.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_sheet.dart';
import '../widgets/bubble_action_panel.dart';
import '../widgets/gradient_background.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/voice_binding_section.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/themed_notice.dart';
import '../widgets/voice_strip_bubble.dart';
import '../theme/holt_page_transitions.dart';

/// 語音庫 — 管理已保存的 TTS 語音
class VoiceLibraryScreen extends StatefulWidget {
  const VoiceLibraryScreen({super.key});

  @override
  State<VoiceLibraryScreen> createState() => _VoiceLibraryScreenState();
}

class _VoiceLibraryScreenState extends State<VoiceLibraryScreen>
    with TickerProviderStateMixin {
  List<SavedVoiceClip> _voices = const <SavedVoiceClip>[];

  /// 展開轉文字的那幾條。
  final Set<int> _openTranscripts = <int>{};

  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// 「展開其他」：0＝只有目前的角色，1＝其他角色全部滑出來。
  late final AnimationController _others = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    reverseDuration: const Duration(milliseconds: 340),
  );
  late final Animation<double> _othersCurve = CurvedAnimation(
    parent: _others,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  List<Map<String, dynamic>> _characters = [];
  bool _isLoading = true;
  final AudioPlayer _player = AudioPlayer();
  int? _playingId;
  String? _characterId;
  bool _startExpanded = false;

  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) {
      _setPlaying(null);
    });
  }

  void _setPlaying(int? id) {
    if (!mounted) return;
    id == null ? _wave.stop() : _wave.repeat();
    setState(() => _playingId = id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_characterId == null) {
      // 角色頁帶角色 id；側邊欄帶 Map，兩組都預設展開。
      final arguments = ModalRoute.of(context)?.settings.arguments;
      if (arguments is Map) {
        _characterId = arguments['characterId'] as String? ?? 'default';
        _startExpanded = arguments['expanded'] == true;
      } else {
        _characterId = arguments as String? ?? 'default';
      }
      if (_startExpanded) _others.value = 1;
      _loadCharactersAndVoices();
    }
  }

  Future<void> _loadCharactersAndVoices() async {
    final chars = await DatabaseHelper.getCharacters();
    if (!mounted) return;
    var activeId = _characterId ?? 'default';
    if ((activeId == 'default' ||
            !chars.any((c) => c['id']?.toString() == activeId)) &&
        chars.isNotEmpty) {
      activeId = chars.first['id']?.toString() ?? 'default';
    }
    setState(() {
      _characters = chars;
      _characterId = activeId;
    });
    await _loadVoices();
    await _recoverLostVoices(activeId);
  }

  Future<void> _recoverLostVoices(String characterId) async {
    final int count;
    try {
      count = await VoiceRecoveryService.recover(
        fallbackCharacterId: characterId,
      );
    } catch (error) {
      // 找不回來不影響現有的收藏，下次進來會再試。
      debugPrint('Voice recovery failed: $error');
      return;
    }
    if (count == 0 || !mounted) return;
    await _loadVoices();
    if (!mounted) return;
    showThemedPillNotice(
      context,
      L.pick(
        en: 'Recovered $count voice clips',
        zhTW: '找回了 $count 段語音',
        zhCN: '找回了 $count 段语音',
      ),
    );
  }

  void _selectCharacter(String id) {
    if (!_startExpanded) _toggleOthers(open: false);
    if (_characterId == id) return;
    unawaited(_player.stop());
    _setPlaying(null);
    setState(() {
      _characterId = id;
      _isLoading = true;
      _openTranscripts.clear();
    });
    _loadVoices();
  }

  void _toggleOthers({required bool open}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _others.value = open ? 1 : 0;
    } else {
      open ? _others.forward() : _others.reverse();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _player.dispose();
    _wave.dispose();
    _others.dispose();
    super.dispose();
  }

  Future<void> _playVoice(SavedVoiceClip voice) async {
    if (_playingId == voice.id) {
      await _player.stop();
      _setPlaying(null);
      return;
    }
    try {
      await _player.stop();
      if (!await File(voice.path).exists()) {
        throw const FileSystemException('voice file missing');
      }
      _setPlaying(voice.id);
      await _player.play(DeviceFileSource(voice.path));
    } catch (error) {
      _setPlaying(null);
      if (!mounted) return;
      showThemedPillNotice(
        context,
        error is FileSystemException
            ? L.pick(
                en: 'This clip\'s audio file is gone from the device',
                zhTW: '這段語音的檔案已經不在手機裡了',
                zhCN: '这段语音的文件已经不在手机里了',
              )
            : L.pick(
                en: 'Voice playback failed: $error',
                zhTW: '語音播放失敗：$error',
                zhCN: '语音播放失败：$error',
              ),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Future<void> _loadVoices() async {
    final characterId = _characterId;
    final rows = await DatabaseHelper.getSavedVoices(characterId: characterId);
    final voices = await Future.wait(rows.map(SavedVoiceClip.fromRow));
    if (!mounted || characterId != _characterId) return;
    setState(() {
      _voices = voices;
      _isLoading = false;
    });
  }

  Future<void> _editName(SavedVoiceClip voice) async {
    final newName = await showHoltDialog<String>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialValues: <String>[voice.name],
        builder: (ctx, controllers) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
          ),
          title: Text(
            L.pick(en: 'Rename', zhTW: '重命名'),
            style: YanciTheme.headingMedium.copyWith(fontSize: 16),
          ),
          content: TextField(
            controller: controllers.single,
            autofocus: true,
            style: YanciTheme.bodyText.copyWith(fontSize: 14),
            decoration: YanciTheme.themedInputDecoration(
              hintText: L.pick(en: 'Voice name', zhTW: '語音名稱'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                L.get('cancel'),
                style: TextStyle(color: YanciTheme.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(ctx, controllers.single.text.trim()),
              child: Text(
                L.get('save'),
                style: TextStyle(color: YanciTheme.accent),
              ),
            ),
          ],
        ),
      ),
    );
    if (newName != null && newName.isNotEmpty) {
      await DatabaseHelper.updateVoiceName(voice.id, newName);
      _loadVoices();
    }
  }

  Future<void> _deleteVoice(SavedVoiceClip voice) async {
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: AdaptiveSheetColors(null),
      preset: null,
      message: L.pick(en: 'Delete this voice clip?', zhTW: '確認刪除這條語音？'),
      confirmLabel: L.get('confirm_delete'),
      destructive: true,
    );
    if (confirmed) {
      await DatabaseHelper.deleteVoice(voice.id);
      _loadVoices();
    }
  }

  String _safeFileName(String raw, String ext) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final base = cleaned.isEmpty
        ? 'voice'
        : cleaned.length > 64
        ? cleaned.substring(0, 64).trim()
        : cleaned;
    final timestamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    return '${base}_$timestamp$ext';
  }

  Future<String> _uniquePath(String dir, String fileName) async {
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName);
    var path = p.join(dir, fileName);
    var n = 2;
    while (await File(path).exists()) {
      path = p.join(dir, '$base ($n)$ext');
      n++;
    }
    return path;
  }

  bool _isFilePath(String path) {
    if (path.isEmpty) return false;
    final uri = Uri.tryParse(path);
    if (uri != null && uri.hasScheme && uri.scheme != 'file') return false;
    return p.isAbsolute(path) || (uri != null && uri.scheme == 'file');
  }

  String _normalizeFilePath(String path) {
    final uri = Uri.tryParse(path);
    if (uri != null && uri.scheme == 'file') return uri.toFilePath();
    return path;
  }

  Future<String?> _trySaveToRememberedDir(
    List<int> bytes,
    String fileName,
  ) async {
    final rememberedDir = await TtsSettings.getVoiceDownloadDir();
    if (!_isFilePath(rememberedDir)) return null;

    final dirPath = _normalizeFilePath(rememberedDir);
    final dir = Directory(dirPath);
    if (!await dir.exists()) return null;

    final destPath = await _uniquePath(dirPath, fileName);
    try {
      await File(destPath).writeAsBytes(bytes, flush: true);
      return destPath;
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberSavedPath(String savedTo) async {
    if (!_isFilePath(savedTo)) return;
    final filePath = _normalizeFilePath(savedTo);
    final dir = Directory(p.dirname(filePath));
    if (await dir.exists()) {
      await TtsSettings.saveVoiceDownloadDir(dir.path);
    }
  }

  void _showSavedPath(String path) {
    if (!mounted) return;
    showThemedPillNotice(
      context,
      L.pick(en: 'Saved to ($path)', zhTW: '已保存到（$path）'),
      duration: const Duration(seconds: 4),
    );
  }

  Future<void> _downloadVoice(SavedVoiceClip voice) async {
    try {
      final sourcePath = voice.path;
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        if (!mounted) return;
        showThemedPillNotice(
          context,
          L.pick(en: 'Voice file not found', zhTW: '找不到語音檔'),
          tone: ThemedNoticeTone.error,
        );
        return;
      }

      final bytes = await sourceFile.readAsBytes();
      final sourceExt = p.extension(sourcePath).toLowerCase();
      final ext = sourceExt.isEmpty ? '.mp3' : sourceExt;
      final fileName = _safeFileName(voice.name, ext);

      final autoSaved = await _trySaveToRememberedDir(bytes, fileName);
      if (autoSaved != null) {
        _showSavedPath(autoSaved);
        return;
      }

      final rememberedDir = await TtsSettings.getVoiceDownloadDir();
      final initialDir = _isFilePath(rememberedDir)
          ? _normalizeFilePath(rememberedDir)
          : null;
      final savedTo = await FilePicker.platform.saveFile(
        dialogTitle: L.pick(en: 'Save voice clip', zhTW: '保存語音檔'),
        fileName: fileName,
        initialDirectory: initialDir,
        type: FileType.custom,
        allowedExtensions: [ext.replaceFirst('.', '')],
        bytes: bytes,
      );
      if (savedTo == null) return;

      await _rememberSavedPath(savedTo);
      _showSavedPath(savedTo);
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Save failed: $e', zhTW: '保存失敗：$e'),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Future<void> _clearAll() async {
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: AdaptiveSheetColors(null),
      preset: null,
      message: L.pick(en: 'Clear all saved voices?', zhTW: '確認清除全部語音緩存？'),
      confirmLabel: L.get('confirm_delete'),
      destructive: true,
    );
    if (confirmed) {
      await DatabaseHelper.clearAllVoices(
        characterId: _characterId ?? 'default',
      );
      _loadVoices();
    }
  }

  String _formatDuration(Duration duration) {
    final seconds = (duration.inMilliseconds / 1000).ceil();
    if (seconds < 60) return '$seconds"';
    return '${seconds ~/ 60}\'${(seconds % 60).toString().padLeft(2, '0')}"';
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              // ── 頂部欄 ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_ios_rounded,
                        size: 18,
                        color: YanciTheme.textPrimary,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        L.pick(en: 'Voices', zhTW: '聲音庫', zhCN: '声音库'),
                        style: YanciTheme.headingMedium,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    if (_voices.isNotEmpty)
                      IconButton(
                        icon: Icon(
                          Icons.delete_sweep_outlined,
                          size: 20,
                          color: YanciTheme.textSecondary.withValues(
                            alpha: 0.5,
                          ),
                        ),
                        onPressed: _clearAll,
                        tooltip: L.pick(en: 'Clear all', zhTW: '清除全部'),
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
              ),

              // ── 內容：上面是聲音（綁定與通用清單），下面是保存的語音 ──
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    if (_characters.isNotEmpty) ...[
                      _buildCharacterPicker(),
                      const SizedBox(height: 16),
                    ],
                    if (_characterId != null && _characterId != 'default') ...[
                      VoiceBindingSection(
                        key: ValueKey<String>(_characterId!),
                        characterId: _characterId!,
                        sharedExpanded: _startExpanded,
                      ),
                      const SizedBox(height: 28),
                    ],
                    Text(
                      L.pick(en: 'Saved clips', zhTW: '保存的語音', zhCN: '保存的语音'),
                      style: YanciTheme.bodySmall.copyWith(
                        color: YanciTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_voices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            L.pick(en: 'No saved voices yet', zhTW: '還沒有保存的語音'),
                            style: YanciTheme.bodySmall.copyWith(
                              color: YanciTheme.textSecondary.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final voice in _voices) _buildVoiceItem(voice),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCharacterPicker() {
    final current = _characters
        .where((c) => c['id']?.toString() == _characterId)
        .firstOrNull;
    final others = _characters.where((c) => c != current).toList();
    final open =
        _others.status == AnimationStatus.forward ||
        _others.status == AnimationStatus.completed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L.pick(en: 'Character', zhTW: '選擇角色', zhCN: '选择角色'),
          style: YanciTheme.bodySmall.copyWith(color: YanciTheme.textSecondary),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: EdgeFade(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (current != null) _characterChip(current, selected: true),
                  if (others.isNotEmpty) ...[
                    TextButton(
                      key: const ValueKey('voice-library-toggle-others'),
                      onPressed: () => _toggleOthers(open: !open),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        open
                            ? L.pick(en: 'Collapse', zhTW: '收起', zhCN: '收起')
                            : L.pick(
                                en: 'Show others',
                                zhTW: '展開其他',
                                zhCN: '展开其他',
                              ),
                        style: YanciTheme.bodySmall.copyWith(
                          color: YanciTheme.accent,
                        ),
                      ),
                    ),
                    // 往右推開：寬度長出來的同時每個角色輪流淡入。
                    AnimatedBuilder(
                      animation: _othersCurve,
                      builder: (context, _) {
                        final t = _othersCurve.value;
                        if (t == 0) return const SizedBox.shrink();
                        return ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: t,
                            child: Row(
                              children: [
                                for (final (i, c) in others.indexed)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Opacity(
                                      opacity:
                                          (t * (1 + 0.6 * i / others.length) -
                                                  0.6 * i / others.length)
                                              .clamp(0.0, 1.0),
                                      child: _characterChip(c, selected: false),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _characterChip(Map<String, dynamic> c, {required bool selected}) {
    final id = c['id']?.toString() ?? '';
    final name = (c['name']?.toString() ?? '').trim();
    final avatarPath = (c['avatar_path']?.toString() ?? '').trim();
    final hasAvatar = avatarPath.isNotEmpty && File(avatarPath).existsSync();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: selected ? null : () => _selectCharacter(id),
      child: Container(
        height: 38,
        padding: EdgeInsets.only(left: hasAvatar ? 5 : 14, right: 14),
        decoration: BoxDecoration(
          color: selected
              ? YanciTheme.accent.withValues(alpha: 0.14)
              : YanciTheme.surfacePanel.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
          border: Border.all(
            color: selected
                ? YanciTheme.accent.withValues(alpha: 0.5)
                : YanciTheme.glassBorder,
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasAvatar) ...[
              CircleAvatar(
                radius: 14,
                backgroundImage: FileImage(File(avatarPath)),
              ),
              const SizedBox(width: 7),
            ],
            Text(
              name.isEmpty ? id : name,
              style: YanciTheme.bodySmall.copyWith(
                color: selected ? YanciTheme.accent : YanciTheme.textPrimary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 一條語音：播放鍵只管播放，其他位置點下去展開轉文字。
  Widget _buildVoiceItem(SavedVoiceClip voice) {
    final playing = _playingId == voice.id;
    final open = _openTranscripts.contains(voice.id);
    final accent = YanciTheme.accent;
    final duration = voice.duration;
    final date = voice.createdAt.length >= 10
        ? voice.createdAt.substring(0, 10)
        : voice.createdAt;
    void toggle() => setState(
      () => open
          ? _openTranscripts.remove(voice.id)
          : _openTranscripts.add(voice.id),
    );
    return Padding(
      key: ValueKey('voice-clip-${voice.id}'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: toggle,
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.only(right: 16),
                      decoration: BoxDecoration(
                        color: YanciTheme.aiBubble,
                        borderRadius: BorderRadius.circular(
                          YanciTheme.radiusPill,
                        ),
                        border: Border.all(
                          color: playing
                              ? accent.withValues(alpha: 0.45)
                              : YanciTheme.aiBubbleBorder,
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: playing
                                ? L.pick(en: 'Stop', zhTW: '停止', zhCN: '停止')
                                : L.pick(en: 'Play', zhTW: '播放', zhCN: '播放'),
                            onPressed: () => unawaited(_playVoice(voice)),
                            icon: Icon(
                              playing
                                  ? Icons.stop_rounded
                                  : Icons.play_arrow_rounded,
                              size: 22,
                              color: accent,
                            ),
                          ),
                          VoiceWaveBars(
                            animation: _wave,
                            playing: playing,
                            color: accent,
                          ),
                          if (duration != null) ...[
                            const SizedBox(width: 10),
                            Text(
                              _formatDuration(duration),
                              style: YanciTheme.bodySmall.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: YanciTheme.textOnBubble.withValues(
                                  alpha: 0.72,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _clipAction(
                Icons.edit_outlined,
                L.pick(en: 'Rename', zhTW: '重命名'),
                () => _editName(voice),
              ),
              _clipAction(
                Icons.file_download_outlined,
                L.pick(en: 'Download', zhTW: '下載', zhCN: '下载'),
                () => _downloadVoice(voice),
              ),
              _clipAction(
                Icons.delete_outline_rounded,
                L.get('delete'),
                () => _deleteVoice(voice),
              ),
            ],
          ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: !open
                ? const SizedBox(width: double.infinity)
                : Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: YanciTheme.aiBubble,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: YanciTheme.aiBubbleBorder,
                        width: 0.5,
                      ),
                    ),
                    child: BubbleSelectionArea(
                      child: Text(
                        voice.text,
                        style: YanciTheme.bodyText.copyWith(
                          fontSize: 13.5 * YanciTheme.fontScale,
                          color: YanciTheme.textOnBubble,
                        ),
                      ),
                    ),
                  ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                [
                  if (voice.renamed) voice.name,
                  date,
                  if (voice.fileSize > 0) _formatSize(voice.fileSize),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YanciTheme.bodySmall.copyWith(
                  color: YanciTheme.textSecondary.withValues(alpha: 0.62),
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _clipAction(
    IconData icon,
    String label,
    Future<void> Function() onTap,
  ) => IconButton(
    tooltip: label,
    onPressed: () => unawaited(onTap()),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 40, height: 44),
    icon: Icon(
      icon,
      size: 18,
      color: YanciTheme.textSecondary.withValues(alpha: 0.6),
    ),
  );
}
