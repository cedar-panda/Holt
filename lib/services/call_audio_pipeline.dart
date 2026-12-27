import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_soloud/flutter_soloud.dart';
import '../memory/database.dart';
import 'call_audio_route_service.dart';
import 'call_tts_failure_policy.dart';
import 'image_description_service.dart';
import 'tts_service.dart';
import 'tts_synthesizer.dart';

/// ═══════════════════════════════════════════════════════════
///  通話音頻管線 — 句子級 TTS 流水線 + SoLoud 播放（真實振幅）
///
///  流程：LLM 流式吐字 → pushText() 切句 → 每句並行 HTTP TTS
///        → 按序排隊播放（播第 1 句時第 2 句在後台合成）
///
///  延遲從「全文 + 整段合成」降到「首句 + 首句合成」。
///  ElevenLabs 表現型模型以句子為單位發 HTTP TTS。
/// ═══════════════════════════════════════════════════════════

/// SoLoud 全局初始化（通話路徑專用，聊天內點播仍走 audioplayers）
class CallAudio {
  // 用緩存 Future 而非 bool：併發調用共享同一次 init，不會雙重初始化；
  // init 失敗時清掉緩存，下次調用可重試而不是永遠卡在失敗狀態。
  static Future<void>? _initFuture;

  static Future<void> ensureInit() {
    final existing = _initFuture;
    if (existing != null) return existing;
    final future = _doInit();
    _initFuture = future;
    return future;
  }

  static Future<void> _doInit() async {
    try {
      // Keep the engine alive for the whole app lifetime. Re-initialising an
      // already active native SoLoud instance while a call is starting can
      // tear down its audio thread underneath the ringtone/TTS pipeline.
      if (!SoLoud.instance.isInitialized) {
        await SoLoud.instance.init();
      }
      // Visualization is optional. A device with a temporarily unavailable
      // audio route must still be able to place a call without making the
      // whole audio bootstrap fail.
      try {
        SoLoud.instance.setVisualizationEnabled(true);
        SoLoud.instance.setFftSmoothing(0.85);
      } catch (_) {}
      // SoLoud/miniaudio may override iOS AVAudioSession category.
      // Re-apply playAndRecord + allowBluetooth after init so TTS playback
      // routes through Bluetooth when connected.
      await CallAudioRouteService.configureCallAudioSession();
    } catch (_) {
      _initFuture = null; // 允許重試
      rethrow;
    }
  }

  static Future<void> deinit() async {
    if (_initFuture == null) return;
    _initFuture = null;
    SoLoud.instance.deinit();
    await CallAudioRouteService.resetAudioSession();
  }
}

/// 播放中音頻的實時振幅（0.0-1.0），供聲波動畫使用
class CallAmplitude {
  AudioData? _audioData;
  Timer? _timer;
  bool _disposed = false;

  /// 平滑後的振幅
  final ValueNotifier<double> level = ValueNotifier(0.0);

  /// _playBytes 播放期間為 true（句間等待為 false）。
  /// 用來區分「正在播卻讀不到波形」和「本來就沒在播」。
  bool playing = false;

  // AGC：跟蹤近期峰值做歸一化。語音 RMS 通常只有 0.05~0.2，
  // 固定增益畫出來只有幾個像素——這就是「動了但幅度太小」的根因。
  double _peak = 0.05;
  int _deadTicks = 0; // 播放中連續讀不到有效樣本的 tick 數
  double _synthPhase = 0;

  void start() {
    if (_disposed) return;
    _audioData ??= AudioData(GetSamplesKind.wave);
    _timer?.cancel();
    _deadTicks = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      double rms = 0;
      try {
        final samples = _audioData!.getAudioData();
        if (samples.isNotEmpty) {
          double sum = 0;
          for (int i = 0; i < samples.length; i++) {
            sum += samples[i] * samples[i];
          }
          rms = sqrt(sum / samples.length);
        }
      } catch (_) {
        // 讀不到波形（接口異常）→ rms 保持 0，走下面的保底
      }

      double target;
      if (rms >= 0.008) {
        _deadTicks = 0;
        // 峰值快跟漲、緩衰減 → 不同 TTS 音量都拉到可視幅度
        _peak = max(rms, _peak * 0.988);
        if (_peak < 0.05) _peak = 0.05;
        target = pow((rms / _peak).clamp(0.0, 1.0), 0.8).toDouble();
      } else if (playing) {
        // 正在播卻持續讀不到數據（>600ms）：波形接口失效的保底——
        // 退化為合成起伏，動畫至少不僵住
        _deadTicks++;
        if (_deadTicks > 12) {
          _synthPhase += 0.31;
          target =
              (0.42 + 0.30 * sin(_synthPhase) * sin(_synthPhase * 0.37 + 1.3))
                  .clamp(0.12, 0.85)
                  .toDouble();
        } else {
          target = 0.0;
        }
      } else {
        _deadTicks = 0;
        target = 0.0;
      }
      // 攻擊快、釋放慢，視覺更自然
      final cur = level.value;
      level.value = target > cur
          ? cur + (target - cur) * 0.55
          : cur + (target - cur) * 0.25;
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    playing = false;
    if (_disposed) return;
    level.value = 0.0;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    stop();
    _audioData?.dispose();
    _audioData = null;
    level.dispose();
  }
}

