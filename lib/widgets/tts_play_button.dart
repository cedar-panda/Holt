import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'orbit_loading_indicator.dart';
import '../services/tts_service.dart';
import 'bubble_action_glyph.dart';

/// 氣泡下方 TTS 播放按鈕
///
/// 三態：
/// - 靜態（未播放）：小喇叭圖標
/// - 連接中：喇叭 + 旋轉小點提示
/// - 播放中：3 條音波跳動 bars
enum TtsButtonState { idle, connecting, playing }

class TtsPlayButton extends StatefulWidget {
  final String? messageId;
  final VoidCallback onTap;
  final double size;
  final Color? idleColor;

  const TtsPlayButton({
    super.key,
    required this.messageId,
    required this.onTap,
    this.size = 13,
    this.idleColor,
  });

  @override
  State<TtsPlayButton> createState() => _TtsPlayButtonState();
}

class _TtsPlayButtonState extends State<TtsPlayButton>
    with TickerProviderStateMixin {
  // 音波跳動（3 條 bar 各自獨立）
  late List<AnimationController> _barCtrls;
  // 連接旋轉
  late AnimationController _connectCtrl;
  bool _reduceMotion = false;

  TtsButtonState _state = TtsButtonState.idle;

  @override
  void initState() {
    super.initState();

    _barCtrls = List.generate(3, (i) {
      return AnimationController(
        vsync: this,
        duration: Duration(milliseconds: 300 + i * 120),
      );
    });

    _connectCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );

    // 監聽 TTS 狀態
    TtsService.stateNotifier.addListener(_onTtsChanged);
    TtsService.playingMessageId.addListener(_onTtsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion == reduceMotion) return;
    _reduceMotion = reduceMotion;
    _syncAnimations();
  }

  void _onTtsChanged() {
    if (!mounted) return;
    final isThis =
        widget.messageId != null &&
        TtsService.playingMessageId.value == widget.messageId;
    final ttsState = TtsService.stateNotifier.value;

    TtsButtonState newState;
    if (isThis && ttsState == TtsState.playing) {
      newState = TtsButtonState.playing;
    } else if (isThis && ttsState == TtsState.connecting) {
      newState = TtsButtonState.connecting;
    } else {
      newState = TtsButtonState.idle;
    }

    if (newState != _state) {
      setState(() => _state = newState);
      _syncAnimations();
    }
  }

  void _syncAnimations() {
    if (_reduceMotion) {
      _connectCtrl.stop();
      for (final controller in _barCtrls) {
        controller.stop();
      }
      return;
    }
    switch (_state) {
      case TtsButtonState.idle:
        _connectCtrl.stop();
        for (final c in _barCtrls) {
          c.stop();
        }
        break;
      case TtsButtonState.connecting:
        _connectCtrl.repeat();
        break;
      case TtsButtonState.playing:
        _connectCtrl.stop();
        for (final c in _barCtrls) {
          c.repeat(reverse: true);
        }
        break;
    }
  }

  @override
  void dispose() {
    TtsService.stateNotifier.removeListener(_onTtsChanged);
    TtsService.playingMessageId.removeListener(_onTtsChanged);
    for (final c in _barCtrls) {
      c.dispose();
    }
    _connectCtrl.dispose();
    super.dispose();
  }

  void _handleTap() {
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    switch (_state) {
      case TtsButtonState.idle:
        return _buildIdleIcon();
      case TtsButtonState.connecting:
        return _buildConnecting();
      case TtsButtonState.playing:
        return _buildPlayingBars();
    }
  }

  /// 靜態：聲波圖標；播放時切換成真正跳動的三條音波。
  Widget _buildIdleIcon() {
    return Center(
      child: BubbleActionGlyph(
        type: BubbleActionGlyphType.soundWave,
        size: widget.size,
        color:
            widget.idleColor ??
            YanciTheme.textSecondary.withValues(alpha: 0.45),
      ),
    );
  }

  /// 載入圈相對整框的大小。
  static const double _connectingScale = 0.7;

  /// 連接中：正圓軌道 + 雙珠接力碰撞
  Widget _buildConnecting() {
    return AnimatedBuilder(
      animation: _connectCtrl,
      builder: (_, _) {
        // 聲波圖示只佔框的中間一塊；載入圈撐滿整框會大一圈，縮到跟圖示差不多。
        return Center(
          child: SizedBox.square(
            dimension: widget.size * _connectingScale,
            child: CustomPaint(
              painter: OrbitPainter(
                progress: _connectCtrl.value,
                color: YanciTheme.accent,
              ),
            ),
          ),
        );
      },
    );
  }

  /// 播放中：3 條音波 bars 跳動
  Widget _buildPlayingBars() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: List.generate(3, (i) {
        return AnimatedBuilder(
          animation: _barCtrls[i],
          builder: (_, _) {
            final minH = widget.size * 0.2;
            final maxH = widget.size * (0.5 + i * 0.15);
            final h = minH + _barCtrls[i].value * (maxH - minH);

            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 0.6),
              // 音波粗細跟著按鈕尺寸走（15 → 1.5、17 → 1.7）。
              width: widget.size / 10,
              height: h,
              decoration: BoxDecoration(
                color: YanciTheme.accent.withValues(
                  alpha: 0.5 + _barCtrls[i].value * 0.4,
                ),
                borderRadius: BorderRadius.circular(1),
              ),
            );
          },
        );
      }),
    );
  }
}
