import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/locale_strings.dart';
import '../services/settings/tts_settings.dart';
import '../services/tts_service.dart';
import '../theme/app_theme.dart';
import 'bubble_action_panel.dart';
import 'themed_notice.dart';

/// 解析 `<voice>...</voice>` 語音條標記。
abstract final class VoiceStripParser {
  static final RegExp _tagRe = RegExp(
    r'<voice\b[^>]*>([\s\S]*?)</voice\s*>',
    caseSensitive: false,
  );
  static final RegExp _pureTagRe = RegExp(
    r'^\s*<voice\b[^>]*>([\s\S]*?)</voice\s*>\s*$',
    caseSensitive: false,
  );

  static String? extractPureVoiceText(String raw) {
    final m = _pureTagRe.firstMatch(raw);
    if (m == null) return null;
    final inner = (m.group(1) ?? '').trim();
    return inner.isEmpty ? null : inner;
  }

  /// 給人看的台詞：聲音標籤只給合成用，畫面、複製、預覽都不顯示。
  static String visibleSpokenText(String spoken) =>
      spoken.replaceAll(TtsService.voiceStripTagRe, '').trim();

  /// 整則訊息給人看的版本：語音條換成乾淨的台詞。
  static String readable(String raw) => raw.replaceAllMapped(
    _tagRe,
    (match) => visibleSpokenText(match.group(1) ?? ''),
  );

  /// 角色訊息的一行純文字（系統通知、引用）：動作、貼圖與聲音標籤都不留。
  static String preview(String raw) => TtsService.stripFunctionalMarkers(
    readable(raw),
  ).replaceAll(TtsService.audioTagRe, '').trim();

  /// 剝掉正文裡的聲音標籤，語音條裡的留給合成。
  static String stripAudioTagsOutsideVoice(String raw) => raw.splitMapJoin(
    _tagRe,
    onNonMatch: (text) => text.replaceAll(TtsService.audioTagRe, ''),
  );

  static bool containsVoiceTag(String raw) => _tagRe.hasMatch(raw);

  static final RegExp _unclosedVoiceRe = RegExp(
    r'<voice\b[\s\S]*$',
    caseSensitive: false,
  );
  static final RegExp _strayVoiceTagRe = RegExp(
    r'</?voice\b[^>]*>',
    caseSensitive: false,
  );

  /// 串流中未閉合的 `<voice...` 先遮起來，閉合後才渲染成語音條；
  /// 若已閉合的語音條之後還有殘缺 `<voice` 或孤立 `</voice>` 也一併清掉。
  static String stripUnclosedOrStrayVoiceTags(String raw) {
    if (!raw.toLowerCase().contains('voice')) return raw;
    final buf = StringBuffer();
    var cursor = 0;
    for (final m in _tagRe.allMatches(raw)) {
      if (m.start > cursor) {
        buf.write(
          raw.substring(cursor, m.start).replaceAll(_strayVoiceTagRe, ''),
        );
      }
      buf.write(m.group(0));
      cursor = m.end;
    }
    if (cursor < raw.length) {
      var tail = raw.substring(cursor);
      tail = tail.replaceAll(_unclosedVoiceRe, '');
      tail = tail.replaceAll(_strayVoiceTagRe, '');
      buf.write(tail);
    }
    return buf.toString().trim();
  }

  static List<({bool isVoice, String text})> splitSegments(String raw) {
    final out = <({bool isVoice, String text})>[];
    var cursor = 0;
    for (final m in _tagRe.allMatches(raw)) {
      if (m.start > cursor) {
        final before = raw.substring(cursor, m.start).trim();
        if (before.isNotEmpty) out.add((isVoice: false, text: before));
      }
      final inner = (m.group(1) ?? '').trim();
      if (inner.isNotEmpty) out.add((isVoice: true, text: inner));
      cursor = m.end;
    }
    if (cursor < raw.length) {
      final tail = raw.substring(cursor).trim();
      if (tail.isNotEmpty) out.add((isVoice: false, text: tail));
    }
    return out;
  }
}

/// 語音條的聲波：播放時跟著 [animation] 起伏。聊天與聲音庫共用。
class VoiceWaveBars extends StatelessWidget {
  const VoiceWaveBars({
    super.key,
    required this.animation,
    required this.playing,
    required this.color,
  });

  static const List<double> _heights = <double>[
    6, 12, 16, 10, 14, 8, 15, 11, 7, 13, //
  ];