/// 管線狀態
enum PipelineState { idle, generating, playing, done }

class SentenceTtsPipeline {
  final String? characterId;
  final String? conversationId;
  final String? conversationTitle;

  /// 通話語言（右上角）。目前只用來給 ElevenLabs v3／v4 粵語提示。
  final String? sttLocale;

  SentenceTtsPipeline({
    this.characterId,
    this.conversationId,
    this.conversationTitle,
    this.sttLocale,
  });

  // TTS 配置（start() 時解析一次，整輪每句共用；請求本身在 TtsSynthesizer）
  TtsVoiceConfig? _voice;

  bool get keepsAudioTags => _voice?.keepsAudioTags ?? false;

  // 切句緩衝
  String _buf = '';
  int _sentenceIndex = 0;
  bool _finished = false;
  bool _cancelled = false;
  bool _disposed = false;

  // 已合成音頻（按句序）
  final Map<int, Uint8List?> _audioBySentence = {};
  final Map<int, String> _textBySentence = {};
  int _nextToPlay = 0;
  int _totalSentences = 0;
  bool _playLoopRunning = false;
  Completer<void>? _allDone;
  int _inFlight = 0;
  // ElevenLabs free tier 併發上限 2；Fish Audio 併發上限未查到，保守同 2；OpenAI TTS 放 3。
  // 播第 N 句時後面的句子已在合成，句間不等 HTTP。
  // stitching 要求上一句「完全合成完」才能被接，所以開著時一次只合成一句；
  // 合成通常比播放快，播第 N 句時第 N+1 句仍來得及。
  int get _maxConcurrent => _stitching
      ? 1
      : _voice?.provider == TtsProviders.elevenlabs ||
            _voice?.provider == TtsProviders.fishAudio
      ? 2
      : 3;

  /// 本輪是否用 ElevenLabs request stitching（v4）。被拒一次就整輪關掉。
  bool _stitching = false;

  /// 已合成成功句子的 request id（按句序；失敗的句子不進來）。
  final List<String> _stitchIds = [];
  final List<int> _pendingGenerate = [];

  /// 完整音頻（存語音庫用，mp3 分段直接串接可播）
  final BytesBuilder _fullAudio = BytesBuilder(copy: false);
  String _spokenText = '';

  /// 播放狀態通知
  final ValueNotifier<bool> speaking = ValueNotifier(false);
  final CallAmplitude amplitude = CallAmplitude();

  /// 首句音頻開播回調（call_screen 切狀態用）
  VoidCallback? onFirstAudio;

  /// 每一句真正開始出聲時回調：[text] 為該句送 TTS 的文字，
  /// [duration] 為該段音頻長度（取不到時為 null）。字幕跟著語音走用。
  void Function(String text, Duration? duration)? onSentencePlaying;

  /// `play()` 先把音訊排進裝置輸出，實際從喇叭出聲會稍晚；字幕延後這一小段，
  /// 不改播放速度，也不改句內按真實音檔長度分配的時間。
  @visibleForTesting
  static const Duration captionAudioLeadIn = Duration(milliseconds: 100);
  bool _firstAudioFired = false;
  VoidCallback? onAudioFailure;
  bool _audioFailureFired = false;
  ValueChanged<String>? onConfigurationFailure;

  /// 最近一次合成失敗的原始錯誤（信號差掛斷時寫進文字聊天窗口用）。
  Object? lastFailure;
  bool _configurationFailureFired = false;
  String? _configurationFailure;

  // 掛斷容錯：單次 TTS 失敗只跳句，連續 ≥2 次（或整輪一聲沒出）
  // 才通報 onAudioFailure。之前一次失敗就掛斷，網路抖一下電話就沒了。
  int _consecutiveFailures = 0;
  bool _anyAudioOk = false;
  static const _failureThreshold = 2;

  Future<void> start() async {
    await CallAudio.ensureInit();
    _voice = await TtsSynthesizer.resolve(characterId: characterId);
    _stitching = _voice!.supportsStitching;
    _stitchIds.clear();
    _buf = '';
    _sentenceIndex = 0;
    _nextToPlay = 0;
    _finished = false;
    _cancelled = false;
    _firstAudioFired = false;
    _audioFailureFired = false;
    _configurationFailureFired = false;
    _configurationFailure = null;
    _consecutiveFailures = 0;
    _anyAudioOk = false;
    _audioBySentence.clear();
    _textBySentence.clear();
    _pendingGenerate.clear();
    _fullAudio.clear();
    _spokenText = '';
    _allDone = Completer<void>();
  }

  // ═══ 切句 ═══
  // 首句門檻低（4 字即發，搶首音延遲），後續句子湊長一點減少請求數。
  static const _sentenceEnd = [
    '。',
    '！',
    '？',
    '!',
    '?',
    '…',
    '～',
    ';',
    '；',
    '\n',
  ];
  static const _softBreak = ['，', ','];

  /// 第一句遇到逗號、可朗讀字數達到這個值就先送 TTS，不等句號。
  /// 第一聲的等待＝模型吐到第一個切點＋第一段合成；ElevenLabs v4 開
  /// stitching 時一次只合成一句，第一段越短，越早出聲。
  @visibleForTesting
  static const int firstClauseMinLength = 6;

  @visibleForTesting
  static int sentenceThresholdForIndex(int sentenceIndex) =>
      switch (sentenceIndex) {
        0 => 4,
        1 => 12,
        _ => 26,
      };

  /// 英文句號只在後面跟空白時才算句尾：「3.5」「...」中間的點不切。
  /// 流式時句號剛好落在緩衝末尾先不切，等下一個字到了再判斷；
  /// 整段結束時 finish() 會把剩下的全部送出。
  static bool _isSentenceEnd(String text, int i) {
    final ch = text[i];
    if (_sentenceEnd.contains(ch)) return true;
    if (ch != '.') return false;
    return i + 1 < text.length && text[i + 1].trim().isEmpty;
  }

  /// 聲音標籤最長算到這裡；超過就當成普通的方括號，免得一個沒收尾的
  /// `[` 讓後面整段都不敢切。
  static const int _maxTagLength = 60;

  /// 這個位置是不是在 `[softly, almost whispering]` 中間。
  static bool _insideTag(String text, int i) {
    final open = text.lastIndexOf('[', i);
    return open >= 0 &&
        i - open <= _maxTagLength &&
        text.lastIndexOf(']', i) < open;
  }

  /// 這一段該切在哪個字；還不到時候回傳 -1。
  ///
  /// 標籤不算字數、也不在標籤中間切：不然 `[softly, …]` 會從逗號斷成兩半被
  /// 唸出來，單獨一行的 `[sighs]` 會自成一句、因為沒有可唸的字被丟掉。
  @visibleForTesting
  static int nextCut(String text, int sentenceIndex) {
    int spokenLength(String value) =>
        TtsService.spokenCaption(value).runes.length;

    final minLen = sentenceThresholdForIndex(sentenceIndex);
    for (var i = 0; i < text.length; i++) {
      if (!_isSentenceEnd(text, i) || _insideTag(text, i)) continue;
      if (spokenLength(text.substring(0, i + 1)) < minLen) continue;
      // 連續標點（如「……」「！？」）一起帶走
      var end = i;
      while (end + 1 < text.length &&
          (_sentenceEnd.contains(text[end + 1]) ||
              _softBreak.contains(text[end + 1]))) {
        end++;
      }
      return end;
    }
    // 第一句：還沒句號但已有夠長的子句 → 在第一個合格逗號先切。
    if (sentenceIndex == 0) {
      for (var i = 0; i < text.length; i++) {
        if (!_softBreak.contains(text[i]) || _insideTag(text, i)) continue;
        if (spokenLength(text.substring(0, i + 1)) >= firstClauseMinLength) {
          return i;
        }
      }
    }
    // 太長沒句號 → 逗號斷
    if (spokenLength(text) > (sentenceIndex == 0 ? 60 : 100)) {
      for (var i = text.length - 1; i >= 20; i--) {
        if (_softBreak.contains(text[i]) && !_insideTag(text, i)) return i;
      }
    }
    return -1;
  }