  final Animation<double> animation;
  final bool playing;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (_, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, height) in _heights.indexed)
          Container(
            width: 2.4,
            height: playing
                ? (5 +
                          math
                                  .sin(animation.value * 2 * math.pi + i * 0.6)
                                  .abs() *
                              12)
                      .clamp(4.0, 18.0)
                : height,
            margin: const EdgeInsets.symmetric(horizontal: 1.3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: playing ? 0.88 : 0.50),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    ),
  );
}

/// 獨立語音條氣泡（支援多氣泡模式與 AI 平鋪無氣泡模式）。
/// 左側：播放鍵＋波形＋秒數；右側：轉文字按鈕＋小愛心收藏。
class VoiceStripBubble extends StatefulWidget {
  const VoiceStripBubble({
    super.key,
    required this.spokenText,
    required this.stripKey,
    this.characterId,
    this.conversationId,
    this.conversationTitle,
    this.isStreaming = false,
    this.colors,
  });

  final String spokenText;
  final String stripKey;
  final String? characterId;
  final String? conversationId;
  final String? conversationTitle;
  final bool isStreaming;

  /// null＝沒有自訂背景，用主題色。
  final BubbleBackdropColors? colors;

  @override
  State<VoiceStripBubble> createState() => _VoiceStripBubbleState();
}