  void pushText(String delta) {
    if (_cancelled || _finished) return;
    _buf += delta;
    _trySplit();
  }

  void _trySplit() {
    while (true) {
      final trimmedLeft = _buf.trimLeft();
      if (trimmedLeft.length != _buf.length) _buf = trimmedLeft;
      if (_buf.isEmpty) return;
      final cut = nextCut(_buf, _sentenceIndex);
      if (cut == -1) return;
      final sentence = _buf.substring(0, cut + 1).trim();
      _buf = _buf.substring(cut + 1);
      if (sentence.isNotEmpty) _dispatch(sentence);
    }
  }

  void _dispatch(String sentence) {
    // 送 TTS 的文本：v3/v4 保留 [tag]，其他模型剝除。
    final speech = TtsService.extractSpeechContent(
      keepsAudioTags
          ? sentence
          : sentence.replaceAll(TtsService.voiceStripTagRe, ''),
      keepAudioTags: keepsAudioTags,
    );
    if (speech.trim().isEmpty || !TtsService.hasSpeakableContent(speech)) {
      return;
    }
    final idx = _sentenceIndex++;
    _totalSentences = _sentenceIndex;
    _textBySentence[idx] = speech;
    _pendingGenerate.add(idx);
    _pumpGenerate();
  }

  void _pumpGenerate() {
    while (_inFlight < _maxConcurrent && _pendingGenerate.isNotEmpty) {
      final idx = _pendingGenerate.removeAt(0);
      _inFlight++;
      _generate(idx).whenComplete(() {
        _inFlight--;
        _pumpGenerate();
        _pumpPlayback();
      });
    }
  }

  Future<void> _generate(int idx) async {
    if (_cancelled) {
      _audioBySentence[idx] = null;
      return;
    }
    final text = _textBySentence[idx]!;
    try {
      final locale = sttLocale;
      final bytes = await TtsSynthesizer.synthesize(
        _voice!,
        text,
        languageCode: locale == null
            ? null
            : TtsSynthesizer.elevenlabsLanguageFor(locale),
        previousRequestIds: _stitching
            ? List<String>.of(_stitchIds)
            : const <String>[],
        onRequestId: _stitching ? _stitchIds.add : null,
        onStitchRejected: () {
          debugPrint('通話 TTS：stitching 被拒，本輪改回獨立合成');
          _stitching = false;
          _stitchIds.clear();
        },
      );
      _audioBySentence[idx] = _cancelled ? null : bytes;
      _consecutiveFailures = 0;
    } catch (e) {
      debugPrint('通話 TTS 第 $idx 句失敗: $e');
      lastFailure = e;
      _audioBySentence[idx] = null; // 失敗跳過，不卡整條流水線
      if (e is CallTtsConfigurationException) {
        _configurationFailure ??= e.message;
        _notifyConfigurationFailure();
      } else {
        _recordFailure();
      }
    }
  }

  /// 失敗計數：連續 ≥2 次才算信號差，單次抖動只跳句
  void _recordFailure() {
    _consecutiveFailures++;
    if (_consecutiveFailures >= _failureThreshold) _notifyAudioFailure();
  }

  void _notifyAudioFailure() {
    if (_cancelled || _audioFailureFired) return;
    _audioFailureFired = true;
    onAudioFailure?.call();
  }

  void _notifyConfigurationFailure() {
    if (_cancelled || _configurationFailureFired) return;
    final reason = _configurationFailure;
    if (reason == null) return;
    _configurationFailureFired = true;
    onConfigurationFailure?.call(reason);
  }

  // ═══ 按序播放 ═══
  Future<void> _pumpPlayback() async {
    if (_playLoopRunning || _cancelled) return;
    _playLoopRunning = true;
    try {
      while (!_cancelled) {
        if (!_audioBySentence.containsKey(_nextToPlay)) {
          // 下一句還沒好：是否全部結束？
          final allGenerated =
              _finished && _pendingGenerate.isEmpty && _inFlight == 0;
          if (allGenerated && _nextToPlay >= _totalSentences) break;
          return; // 等下一次 _pumpGenerate 完成後再進來
        }
        final bytes = _audioBySentence.remove(_nextToPlay);
        final text = _textBySentence[_nextToPlay] ?? '';
        _nextToPlay++;
        if (bytes == null) continue; // 該句失敗，跳過
        _fullAudio.add(bytes);
        _spokenText += text;
        if (!_firstAudioFired) {
          _firstAudioFired = true;
          onFirstAudio?.call();
        }
        speaking.value = true;
        amplitude.start();
        await _playBytes(bytes, text);
      }
    } finally {
      _playLoopRunning = false;
      final allGenerated =
          _finished && _pendingGenerate.isEmpty && _inFlight == 0;
      if (!_disposed &&
          (_cancelled || (allGenerated && _nextToPlay >= _totalSentences))) {
        amplitude.stop();
        speaking.value = false;
        if (!(_allDone?.isCompleted ?? true)) _allDone?.complete();
      }
    }
  }

  SoundHandle? _currentHandle;
  AudioSource? _currentSource;

  Future<void> _playBytes(Uint8List bytes, String text) async {
    AudioSource? source;
    Timer? monitor;
    Timer? captionStartTimer;
    var registered = false; // source 是否已掛到 _currentSource（cancel 可見）
    try {
      if (_cancelled) return;
      source = await SoLoud.instance.loadMem(
        'call_${DateTime.now().microsecondsSinceEpoch}.mp3',
        bytes,
        mode: LoadMode.memory,
      );
      // loadMem 期間被掛斷/打斷：別讓聲音在掛斷後才冒出來（finally 清理）
      if (_cancelled) return;
      _currentSource = source;
      registered = true;
      _currentHandle = SoLoud.instance.play(source);
      Duration? length;
      try {
        length = SoLoud.instance.getLength(source);
      } catch (_) {
        length = null;
      }
      final sentenceCallback = onSentencePlaying;
      if (sentenceCallback != null) {
        final handle = _currentHandle!;
        captionStartTimer = Timer(captionAudioLeadIn, () {
          if (_cancelled || !identical(_currentHandle, handle)) return;
          try {
            if (!SoLoud.instance.getIsValidVoiceHandle(handle)) return;
          } catch (_) {
            return;
          }
          sentenceCallback(text, length);
        });
      }
      _anyAudioOk = true;
      _consecutiveFailures = 0;
      amplitude.playing = true;

      final done = Completer<void>();
      monitor = Timer.periodic(const Duration(milliseconds: 50), (timer) {
        try {
          final handle = _currentHandle;
          if (handle == null ||
              !SoLoud.instance.getIsValidVoiceHandle(handle)) {
            timer.cancel();
            if (!done.isCompleted) done.complete();
          }
        } catch (_) {
          // The engine may be unavailable during a fast route change or app
          // teardown. Treat it as the end of this sentence; never let a timer
          // callback call the native bridge after the engine is gone.
          timer.cancel();
          if (!done.isCompleted) done.complete();
        }
      });

      await done.future.timeout(const Duration(seconds: 90), onTimeout: () {});
      monitor.cancel();
    } catch (e) {
      debugPrint('通話播放失敗: $e');
      _recordFailure();
    } finally {
      monitor?.cancel();
      captionStartTimer?.cancel();
      // 統一清理：正常播完、播放中拋異常、cancelled 三條路都走這裡，
      // source 不再洩漏。cancel() 若已接管 dispose（_currentSource 已易主/
      // 清空），這裡就不重複 dispose。
      amplitude.playing = false;
      final s = source;
      if (s != null && (!registered || identical(_currentSource, s))) {
        if (registered) {
          _currentSource = null;
          _currentHandle = null;
        }
        try {
          await SoLoud.instance.disposeSource(s);
        } catch (_) {}
      }
    }
  }

  /// LLM 流結束後調用；等全部句子播完
  Future<void> finish() async {
    if (_finished || _disposed) return;
    _finished = true;
    final rest = _buf.trim();
    _buf = '';
    if (rest.isNotEmpty) _dispatch(rest);
    if (_totalSentences == 0) {
      // 整段沒有可說內容
      if (!(_allDone?.isCompleted ?? true)) _allDone?.complete();
    } else {
      _pumpPlayback();
    }
    await _allDone?.future;
    // 有內容卻整輪一聲沒播出來 = 真信號差（單句失敗跳過不算）
    if (!_cancelled &&
        _configurationFailure == null &&
        _totalSentences > 0 &&
        !_anyAudioOk) {
      _notifyAudioFailure();
    }
    await _saveToLibrary();
  }