class _VoiceStripBubbleState extends State<VoiceStripBubble>
    with SingleTickerProviderStateMixin {
  static const double _transcriptButtonSize = 32;
  static const double _transcriptRadius = 22;

  bool _showTranscript = false;
  bool _favorited = false;
  bool _savingFavorite = false;
  late final AnimationController _waveCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    TtsService.stateNotifier.addListener(_syncWaveAnim);
    TtsService.playingMessageId.addListener(_syncWaveAnim);
    TtsService.generatingStrips.addListener(_syncWaveAnim);
    unawaited(_initStateAsync());
  }

  Future<void> _initStateAsync() async {
    final fav = await TtsService.isVoiceStripFavorited(widget.stripKey);
    if (mounted && fav != _favorited) {
      setState(() => _favorited = fav);
    }
    if (!_isProvisional && await TtsSettings.getVoiceBubblePreloadEnabled()) {
      unawaited(
        TtsService.preloadVoiceStrip(
          widget.spokenText,
          stripKey: widget.stripKey,
          characterId: widget.characterId,
        ),
      );
    }
  }

  void _syncWaveAnim() {
    if (!mounted) return;
    final active =
        TtsService.playingMessageId.value == widget.stripKey &&
        TtsService.stateNotifier.value == TtsState.playing;
    if (active) {
      if (!_waveCtrl.isAnimating) _waveCtrl.repeat();
    } else {
      if (_waveCtrl.isAnimating) _waveCtrl.stop();
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant VoiceStripBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.isStreaming && !widget.isStreaming) ||
        oldWidget.stripKey != widget.stripKey ||
        oldWidget.spokenText != widget.spokenText) {
      unawaited(_initStateAsync());
    }
  }

  @override
  void dispose() {
    TtsService.stateNotifier.removeListener(_syncWaveAnim);
    TtsService.playingMessageId.removeListener(_syncWaveAnim);
    TtsService.generatingStrips.removeListener(_syncWaveAnim);
    _waveCtrl.dispose();
    super.dispose();
  }

  int _estimatedSeconds() {
    final len = VoiceStripParser.visibleSpokenText(widget.spokenText).length;
    return (len / 4.2).ceil().clamp(2, 59);
  }

  /// 還沒存檔的回覆共用 `streaming` 這個暫用 key。拿它去合成或找音檔，
  /// 會跟上一則回覆撞在一起，播出上一條的聲音。
  bool get _isProvisional =>
      widget.isStreaming || widget.stripKey.startsWith('streaming');

  /// 還沒生成好：轉圈，點了不播。
  bool get _isGenerating =>
      _isProvisional ||
      TtsService.generatingStrips.value.contains(widget.stripKey);

  Future<void> _handlePlay() async {
    if (_isGenerating) return;
    try {
      await TtsService.playVoiceStrip(
        widget.spokenText,
        stripKey: widget.stripKey,
        characterId: widget.characterId,
      );
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Voice playback failed: $e',
          zhTW: '語音播放失敗：$e',
          zhCN: '语音播放失败：$e',
        ),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Future<void> _handleFavorite() async {
    if (_savingFavorite || _favorited || _isProvisional) return;
    setState(() => _savingFavorite = true);
    try {
      final ok = await TtsService.favoriteVoiceStrip(
        widget.spokenText,
        stripKey: widget.stripKey,
        conversationId: widget.conversationId,
        conversationTitle: widget.conversationTitle,
        characterId: widget.characterId,
      );
      if (!mounted) return;
      if (ok) {
        setState(() => _favorited = true);
        showThemedPillNotice(
          context,
          L.pick(
            en: 'Saved to Voice Library',
            zhTW: '已收藏到語音庫',
            zhCN: '已收藏到语音库',
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Save failed: $e', zhTW: '收藏失敗：$e', zhCN: '收藏失败：$e'),
        tone: ThemedNoticeTone.error,
      );
    } finally {
      if (mounted) setState(() => _savingFavorite = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMePlaying = TtsService.playingMessageId.value == widget.stripKey;
    final ttsState = isMePlaying
        ? TtsService.stateNotifier.value
        : TtsState.idle;
    final isConnecting = _isGenerating || ttsState == TtsState.connecting;
    final isPlaying = ttsState == TtsState.playing;
    final colors = widget.colors;
    // 主題重點色跟背景圖沒關係，壓在上面常常看不見；自訂背景時改用字色。
    final accent = colors?.text ?? YanciTheme.accent;
    // 語音條、按鈕與文字框跟聊天氣泡同一套：沒有自訂背景就用主題的氣泡色。
    final surface = colors?.surface ?? YanciTheme.aiBubble;
    final textColor = colors?.text ?? YanciTheme.textOnBubble;
    final borderColor =
        colors?.text.withValues(alpha: 0.14) ?? YanciTheme.aiBubbleBorder;
    final seconds = _estimatedSeconds();

    final quietInk = colors?.onBackground ?? YanciTheme.textSecondary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 主語音條膠囊
            GestureDetector(
              onTap: _handlePlay,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: surface,
                  // 兩端整個圓掉，條變高也還是膠囊。
                  borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
                  border: Border.all(
                    color: isPlaying
                        ? accent.withValues(alpha: 0.45)
                        : borderColor,
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: isConnecting
                          ? Padding(
                              padding: const EdgeInsets.all(3),
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: accent,
                              ),
                            )
                          : Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 20,
                              color: accent,
                            ),
                    ),
                    const SizedBox(width: 8),
                    VoiceWaveBars(
                      animation: _waveCtrl,
                      playing: isPlaying,
                      color: accent,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$seconds"',
                      style: YanciTheme.bodySmall.copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: textColor.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            // 右側：轉文字按鈕
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => setState(() => _showTranscript = !_showTranscript),
              child: Container(
                width: _transcriptButtonSize,
                height: _transcriptButtonSize,
                alignment: Alignment.center,
                // 沒有底，直接壓在背景上，跟旁邊的愛心同色，不跟語音條搶。
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: quietInk.withValues(
                      alpha: _showTranscript ? 0.28 : 0.14,
                    ),
                    width: 0.6,
                  ),
                ),
                child: Text(
                  L.pick(en: 'Aa', zhTW: '文', zhCN: '文'),
                  semanticsLabel: _showTranscript
                      ? L.pick(en: 'Hide text', zhTW: '收起文字', zhCN: '收起文字')
                      : L.pick(en: 'Show text', zhTW: '轉文字', zhCN: '转文字'),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: quietInk.withValues(
                      alpha: _showTranscript ? 0.85 : 0.55,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            // 右側：小愛心單獨收藏
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _handleFavorite,
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: _savingFavorite
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: accent,
                        ),
                      )
                    : Icon(
                        _favorited
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 16,
                        color: _favorited
                            ? colors?.onBackground ?? accent
                            : quietInk.withValues(alpha: 0.68),
                      ),
              ),
            ),
          ],
        ),
        if (_showTranscript) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(_transcriptRadius),
              border: Border.all(color: borderColor, width: 0.5),
            ),
            child: BubbleSelectionArea(
              colors: colors,
              child: Text(
                VoiceStripParser.visibleSpokenText(widget.spokenText),
                style: YanciTheme.bodyText.copyWith(
                  fontSize: 13.5 * YanciTheme.fontScale,
                  color: textColor,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