  /// 立即打斷（用戶插話 / 掛斷）
  Future<void> cancel() async {
    _cancelled = true;
    _pendingGenerate.clear();
    if (!_disposed) {
      amplitude.stop();
      speaking.value = false;
    } else {
      amplitude.playing = false;
    }
    // 先摘引用再 dispose：_playBytes 的 finally 以 _currentSource 判斷
    // 清理歸屬，摘掉後那邊就不會對同一個 source 重複 dispose。
    final handle = _currentHandle;
    final source = _currentSource;
    _currentHandle = null;
    _currentSource = null;
    try {
      if (handle != null && SoLoud.instance.getIsValidVoiceHandle(handle)) {
        await SoLoud.instance.stop(handle);
      }
      if (source != null) {
        await SoLoud.instance.disposeSource(source);
      }
    } catch (_) {}
    if (!(_allDone?.isCompleted ?? true)) _allDone?.complete();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Mark disposed before cancellation so late playback/fetch callbacks do
    // not write into disposed notifiers. The native source cleanup itself is
    // still awaited by the asynchronous cancellation path.
    await cancel().whenComplete(() {
      amplitude.dispose();
      speaking.dispose();
    });
  }

  Future<void> _saveToLibrary() async {
    final bytes = _fullAudio.toBytes();
    if (bytes.isEmpty || _spokenText.isEmpty) return;
    try {
      await TtsService.saveBytesToLibrary(
        bytes,
        _spokenText,
        conversationId: conversationId,
        conversationTitle: conversationTitle,
        characterId: characterId,
      );
    } catch (_) {}
  }
}

/// ═══ 鈴聲播放（來電用）═══
class RingtonePlayer {
  static const ringtones = <String, String>{
    'gentle': '輕柔',
    'classic': '經典',
    'vibrate': '僅震動',
  };

  AudioSource? _source;
  SoundHandle? _handle;

  // start() 的 await（init/load）期間被 stop() 追過時，靠世代號攔住
  // 後續的 play——否則鈴聲會在掛斷之後才響起來。
  int _generation = 0;

  Future<void> start(String key) async {
    if (key == 'vibrate') return;
    final gen = ++_generation;
    try {
      await CallAudio.ensureInit();
      final data = await rootBundle.load('assets/audio/ringtone_$key.mp3');
      if (gen != _generation) return; // 已被 stop()/新 start() 超越
      final source = await SoLoud.instance.loadMem(
        'ringtone_$key.mp3',
        data.buffer.asUint8List(),
        mode: LoadMode.memory,
      );
      if (gen != _generation) {
        // load 期間被 stop：source 還沒掛上字段，自己收掉
        try {
          await SoLoud.instance.disposeSource(source);
        } catch (_) {}
        return;
      }
      _source = source;
      _handle = SoLoud.instance.play(source, looping: true);
    } catch (e) {
      debugPrint('鈴聲播放失敗: $e');
    }
  }

  Future<void> stop() async {
    _generation++;
    final handle = _handle;
    final source = _source;
    _handle = null;
    _source = null;
    try {
      if (handle != null && SoLoud.instance.getIsValidVoiceHandle(handle)) {
        await SoLoud.instance.stop(handle);
      }
      if (source != null) await SoLoud.instance.disposeSource(source);
    } catch (_) {}
  }
}

/// 通話結束時傳回 chat_screen 的結果
class CallResult {
  /// 'ended' 正常通話後掛斷｜'declined' 拒接來電｜'missed' 響鈴未接｜'signal_lost' 信號不佳中斷
  final String event;
  final Duration duration;
  final bool anyExchange; // 通話中是否真的說過話
  const CallResult(this.event, this.duration, {this.anyExchange = false});
}

/// DB 輔助：通話開始前撈最近聊天做上下文
class CallContextLoader {
  static Future<List<Map<String, String>>> recentHistory(
    String conversationId, {
    int limit = 12,
  }) async {
    try {
      final tail = await DatabaseHelper.getMessages(
        conversationId,
        limit: limit,
      );
      await ImageDescriptionService.awaitPendingForConversation(tail);
      final refreshed = await DatabaseHelper.getMessages(
        conversationId,
        limit: limit,
      );
      return refreshed
          .where(
            (message) =>
                message.text.trim().isNotEmpty || message.imagePaths.isNotEmpty,
          )
          .map((m) => m.toPromptHistoryEntry())
          .toList();
    } catch (_) {
      return [];
    }
  }
}
