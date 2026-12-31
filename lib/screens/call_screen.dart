import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';
import '../services/locale_strings.dart';
import '../services/settings_manager.dart';
import '../services/tts_service.dart';
import '../services/api_adapter.dart';
import '../services/token_tracker.dart';
import '../services/call_audio_pipeline.dart';
import '../services/asr_vocabulary_service.dart';
import '../services/local_asr_service.dart';
import '../services/call_prompt_composer.dart';
import '../services/deferred_prompt.dart';
import '../services/bio_clock_service.dart';
import '../services/body_sense_service.dart';
import '../services/prompt_cache_channels.dart';
import '../models/chat_session_identity.dart';
import '../services/cache_stats_helper.dart';
import '../memory/retriever.dart';
import '../services/rp_memory_service.dart';
import '../models/context_mode.dart';
import '../memory/database.dart';
import '../memory/emotion_coordinates.dart';
import '../models/message.dart';
import '../models/background_preset.dart';
import '../services/background_preset_service.dart';
import '../services/background_foreground_service.dart';
import '../widgets/call_visual.dart';
import '../widgets/ambient_particles.dart';
import '../widgets/gradient_background.dart';
import '../services/user_persona_service.dart';
import '../services/speech_locale_resolver.dart';
import '../services/model_action_protocol.dart';
import '../services/model_stream_decoder.dart';
import '../services/mood_glow_service.dart';
import '../services/rp_identity_lock_prompt.dart';
import '../services/call_audio_route_service.dart';
import '../services/ios_callkit_service.dart';
import '../services/ios_eventkit_service.dart';
import '../services/api_error_localizer.dart';
import '../services/app_error_log_service.dart';
import '../models/chat_diagnostic_event.dart';
import '../services/memory_actions.dart';
import '../services/memory_guard_service.dart';
import '../services/window_memory_digest.dart';
import '../services/tool_feature_settings.dart';
import '../services/chat_search_follow_up.dart';
import '../services/conversation_time_context.dart';
import '../utils/thinking_blocks.dart';
import '../widgets/holt_switch.dart';
import '../widgets/glass_surface.dart';
import '../widgets/selection_handles.dart';

/// ═══════════════════════════════════════════════════════════
///  語音通話 v2
///
///  · 低延遲管線：LLM 流式 → 句子級 TTS 流水線（首句即播）
///  · 中央頭像 + 真實振幅聲波（SoLoud / STT soundLevel）
///  · 兩種麥克風模式：按住說話 / 自動聆聽（停頓自動發送 + 靜音）
///  · 來電模式：鈴聲 + 震動 + 接聽/掛斷動畫（接聽後掛斷鍵居中）
///  · 通話事件以 CallResult 回傳 chat_screen（隱藏注入告知模型）
/// ═══════════════════════════════════════════════════════════

enum _CallPhase { ringing, dialing, inCall }

enum _MicState { idle, listening, thinking, speaking }

/// The stable prompt sections prepared by the chat route.
///
/// Keeping this bundle separate lets the call page open immediately while the
/// existing chat prompt pipeline finishes in parallel. The first model turn
/// still waits for the exact same sections, so cache-prefix identity is not
/// changed by the faster navigation.
class CallPromptParts {
  final String staticPart;
  final String? profilePart;
  final String windowPart;

  const CallPromptParts({
    required this.staticPart,
    this.profilePart,
    required this.windowPart,
  });
}

class CallScreen extends StatefulWidget {
  final String characterName;
  final String conversationId;

  /// true = 模型發起的來電（先響鈴，接聽才進通話）
  final bool incoming;

  /// true = 已由 iOS 原生 CallKit 畫面接聽，直接進入通話中不再重複響鈴。
  final bool startConnected;

  final String openingLine;
  final String? cacheStaticSnapshot;

  /// 聊天路徑構建的同款靜態前綴（_buildCommonStaticParts 產物）。
  /// 傳入後通話與聊天共用同一個緩存 namespace——接通第一輪就吃
  /// 聊天已建好的緩存；沒傳則退回通話自拼的舊前綴。
  final String? staticPart;
  final String? profilePart;
  final String? windowPart;
  final Future<CallPromptParts?>? promptPartsFuture;
  final List<Map<String, String>> initialHistory;
  final Future<List<Map<String, String>>>? initialHistoryFuture;

  const CallScreen({
    super.key,
    required this.characterName,
    required this.conversationId,
    this.incoming = false,
    this.startConnected = false,
    this.openingLine = '',
    this.cacheStaticSnapshot,
    this.staticPart,
    this.profilePart,
    this.windowPart,
    this.promptPartsFuture,
    this.initialHistory = const <Map<String, String>>[],
    this.initialHistoryFuture,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen>
    with SingleTickerProviderStateMixin {
  final stt.SpeechToText _speech = stt.SpeechToText();

  late _CallPhase _phase;
  _MicState _micState = _MicState.idle;
  String _statusText = '';
  String _currentTranscript = '';

  /// 剛送出的那句：思考中繼續顯示，讓你知道自己說了什麼。
  String _submittedTranscript = '';
  String _liveCharacterCaption = '';

  /// 本輪是否已改由「正在播放的句子」驅動字幕。開播前（或 TTS 失敗時）
  /// 仍沿用生成進度的最新一句；一旦有聲音，就只跟著聲音走。
  bool _captionFollowsAudio = false;

  /// 本輪預期會出聲、但聲音還沒開始：字幕保持空白，不先把文字跑一遍。
  /// TTS 設定錯誤或整輪沒出聲時才退回顯示文字。
  bool _captionWaitForAudio = false;

  // ── 自動聆聽：別在使用者剛開口時把 session 切掉 ──
  /// 最近一次麥克風音量像人聲的時間。辨識結果有延遲（尤其 Apple Speech），
  /// 只看「有沒有文字」會在使用者剛開口時誤判沒人說話而輪換 session，
  /// 開頭那半句就掉了。
  DateTime? _lastVoiceLikeSoundAt;
  DateTime? _autoListenStartedAt;

  static const double _voiceLikeLevel = 0.45;
  // 自動聆聽一次開久一點：Apple 單次辨識上限約 1 分鐘，留 10 秒餘量。
  // 舊值（6 秒輪換＋2.2 秒 pauseFor）讓安靜時每兩三秒就斷一次重開，
  // 重開的空檔說的話會漏。說完一句仍由 _autoSpeechSilenceTimer 1.35 秒送出。
  static const Duration _autoNoSpeechRotate = Duration(seconds: 50);
  static const Duration _autoListenFor = Duration(seconds: 58);
  static const Duration _autoPauseFor = Duration(seconds: 50);

  /// 自動模式：最後一個字之後安靜這麼久才送出（作者定 2 秒）。
  /// 中途辨識器自己斷句（final／done）只接續，不送出。
  static const Duration _autoSendAfterSilence = Duration(seconds: 2);

  /// 安靜輪換時不閃「準備聆聽…」／待機提示，畫面保持「聆聽中」。
  bool _quietRelisten = false;
  static const Duration _autoRotateVoiceGrace = Duration(milliseconds: 1500);
  static const Duration _autoRotateRecheck = Duration(seconds: 1);
  static const Duration _autoRotateMaxDeferral = Duration(seconds: 30);
  Timer? _captionLineTimer;

  String _characterId = 'default';
  String _promptCharacterName = '';

  /// 通話「常用詞彙」（每個角色一份）；角色名字另外自動算進去。
  List<String> _asrVocab = const [];

  /// 粵語模式不校正：比對用的是普通話拼音，粵語讀音對不上，會越改越錯。
  bool get _asrVocabSupported => _sttLocale != 'zh_HK';
  Iterable<String> get _asrTerms => _asrVocabSupported
      ? [_promptCharacterName, ..._asrVocab]
      : const <String>[];
  String _userPersonaName = '';
  String? _avatarPath;
  BackgroundPreset? _callBackgroundPreset;
  String _callBackgroundScope = 'none';
  BackgroundForegroundPalette? _callForeground;
  String _sttLocale = 'zh_TW';

  /// 目前 TTS 來源唸不唸得出粵語（決定語言選單有沒有粵語）。
  bool _cantoneseAvailable = false;
  String _micMode = 'hold'; // 'hold' | 'auto'
  bool _naturalCall = true;
  bool _muted = false;
  bool _speechAvailable = false;
  bool _localAsrAvailable = false;
  List<String> _speechLocaleIds = const [];
  StreamSubscription<String>? _localAsrSubscription;
  bool _popped = false;
  bool _endingForPoorSignal = false;
  String? _ttsConfigurationError;

  /// 本通電話最近寫入 messages 的使用者訊息 id；報錯卡掛在它下面。
  int? _lastCallUserMessageId;
  ApiAdapter? _activeAdapter;

  final List<Map<String, String>> _callHistory = [];
  final List<_CallMessage> _chatLog = [];
  static const int _maxCallHistoryEntries = 500;
  bool _captionsEnabled = true;
  final TokenTracker _tokenTracker = TokenTracker();

  // 通話中快取、記憶與跨窗口查詢即時狀態
  bool? _lastTurnCacheHit;
  int _lastTurnCacheReadTokens = 0;
  List<String> _liveMemoryNoticeEntries = const <String>[];
  Timer? _liveMemoryNoticeTimer;
  String? _liveSearchNoticeQuery;
  List<String> _liveSearchNoticeEntries = const <String>[];
  Timer? _liveSearchNoticeTimer;

  // 本輪已實際播出口的句子與待定稿回覆（播完或被打斷時才定稿，避免未聽到的句子污染歷史與記憶）
  final List<String> _activeTurnSpokenSentences = <String>[];
  _PendingAssistantTurn? _pendingAssistantTurn;

  /// 這一輪目前收到的可見文字；定稿後清空，中途掛斷時靠它補記。
  String _streamedTurnText = '';

  // 通話計時
  Timer? _durationTimer;
  Duration _elapsed = Duration.zero;
  bool _anyExchange = false;

  // 聲波振幅（speaking 時來自 SoLoud，listening 時來自 STT soundLevel）
  final ValueNotifier<double> _level = ValueNotifier(0.0);
  final ValueNotifier<double> _userMicLevel = ValueNotifier(0.0);
  final TextEditingController _typedInputController = TextEditingController();
  final FocusNode _typedInputFocusNode = FocusNode();
  bool _textInputMode = false;

  // TTS 流水線（每輪一條）
  SentenceTtsPipeline? _pipeline;
  int _turnSerial = 0;
  late final Future<void> _bootstrapFuture;
  late final Future<void> _promptPartsReady;
  late final Future<void> _initialHistoryReady;
  String? _resolvedStaticPart;
  String? _resolvedProfilePart;
  String _resolvedWindowPart = '';
  bool _bootstrapReady = false;
  bool _bootstrapFailed = false;
  bool _sendingUserTurn = false;
  String? _pendingUserText;

  // 來電
  final RingtonePlayer _ringtone = RingtonePlayer();
  Timer? _ringVibrateTimer;
  Timer? _ringEchoTimer;
  Timer? _ringTimeoutTimer;
  Timer? _autoListenRestartTimer;
  Timer? _poorSignalFinishTimer;
  late final AnimationController _acceptPulse;
  bool _accepted = false; // 接聽動畫觸發
  ChatSessionIdentity? _sessionIdentity;

  // ── STT 停頓推斷標點 ──
  // 系統 STT（SpeechRecognizer）不回傳標點，插件也沒暴露格式化開關。
  // 靠 partial result 之間的時間間隙推斷：停頓 ≥900ms 補「，」，
  // 結束時按句尾字補「？」或「。」。
  String _puncFixedRaw = ''; // 已定段的引擎原文
  String _puncFixedOut = ''; // 已定段的帶標點文本
  String _lastPartialRaw = '';
  DateTime _lastPartialAt = DateTime.now();
  static const _kCommaGapMs = 900;
  static const _endPunc = '。！？!?…～，,、；;：:';

  // 長按放開後 STT 回調失蹤的保底（Android 常只發 notListening 不發 done）
  Timer? _sttStopFallback;
  // Apple Speech 在 stop() 後可能先發 done/notListening，最後一筆
  // onResult 才稍後抵達。保留一個很短的收尾窗口，避免把有效錄音判成空白。
  Timer? _appleSpeechFinalGrace;
  // 按住模式的實際指針狀態。Android SpeechRecognizer 仍可能因停頓
  // 結束一個 session；只要手指還按著，就自動接續而不提交。
  bool _micPressed = false;
  bool _captureFinalized = false;
  String _heldTranscript = '';
  String _activeTranscript = '';
  Timer? _holdRestartTimer;
  Timer? _autoNoSpeechTimer;
  Timer? _autoSpeechSilenceTimer;

  @override
  void initState() {
    super.initState();
    _resolvedStaticPart = widget.staticPart;
    _resolvedProfilePart = widget.profilePart;
    _resolvedWindowPart = widget.windowPart ?? '';
    _promptPartsReady = _resolvePromptParts();
    _initialHistoryReady = _resolveInitialHistory();
    final showInAppRinging = widget.incoming && !widget.startConnected;
    _phase = showInAppRinging
        ? _CallPhase.ringing
        : (widget.startConnected ? _CallPhase.inCall : _CallPhase.dialing);
    _statusText = showInAppRinging
        ? L.get('call_incoming')
        : widget.startConnected
        ? L.pick(en: 'Connecting…', zhTW: '接通中…', zhCN: '接通中…')
        : (L.pick(en: 'Dialing…', zhTW: '正在撥號', zhCN: '正在拨号'));
    _acceptPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      lowerBound: 0.94,
      upperBound: 1.06,
    );
    if (showInAppRinging) {
      _acceptPulse.repeat(reverse: true);
    } else {
      _acceptPulse.value = 1;
    }
    if (widget.startConnected) {
      IosCallKitService.setOnRemoteEnd(() {
        // 系統那邊已經掛斷了，不用再問一次。
        if (mounted && !_popped) _endCall();
      });
    }
    _bootstrapFuture = _bootstrap();
    if (widget.startConnected) {
      unawaited(_acceptCall());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _acceptPulse.stop();
      _acceptPulse.value = 1;
    } else if (widget.incoming &&
        !widget.startConnected &&
        !_acceptPulse.isAnimating) {
      _acceptPulse.repeat(reverse: true);
    }
  }

  Future<void> _resolvePromptParts() async {
    final future = widget.promptPartsFuture;
    if (future == null) return;
    try {
      final parts = await future;
      if (parts == null) return;
      _resolvedStaticPart = parts.staticPart;
      _resolvedProfilePart = parts.profilePart;
      _resolvedWindowPart = parts.windowPart;
    } catch (error) {
      // Preserve the existing independent-call fallback if prompt preparation
      // fails. Navigation and ringing must not fail with it.
      debugPrint('通話靜態前綴延遲準備失敗，退回舊前綴: $error');
    }
  }

  Future<void> _resolveInitialHistory() async {
    final provided = widget.initialHistoryFuture == null
        ? widget.initialHistory
        : await widget.initialHistoryFuture!;
    final recent = provided.isNotEmpty
        ? provided
              .map((message) => Map<String, String>.from(message))
              .toList(growable: false)
        : await CallContextLoader.recentHistory(
            widget.conversationId,
            limit: _maxCallHistoryEntries,
          );
    if (!mounted || _popped) return;
    _callHistory.addAll(recent);
    _trimCallHistory();
  }

  Future<void> _bootstrap() async {
    try {
      final conv = await DatabaseHelper.getConversation(widget.conversationId);
      final sessionIdentity = ChatSessionIdentity.fromConversation(
        expectedConversationId: widget.conversationId,
        conversation: conv,
      );
      final cid = sessionIdentity.characterId;
      final char = await DatabaseHelper.getCharacter(cid);
      final persona = await UserPersonaService.personaForConversation(conv!);
      final storedCharacterName = char?['name']?.toString().trim() ?? '';
      final promptCharacterName = storedCharacterName.isNotEmpty
          ? storedCharacterName
          : widget.characterName.trim();
      final userPersonaName = persona.displayName.trim().isNotEmpty
          ? persona.displayName.trim()
          : L.pick(en: 'the user role', zhTW: '當前 user 角色', zhCN: '当前 user 角色');
      // 只讀取當前角色自己綁定的背景槽位，不再回退全域 activeSlot，
      // 避免未綁定背景的角色誤套用到其他角色／主題工坊最後編輯的背景（與主頁、聊天頁一致）。
      final boundPreset = await BackgroundPresetService.boundPresetForCharacter(
        cid,
      );
      final String callBackgroundScope;
      if (boundPreset != null) {
        if (boundPreset.callBackgroundScope == 'home' &&
            boundPreset.hasHomeImage) {
          callBackgroundScope = 'home';
        } else if (boundPreset.callBackgroundScope == 'chat' &&
            boundPreset.hasChatImage) {
          callBackgroundScope = 'chat';
        } else if (boundPreset.hasChatImage) {
          callBackgroundScope = 'chat';
        } else if (boundPreset.hasHomeImage) {
          callBackgroundScope = 'home';
        } else {
          callBackgroundScope = 'none';
        }
      } else {
        callBackgroundScope = 'none';
      }
      final callBackgroundPath = boundPreset == null
          ? ''
          : callBackgroundScope == 'home'
          ? boundPreset.homePath
          : callBackgroundScope == 'chat'
          ? boundPreset.chatPath
          : '';
      final callForeground = callBackgroundPath.isEmpty
          ? null
          : await BackgroundForegroundService.resolve(callBackgroundPath);
      final cantoneseAvailable = TtsSettings.supportsCantonese(
        provider: await TtsSettings.getTtsProvider(),
        elevenlabsModel: await TtsSettings.getTtsElevenlabsModel(),
      );
      final locale = TtsSettings.effectiveSttLocale(
        await TtsSettings.getSttLocale(),
        cantonese: cantoneseAvailable,
      );
      final micMode = await TtsSettings.getCallMicMode();
      final naturalCall = await TtsSettings.getCallNaturalMode();
      final asrVocab = await AsrVocabularyService.load(cid);
      if (!mounted || _popped) return;
      _sessionIdentity = sessionIdentity;
      CacheSession.bind(sessionIdentity);
      unawaited(
        MoodGlowService.bindConversation(
          widget.conversationId,
          mode: sessionIdentity.contextMode,
          characterId: cid,
        ),
      );
      setState(() {
        _characterId = cid;
        _promptCharacterName = promptCharacterName;
        _userPersonaName = userPersonaName;
        _avatarPath = char?['avatar_path'] as String?;
        _callBackgroundPreset = boundPreset;
        _callBackgroundScope = callBackgroundScope;
        _callForeground = callForeground;
        _sttLocale = locale;
        _cantoneseAvailable = cantoneseAvailable;
        _micMode = micMode;
        _naturalCall = naturalCall;
        _asrVocab = asrVocab;
      });
      unawaited(_revealWithBackground(boundPreset, callBackgroundScope));

      // 優先沿用文字窗口的有效錨點歷史，讓 text/call 兩條 cache 都建立在
      // 同一條 append-only messages 上。這份快照也在 route 出現後準備，
      // 獨立開啟 CallScreen 才走 DB 保底。
      await _initialHistoryReady;
      if (!mounted || _popped) return;

      await _initSpeech();
      if (!mounted || _popped) return;
      _bootstrapReady = true;

      if (widget.incoming && !widget.startConnected) {
        await _startRinging();
      } else if (!widget.startConnected) {
        await _startDialing();
      }
    } catch (error) {
      _bootstrapFailed = true;
      unawaited(_persistCallFailure(error, trigger: 'call_bootstrap'));
      if (!mounted || _popped) return;
      setState(() {
        _statusText = L.get('call_error');
        _chatLog.add(
          _CallMessage(
            text: '⚠ ${error.toString()}',
            isUser: false,
            isError: true,
          ),
        );
      });
    }
  }

  /// 背景圖解碼好才讓頁面長出來，跟開聊天一樣背景和頭像一起到。
  Future<void> _revealWithBackground(
    BackgroundPreset? preset,
    String scope,
  ) async {
    final home = scope == 'home';
    final path = switch (scope) {
      'home' => preset?.homePath ?? '',
      'chat' => preset?.chatPath ?? '',
      _ => '',
    };
    if (preset != null && path.isNotEmpty) {
      await precacheImage(
        backgroundImageProvider(
          File(path),
          height: MediaQuery.sizeOf(context).height,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          scale: home ? preset.homeScale : preset.chatScale,
        ),
        context,
        // 圖壞了背景自己會退回主題底色。
        onError: (_, _) {},
      );
    }
    if (mounted) await revealPreparedPage(context);
  }

  /// 通話報錯寫進同一個文字聊天窗口（chat_diagnostics），掛斷後在聊天裡
  /// 能看到完整錯誤內容；同時記入本地報錯日誌。錯誤卡掛在本通電話最後一則
  /// 使用者訊息下；還沒說話就失敗時，掛在窗口最新一則訊息下。
  Future<void> _persistCallFailure(
    Object error, {
    required String trigger,
  }) async {
    try {
      final diagnosis = ApiErrorLocalizer.diagnose(error);
      final provider = await ApiSettings.getApiProviderName();
      final model = await ApiSettings.getModel();
      await AppErrorLogService.recordDiagnosis(
        diagnosis: diagnosis,
        trigger: trigger,
        source: 'call',
        provider: provider,
        model: model,
      );
      var anchorId = _lastCallUserMessageId;
      if (anchorId == null) {
        final db = await DatabaseHelper.database;
        final rows = await db.query(
          'messages',
          columns: const <String>['id'],
          where: 'conversation_id = ?',
          whereArgs: <Object?>[widget.conversationId],
          orderBy: 'id DESC',
          limit: 1,
        );
        anchorId = rows.isEmpty ? null : rows.first['id'] as int?;
      }
      if (anchorId == null) return;
      await DatabaseHelper.upsertChatDiagnostic(
        ChatDiagnosticEvent(
          conversationId: widget.conversationId,
          sourceMessageId: anchorId,
          anchorMessageId: anchorId,
          category: diagnosis.category,
          statusCode: diagnosis.statusCode,
          provider: diagnosis.provider ?? provider,
          model: model,
          rawLog:
              '[${L.pick(en: 'Voice call', zhTW: '語音通話', zhCN: '语音通话')}] '
              '${diagnosis.rawLog.isEmpty ? '$error' : diagnosis.rawLog}',
          createdAt: DateTime.now(),
        ),
      );
    } catch (persistError) {
      debugPrint('通話報錯寫入聊天失敗: $persistError');
    }
  }

  void _appendCallHistory(String role, String content) {
    _callHistory.add({'role': role, 'content': content});
    _trimCallHistory();
  }

  void _trimCallHistory() {
    final overflow = _callHistory.length - _maxCallHistoryEntries;
    if (overflow > 0) _callHistory.removeRange(0, overflow);
  }

  String _idleHint() {
    if (_ttsConfigurationError != null) {
      return L.pick(
        en: 'Voice output is not configured',
        zhTW: '尚未設定語音輸出',
        zhCN: '尚未设置语音输出',
      );
    }
    return _micMode == 'auto' ? L.get('call_auto_hint') : L.get('call_hold');
  }

  String get _recognizerLocale {
    final appleSpeech =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
    return SpeechLocaleResolver.resolve(
      configuredLocale: _sttLocale,
      availableLocaleIds: _speechLocaleIds,
      preferAppleStyle: appleSpeech,
    );
  }

  // ═══════════════ 來電與撥號 ═══════════════

  Future<void> _startDialing() async {
    if (!mounted || _popped || !_bootstrapReady) return;
    // 回鈴音：對方還沒接起時的「嘟——」等待音（接通/拒接/掛斷即停）
    _ringtone.start('ringback');
    _ringVibrateTimer = Timer.periodic(const Duration(milliseconds: 2000), (_) {
      if (!_popped) HapticFeedback.lightImpact();
    });
    // 隱藏對話回合：決定接聽或掛斷
    await _generateTurn(
      hiddenUserEvent: CallPromptComposer.dialToCharacterAction,
    );
  }

  void _declineUserCall() {
    _ringVibrateTimer?.cancel();
    HapticFeedback.heavyImpact();
    _finish(const CallResult('declined', Duration.zero));
  }

  Future<void> _startRinging() async {
    final tone = await TtsSettings.getCallRingtone();
    if (!mounted || _popped || !_bootstrapReady) return;
    _ringtone.start(tone);
    // 節奏震動：噠噠 ── 噠噠 ──
    _ringVibrateTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (_popped) return;
      HapticFeedback.heavyImpact();
      _ringEchoTimer?.cancel();
      _ringEchoTimer = Timer(const Duration(milliseconds: 180), () {
        if (!_popped) HapticFeedback.heavyImpact();
      });
    });
    HapticFeedback.heavyImpact();
    // 45 秒未接 → 未接來電
    _ringTimeoutTimer = Timer(const Duration(seconds: 45), () {
      _finish(const CallResult('missed', Duration.zero));
    });
  }

  void _stopRinging() {
    _ringtone.stop();
    _ringVibrateTimer?.cancel();
    _ringEchoTimer?.cancel();
    _ringTimeoutTimer?.cancel();
    _acceptPulse.stop();
  }

  Future<void> _acceptCall() async {
    if (_accepted) return;
    await _bootstrapFuture;
    if (!mounted || _popped || !_bootstrapReady || _bootstrapFailed) return;
    _stopRinging();
    HapticFeedback.mediumImpact();
    setState(() => _accepted = true);
    // App 內接聽等掛斷鍵滑到中央再切畫面；CallKit 已接聽則立刻進入通話。
    if (!widget.startConnected) {
      await Future.delayed(const Duration(milliseconds: 420));
    }
    if (!mounted) return;
    setState(() {
      _phase = _CallPhase.inCall;
      _statusText = _idleHint();
    });
    _startCallTimer();

    // 開場白：標籤裡帶了就直接說，沒帶就讓她自己開口
    final opening = widget.openingLine.trim();
    if (opening.isNotEmpty) {
      await _recordHiddenUserEvent(
        CallPromptComposer.acceptCharacterCallAction,
      );
      if (!mounted || _popped) return;
      await _speakDirect(opening);
      if (_micMode == 'auto' && mounted) _startAutoListen();
    } else {
      await _generateTurn(
        userText: null,
        hiddenUserEvent: CallPromptComposer.acceptCharacterCallAction,
      );
    }
  }

  void _declineCall() {
    _stopRinging();
    HapticFeedback.mediumImpact();
    _finish(const CallResult('declined', Duration.zero));
  }

  // ═══════════════ 通話計時 ═══════════════

  void _startCallTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsed += const Duration(seconds: 1));
      }
    });
  }

  String get _durationText {
    final m = _elapsed.inMinutes.toString().padLeft(2, '0');
    final s = (_elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ═══════════════ STT ═══════════════

  Future<void> _initSpeech() async {
    // speech_to_text 7.4.0 only requests Android 12+ BLUETOOTH_CONNECT when
    // RECORD_AUDIO is also missing. Existing users usually granted the mic
    // earlier, so ask for the Bluetooth permission explicitly before STT init.
    await CallAudioRouteService.ensureBluetoothPermission();

    // iOS 使用 Apple Speech。App 內的 Sherpa-ONNX 僅供 Android 的
    // 按住說話模式使用，避免 iOS 誤走本地模型而無法辨識。
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (!LocalAsrService.instance.isInitialized) {
          if (mounted && !_popped) {
            setState(
              () => _statusText = L.pick(
                en: 'Preparing local voice model…',
                zhTW: '正在準備本機中文語音模型…',
                zhCN: '正在准备本机中文语音模型…',
              ),
            );
          }
          _localAsrAvailable = await LocalAsrService.instance.initialize(
            onProgress: (percent) {
              if (!mounted || _popped) return;
              setState(
                () => _statusText = L.pick(
                  en: 'Preparing local voice model $percent%…',
                  zhTW: '正在準備本機中文語音模型 $percent%…',
                  zhCN: '正在准备本机中文语音模型 $percent%…',
                ),
              );
            },
          );
        } else {
          _localAsrAvailable = true;
        }
      } catch (error) {
        _localAsrAvailable = false;
        debugPrint('Local ASR init failed: $error');
      }
    } else {
      _localAsrAvailable = false;
    }

    // iOS 的按住說話與自動聆聽都使用 Apple Speech；Android 自動聆聽
    // 仍使用系統引擎，按住說話則優先使用上面的本地引擎。
    try {
      _speechAvailable = await _speech.initialize(
        onError: (error) {
          debugPrint('STT 錯誤: ${error.errorMsg}');
          if (!mounted || _popped) return;
          _appleSpeechFinalGrace?.cancel();
          _appleSpeechFinalGrace = null;
          if (_micMode == 'hold' && _micPressed && !error.permanent) {
            _commitActiveTranscript();
            setState(() => _statusText = L.get('call_listening'));
            _scheduleHoldRestart();
            return;
          }
          if (error.permanent) {
            _micPressed = false;
            _holdRestartTimer?.cancel();
          }
          if (_micState == _MicState.listening) {
            if (_hasCapturedTranscript) {
              _submitCapturedTranscript();
            } else {
              setState(() {
                _micState = _MicState.idle;
                _statusText = L.get('call_stt_error');
              });
              _maybeRestartAutoListen();
            }
          }
        },
        onStatus: (status) {
          // 辨識器真的開始收音才顯示「聆聽中」（之前是「準備聆聽…」）。
          if (status == 'listening' && mounted && !_popped) {
            if (_micState == _MicState.listening && _micMode == 'auto') {
              setState(() => _statusText = L.get('call_listening'));
            }
          }
          // Android 上引擎結束常只發 'notListening' 不發 'done'——
          // 只等 done 會讓按鍵永遠卡在 listening
          if ((status == 'done' || status == 'notListening') &&
              mounted &&
              !_popped) {
            _handleSttTerminalStatus();
          }
        },
      );
      if (_speechAvailable) {
        try {
          _speechLocaleIds = (await _speech.locales())
              .map((locale) => locale.localeId)
              .toList(growable: false);
          debugPrint('STT locale resolved: $_recognizerLocale');
        } catch (error) {
          _speechLocaleIds = const [];
          debugPrint('STT locale lookup failed: $error');
        }
      }
      if (!_speechAvailable && mounted) {
        if (!_localAsrAvailable) {
          setState(() => _statusText = L.get('call_stt_unavailable'));
        }
      }
    } catch (_) {
      if (mounted && !_localAsrAvailable) {
        setState(() => _statusText = L.get('call_stt_init_fail'));
      }
    }
  }

  void _resetPunctuation() {
    _puncFixedRaw = '';
    _puncFixedOut = '';
    _lastPartialRaw = '';
    _lastPartialAt = DateTime.now();
  }

  /// partial 間隙 ≥900ms → 在停頓處補「，」。
  /// 引擎若整體重寫前文（不再是前綴）就放棄該段標點，用引擎全文。
  String _withPausePunc(String raw) {
    final now = DateTime.now();
    if (raw != _lastPartialRaw) {
      final gapMs = now.difference(_lastPartialAt).inMilliseconds;
      if (gapMs >= _kCommaGapMs &&
          _lastPartialRaw.isNotEmpty &&
          raw.startsWith(_lastPartialRaw) &&
          raw.length > _lastPartialRaw.length &&
          _lastPartialRaw.length > _puncFixedRaw.length) {
        var seg = _lastPartialRaw.startsWith(_puncFixedRaw)
            ? _puncFixedOut + _lastPartialRaw.substring(_puncFixedRaw.length)
            : _lastPartialRaw;
        if (seg.isNotEmpty && !_endPunc.contains(seg[seg.length - 1])) {
          seg += '，';
        }
        _puncFixedRaw = _lastPartialRaw;
        _puncFixedOut = seg;
      }
      _lastPartialRaw = raw;
      _lastPartialAt = now;
    }
    return (_puncFixedRaw.isNotEmpty && raw.startsWith(_puncFixedRaw))
        ? _puncFixedOut + raw.substring(_puncFixedRaw.length)
        : raw;
  }

  /// 句尾標點：疑問語氣字 →「？」，其餘 →「。」
  String _finalizePunc(String text) {
    final t = text.trim();
    if (t.isEmpty) return t;
    if (_endPunc.contains(t[t.length - 1])) return t;
    const questionTail = ['嗎', '呢', '吧', '么'];
    return questionTail.contains(t[t.length - 1]) ? '$t？' : '$t。';
  }

  bool get _hasCapturedTranscript =>
      _heldTranscript.trim().isNotEmpty || _activeTranscript.trim().isNotEmpty;

  String _joinTranscript(String left, String right) {
    final a = left.trim();
    final b = right.trim();
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final needsSpace =
        RegExp(r'[A-Za-z0-9]$').hasMatch(a) &&
        RegExp(r'^[A-Za-z0-9]').hasMatch(b);
    return needsSpace ? '$a $b' : '$a$b';
  }

  void _commitActiveTranscript() {
    if (_activeTranscript.trim().isEmpty) return;
    _heldTranscript = _joinTranscript(_heldTranscript, _activeTranscript);
    _activeTranscript = '';
    _currentTranscript = _heldTranscript;
  }

  void _clearCapturedTranscript() {
    _heldTranscript = '';
    _activeTranscript = '';
    _currentTranscript = '';
  }

  void _submitCapturedTranscript() {
    if (_captureFinalized) return;
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    _appleSpeechFinalGrace?.cancel();
    _appleSpeechFinalGrace = null;
    final text = _finalizePunc(
      _joinTranscript(_heldTranscript, _activeTranscript),
    );
    _clearCapturedTranscript();
    _userMicLevel.value = 0;
    if (text.isEmpty) return;
    _submittedTranscript = text;
    _captureFinalized = true;
    setState(() {
      _micState = _MicState.thinking;
      _statusText = L.get('call_thinking');
    });
    _sendToAI(text);
  }

  void _scheduleHoldRestart() {
    _holdRestartTimer?.cancel();
    if (!mounted || _popped || !_micPressed || _micMode != 'hold') return;
    _holdRestartTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted || _popped || !_micPressed || _micMode != 'hold') return;
      if (_micState != _MicState.listening) return;
      if (_speech.isListening) {
        _scheduleHoldRestart();
        return;
      }
      unawaited(_listen(auto: false));
    });
  }

  Future<void> _startLocalListen() async {
    await _localAsrSubscription?.cancel();
    try {
      await CallAudioRouteService.activateBluetoothMicrophone();
      final stream = await LocalAsrService.instance.startRecognition();
      if (!mounted || _popped || !_micPressed) {
        await LocalAsrService.instance.cancelRecognition();
        await CallAudioRouteService.releaseBluetoothMicrophone();
        return;
      }
      _localAsrSubscription = stream.listen(
        (text) {
          if (!mounted || _popped || _captureFinalized) return;
          final display = AsrVocabularyService.correct(
            _withPausePunc(text),
            _asrTerms,
          );
          _activeTranscript = display;
          setState(() {
            _currentTranscript = _joinTranscript(_heldTranscript, display);
          });
          _userMicLevel.value = display.trim().isEmpty ? 0.12 : 0.26;
        },
        onError: (error) {
          debugPrint('Local ASR error: $error');
          if (!mounted || _popped || !_micPressed) return;
          setState(() => _statusText = L.get('call_stt_error'));
        },
        onDone: () {
          _userMicLevel.value = 0;
          _localAsrSubscription = null;
          unawaited(CallAudioRouteService.releaseBluetoothMicrophone());
          _onSttDone();
        },
        cancelOnError: true,
      );
    } catch (error) {
      await CallAudioRouteService.releaseBluetoothMicrophone();
      debugPrint('Local ASR start failed: $error');
      if (!mounted || _popped) return;
      setState(() {
        _micState = _MicState.idle;
        _statusText = L.get('call_stt_error');
      });
    }
  }

  Future<void> _listen({required bool auto}) async {
    if (!mounted || _popped || !_bootstrapReady) return;
    _resetPunctuation();
    if (_localAsrAvailable && _micMode == 'hold' && !auto) {
      await _startLocalListen();
      return;
    }
    if (!_speechAvailable) return;
    // iOS：每次開始聽之前重新確認 playAndRecord + 藍牙（Android 為 no-op）。
    // speech_to_text 停止時會還原它開始前記下的 category，所以這裡設好，
    // 收音結束後播放也會留在藍牙通話通道。
    await CallAudioRouteService.configureCallAudioSession();
    try {
      await _speech.listen(
        onResult: (result) {
          if (!mounted || _popped || _captureFinalized) return;
          final display = AsrVocabularyService.correct(
            _withPausePunc(result.recognizedWords),
            _asrTerms,
          );
          _activeTranscript = display;
          setState(() {
            _currentTranscript = _joinTranscript(_heldTranscript, display);
          });
          if (auto && result.recognizedWords.trim().isNotEmpty) {
            // Ambient sound levels never count as speech. Only an actual ASR
            // transcript opens the send gate, then 5 s of silence after the
            // last recognised word submits the whole turn.
            _autoNoSpeechTimer?.cancel();
            _autoSpeechSilenceTimer?.cancel();
            _autoSpeechSilenceTimer = Timer(_autoSendAfterSilence, () {
              if (!mounted ||
                  _popped ||
                  _micMode != 'auto' ||
                  !_hasCapturedTranscript) {
                return;
              }
              unawaited(_speech.stop());
              _submitCapturedTranscript();
            });
          }
          if (result.finalResult) {
            if (_micMode == 'hold' && _micPressed) {
              // Android / iOS 都可能把停頓當成 final；手指仍按著時只接續，
              // 不把這一小段當成完整使用者回合送出。
              _commitActiveTranscript();
              _speech.stop();
              _scheduleHoldRestart();
            } else if (_hasCapturedTranscript) {
              _speech.stop();
              if (auto && _micMode == 'auto') {
                _continueAutoListen();
              } else {
                _submitCapturedTranscript();
              }
            }
          }
        },
        onSoundLevelChange: (db) {
          final normalized = ((db + 50) / 50).clamp(0.0, 1.0);
          _userMicLevel.value = _userMicLevel.value * 0.72 + normalized * 0.28;
          if (normalized >= _voiceLikeLevel) {
            _lastVoiceLikeSoundAt = DateTime.now();
          }
        },
        listenOptions: stt.SpeechListenOptions(
          localeId: _recognizerLocale,
          listenMode: stt.ListenMode.dictation,
          // 按住模式由鬆開事件控制；系統仍可能因 endpoint 結束單次
          // session，_onSttDone 會在手指未鬆開時接續。
          listenFor: auto ? _autoListenFor : null,
          pauseFor: auto ? _autoPauseFor : null,
          partialResults: true,
          cancelOnError: true,
        ),
      );
    } catch (error) {
      debugPrint('STT listen failed: $error');
      if (!mounted || _popped) return;
      _micPressed = false;
      _holdRestartTimer?.cancel();
      setState(() {
        _micState = _MicState.idle;
        _statusText = L.get('call_stt_error');
      });
    }
  }

  void _onSttDone() {
    if (!mounted || _popped) return;
    _appleSpeechFinalGrace?.cancel();
    _appleSpeechFinalGrace = null;
    _sttStopFallback?.cancel();
    _sttStopFallback = null;
    if (_micMode == 'hold' && _micPressed) {
      _commitActiveTranscript();
      _scheduleHoldRestart();
      return;
    }
    if (_hasCapturedTranscript) {
      if (_micMode == 'auto' &&
          !_captureFinalized &&
          _micState == _MicState.listening) {
        _continueAutoListen();
        return;
      }
      _submitCapturedTranscript();
    } else if (_micState == _MicState.listening) {
      final quiet = _micMode == 'auto' && !_muted;
      _quietRelisten = quiet;
      setState(() {
        _micState = _MicState.idle;
        if (!quiet) {
          _statusText = _micMode == 'auto'
              ? _idleHint()
              : L.get('call_no_hear');
        }
        _level.value = 0;
        _userMicLevel.value = 0;
      });
      _maybeRestartAutoListen();
    }
  }

  bool get _usesAppleSpeech =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  void _handleSttTerminalStatus() {
    if (_usesAppleSpeech &&
        _micMode == 'hold' &&
        !_micPressed &&
        _micState == _MicState.listening) {
      _appleSpeechFinalGrace?.cancel();
      _appleSpeechFinalGrace = Timer(
        const Duration(milliseconds: 450),
        _onSttDone,
      );
      return;
    }
    _onSttDone();
  }

  // ── 按住說話 ──
  Future<void> _onMicDown() async {
    await _bootstrapFuture;
    if (!mounted || _popped || !_bootstrapReady) return;
    if ((!_speechAvailable && !_localAsrAvailable) ||
        _micState == _MicState.thinking) {
      return;
    }
    if (_micState == _MicState.listening) return; // 重複按下
    if (_micState == _MicState.speaking) _interrupt();
    _micPressed = false;
    _holdRestartTimer?.cancel();
    _sttStopFallback?.cancel();
    _appleSpeechFinalGrace?.cancel();
    // 上一段還沒完全停：先停乾淨再開，否則 listen() 會 error_busy
    if (_speech.isListening || LocalAsrService.instance.isListening) {
      await _speech.stop();
      if (LocalAsrService.instance.isListening) {
        await LocalAsrService.instance.stopRecognition();
      }
      await Future.delayed(const Duration(milliseconds: 60));
      if (!mounted || _micState == _MicState.thinking) return;
    }
    _micPressed = true;
    setState(() {
      _micState = _MicState.listening;
      _captureFinalized = false;
      _heldTranscript = '';
      _activeTranscript = '';
      _currentTranscript = '';
      _statusText = L.get('call_listening');
    });
    await _listen(auto: false);
  }

  void _onMicUp() {
    _micPressed = false;
    _holdRestartTimer?.cancel();
    if (_micState != _MicState.listening) return;
    if (_localAsrAvailable && LocalAsrService.instance.isListening) {
      // 本機 ASR 由放開手指明確結束；Stream 完成後進入同一個提交流程。
      unawaited(LocalAsrService.instance.stopRecognition());
    } else {
      unawaited(_speech.stop());
    }
    // 回調失蹤保底：1.5s 沒等到就強制收尾，按鍵不再卡死
    _sttStopFallback?.cancel();
    _sttStopFallback = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && !_popped && _micState == _MicState.listening) {
        _onSttDone();
      }
    });
  }

  // ── 自動聆聽 ──
  void _startAutoListen() {
    if (!mounted ||
        _popped ||
        !_bootstrapReady ||
        !_speechAvailable ||
        _muted ||
        _textInputMode ||
        _micMode != 'auto' ||
        _phase != _CallPhase.inCall) {
      return;
    }
    if (_micState == _MicState.thinking || _micState == _MicState.speaking) {
      return;
    }
    setState(() {
      _micState = _MicState.listening;
      _captureFinalized = false;
      _heldTranscript = '';
      _activeTranscript = '';
      _currentTranscript = '';
      // 辨識器啟動（切換音訊 session）要幾百毫秒；真的開始收音前
      // 不顯示「聆聽中」，免得一看到就開口、開頭沒錄到。
      // 安靜輪換例外：畫面一直是「聆聽中」，不要閃。
      if (!_quietRelisten) {
        _statusText = L.pick(
          en: 'Getting ready…',
          zhTW: '準備聆聽…',
          zhCN: '准备聆听…',
        );
      }
    });
    _quietRelisten = false;
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    _lastVoiceLikeSoundAt = null;
    _autoListenStartedAt = DateTime.now();
    _armAutoNoSpeechTimer(_autoNoSpeechRotate);
    unawaited(_listen(auto: true));
  }

  /// 很久沒聽到文字時輪換 session；但最近麥克風有像人聲的音量
  /// （使用者可能剛開口、辨識結果還沒回來）就先延後，最多延 30 秒。
  void _armAutoNoSpeechTimer(Duration delay) {
    _autoNoSpeechTimer?.cancel();
    _autoNoSpeechTimer = Timer(delay, () {
      if (!mounted ||
          _popped ||
          _micMode != 'auto' ||
          _micState != _MicState.listening ||
          _hasCapturedTranscript) {
        return;
      }
      final now = DateTime.now();
      final lastVoice = _lastVoiceLikeSoundAt;
      final startedAt = _autoListenStartedAt ?? now;
      if (lastVoice != null &&
          now.difference(lastVoice) < _autoRotateVoiceGrace &&
          now.difference(startedAt) < _autoRotateMaxDeferral) {
        _armAutoNoSpeechTimer(_autoRotateRecheck);
        return;
      }
      // A noisy room may keep the platform recognizer alive forever without
      // producing words. Rotate the session quietly instead of showing a
      // false "didn't hear" error or sending an empty turn.
      unawaited(_speech.stop());
      _quietRelisten = true;
      setState(() {
        _micState = _MicState.idle;
        _userMicLevel.value = 0;
      });
      _maybeRestartAutoListen();
    });
  }

  /// 辨識器自己斷句了但你還沒說完（安靜不到 5 秒）：保留已辨識的部分，
  /// 立刻接著聽。送出只由 _autoSpeechSilenceTimer 決定。
  void _continueAutoListen() {
    _commitActiveTranscript();
    _autoListenRestartTimer?.cancel();
    _autoListenRestartTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted ||
          _popped ||
          _muted ||
          _micMode != 'auto' ||
          _captureFinalized ||
          _micState != _MicState.listening ||
          _speech.isListening) {
        return;
      }
      unawaited(_listen(auto: true));
    });
  }

  void _maybeRestartAutoListen() {
    _autoListenRestartTimer?.cancel();
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    if (_micMode == 'auto' && !_muted && mounted && !_popped) {
      _autoListenRestartTimer = Timer(const Duration(milliseconds: 350), () {
        if (mounted && !_popped && _micState == _MicState.idle) {
          _startAutoListen();
        }
      });
    }
  }

  void _toggleMute() {
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    setState(() => _muted = !_muted);
    HapticFeedback.selectionClick();
    if (_muted) {
      _speech.stop();
      if (_micState == _MicState.listening) {
        setState(() {
          _micState = _MicState.idle;
          _statusText = L.get('call_muted');
          _level.value = 0;
        });
      } else {
        setState(() => _statusText = L.get('call_muted'));
      }
    } else {
      setState(() => _statusText = _idleHint());
      _startAutoListen();
    }
  }

  Future<void> _toggleMicMode() async {
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    final next = _micMode == 'hold' ? 'auto' : 'hold';
    await TtsSettings.saveCallMicMode(next);
    if (!mounted) return;
    setState(() {
      _micMode = next;
      _muted = false;
      _statusText = _idleHint();
    });
    HapticFeedback.selectionClick();
    if (next == 'auto') {
      _startAutoListen();
    } else {
      _speech.stop();
      if (_micState == _MicState.listening) {
        setState(() => _micState = _MicState.idle);
      }
    }
  }

  Future<void> _setNaturalCall(bool value) async {
    if (value == _naturalCall) return;
    setState(() => _naturalCall = value);
    HapticFeedback.selectionClick();
    await TtsSettings.saveCallNaturalMode(value);
  }

  Future<void> _setSttLocale(String locale) async {
    if (locale == _sttLocale) return;
    setState(() => _sttLocale = locale);
    await TtsSettings.saveSttLocale(locale);
    // 辨識語言只在 listen() 開始時讀一次。自動聆聽中途切換時，
    // 正在跑的 session 仍是舊語言，切完說的第一段會被舊辨識器吃掉。
    // 停掉它：_onSttDone 會用新語言接續（已聽到的字保留在 held 裡）。
    if (mounted && !_popped && _micMode == 'auto' && _speech.isListening) {
      await _speech.stop();
    }
  }

  // ═══════════════ LLM + TTS 流水線 ═══════════════

  // 通話最終文字與聊天、標題、TTS 共用同一個可見輸出邊界。
  // 流式階段仍由 ModelStreamDecoder 增量攔截；這一層負責攔住動作
  // 處理器之後才出現或格式略有差異的 <call> 等內部標籤。
  String _filterStream(String raw) => VisibleModelOutput.finalOnly(raw);

  Future<void> _sendToAI(String userText) async {
    final normalized = userText.trim();
    if (normalized.isEmpty || _popped) return;
    if (_sendingUserTurn) {
      // 按住模式鬆開時，上一輪可能還在取消/收尾；先排隊，
      // 不再讓辨識成功的文字靜默消失。
      _pendingUserText = normalized;
      return;
    }
    // 鎖必須在第一個 await 之前同步取得，否則兩個近乎同時的觸發源
    // （onResult finalResult 與 onStatus done）都能通過上面的檢查
    _sendingUserTurn = true;
    try {
      await _bootstrapFuture;
      if (!mounted || _popped || !_bootstrapReady || _bootstrapFailed) return;
      _anyExchange = true;
      _activeTurnSpokenSentences.clear();
      _pendingAssistantTurn = null;
      _streamedTurnText = '';
      setState(() {
        _chatLog.add(_CallMessage(text: normalized, isUser: true));
        _level.value = 0;
      });

      // 寫入主 DB
      _lastCallUserMessageId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: widget.conversationId,
          characterId: _characterId,
          text: normalized,
          isUser: true,
        ),
      );
      if (!mounted || _popped) return;
      await _generateTurn(userText: normalized);
    } finally {
      _sendingUserTurn = false;
      final pending = _pendingUserText;
      _pendingUserText = null;
      if (pending != null && mounted && !_popped) {
        unawaited(_sendToAI(pending));
      }
    }
  }

  Future<void> _generateTurn({
    String? userText,
    String? hiddenUserEvent,
  }) async {
    if (!mounted || _popped || !_bootstrapReady) return;
    // The route is already visible; only the first actual model request waits
    // for the stable chat prompt. This preserves prefix/cache semantics while
    // removing prompt construction from the page-transition critical path.
    await _promptPartsReady;
    if (!mounted || _popped || !_bootstrapReady) return;
    final serial = ++_turnSerial;
    setState(() {
      _micState = _MicState.thinking;
      _liveCharacterCaption = '';
      _captionFollowsAudio = false;
      _captionWaitForAudio = _ttsConfigurationError == null;
      _captionLineTimer?.cancel();
      // 撥號階段（對方還沒接）顯示「正在撥號」，別露出「思考中」
      _statusText = _phase == _CallPhase.dialing
          ? (L.pick(en: 'Dialing…', zhTW: '正在撥號', zhCN: '正在拨号'))
          : L.get('call_thinking');
    });

    if (userText != null) {
      _appendCallHistory('user', userText);
    }
    if (hiddenUserEvent != null && hiddenUserEvent.trim().isNotEmpty) {
      await _recordHiddenUserEvent(hiddenUserEvent);
      if (!mounted || _popped || serial != _turnSerial) return;
    }

    SentenceTtsPipeline? turnPipeline;
    VoidCallback? amplitudeListener;
    ApiAdapter? turnAdapter;
    try {
      final model = await ApiSettings.getModel();
      final providerName = await ApiSettings.getApiProviderName();
      final adapter = await ApiSettings.buildAdapter();
      turnAdapter = adapter;
      _activeAdapter = adapter;
      final emotionEnabled = await MemorySettings.isAbilityEnabled('emotion');
      final bioclockEnabled = await MemorySettings.isAbilityEnabled('bioclock');

      // 靜態前綴：優先用聊天傳入的同款 bundle（同 namespace，直接命中
      // 聊天已建緩存；emotion ability 等工具段已在 bundle 內，不重複加）。
      // 沒傳（保底）才退回舊自拼前綴——那個前綴獨立且體量常低於
      // 緩存門檻（Sonnet 1024 / Opus 4096），基本不會命中。
      final String staticPrompt;
      final String? profilePrompt;
      final String windowPrompt;
      if (_resolvedStaticPart?.isNotEmpty == true) {
        staticPrompt = _resolvedStaticPart!;
        profilePrompt = _resolvedProfilePart;
        windowPrompt = _resolvedWindowPart;
      } else {
        final conversation = await DatabaseHelper.getConversation(
          widget.conversationId,
        );
        final persona = await UserPersonaService.personaForConversation(
          conversation!,
        );
        final baseSystemPrompt = persona.promptContent;
        staticPrompt = [
          RpIdentityLockPrompt.build(
            characterName: _promptCharacterName,
            userName: _userPersonaName,
          ),
          if (baseSystemPrompt.isNotEmpty) baseSystemPrompt,
          if (widget.cacheStaticSnapshot?.isNotEmpty == true)
            widget.cacheStaticSnapshot!,
          if (emotionEnabled || bioclockEnabled)
            ModelActionProtocol.promptHeader(),
          if (emotionEnabled) EmotionCoordinates.abilityPrompt(),
          if (bioclockEnabled) BioClockService.abilityPrompt(),
        ].join('\n\n');
        profilePrompt = UserPersonaService.buildIdentityPrompt(persona);
        windowPrompt = widget.cacheStaticSnapshot ?? '';
      }

      final dynamicParts = <String>[];
      final conversation = await DatabaseHelper.getConversation(
        widget.conversationId,
      );
      final identity = ChatSessionIdentity.fromConversation(
        expectedConversationId: widget.conversationId,
        conversation: conversation,
      );
      if (await MoodGlowService.isEnabledFor(identity.contextMode)) {
        dynamicParts
          ..add(MoodGlowService.abilityPrompt())
          ..add(
            await MoodGlowService.statusPrompt(
              widget.conversationId,
              characterId: _characterId,
            ),
          );
      }
      final configuredMemoryMode = await MemorySettings.getMemoryMode();
      final memoryBucket = configuredMemoryMode == 'story'
          ? 'story'
          : 'romance';
      final memoryPrompt = identity.contextMode == ContextMode.rp
          ? await RpMemoryService.buildPrompt(
              mode: memoryBucket,
              currentMessage: userText ?? '',
              characterId: _characterId,
              windowId: widget.conversationId,
              continuityId: identity.continuityId,
            )
          : await Retriever.buildMemoryPrompt(
              mode: memoryBucket,
              currentMessage: userText ?? '',
              characterId: _characterId,
              windowId: widget.conversationId,
              contextMode: ContextMode.daily,
              continuityId: identity.continuityId,
            );
      final turnEffects = DeferredPromptBatch()..add(memoryPrompt);
      if (memoryPrompt.isNotEmpty) {
        dynamicParts.add(
          SystemContextMarkdown.section(
            enTitle: 'Memory',
            zhTWTitle: '記憶',
            zhCNTitle: '记忆',
            content: memoryPrompt.text,
          ),
        );
      }
      // 通話也能記憶：條件與文字聊天相同（自主寫入開啟，或日常蛛網）。
      final callCharacter = await DatabaseHelper.getCharacter(_characterId);
      final callToolFeatures = await ToolFeatureSettings.loadForContext(
        identity.contextMode,
      );
      final callMemoryWrite =
          callToolFeatures.memoryEnabled &&
          (await MemorySettings.getMemoryWriteEnabled() ||
              (identity.contextMode == ContextMode.daily &&
                  (callCharacter?['is_spider_web_enabled'] as int? ?? 0) == 1));
      if (callMemoryWrite) {
        // 與聊天同一份「已記憶」：沒有它，通話裡同一件事會被反覆提出。
        final recordedDigest = await WindowMemoryDigest.buildPrompt(
          widget.conversationId,
        );
        if (recordedDigest.isNotEmpty) {
          dynamicParts.add(
            SystemContextMarkdown.section(
              enTitle: 'Already Recorded',
              zhTWTitle: '已記憶',
              zhCNTitle: '已记忆',
              content: recordedDigest,
            ),
          );
        }
      }
      if (await IosEventKitService.isEnabled()) {
        final schedule = await IosEventKitService.windowPrompt(
          widget.conversationId,
          now: DateTime.now(),
        );
        if (schedule.isNotEmpty) {
          dynamicParts.add(
            SystemContextMarkdown.section(
              enTitle: 'Already Scheduled',
              zhTWTitle: '已寫入行事曆',
              zhCNTitle: '已写入日历',
              content: schedule,
            ),
          );
        }
      }
      if (emotionEnabled) {
        final emoState = await EmotionCoordinates.statePrompt(_characterId);
        if (emoState.isNotEmpty) dynamicParts.add(emoState);
      }
      if (bioclockEnabled) {
        final clockPrompt = await BioClockService.turnPrompt(_characterId);
        if (clockPrompt.isNotEmpty) {
          dynamicParts.add(
            SystemContextMarkdown.section(
              enTitle: 'Bio Clock',
              zhTWTitle: '生物鐘',
              zhCNTitle: '生物钟',
              content: clockPrompt.text,
            ),
          );
          turnEffects.add(clockPrompt);
        }
      }
      // 身體感知只帶被動一句；通話不跑 body.read 續寫，動作會被靜默剝除。
      if (await BodySenseService.isActiveFor(identity.contextMode)) {
        final bodyPrompt = await BodySenseService.turnPrompt(
          _characterId,
          firstRound: false,
          userName: _userPersonaName,
        );
        if (bodyPrompt.isNotEmpty) {
          dynamicParts.add(
            SystemContextMarkdown.section(
              enTitle: 'Body',
              zhTWTitle: '身體',
              content: bodyPrompt.text,
            ),
          );
          turnEffects.add(bodyPrompt);
        }
      }
      // ── 流水線就緒 ──
      final pipeline = SentenceTtsPipeline(
        characterId: _characterId,
        conversationId: widget.conversationId,
        conversationTitle: widget.characterName,
        sttLocale: _sttLocale,
      );
      turnPipeline = pipeline;
      await pipeline.start();
      if (!mounted || _popped || serial != _turnSerial) {
        await pipeline.cancel();
        return;
      }

      final previousPipeline = _pipeline;
      if (previousPipeline != null && !identical(previousPipeline, pipeline)) {
        await previousPipeline.cancel();
      }
      _pipeline = pipeline;
      pipeline.onFirstAudio = () {
        if (mounted && serial == _turnSerial) {
          setState(() {
            _micState = _MicState.speaking;
            _statusText = L.get('call_speaking');
          });
        }
      };
      pipeline.onSentencePlaying = (text, duration) {
        if (mounted && !_popped && serial == _turnSerial) {
          final spoken = TtsService.spokenCaption(text);
          if (spoken.isNotEmpty &&
              (_activeTurnSpokenSentences.isEmpty ||
                  _activeTurnSpokenSentences.last != spoken)) {
            _activeTurnSpokenSentences.add(spoken);
          }
          _showSpokenSentence(text, duration);
        }
      };
      pipeline.onAudioFailure = () {
        if (mounted &&
            !_popped &&
            serial == _turnSerial &&
            identical(_pipeline, pipeline)) {
          _handlePoorSignal();
        }
      };
      pipeline.onConfigurationFailure = (reason) =>
          _handleTtsConfigurationFailure(pipeline, serial, reason);
      // 播放振幅 → 聲波
      void levelSync() {
        if (_micState == _MicState.speaking || pipeline.speaking.value) {
          _level.value = pipeline.amplitude.level.value;
        }
      }

      amplitudeListener = levelSync;
      pipeline.amplitude.level.addListener(levelSync);

      // ── LLM 流式 → 過濾 → 切句餵 TTS ──
      final now = DateTime.now();
      final turnPayload = CallPromptComposer.compose(
        history: _callHistory,
        dynamicParts: dynamicParts,
        now: now,
        allowAudioTags: pipeline.keepsAudioTags,
        characterName: _promptCharacterName,
        userName: _userPersonaName,
        callElapsed: _elapsed,
        replyLocale: _sttLocale,
        naturalCall: _naturalCall,
      );
      final outgoing = turnPayload.messages;
      final structured = StructuredPrompt(
        sessionIdentity:
            _sessionIdentity ??
            (throw StateError('Call conversation identity is unavailable')),
        staticPart: staticPrompt,
        profilePart: profilePrompt,
        windowPart: windowPrompt,
        controlPart: turnPayload.controlPart,
        liveStatePart: turnPayload.liveStatePart,
        cacheChannel: PromptCacheChannel.call,
      );

      if (!mounted || _popped || serial != _turnSerial) return;
      final rawBuf = StringBuffer();
      final streamDecoder = ModelStreamDecoder();
      var requestUsage = const ApiUsage();
      String filtered = '';
      await for (final chunk in adapter.sendMessageStream(
        messages: outgoing,
        model: model,
        structuredPrompt: structured,
        onUsage: (usage) => requestUsage = usage,
      )) {
        if (serial != _turnSerial) {
          // 已被打斷/掛斷
          await pipeline.cancel();
          return;
        }
        rawBuf.write(chunk);
        await turnEffects.commit();
        final currentResponse = rawBuf.toString();

        if (_phase == _CallPhase.dialing &&
            (currentResponse.contains('<decline_call/>') ||
                currentResponse.contains('<decline_call>'))) {
          _declineUserCall();
          return;
        }

        final visibleChunk = streamDecoder.add(chunk);
        if (visibleChunk.isNotEmpty) {
          filtered += visibleChunk;
          _streamedTurnText = filtered;
          final sentence = _lastCompletedSentence(filtered);
          if (!_captionFollowsAudio &&
              !_captionWaitForAudio &&
              sentence.isNotEmpty &&
              sentence != _liveCharacterCaption) {
            setState(() => _liveCharacterCaption = sentence);
          }
        }

        if (_phase == _CallPhase.dialing && filtered.trim().isNotEmpty) {
          _ringtone.stop(); // 接起 → 回鈴音立停
          _ringVibrateTimer?.cancel();
          if (mounted) {
            setState(() {
              _phase = _CallPhase.inCall;
              _statusText = L.get('call_speaking');
            });
          }
          _startCallTimer();
        }

        if (visibleChunk.isNotEmpty) {
          pipeline.pushText(visibleChunk);
        }
      }

      final visibleTail = streamDecoder.close();
      if (visibleTail.isNotEmpty) {
        filtered += visibleTail;
        pipeline.pushText(visibleTail);
      }

      await turnEffects.commit();
      final response = rawBuf.toString();
      if (!mounted || _popped || serial != _turnSerial) return;
      final normalizedResponse =
          ModelActionProtocol.normalizeForLegacyProcessors(response);
      if (_phase == _CallPhase.dialing &&
          (normalizedResponse.contains('<decline_call/>') ||
              normalizedResponse.contains('<decline_call>'))) {
        _declineUserCall();
        return;
      }
      // 能力說明跟文字聊天同一份，通話裡答應記下的也要真的寫進去。
      await IosEventKitService.runActions(
        response,
        conversationId: widget.conversationId,
      );
      if (!mounted || _popped || serial != _turnSerial) return;
      // 角色要掛電話：標籤寫在最後一句後面，話要先說完、存好才掛。
      var hangupRequested =
          _phase == _CallPhase.inCall &&
          _hangupTagRe.hasMatch(normalizedResponse);
      var processedResponse = emotionEnabled
          ? await EmotionCoordinates.processReply(
              normalizedResponse,
              characterId: _characterId,
            )
          : EmotionCoordinates.stripReply(normalizedResponse);
      // 心情流光：與文字聊天同一份窗口狀態（計輪、冷卻、換色）。
      processedResponse = await MoodGlowService.processReply(
        processedResponse,
        conversationId: widget.conversationId,
        mode: _sessionIdentity?.contextMode ?? ContextMode.daily,
        characterId: _characterId,
      );
      if (bioclockEnabled) {
        processedResponse = await BioClockService.processReply(
          processedResponse,
          characterId: _characterId,
          userName: _userPersonaName,
        );
      }
      // 模型自主記憶：走與文字聊天同一道閘門（免確認、重複判定、待確認提案）。
      // 沒開時維持原樣，標籤由下面的 _filterStream 隱藏。
      var callMemoryLog = '';
      var callProposalIds = const <String>[];
      if (callMemoryWrite) {
        processedResponse = identity.contextMode == ContextMode.rp
            ? await RpMemoryService.processReply(
                processedResponse,
                characterId: _characterId,
                mode: memoryBucket,
                windowId: widget.conversationId,
                continuityId: identity.continuityId,
                emotionEnabled: emotionEnabled,
                provider: providerName,
                modelId: model,
                sourceMessageId: _lastCallUserMessageId,
              )
            : await MemoryActions.processReply(
                processedResponse,
                characterId: _characterId,
                mode: memoryBucket,
                windowId: widget.conversationId,
                emotionEnabled: emotionEnabled,
                contextMode: ContextMode.daily,
                continuityId: identity.continuityId,
                provider: providerName,
                modelId: model,
                sourceMessageId: _lastCallUserMessageId,
              );
        final actionLog = MemoryActions.lastActionLogFor(widget.conversationId);
        if (actionLog.isNotEmpty) {
          callMemoryLog = '${actionLog.join('\n')}\nDone';
        }
        callProposalIds = MemoryActions.lastProposalIdsFor(
          widget.conversationId,
        );
      }

      // ═══ 通話中跨窗口／群聊查詢（chat.search）：攔截查詢詞、執行檢索、動態層續寫語音 ═══
      var searchUsage = const ApiUsage();
      var searchFollowUpResponse = '';
      String? executedSearchQuery;
      List<String> executedSearchEntries = const <String>[];
      final parsedSearch = _extractCallSearchRequest(
        normalizedResponse: normalizedResponse,
        conversationId: widget.conversationId,
      );
      MemoryActions.clearSearchQuery(widget.conversationId);
      if (parsedSearch != null &&
          mounted &&
          !_popped &&
          serial == _turnSerial) {
        executedSearchQuery = parsedSearch.query;
        setState(() {
          _statusText = L.pick(
            en: 'Recalling past chats…',
            zhTW: '正在回想以前的對話…',
            zhCN: '正在回想以前的对话…',
          );
        });
        var searchFailed = false;
        List<Map<String, dynamic>> searchResults = const [];
        try {
          searchResults = await DatabaseHelper.searchMessages(
            keyword: parsedSearch.query,
            characterId: _characterId,
            contextMode: identity.contextMode,
            continuityId: identity.continuityId,
            limit: 10,
          );
        } catch (_) {
          searchFailed = true;
        }
        if (!mounted || _popped || serial != _turnSerial) return;
        final nick = _userPersonaName.trim().isNotEmpty
            ? _userPersonaName.trim()
            : L.pick(en: 'the other person', zhTW: '對方', zhCN: '对方');
        final resultLines = searchResults
            .map((r) {
              final isGroup = (r['is_group'] as int? ?? 0) == 1;
              final isUser = (r['is_user'] as int? ?? 0) == 1;
              final String who;
              if (isUser) {
                who = nick;
              } else if (isGroup) {
                final speakerId = r['speaker_character_id']?.toString() ?? '';
                final speakerName = (r['speaker_name']?.toString() ?? '')
                    .trim();
                who = speakerId == _characterId
                    ? L.pick(en: 'you', zhTW: '你', zhCN: '你')
                    : (speakerName.isNotEmpty
                          ? speakerName
                          : L.pick(en: 'member', zhTW: '群友', zhCN: '群友'));
              } else {
                who = L.pick(en: 'you', zhTW: '你', zhCN: '你');
              }
              final rawDate = r['created_at']?.toString() ?? '';
              final parsedDate = DateTime.tryParse(rawDate);
              final date = parsedDate == null
                  ? rawDate
                  : ConversationTimeContext.formatAbsoluteTimestamp(
                      parsedDate,
                      locale: L.locale,
                    );
              var t = r['text']?.toString() ?? '';
              if (t.length > 200) t = '${t.substring(0, 200)}…';
              final rowMode = ContextMode.fromStorage(r['context_mode']);
              final modeLabel = rowMode == ContextMode.rp
                  ? 'RP'
                  : L.pick(en: 'Daily', zhTW: '日常', zhCN: '日常');
              final groupName = (r['group_name']?.toString() ?? '').trim();
              final groupPrefix = isGroup && groupName.isNotEmpty
                  ? '[${L.pick(en: 'Group', zhTW: '群聊', zhCN: '群聊')}·$groupName]'
                  : '';
              return '$groupPrefix[$modeLabel][$date] $who${L.pick(en: ': ', zhTW: '：', zhCN: '：')}$t';
            })
            .toList(growable: false);
        executedSearchEntries = resultLines;
        _showLiveSearchNotice(parsedSearch.query, resultLines);

        final retrievalContext = ChatSearchFollowUp.context(
          query: parsedSearch.query,
          excerpts: resultLines,
          failed: searchFailed,
          scope: identity.contextMode.storageValue,
        );
        final searchBuf = StringBuffer();
        _streamedTurnText = '';
        final searchDecoder = ModelStreamDecoder();
        var searchVisible = '';
        final searchPrompt = structured.copyWith(
          liveStatePart: [
            structured.liveStatePart,
            retrievalContext,
          ].where((part) => part.trim().isNotEmpty).join('\n\n'),
        );
        await for (final chunk in adapter.sendMessageStream(
          messages: outgoing,
          model: model,
          structuredPrompt: searchPrompt,
          onUsage: (usage) => searchUsage = usage,
        )) {
          if (serial != _turnSerial) {
            await pipeline.cancel();
            return;
          }
          searchBuf.write(chunk);
          final visibleChunk = searchDecoder.add(chunk);
          if (visibleChunk.isEmpty) continue;
          searchVisible += visibleChunk;
          _streamedTurnText = searchVisible;
          pipeline.pushText(visibleChunk);
          if (_phase == _CallPhase.dialing && searchVisible.trim().isNotEmpty) {
            _ringtone.stop();
            _ringVibrateTimer?.cancel();
            if (mounted) {
              setState(() {
                _phase = _CallPhase.inCall;
                _statusText = L.get('call_speaking');
              });
            }
            _startCallTimer();
          }
        }
        final searchTail = searchDecoder.close();
        if (searchTail.isNotEmpty) {
          searchVisible += searchTail;
          pipeline.pushText(searchTail);
        }
        searchFollowUpResponse = searchBuf.toString();
        if (searchFollowUpResponse.trim().isNotEmpty) {
          final normalizedFollowUp =
              ModelActionProtocol.normalizeForLegacyProcessors(
                searchFollowUpResponse,
              );
          hangupRequested =
              hangupRequested || _hangupTagRe.hasMatch(normalizedFollowUp);
          var processedFollowUp = emotionEnabled
              ? await EmotionCoordinates.processReply(
                  normalizedFollowUp,
                  characterId: _characterId,
                )
              : normalizedFollowUp;
          if (bioclockEnabled) {
            processedFollowUp = await BioClockService.processReply(
              processedFollowUp,
              characterId: _characterId,
              userName: _userPersonaName,
            );
          }
          if (callMemoryWrite) {
            processedFollowUp = identity.contextMode == ContextMode.rp
                ? await RpMemoryService.processReply(
                    processedFollowUp,
                    characterId: _characterId,
                    mode: memoryBucket,
                    windowId: widget.conversationId,
                    continuityId: identity.continuityId,
                    emotionEnabled: emotionEnabled,
                    resetState: false,
                    provider: providerName,
                    modelId: model,
                    sourceMessageId: _lastCallUserMessageId,
                  )
                : await MemoryActions.processReply(
                    processedFollowUp,
                    characterId: _characterId,
                    mode: memoryBucket,
                    windowId: widget.conversationId,
                    emotionEnabled: emotionEnabled,
                    contextMode: ContextMode.daily,
                    continuityId: identity.continuityId,
                    resetState: false,
                    provider: providerName,
                    modelId: model,
                    sourceMessageId: _lastCallUserMessageId,
                  );
            final actionLog = MemoryActions.lastActionLogFor(
              widget.conversationId,
            );
            if (actionLog.isNotEmpty) {
              callMemoryLog = '${actionLog.join('\n')}\nDone';
            }
            callProposalIds = MemoryActions.lastProposalIdsFor(
              widget.conversationId,
            );
          }
          processedResponse = processedFollowUp;
        }
      }

      // 模型自我修正（「Wait — I need to redo this cleanly.」）時只存正式版。
      final rawDisplayText = VisibleModelOutput.dropSelfCorrectionDraft(
        _filterStream(processedResponse),
      ).trim();
      var cleanText = rawDisplayText.replaceAll(_callAudioTagRe, '').trim();

      // Some OpenRouter/OpenAI-compatible models occasionally return only a
      // reasoning/tool block. The old path silently accepted that as an empty
      // assistant turn, so STT looked successful but the other side said
      // nothing. Retry exactly once in the request-only live layer; the stable
      // cache prefix and persisted conversation history remain untouched.
      var recoveryUsage = const ApiUsage();
      var recoveryResponse = '';
      if (cleanText.isEmpty &&
          !hangupRequested &&
          mounted &&
          !_popped &&
          serial == _turnSerial) {
        final recoveryBuffer = StringBuffer();
        final recoveryDecoder = ModelStreamDecoder();
        var recoveryVisible = '';
        final recoveryPrompt = structured.copyWith(
          liveStatePart: [
            structured.liveStatePart,
            CallPromptComposer.emptyReplyRecoveryInstruction(
              characterName: _promptCharacterName,
              userName: _userPersonaName,
            ),
          ].where((part) => part.trim().isNotEmpty).join('\n\n'),
        );
        await for (final chunk in adapter.sendMessageStream(
          messages: outgoing,
          model: model,
          structuredPrompt: recoveryPrompt,
          onUsage: (usage) => recoveryUsage = usage,
        )) {
          if (serial != _turnSerial) {
            await pipeline.cancel();
            return;
          }
          recoveryBuffer.write(chunk);
          final visibleChunk = recoveryDecoder.add(chunk);
          if (visibleChunk.isEmpty) continue;
          recoveryVisible += visibleChunk;
          _streamedTurnText = recoveryVisible;
          pipeline.pushText(visibleChunk);
          if (_phase == _CallPhase.dialing &&
              recoveryVisible.trim().isNotEmpty) {
            _ringtone.stop();
            _ringVibrateTimer?.cancel();
            if (mounted) {
              setState(() {
                _phase = _CallPhase.inCall;
                _statusText = L.get('call_speaking');
              });
            }
            _startCallTimer();
          }
        }
        final recoveryTail = recoveryDecoder.close();
        if (recoveryTail.isNotEmpty) {
          recoveryVisible += recoveryTail;
          pipeline.pushText(recoveryTail);
        }
        recoveryResponse = recoveryBuffer.toString();
        cleanText = VisibleModelOutput.finalOnly(
          recoveryResponse,
        ).replaceAll(_callAudioTagRe, '').trim();
      }

      if (!mounted || _popped || serial != _turnSerial) return;
      await _recordCallUsage(
        provider: providerName,
        model: model,
        usage: requestUsage,
        response: response,
      );
      if (searchFollowUpResponse.isNotEmpty || searchUsage.hasTokenCounts) {
        await _recordCallUsage(
          provider: providerName,
          model: model,
          usage: searchUsage,
          response: searchFollowUpResponse,
        );
      }
      if (recoveryResponse.isNotEmpty || recoveryUsage.hasTokenCounts) {
        await _recordCallUsage(
          provider: providerName,
          model: model,
          usage: recoveryUsage,
          response: recoveryResponse,
        );
      }

      final cacheRead =
          CacheStatsHelper.readTokens(requestUsage) +
          CacheStatsHelper.readTokens(searchUsage) +
          CacheStatsHelper.readTokens(recoveryUsage);
      final callThinking = _mergeCallThinking(<String>[
        response,
        searchFollowUpResponse,
        recoveryResponse,
      ]);
      if (cacheRead > 0) {
        CacheSession.markCacheHit(widget.conversationId);
      }
      if (mounted && serial == _turnSerial) {
        setState(() {
          _lastTurnCacheHit = cacheRead > 0;
          _lastTurnCacheReadTokens = cacheRead;
          if (cacheRead > 0) {
            for (final item in _chatLog) {
              if (!item.isError) item.inCachePrefix = true;
            }
          }
        });
      }

      final memoryEntries = _parseCallMemoryEntries(callMemoryLog);
      if (memoryEntries.isNotEmpty && mounted && serial == _turnSerial) {
        _showLiveMemoryNotice(memoryEntries);
      }

      if (cleanText.isEmpty) {
        await pipeline.finish();
        if (!mounted || _popped || serial != _turnSerial) return;
        if (hangupRequested) {
          _endCall();
          return;
        }
        setState(() {
          _captionWaitForAudio = false;
          _micState = _MicState.idle;
          _statusText = L.pick(
            en: 'No spoken reply · try again',
            zhTW: '沒有收到語音回覆 · 請再試一次',
            zhCN: '没有收到语音回复 · 请再试一次',
          );
          _level.value = 0;
          _chatLog.add(
            _CallMessage(
              text: L.pick(
                en: '⚠ No audible reply was received. Please try again.',
                zhTW: '⚠ 沒有收到可朗讀的回覆，請再試一次。',
                zhCN: '⚠ 没有收到可朗读的回复，请再试一次。',
              ),
              isUser: false,
              isError: true,
            ),
          );
        });
        _maybeRestartAutoListen();
        return;
      }

      // 先暫存本輪待定稿回覆；等語音完整播完或被使用者打斷時再定稿寫入
      // _callHistory 與主 DB，讓被打斷的句子只記住「真正聽到的部分」且不影響前面快取。
      _pendingAssistantTurn = _PendingAssistantTurn(
        serial: serial,
        fullText: cleanText,
        thinking: callThinking,
        cacheRead: cacheRead,
        providerName: providerName,
        model: model,
        memoryLog: callMemoryLog,
        memoryEntries: memoryEntries,
        proposalIds: callProposalIds,
        searchQuery: executedSearchQuery,
        searchEntries: executedSearchEntries,
      );
      if (mounted && serial == _turnSerial) {
        setState(() {
          if (!_captionFollowsAudio && !_captionWaitForAudio) {
            _liveCharacterCaption = _lastCaptionSentence(cleanText);
          }
        });
      }
      if (!mounted || _popped || serial != _turnSerial) return;

      // 等音頻播完
      await pipeline.finish();

      if (!mounted || _popped || serial != _turnSerial) return;
      await _commitPendingAssistantTurn(interrupted: false);
      if (!mounted || _popped || serial != _turnSerial) return;
      if (hangupRequested) {
        // 留一口氣，最後一個字才不會被切掉。
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || _popped || serial != _turnSerial) return;
        _anyExchange = true;
        _endCall();
        return;
      }
      setState(() {
        // 整輪一聲沒出（TTS 全失敗）：退回顯示文字最後一句。
        if (!_captionFollowsAudio && cleanText.isNotEmpty) {
          _liveCharacterCaption = _lastCaptionSentence(cleanText);
        }
        _captionWaitForAudio = false;
        _micState = _MicState.idle;
        _statusText = _muted ? L.get('call_muted') : _idleHint();
        _level.value = 0;
      });
      _maybeRestartAutoListen();
    } catch (e) {
      unawaited(_persistCallFailure(e, trigger: 'call_api_request'));
      final failedPipeline = turnPipeline;
      if (failedPipeline != null) await failedPipeline.cancel();
      if (!mounted || _popped || serial != _turnSerial) return;
      setState(() {
        _micState = _MicState.idle;
        _statusText = L.get('call_error');
        _level.value = 0;
        _chatLog.add(
          _CallMessage(
            text:
                '⚠ ${e.toString().length > 60 ? '${e.toString().substring(0, 60)}…' : e}',
            isUser: false,
            isError: true,
          ),
        );
      });
      _maybeRestartAutoListen();
    } finally {
      if (identical(_activeAdapter, turnAdapter)) _activeAdapter = null;
      final pipeline = turnPipeline;
      final listener = amplitudeListener;
      if (pipeline != null && listener != null) {
        pipeline.amplitude.level.removeListener(listener);
      }
      if (pipeline != null && identical(_pipeline, pipeline)) {
        _pipeline = null;
      }
      if (pipeline != null) await pipeline.dispose();
    }
  }

  Future<void> _recordCallUsage({
    required String provider,
    required String model,
    required ApiUsage usage,
    required String response,
  }) async {
    if (!usage.hasTokenCounts) {
      _tokenTracker.addEstimated(completion: response);
    }
    await _tokenTracker.recordRealUsage(
      provider: provider,
      model: model,
      usage: usage,
      characterId: _characterId,
      conversationId: widget.conversationId,
      requestKind: ApiRequestKind.call,
    );
  }

  Future<void> _recordHiddenUserEvent(String event) async {
    final normalized = event.trim();
    if (normalized.isEmpty) return;
    _appendCallHistory('user', normalized);
    await DatabaseHelper.insertMessage(
      Message(
        conversationId: widget.conversationId,
        characterId: _characterId,
        text: normalized,
        isUser: true,
      ),
    );
  }

  void _handleTtsConfigurationFailure(
    SentenceTtsPipeline pipeline,
    int serial,
    String reason,
  ) {
    if (!mounted ||
        _popped ||
        serial != _turnSerial ||
        !identical(_pipeline, pipeline)) {
      return;
    }
    final firstFailure = _ttsConfigurationError == null;
    if (firstFailure) {
      unawaited(
        _persistCallFailure(
          Exception('TTS: $reason'),
          trigger: 'call_tts_configuration',
        ),
      );
    }
    setState(() {
      _ttsConfigurationError = reason;
      _captionWaitForAudio = false;
      _statusText = _idleHint();
      if (firstFailure) {
        _chatLog.add(
          _CallMessage(
            text: L.pick(
              en: '⚠ Voice output needs attention: $reason',
              zhTW: '⚠ 語音輸出需要設定：$reason',
              zhCN: '⚠ 语音输出需要设置：$reason',
            ),
            isUser: false,
            isError: true,
          ),
        );
      }
    });
  }

  /// 直接說一段話（來電開場白）
  Future<void> _speakDirect(String text) async {
    if (!mounted || _popped || !_bootstrapReady) return;
    final serial = ++_turnSerial;
    _anyExchange = true;
    _appendCallHistory('assistant', text);
    setState(() {
      _chatLog.add(_CallMessage(text: text, isUser: false));
      _liveCharacterCaption = '';
      _captionFollowsAudio = false;
      _captionWaitForAudio = _ttsConfigurationError == null;
      _captionLineTimer?.cancel();
    });
    await DatabaseHelper.insertMessage(
      Message(
        conversationId: widget.conversationId,
        characterId: _characterId,
        text: text,
        isUser: false,
      ),
    );
    if (!mounted || _popped || serial != _turnSerial) return;

    final pipeline = SentenceTtsPipeline(
      characterId: _characterId,
      conversationId: widget.conversationId,
      conversationTitle: widget.characterName,
      sttLocale: _sttLocale,
    );
    VoidCallback? amplitudeListener;
    try {
      await pipeline.start();
      if (!mounted || _popped || serial != _turnSerial) {
        await pipeline.cancel();
        return;
      }
      final previousPipeline = _pipeline;
      if (previousPipeline != null && !identical(previousPipeline, pipeline)) {
        await previousPipeline.cancel();
      }
      _pipeline = pipeline;
      pipeline.onFirstAudio = () {
        if (mounted && serial == _turnSerial) {
          setState(() {
            _micState = _MicState.speaking;
            _statusText = L.get('call_speaking');
          });
        }
      };
      pipeline.onSentencePlaying = (text, duration) {
        if (mounted && !_popped && serial == _turnSerial) {
          final spoken = TtsService.spokenCaption(text);
          if (spoken.isNotEmpty &&
              (_activeTurnSpokenSentences.isEmpty ||
                  _activeTurnSpokenSentences.last != spoken)) {
            _activeTurnSpokenSentences.add(spoken);
          }
          _showSpokenSentence(text, duration);
        }
      };
      pipeline.onAudioFailure = () {
        if (mounted &&
            !_popped &&
            serial == _turnSerial &&
            identical(_pipeline, pipeline)) {
          _handlePoorSignal();
        }
      };
      pipeline.onConfigurationFailure = (reason) =>
          _handleTtsConfigurationFailure(pipeline, serial, reason);
      void levelSync() => _level.value = pipeline.amplitude.level.value;
      amplitudeListener = levelSync;
      pipeline.amplitude.level.addListener(levelSync);
      pipeline.pushText(text);
      await pipeline.finish();
    } catch (e) {
      debugPrint('開場白播放失敗: $e');
      await pipeline.cancel();
    } finally {
      final listener = amplitudeListener;
      if (listener != null) {
        pipeline.amplitude.level.removeListener(listener);
      }
      if (identical(_pipeline, pipeline)) _pipeline = null;
      await pipeline.dispose();
    }
    if (!mounted || _popped || serial != _turnSerial) return;
    setState(() {
      if (!_captionFollowsAudio) {
        _liveCharacterCaption = _lastCaptionSentence(text);
      }
      _captionWaitForAudio = false;
      _micState = _MicState.idle;
      _statusText = _idleHint();
      _level.value = 0;
    });
  }

  /// 存進聊天的文字不留聲音標籤，`[laughs softly]` 這種多個字的也算；
  /// 帶冒號的 `[sticker:1]` 是功能標記，要留著。
  static final RegExp _callAudioTagRe = RegExp(
    r"\[[a-zA-Z][a-zA-Z0-9_ ,.'’-]*\]\s?",
  );

  static final RegExp _hangupTagRe = RegExp(r'<hangup\s*/?>');

  /// 斷在一半的話要補省略號；這些結尾算已經說完。
  static final RegExp _sentenceEndRe = RegExp(r'[。！？!?.…～~」』）)]$');

  static final RegExp _callSearchTagRe = RegExp(
    r'''<search_chat(?:\s+scope=["']?(current|daily|rp|all)["']?)?>([\s\S]*?)</search_chat>''',
    multiLine: true,
    caseSensitive: false,
  );
  static final RegExp _callThinkBlockRe = RegExp(
    r'<think>([\s\S]*?)</think>',
    caseSensitive: false,
  );

  ({String query, String scope})? _extractCallSearchRequest({
    required String normalizedResponse,
    required String conversationId,
  }) {
    final fromMemoryActions = MemoryActions.lastSearchQueryFor(conversationId);
    if (fromMemoryActions != null && fromMemoryActions.trim().isNotEmpty) {
      return (
        query: fromMemoryActions.trim(),
        scope: MemoryActions.lastSearchScopeFor(conversationId),
      );
    }
    final match = _callSearchTagRe.firstMatch(normalizedResponse);
    if (match == null) return null;
    final query = (match.group(2) ?? '').trim();
    if (query.isEmpty) return null;
    final scope = (match.group(1) ?? 'current').trim().toLowerCase();
    return (query: query, scope: scope.isEmpty ? 'current' : scope);
  }

  String _mergeCallThinking(List<String> rawResponses) {
    final blocks = <String>[];
    for (final raw in rawResponses) {
      if (raw.trim().isEmpty) continue;
      final normalized = normalizeThinkingTags(raw);
      for (final m in _callThinkBlockRe.allMatches(normalized)) {
        final content = (m.group(1) ?? '').trim();
        if (content.isNotEmpty) blocks.add(content);
      }
    }
    return blocks.join('\n\n');
  }

  void _showLiveSearchNotice(String query, List<String> entries) {
    _liveSearchNoticeTimer?.cancel();
    setState(() {
      _liveSearchNoticeQuery = query;
      _liveSearchNoticeEntries = entries;
    });
    _liveSearchNoticeTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() {
        _liveSearchNoticeQuery = null;
        _liveSearchNoticeEntries = const <String>[];
      });
    });
  }

  List<String> _parseCallMemoryEntries(String memoryLog) {
    return memoryLog
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && line != 'Done')
        .toList(growable: false);
  }

  void _showLiveMemoryNotice(List<String> entries) {
    _liveMemoryNoticeTimer?.cancel();
    _liveSearchNoticeTimer?.cancel();
    setState(() => _liveMemoryNoticeEntries = entries);
    _liveMemoryNoticeTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() => _liveMemoryNoticeEntries = const <String>[]);
    });
  }

  /// [hangingUp]：電話要掛了。已經生成的話整段留下（還在生成就留到目前為止），
  /// 不管喇叭唸到哪裡，掛斷後在聊天裡都找得到。
  Future<void> _commitPendingAssistantTurn({
    required bool interrupted,
    bool hangingUp = false,
  }) async {
    final pending = _pendingAssistantTurn;
    final streamedText = _streamedTurnText;
    _streamedTurnText = '';
    final spokenList = List<String>.from(_activeTurnSpokenSentences);
    _activeTurnSpokenSentences.clear();
    if (pending != null && !pending.committed) {
      pending.committed = true;
      _pendingAssistantTurn = null;
      var textToSave = pending.fullText;
      var wasTruncated = false;
      if (interrupted && spokenList.isNotEmpty) {
        final spokenJoined = spokenList.join('').trim();
        if (spokenJoined.isNotEmpty &&
            spokenJoined.length < pending.fullText.length) {
          textToSave = spokenJoined.endsWith('……') || spokenJoined.endsWith('…')
              ? spokenJoined
              : '$spokenJoined……';
          wasTruncated = true;
        }
      }
      if (textToSave.isEmpty) return;
      _appendCallHistory('assistant', textToSave);
      if (mounted) {
        setState(() {
          _chatLog.add(
            _CallMessage(
              text: textToSave,
              isUser: false,
              cacheHit: pending.cacheRead > 0,
              cacheReadTokens: pending.cacheRead,
              interrupted: interrupted && wasTruncated,
              memoryEntries: pending.memoryEntries,
              thinking: pending.thinking,
              searchQuery: pending.searchQuery,
              searchEntries: pending.searchEntries,
            ),
          );
        });
      }
      // 主資料庫保留 thinking（<think>...</think>\n正文），掛斷回文字窗即可點開思考分支；
      // _callHistory 只放純口語正文，不干擾下一輪語音也不破壞快取前綴。
      final dbText = pending.thinking.isNotEmpty
          ? '<think>${pending.thinking}</think>\n$textToSave'
          : textToSave;
      final replyId = await DatabaseHelper.insertMessage(
        Message(
          conversationId: widget.conversationId,
          characterId: _characterId,
          text: dbText,
          isUser: false,
          cacheHit: pending.cacheRead > 0,
          replyProvider: pending.providerName,
          replyModel: pending.model,
          memoryLog: pending.memoryLog,
        ),
      );
      await MemoryGuardService.bindToMessage(
        proposalIds: pending.proposalIds,
        conversationId: widget.conversationId,
        messageId: replyId,
      );
      await MemoryActions.bindSelfNotesToMessage(
        widget.conversationId,
        replyId,
      );
      return;
    }

    // 仍在串流生成時就被打斷，但前面已經播出了幾句：把已聽到的部分補記進歷史，避免失憶。
    if (hangingUp || (interrupted && spokenList.isNotEmpty)) {
      final said = hangingUp
          ? _filterStream(streamedText)
                .replaceAll(_callAudioTagRe, '')
                // 停在半截的聲音標籤。
                .replaceAll(RegExp(r'\[[^\]]*$'), '')
                .trim()
          : spokenList.join('').trim();
      if (said.isEmpty) return;
      final complete = hangingUp
          ? _sentenceEndRe.hasMatch(said)
          : said.endsWith('…');
      final textToSave = complete ? said : '$said……';
      _appendCallHistory('assistant', textToSave);
      if (mounted) {
        setState(() {
          _chatLog.add(
            _CallMessage(
              text: textToSave,
              isUser: false,
              interrupted: !complete || !hangingUp,
            ),
          );
        });
      }
      await DatabaseHelper.insertMessage(
        Message(
          conversationId: widget.conversationId,
          characterId: _characterId,
          text: textToSave,
          isUser: false,
        ),
      );
    }
  }

  /// 打斷當前播放（由長按打斷按鈕、按住說話或打字送出觸發；不再單擊頭像誤觸）
  void _interrupt() {
    if (_micState != _MicState.speaking) return;
    unawaited(_commitPendingAssistantTurn(interrupted: true));
    _turnSerial++;
    _captionLineTimer?.cancel();
    _liveMemoryNoticeTimer?.cancel();
    _liveSearchNoticeTimer?.cancel();
    _captionLineTimer = null;
    final adapter = _activeAdapter;
    _activeAdapter = null;
    adapter?.cancelActive();
    final pipeline = _pipeline;
    _pipeline = null;
    unawaited(_releaseCallAudio(pipeline));
    HapticFeedback.mediumImpact();
    setState(() {
      _micState = _MicState.idle;
      _statusText = _idleHint();
      _liveCharacterCaption = '';
      _captionFollowsAudio = false;
      _captionWaitForAudio = false;
      _level.value = 0;
    });
    _maybeRestartAutoListen();
  }

  // ═══════════════ 結束 ═══════════════

  Future<void> _requestEndCallFromBack() async {
    if (_phase == _CallPhase.ringing) {
      _endCall();
      return;
    }
    final confirmed = await showHoltDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          L.pick(en: 'End this call?', zhTW: '確定結束通話？', zhCN: '确定结束通话？'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(L.get('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(L.pick(en: 'End call', zhTW: '結束通話', zhCN: '结束通话')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) _endCall();
  }

  void _endCall() {
    HapticFeedback.mediumImpact();
    _finish(CallResult('ended', _elapsed, anyExchange: _anyExchange));
  }

  /// Stop native playback before changing the iOS audio session. Resetting
  /// AVAudioSession while SoLoud is still disposing a source can race the
  /// audio thread and terminate the whole process on some devices.
  Future<void> _releaseCallAudio(SentenceTtsPipeline? pipeline) async {
    if (pipeline != null) await pipeline.dispose();
    await _ringtone.stop();
    await CallAudioRouteService.releaseBluetoothMicrophone();
  }

  void _handlePoorSignal() {
    if (_endingForPoorSignal || _popped || !mounted) return;
    _endingForPoorSignal = true;
    final ttsFailure = _pipeline?.lastFailure;
    if (ttsFailure != null) {
      unawaited(_persistCallFailure(ttsFailure, trigger: 'call_tts_audio'));
    }
    _turnSerial++;
    final adapter = _activeAdapter;
    _activeAdapter = null;
    adapter?.cancelActive();
    final pipeline = _pipeline;
    _pipeline = null;
    if (pipeline != null) unawaited(pipeline.cancel());
    _localAsrSubscription?.cancel();
    _localAsrSubscription = null;
    if (LocalAsrService.instance.isListening) {
      unawaited(LocalAsrService.instance.cancelRecognition());
    }
    _speech.stop();
    HapticFeedback.mediumImpact();
    setState(() {
      _micState = _MicState.idle;
      _currentTranscript = '';
      _statusText = L.get('call_signal_lost');
      _level.value = 0;
    });
    _poorSignalFinishTimer?.cancel();
    _poorSignalFinishTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || _popped) return;
      _finish(CallResult('signal_lost', _elapsed, anyExchange: _anyExchange));
    });
  }

  void _finish(CallResult result) {
    if (_popped || !mounted) return;
    _popped = true;
    _turnSerial++;
    final adapter = _activeAdapter;
    _activeAdapter = null;
    adapter?.cancelActive();
    _autoListenRestartTimer?.cancel();
    _poorSignalFinishTimer?.cancel();
    _sttStopFallback?.cancel();
    _appleSpeechFinalGrace?.cancel();
    _holdRestartTimer?.cancel();
    _durationTimer?.cancel();
    final pipeline = _pipeline;
    _pipeline = null;
    _localAsrSubscription?.cancel();
    _localAsrSubscription = null;
    if (LocalAsrService.instance.isListening) {
      unawaited(LocalAsrService.instance.cancelRecognition());
    }
    _speech.stop();
    _stopRinging();
    if (widget.startConnected) {
      IosCallKitService.setOnRemoteEnd(null);
      unawaited(IosCallKitService.endActiveCall());
    }
    unawaited(_releaseCallAudio(pipeline));
    // PopScope blocks an accidental system back so that every exit follows
    // this cleanup path. Rebuild once with canPop=true, then finish the route.
    setState(() {});
    unawaited(_saveLastWordsThenPop(result));
  }

  /// 聊天頁一回來就重讀訊息、再補上通話結束那一行，所以要先存好才退場。
  Future<void> _saveLastWordsThenPop(CallResult result) async {
    final frame = WidgetsBinding.instance.endOfFrame;
    try {
      await _commitPendingAssistantTurn(interrupted: false, hangingUp: true);
    } catch (error) {
      unawaited(_persistCallFailure(error, trigger: 'call_save_last_words'));
    }
    await frame;
    if (mounted) Navigator.pop(context, result);
  }

  @override
  void dispose() {
    _turnSerial++;
    _captionLineTimer?.cancel();
    _liveMemoryNoticeTimer?.cancel();
    _liveSearchNoticeTimer?.cancel();
    final adapter = _activeAdapter;
    _activeAdapter = null;
    adapter?.cancelActive();
    _sttStopFallback?.cancel();
    _appleSpeechFinalGrace?.cancel();
    _holdRestartTimer?.cancel();
    _autoListenRestartTimer?.cancel();
    _autoNoSpeechTimer?.cancel();
    _autoSpeechSilenceTimer?.cancel();
    _poorSignalFinishTimer?.cancel();
    _localAsrSubscription?.cancel();
    _localAsrSubscription = null;
    if (LocalAsrService.instance.isListening) {
      unawaited(LocalAsrService.instance.cancelRecognition());
    }
    _speech.stop();
    _stopRinging();
    if (widget.startConnected) {
      IosCallKitService.setOnRemoteEnd(null);
      unawaited(IosCallKitService.endActiveCall());
    }
    final pipeline = _pipeline;
    _pipeline = null;
    unawaited(_releaseCallAudio(pipeline));
    _durationTimer?.cancel();
    _acceptPulse.dispose();
    _level.dispose();
    _userMicLevel.dispose();
    _typedInputController.dispose();
    _typedInputFocusNode.dispose();
    super.dispose();
  }

  // ═══════════════ UI ═══════════════

  bool get _usesCustomCallBackground {
    final preset = _callBackgroundPreset;
    if (preset == null) return false;
    return _callBackgroundScope == 'home'
        ? preset.hasHomeImage
        : _callBackgroundScope == 'chat'
        ? preset.hasChatImage
        : false;
  }

  Color get _callPrimary => _callForeground?.primary ?? YanciTheme.textPrimary;
  Color get _callSecondary =>
      _callForeground?.secondary ?? YanciTheme.textSecondary;

  /// 按鍵色：有背景時跟背景取色走，沒背景回到主題色。掛斷鍵固定紅色不走這裡。
  Color get _callAccent => _callForeground?.primary ?? YanciTheme.accent;

  @override
  Widget build(BuildContext context) {
    final ringing = _phase == _CallPhase.ringing;
    final callScope = _callBackgroundScope == 'chat'
        ? YanciBackgroundScope.chat
        : _callBackgroundScope == 'home'
        ? YanciBackgroundScope.home
        : YanciBackgroundScope.none;
    return PopScope(
      canPop: _popped,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestEndCallFromBack());
      },
      // 背景與粒子放在 Scaffold 外層佔滿全螢幕，只有內層 Scaffold 響應鍵盤縮放，
      // 這樣點輸入框彈出鍵盤或發送收起鍵盤時，背景圖不會跟著縮放閃爍。
      child: GradientBackground(
        scope: callScope,
        presetOverride: _callBackgroundPreset,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const RepaintBoundary(
              child: IgnorePointer(child: AmbientParticleField(isBusy: true)),
            ),
            Scaffold(
              backgroundColor: Colors.transparent,
              resizeToAvoidBottomInset: true,
              body: SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scaledBody = MediaQuery.textScalerOf(
                      context,
                    ).scale(14);
                    final keyboardOpen =
                        MediaQuery.viewInsetsOf(context).bottom > 0;
                    final compact =
                        constraints.maxHeight < 700 || scaledBody > 17;
                    final veryCompact = constraints.maxHeight < 560;
                    final compactVisual = compact || keyboardOpen;
                    // 保持外層 Column 樹結構恆定，底部輸入框永遠不被重掛載（避免鍵盤閃退）；
                    // 上方視覺區獨立用 LayoutBuilder 依剩餘高度自適應頭像尺寸與捲動兜底，杜絕小螢幕溢位。
                    return Column(
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => FocusScope.of(context).unfocus(),
                            child: LayoutBuilder(
                              builder: (context, upperBox) {
                                final tightUpper =
                                    keyboardOpen ||
                                    veryCompact ||
                                    upperBox.maxHeight < 340;
                                // CallCenterVisual 外框為 avatarSize * 1.55，依可用高度動態縮放。
                                final avatarSize = tightUpper
                                    ? ((upperBox.maxHeight - 135) / 1.55).clamp(
                                        44.0,
                                        96.0,
                                      )
                                    : (compact ? 124.0 : 168.0);
                                final upperChildren = <Widget>[
                                  SizedBox(
                                    height: tightUpper
                                        ? 4
                                        : (compact ? 10 : 18),
                                  ),
                                  if (ringing && !tightUpper)
                                    const Spacer(flex: 2),
                                  _buildHeader(ringing),
                                  if (!ringing &&
                                      _liveMemoryNoticeEntries.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 10),
                                      child: _buildLiveMemoryNotice(),
                                    ),
                                  if (!ringing &&
                                      _liveSearchNoticeQuery != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: _buildLiveSearchNotice(),
                                    ),
                                  if (tightUpper)
                                    const SizedBox(height: 6)
                                  else if (ringing)
                                    SizedBox(height: compact ? 22 : 30)
                                  else
                                    const Spacer(flex: 2),
                                  ListenableBuilder(
                                    listenable: Listenable.merge([
                                      MoodGlowService.activeColor,
                                      MoodGlowService.blendMode,
                                    ]),
                                    builder: (context, _) => CallCenterVisual(
                                      avatarPath: _avatarPath,
                                      fallbackName: widget.characterName,
                                      level: _level,
                                      ringing: ringing,
                                      thinking: _micState == _MicState.thinking,
                                      avatarSize: avatarSize,
                                      glowColor:
                                          MoodGlowService.activeColor.value ==
                                              null
                                          ? null
                                          : MoodGlowService.displayColor(
                                              MoodGlowService
                                                  .activeColor
                                                  .value!,
                                            ),
                                    ),
                                  ),
                                  if (tightUpper)
                                    const SizedBox(height: 4)
                                  else
                                    Spacer(flex: ringing ? 3 : 1),
                                  if (!ringing)
                                    ..._buildInCallMiddle(
                                      compact: compactVisual,
                                    ),
                                  if (!ringing && !tightUpper)
                                    const Spacer(flex: 1)
                                  else
                                    SizedBox(height: compactVisual ? 4 : 10),
                                ];
                                if (!tightUpper) {
                                  return Column(
                                    mainAxisSize: MainAxisSize.max,
                                    children: upperChildren,
                                  );
                                }
                                return SingleChildScrollView(
                                  physics: const ClampingScrollPhysics(),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight: upperBox.maxHeight,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: upperChildren,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        ringing
                            ? _buildRingButtons(compact: compact)
                            : _buildInCallButtons(
                                compact: compact,
                                keyboardOpen: keyboardOpen,
                              ),
                        SizedBox(
                          height: keyboardOpen ? 8 : (compact ? 12 : 20),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool ringing) {
    final bool showStatus =
        ringing || (_statusText.isNotEmpty && _statusText != _idleHint());
    return SizedBox(
      width: double.infinity,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Padding(
            // Reserve the language control's hit area on both sides so a long
            // character name remains visually centred without overlapping it.
            padding: const EdgeInsets.fromLTRB(86, 12, 86, 0),
            child: Column(
              children: [
                Text(
                  widget.characterName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: YanciTheme.headingLarge.copyWith(
                    fontSize: 23,
                    color: _callPrimary,
                  ),
                ),
                const SizedBox(height: 7),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!ringing) ...[
                      Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _micState == _MicState.speaking
                              ? const Color(0xFF4ADE80)
                              : _micState == _MicState.thinking
                              ? _callAccent.withValues(alpha: 0.72)
                              : _micState == _MicState.listening
                              ? _callAccent
                              : _callSecondary.withValues(alpha: 0.45),
                        ),
                      ),
                      Text(
                        _durationText,
                        style: TextStyle(
                          fontSize: 13,
                          color: _callSecondary.withValues(alpha: 0.85),
                          fontFeatures: const [FontFeature.tabularFigures()],
                          fontFamily: YanciTheme.fontFamily,
                        ),
                      ),
                    ],
                    if (!ringing && showStatus)
                      Text(
                        '  ·  ',
                        style: TextStyle(
                          fontSize: 13,
                          color: _callSecondary.withValues(alpha: 0.5),
                        ),
                      ),
                    if (showStatus)
                      Text(
                        _statusText == _idleHint() ? '' : _statusText,
                        style: TextStyle(
                          fontSize: 13,
                          color: _callSecondary.withValues(alpha: 0.85),
                          fontFamily: YanciTheme.fontFamily,
                        ),
                      ),
                    if (!ringing && _lastTurnCacheHit != null) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: _chatLog.isEmpty ? null : _openTranscriptHistory,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            color:
                                (_lastTurnCacheHit!
                                        ? _callAccent
                                        : _callSecondary)
                                    .withValues(alpha: 0.14),
                          ),
                          child: Text(
                            _lastTurnCacheHit!
                                ? (_lastTurnCacheReadTokens > 0
                                      ? '⚡ ${_formatCompactTokens(_lastTurnCacheReadTokens)}'
                                      : '⚡')
                                : '○',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              color: _lastTurnCacheHit!
                                  ? _callAccent
                                  : _callSecondary.withValues(alpha: 0.65),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              fontFamily: YanciTheme.fontFamily,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (!ringing) Positioned(left: 12, top: 0, child: _callLogButton()),
          if (!ringing)
            Positioned(right: 12, top: 0, child: _callSettingsButton()),
        ],
      ),
    );
  }

  /// 左上角通話紀錄入口：隨時點開看完整對話逐字稿。
  Widget _callLogButton() {
    final label = L.get('call_log');
    final enabled = _chatLog.isNotEmpty;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        child: GestureDetector(
          key: const ValueKey('call-log-button'),
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _openTranscriptHistory : null,
          child: SizedBox.square(
            dimension: 44,
            child: Icon(
              Icons.forum_outlined,
              size: 18,
              color: _callSecondary.withValues(alpha: enabled ? 0.68 : 0.28),
            ),
          ),
        ),
      ),
    );
  }

  /// 右上角三條拉桿：聆聽方式、辨識語言、自然電話都收在這裡。
  /// 無底色、無邊框，只有一個淡色小圖示，不跟角色名與字幕搶視線；熱區 44pt。
  Widget _callSettingsButton() {
    final label = L.pick(en: 'Call settings', zhTW: '通話設定', zhCN: '通话设置');
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          key: const ValueKey('call-settings-button'),
          behavior: HitTestBehavior.opaque,
          onTap: _openCallSettings,
          child: SizedBox.square(
            dimension: 44,
            child: Icon(
              Icons.tune_rounded,
              size: 18,
              color: _callSecondary.withValues(alpha: 0.62),
            ),
          ),
        ),
      ),
    );
  }

  /// 通話頁底部面板使用主題面板色，避免動畫背景被即時模糊重繪。
  Future<void> _showCallSheet({required WidgetBuilder builder}) {
    final radius = BorderRadius.vertical(
      top: Radius.circular(YanciTheme.radiusCard),
    );
    if (!_usesCustomCallBackground) {
      return showModalBottomSheet<void>(
        sheetAnimationStyle: holtSheetMotion,
        context: context,
        backgroundColor: YanciTheme.surfacePanel.withValues(alpha: 0.98),
        shape: RoundedRectangleBorder(borderRadius: radius),
        builder: builder,
      );
    }
    return showModalBottomSheet<void>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: YanciTheme.surfacePanel.withValues(alpha: 0.98),
      barrierColor: Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(borderRadius: radius),
      builder: builder,
    );
  }

  void _openCallSettings() {
    _showCallSheet(
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          // 外層 State 改完後同步刷新 sheet。
          Future<void> apply(Future<void> Function() change) async {
            await change();
            if (sheetContext.mounted) setSheetState(() {});
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                L.pick(
                                  en: 'Natural call',
                                  zhTW: '自然電話',
                                  zhCN: '自然电话',
                                ),
                                style: _sheetTitleStyle(),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                L.pick(
                                  en: 'Short turns, about 1–5 sentences, like a real call',
                                  zhTW: '像真的打電話，一次 1–5 句短句',
                                  zhCN: '像真的打电话，一次 1–5 句短句',
                                ),
                                style: _sheetHintStyle(),
                              ),
                            ],
                          ),
                        ),
                        HoltSwitch(
                          key: const ValueKey('call-natural-switch'),
                          value: _naturalCall,
                          activeThumbColor: YanciTheme.accent,
                          activeTrackColor: YanciTheme.accent.withValues(
                            alpha: 0.3,
                          ),
                          onChanged: (v) => apply(() => _setNaturalCall(v)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      L.pick(en: 'Listening', zhTW: '聆聽方式', zhCN: '聆听方式'),
                      style: _sheetTitleStyle(),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final mode in const ['hold', 'auto'])
                          _sheetPill(
                            key: ValueKey('call-mic-mode-$mode'),
                            label: mode == 'hold'
                                ? L.pick(
                                    en: 'Push to talk',
                                    zhTW: '按鍵說話',
                                    zhCN: '按键说话',
                                  )
                                : L.pick(
                                    en: 'Auto listen',
                                    zhTW: '自動聆聽',
                                    zhCN: '自动聆听',
                                  ),
                            icon: mode == 'hold'
                                ? Icons.touch_app_rounded
                                : Icons.graphic_eq_rounded,
                            selected: _micMode == mode,
                            onTap: _micMode == mode
                                ? null
                                : () => apply(_toggleMicMode),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      L.pick(
                        en: 'Recognition language',
                        zhTW: '語音辨識語言',
                        zhCN: '语音识别语言',
                      ),
                      style: _sheetTitleStyle(),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in TtsSettings.sttLocalesFor(
                          cantonese: _cantoneseAvailable,
                        ))
                          _sheetPill(
                            key: ValueKey('call-locale-${entry.$1}'),
                            label: entry.$2,
                            selected: entry.$1 == _sttLocale,
                            onTap: entry.$1 == _sttLocale
                                ? null
                                : () => apply(() => _setSttLocale(entry.$1)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      L.pick(en: 'Common words', zhTW: '常用詞彙', zhCN: '常用词汇'),
                      style: _sheetTitleStyle(),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      L.pick(
                        en: 'Similar-sounding words are recognized as these (Chinese, 2–8 characters). The character name is included automatically.',
                        zhTW: '讀音相近時優先辨識成這些詞（2–8 個漢字）。角色名字會自動加入。',
                        zhCN: '读音相近时优先识别成这些词（2–8 个汉字）。角色名字会自动加入。',
                      ),
                      style: _sheetHintStyle(),
                    ),
                    if (!_asrVocabSupported) ...[
                      const SizedBox(height: 4),
                      Text(
                        L.pick(
                          en: 'Cantonese is not supported yet.',
                          zhTW: '粵語暫時無法支持。',
                          zhCN: '粤语暂时无法支持。',
                        ),
                        key: const ValueKey('call-vocab-cantonese-note'),
                        style: _sheetHintStyle().copyWith(
                          color: YanciTheme.accent.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final term in _asrVocab)
                          _sheetPill(
                            key: ValueKey('call-vocab-$term'),
                            label: term,
                            icon: Icons.close_rounded,
                            selected: false,
                            onTap: () => apply(() => _removeAsrTerm(term)),
                          ),
                        if (_asrVocab.length < AsrVocabularyService.maxTerms)
                          _sheetPill(
                            key: const ValueKey('call-vocab-add'),
                            label: L.pick(en: 'Add', zhTW: '新增', zhCN: '新增'),
                            icon: Icons.add_rounded,
                            selected: false,
                            onTap: () =>
                                apply(() => _promptAddAsrTerm(sheetContext)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _removeAsrTerm(String term) async {
    final next = await AsrVocabularyService.remove(_characterId, term);
    if (mounted) setState(() => _asrVocab = next);
  }

  Future<void> _promptAddAsrTerm(BuildContext sheetContext) async {
    // 不用 TextEditingController：對話框關閉動畫期間 TextField 還在樹上，
    // 立刻 dispose controller 會報錯；用 onChanged 記住文字就夠了。
    var draft = '';
    {
      final input = await showHoltDialog<String>(
        context: sheetContext,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: YanciTheme.surfacePanel,
          title: Text(
            L.pick(en: 'Add common word', zhTW: '新增常用詞彙', zhCN: '新增常用词汇'),
            style: _sheetTitleStyle(),
          ),
          content: TextField(
            autofocus: true,
            onChanged: (v) => draft = v,
            maxLength: AsrVocabularyService.maxTermLength,
            decoration: InputDecoration(
              hintText: L.pick(en: 'e.g. 糯米', zhTW: '例如：糯米', zhCN: '例如：糯米'),
            ),
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(draft),
              child: Text(L.pick(en: 'Add', zhTW: '新增', zhCN: '新增')),
            ),
          ],
        ),
      );
      final term = input?.trim() ?? '';
      if (term.isEmpty) return;
      if (!AsrVocabularyService.isUsableTerm(term)) {
        if (sheetContext.mounted) {
          ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
            SnackBar(
              content: Text(
                L.pick(
                  en: 'Use 2–8 Chinese characters.',
                  zhTW: '請輸入 2–8 個漢字。',
                  zhCN: '请输入 2–8 个汉字。',
                ),
              ),
            ),
          );
        }
        return;
      }
      final next = await AsrVocabularyService.add(_characterId, term);
      if (mounted) setState(() => _asrVocab = next);
    }
  }

  TextStyle _sheetTitleStyle() => TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w600,
    color: YanciTheme.textPrimary.withValues(alpha: 0.88),
    fontFamily: YanciTheme.fontFamily,
  );

  TextStyle _sheetHintStyle() => TextStyle(
    fontSize: 11.5,
    color: YanciTheme.textSecondary.withValues(alpha: 0.75),
    fontFamily: YanciTheme.fontFamily,
  );

  Widget _sheetPill({
    required Key key,
    required String label,
    IconData? icon,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    final accent = YanciTheme.accent;
    final secondary = YanciTheme.textSecondary;
    final color = selected ? accent : secondary.withValues(alpha: 0.8);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.5)
                    : secondary.withValues(alpha: 0.25),
                width: 0.6,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: color,
                    fontFamily: YanciTheme.fontFamily,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 跟著語音逐行顯示的字幕 ──

  /// 一行最多幾個字：中日韓字寬，拉丁字母大約一半寬。
  static const int _captionLineMaxCjk = 16;
  static const int _captionLineMaxLatin = 34;

  /// 取不到音頻長度時的估算語速（每字毫秒）。
  static const int _captionFallbackMsPerChar = 210;

  /// 每行至少停留多久，避免短句一閃而過。
  static const Duration _captionMinLineDuration = Duration(milliseconds: 650);

  void _showSpokenSentence(String rawText, Duration? duration) {
    final text = rawText.replaceAll(TtsService.voiceStripTagRe, '').trim();
    _captionLineTimer?.cancel();
    _captionFollowsAudio = true;
    if (text.isEmpty) return;
    final lines = _splitCaptionLines(text);
    if (lines.isEmpty) return;

    final totalChars = lines.fold<int>(0, (sum, line) => sum + line.length);
    final totalMs = (duration != null && duration > Duration.zero)
        ? duration.inMilliseconds
        : totalChars * _captionFallbackMsPerChar;

    var index = 0;
    void showLine() {
      if (!mounted || _popped) return;
      final line = lines[index];
      setState(() => _liveCharacterCaption = line);
      if (index >= lines.length - 1) return;
      final share = totalChars == 0
          ? totalMs ~/ lines.length
          : (totalMs * line.length / totalChars).round();
      final wait = Duration(
        milliseconds: math.max(share, _captionMinLineDuration.inMilliseconds),
      );
      index++;
      _captionLineTimer = Timer(wait, showLine);
    }

    showLine();
  }

  /// 依子句標點切行，再把太短的合併、太長的硬切，讓每行都是一口氣。
  List<String> _splitCaptionLines(String text) {
    final cjkCount = RegExp(
      r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]',
    ).allMatches(text).length;
    final maxLen = cjkCount * 3 >= text.length
        ? _captionLineMaxCjk
        : _captionLineMaxLatin;

    final clauses = RegExp(r'[^，,、；;：:。！？!?…\n]+[，,、；;：:。！？!?…]*')
        .allMatches(text)
        .map((m) => m.group(0)!.trim())
        .where((clause) => clause.isNotEmpty)
        .toList();

    final lines = <String>[];
    var current = '';
    for (final clause in clauses) {
      var piece = clause;
      while (piece.length > maxLen) {
        if (current.isNotEmpty) {
          lines.add(current);
          current = '';
        }
        lines.add(piece.substring(0, maxLen));
        piece = piece.substring(maxLen).trim();
      }
      if (piece.isEmpty) continue;
      final joiner = maxLen == _captionLineMaxLatin && current.isNotEmpty
          ? ' '
          : '';
      if (current.isNotEmpty &&
          current.length + joiner.length + piece.length <= maxLen) {
        current = '$current$joiner$piece';
      } else {
        if (current.isNotEmpty) lines.add(current);
        current = piece;
      }
    }
    if (current.isNotEmpty) lines.add(current);
    return lines;
  }

  String _lastCompletedSentence(String text) {
    final matches = RegExp(r'[^。！？!?…\n]+[。！？!?…]').allMatches(text);
    if (matches.isEmpty) return '';
    return matches.last.group(0)?.trim() ?? '';
  }

  String _lastCaptionSentence(String text) {
    final completed = _lastCompletedSentence(text);
    if (completed.isNotEmpty) return completed;
    final lines = text
        .split(RegExp(r'[\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    return lines.isEmpty ? text.trim() : lines.last;
  }

  List<Widget> _buildInCallMiddle({required bool compact}) {
    final latestCharacter = _chatLog.reversed
        .where((message) => !message.isUser && !message.isError)
        .map((message) => TtsService.spokenCaption(message.text))
        .firstWhere((text) => text.isNotEmpty, orElse: () => '');
    // 你說話中顯示即時辨識；送出後到角色開口前（思考中）留著那一句。
    final liveUser = _currentTranscript.trim();
    final userCaption = liveUser.isNotEmpty
        ? liveUser
        : _micState == _MicState.thinking
        ? _submittedTranscript.trim()
        : '';
    final isUserCaption = userCaption.isNotEmpty;
    final waitingForVoice =
        !isUserCaption &&
        _captionsEnabled &&
        _captionWaitForAudio &&
        !_captionFollowsAudio &&
        _liveCharacterCaption.isEmpty;
    final caption = isUserCaption
        ? userCaption
        : waitingForVoice
        ? ''
        : _captionsEnabled && _liveCharacterCaption.isNotEmpty
        ? _liveCharacterCaption
        : _captionsEnabled && latestCharacter.isNotEmpty
        ? _lastCaptionSentence(latestCharacter)
        : _idleHint();
    // 使用者字幕用固定 key：即時辨識每 100ms 更新一次，若 key 跟著文字變，
    // AnimatedSwitcher 會不停重播淡入（前 40% 透明），字幕永遠浮不出來。
    final captionKey = isUserCaption
        ? 'user-caption'
        : waitingForVoice
        ? 'waiting-caption'
        : (latestCharacter.isNotEmpty || _liveCharacterCaption.isNotEmpty) &&
              _captionsEnabled
        ? 'character-caption-$caption'
        : 'idle-caption';
    return [
      Semantics(
        button: _chatLog.isNotEmpty,
        label: L.get('call_log'),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _chatLog.isEmpty ? null : _openTranscriptHistory,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? 58 : 66),
            child: Stack(
              fit: StackFit.passthrough,
              clipBehavior: Clip.none,
              children: [
                if (_usesCustomCallBackground && _callBackgroundPreset != null)
                  const Positioned(
                    left: 0,
                    right: 0,
                    top: -_CallCaptionBackdrop.feather,
                    bottom: -_CallCaptionBackdrop.feather,
                    child: _CallCaptionBackdrop(),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 30,
                    vertical: 8,
                  ),
                  child: Center(
                    child: AnimatedSize(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        // 上一句先在前 60% 淡出、下一句在後 60% 淡入並微微上浮，
                        // 中間只重疊一小段，換行快但不糊在一起。
                        switchInCurve: const Interval(
                          0.4,
                          1,
                          curve: Curves.easeOutCubic,
                        ),
                        switchOutCurve: const Interval(
                          0.4,
                          1,
                          curve: Curves.easeInCubic,
                        ),
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.18),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: isUserCaption
                            // 自己說的話：最多露 4 行，跟著最新的字往下捲，
                            // 更早的內容在頂部淡出，可以手動往上捲回去看。
                            ? _UserLiveCaption(
                                key: ValueKey<String>(captionKey),
                                text: caption,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.48,
                                  color: _callSecondary.withValues(alpha: 0.88),
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              )
                            : Text(
                                caption,
                                key: ValueKey<String>(captionKey),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  height: 1.48,
                                  color: _callPrimary.withValues(
                                    alpha: captionKey == 'idle-caption'
                                        ? 0.58
                                        : 0.88,
                                  ),
                                  fontFamily: YanciTheme.fontFamily,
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
      if (_micState == _MicState.speaking) ...[
        const SizedBox(height: 8),
        _HoldToInterruptPill(
          accent: _callAccent,
          primary: _callPrimary,
          label: L.pick(en: 'Hold to interrupt', zhTW: '長按打斷', zhCN: '长按打断'),
          onInterrupted: _interrupt,
        ),
      ],
    ];
  }

  String _formatCompactTokens(int tokens) {
    if (tokens >= 1000) {
      return '${(tokens / 1000).toStringAsFixed(1)}k';
    }
    return '$tokens';
  }

  Widget _buildLiveSearchNotice() {
    final query = _liveSearchNoticeQuery;
    if (query == null || query.isEmpty) return const SizedBox.shrink();
    final count = _liveSearchNoticeEntries.length;
    final label = count > 0
        ? L.pick(
            en: 'Recalled "$query" · $count match${count == 1 ? '' : 'es'}',
            zhTW: '回想了「$query」· 找到 $count 條',
            zhCN: '回想了“$query”· 找到 $count 条',
          )
        : L.pick(
            en: 'Searched "$query" · no matches',
            zhTW: '查了「$query」· 沒找到相關紀錄',
            zhCN: '查了“$query”· 没找到相关记录',
          );
    return GestureDetector(
      onTap: () => _openCallSearchDetailSheet(query, _liveSearchNoticeEntries),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: YanciTheme.surfacePanel.withValues(
            alpha: YanciTheme.isDark ? 0.72 : 0.84,
          ),
          border: Border.all(
            color: _callAccent.withValues(alpha: 0.32),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.manage_search_rounded, size: 14, color: _callAccent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: _callPrimary.withValues(alpha: 0.9),
                  fontFamily: YanciTheme.fontFamily,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              L.pick(en: 'Details', zhTW: '查看', zhCN: '查看'),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: _callAccent,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openCallSearchDetailSheet(String query, List<String> entries) {
    _showCallSheet(
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.62,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.manage_search_rounded,
                      size: 16,
                      color: YanciTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        L.pick(
                          en: 'Cross-window recall: "$query"',
                          zhTW: '跨窗口／群聊查詢：「$query」',
                          zhCN: '跨窗口／群聊查询：“$query”',
                        ),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: YanciTheme.textPrimary,
                          fontFamily: YanciTheme.fontFamily,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (entries.isEmpty)
                  Text(
                    L.pick(
                      en: 'No matching past messages were found.',
                      zhTW: '沒有找到相符的過往對話。',
                      zhCN: '没有找到相符的过往对话。',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: YanciTheme.textSecondary,
                      fontFamily: YanciTheme.fontFamily,
                    ),
                  )
                else
                  for (final line in entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: YanciTheme.accent.withValues(alpha: 0.08),
                          border: Border.all(
                            color: YanciTheme.accent.withValues(alpha: 0.18),
                          ),
                        ),
                        child: Text(
                          line,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: YanciTheme.textPrimary.withValues(
                              alpha: 0.88,
                            ),
                            fontFamily: YanciTheme.fontFamily,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openCallThinkingSheet(String thinking) {
    _showCallSheet(
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.62,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.psychology_alt_outlined,
                      size: 16,
                      color: YanciTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      L.pick(
                        en: 'Thinking process',
                        zhTW: '通話思考過程',
                        zhCN: '通话思考过程',
                      ),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: YanciTheme.textPrimary,
                        fontFamily: YanciTheme.fontFamily,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SelectableText(
                  thinking,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: YanciTheme.textPrimary.withValues(alpha: 0.86),
                    fontFamily: YanciTheme.fontFamily,
                  ),
                  selectionControls: steadySelectionControls,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveMemoryNotice() {
    final entries = _liveMemoryNoticeEntries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final headline = entries.first;
    final extra = entries.length > 1 ? ' (+${entries.length - 1})' : '';
    return GestureDetector(
      onTap: () => _openCallMemoryDetailSheet(entries),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: YanciTheme.surfacePanel.withValues(
            alpha: YanciTheme.isDark ? 0.72 : 0.84,
          ),
          border: Border.all(
            color: _callAccent.withValues(alpha: 0.32),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 14, color: _callAccent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '$headline$extra',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: _callPrimary.withValues(alpha: 0.9),
                  fontFamily: YanciTheme.fontFamily,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              L.pick(en: 'Details', zhTW: '查看', zhCN: '查看'),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: _callAccent,
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openCallMemoryDetailSheet(List<String> entries) {
    _showCallSheet(
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 16,
                    color: YanciTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    L.pick(
                      en: 'Call memory recorded',
                      zhTW: '通話記憶紀錄',
                      zhCN: '通话记忆记录',
                    ),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: YanciTheme.textPrimary,
                      fontFamily: YanciTheme.fontFamily,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final line in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: YanciTheme.accent.withValues(alpha: 0.08),
                      border: Border.all(
                        color: YanciTheme.accent.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Text(
                      line,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: YanciTheme.textPrimary.withValues(alpha: 0.88),
                        fontFamily: YanciTheme.fontFamily,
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

  void _openTranscriptHistory() {
    _showCallSheet(
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.62,
          ),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            itemCount: _chatLog.length,
            itemBuilder: (_, index) => _buildLogItem(_chatLog[index]),
          ),
        ),
      ),
    );
  }

  // ── 來電按鈕列：拒接（紅）← → 接聽（綠，脈動）──
  // 接聽後：接聽鍵淡出，紅鍵滑到中央變掛斷
  Widget _buildRingButtons({required bool compact}) {
    final red = CallPalette.hangupRed;
    final green = CallPalette.answerGreen;
    return SizedBox(
      height: compact ? 96 : 118,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 拒接/掛斷（紅）：接聽後滑到中央
          AnimatedAlign(
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            alignment: _accepted ? Alignment.center : const Alignment(-0.55, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CallActionButton(
                  icon: Icons.call_end_rounded,
                  color: red,
                  size: compact ? 58 : 68,
                  semanticLabel: L.get('call_hangup'),
                  onTap: _accepted ? _endCall : _declineCall,
                ),
                const SizedBox(height: 8),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _accepted ? 0 : 1,
                  child: Text(
                    L.get('call_hangup'),
                    style: TextStyle(
                      fontSize: 12,
                      color: YanciTheme.textSecondary.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 接聽（綠，響鈴時脈動）：接聽後縮小淡出
          AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            alignment: const Alignment(0.55, 0),
            child: AnimatedScale(
              duration: const Duration(milliseconds: 280),
              scale: _accepted ? 0.0 : 1.0,
              curve: Curves.easeInBack,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 220),
                opacity: _accepted ? 0 : 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ScaleTransition(
                      scale: _acceptPulse,
                      child: CallActionButton(
                        icon: Icons.call_rounded,
                        color: green,
                        size: compact ? 58 : 68,
                        semanticLabel: L.get('call_accept'),
                        onTap: _acceptCall,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      L.get('call_accept'),
                      style: TextStyle(
                        fontSize: 12,
                        color: YanciTheme.textSecondary.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 通話中底部控制區 ──
  // 預設為語音通話模式：上排（字幕 ｜ 麥克風 ｜ 打字），下排（掛斷，居中）
  // 點擊「打字」後切換為對話框同款磨砂玻璃輸入框，左側附帶一鍵切回語音按鈕。
  Widget _buildInCallButtons({
    required bool compact,
    required bool keyboardOpen,
  }) {
    final red = CallPalette.hangupRed;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_textInputMode) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildInlineCallInputBar(
            compact: compact,
            reduceMotion: reduceMotion,
          ),
          if (!keyboardOpen) ...[
            SizedBox(height: compact ? 14 : 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _callControlSlot(
                  width: 78,
                  label: L.pick(en: 'Voice', zhTW: '語音', zhCN: '语音'),
                  child: CallActionButton(
                    icon: Icons.mic_none_rounded,
                    color: _callAccent,
                    outlined: true,
                    size: compact ? 48 : 52,
                    semanticLabel: L.pick(
                      en: 'Switch to voice',
                      zhTW: '切回語音',
                      zhCN: '切回语音',
                    ),
                    onTap: _exitTextInputMode,
                  ),
                ),
                SizedBox(width: compact ? 18 : 28),
                _callControlSlot(
                  width: 78,
                  label: L.pick(en: 'Subtitles', zhTW: '字幕', zhCN: '字幕'),
                  child: CallActionButton(
                    icon: _captionsEnabled
                        ? Icons.closed_caption_rounded
                        : Icons.closed_caption_off_rounded,
                    color: _callAccent,
                    outlined: !_captionsEnabled,
                    size: compact ? 48 : 52,
                    semanticLabel: L.pick(
                      en: 'Subtitles',
                      zhTW: '字幕',
                      zhCN: '字幕',
                    ),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _captionsEnabled = !_captionsEnabled);
                    },
                  ),
                ),
                SizedBox(width: compact ? 18 : 28),
                _callControlSlot(
                  width: 78,
                  label: L.get('call_hangup'),
                  child: CallActionButton(
                    icon: Icons.call_end_rounded,
                    color: red,
                    size: compact ? 48 : 52,
                    semanticLabel: L.get('call_hangup'),
                    onTap: _endCall,
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _callControlSlot(
              width: 82,
              label: L.pick(en: 'Subtitles', zhTW: '字幕', zhCN: '字幕'),
              child: CallActionButton(
                icon: _captionsEnabled
                    ? Icons.closed_caption_rounded
                    : Icons.closed_caption_off_rounded,
                color: _callAccent,
                outlined: !_captionsEnabled,
                size: 52,
                semanticLabel: L.pick(en: 'Subtitles', zhTW: '字幕', zhCN: '字幕'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _captionsEnabled = !_captionsEnabled);
                },
              ),
            ),
            SizedBox(width: compact ? 16 : 26),
            _callControlSlot(
              width: 96,
              label: _micMode == 'hold'
                  ? L.get('call_mode_hold')
                  : (_muted ? L.get('call_unmute') : L.get('call_mute')),
              child: _buildMicControl(compact: compact),
            ),
            SizedBox(width: compact ? 16 : 26),
            _callControlSlot(
              width: 82,
              label: L.pick(en: 'Type', zhTW: '打字', zhCN: '打字'),
              child: CallActionButton(
                key: const ValueKey('call-type-button'),
                icon: Icons.keyboard_alt_outlined,
                color: _callAccent,
                outlined: true,
                size: 52,
                semanticLabel: L.pick(
                  en: 'Type a message',
                  zhTW: '打字輸入',
                  zhCN: '打字输入',
                ),
                onTap: _enterTextInputMode,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 18 : 28),
        CallActionButton(
          icon: Icons.call_end_rounded,
          color: red,
          size: compact ? 54 : 60,
          semanticLabel: L.get('call_hangup'),
          onTap: _endCall,
        ),
      ],
    );
  }

  /// 進入通話打字模式：暫停麥克風自動聆聽，避免收音與打字互搶字幕。
  void _enterTextInputMode() {
    HapticFeedback.selectionClick();
    _autoListenRestartTimer?.cancel();
    _autoListenRestartTimer = null;
    _autoNoSpeechTimer?.cancel();
    _autoNoSpeechTimer = null;
    _autoSpeechSilenceTimer?.cancel();
    _autoSpeechSilenceTimer = null;
    _sttStopFallback?.cancel();
    _sttStopFallback = null;
    if (LocalAsrService.instance.isListening) {
      unawaited(LocalAsrService.instance.cancelRecognition());
    }
    if (_speech.isListening) {
      unawaited(_speech.stop());
    }
    _clearCapturedTranscript();
    setState(() {
      _textInputMode = true;
      if (_micState == _MicState.listening) {
        _micState = _MicState.idle;
        _statusText = _idleHint();
      }
      _userMicLevel.value = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _textInputMode) {
        _typedInputFocusNode.requestFocus();
      }
    });
  }

  /// 切回語音通話模式：收起鍵盤，若為自動聆聽模式則恢復聆聽。
  void _exitTextInputMode() {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    setState(() => _textInputMode = false);
    if (_micMode == 'auto' && !_muted && _micState == _MicState.idle) {
      _maybeRestartAutoListen();
    }
  }

  /// 參考對話頁 InputBar 的磨砂玻璃圓角輸入框：
  /// 在通話畫面直接輸入文字送出，角色仍以語音（TTS）＋即時字幕回覆。
  Widget _buildInlineCallInputBar({
    required bool compact,
    required bool reduceMotion,
  }) {
    const double radius = 26.0;
    final isThinking = _micState == _MicState.thinking || _sendingUserTurn;
    final hasCustomBg = _usesCustomCallBackground;
    final palette = _callForeground;
    final inputBarBg = YanciTheme.glassInputBg;
    final inputBarText = hasCustomBg ? _callPrimary : YanciTheme.textOnBubble;
    final inputBarBorder = YanciTheme.glassBorder;
    final isDarkGlass = hasCustomBg
        ? (palette?.dominant ?? inputBarBg).computeLuminance() < 0.42
        : YanciTheme.isDark;
    final keyboardAppearance = isDarkGlass ? Brightness.dark : Brightness.light;
    final useNativeGlass =
        !GlassSurface.lowPower.value && GlassSurface.canUseNativeIosGlass;
    final glassFillColor = GlassSurface.lowPower.value
        ? inputBarBg.withValues(alpha: math.max(inputBarBg.a, 0.86))
        : useNativeGlass
        ? inputBarBg.withValues(
            alpha: math.min(inputBarBg.a, isDarkGlass ? 0.24 : 0.22),
          )
        : inputBarBg.withValues(
            alpha: hasCustomBg
                ? inputBarBg.a.clamp(0.42, 0.62)
                : (isDarkGlass ? 0.46 : 0.56),
          );
    final rimColor = Color.lerp(
      inputBarBorder,
      Colors.white.withValues(alpha: isDarkGlass ? 0.16 : 0.44),
      0.35,
    )!;

    final surfaceBody = Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
      decoration: BoxDecoration(
        color: glassFillColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: rimColor, width: 0.7),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 40,
              height: 44,
              child: IconButton(
                key: const ValueKey('call-switch-voice-button'),
                tooltip: L.pick(
                  en: 'Switch to voice',
                  zhTW: '切回語音',
                  zhCN: '切回语音',
                ),
                padding: EdgeInsets.zero,
                onPressed: _exitTextInputMode,
                icon: Icon(
                  Icons.mic_none_rounded,
                  size: 20,
                  color: inputBarText.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Center(
                child: TextField(
                  key: const ValueKey('call-type-field'),
                  controller: _typedInputController,
                  focusNode: _typedInputFocusNode,
                  keyboardAppearance: keyboardAppearance,
                  minLines: 1,
                  maxLines: 3,
                  textAlignVertical: TextAlignVertical.center,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) {
                    if (!isThinking) _submitTypedInput();
                  },
                  style: YanciTheme.bodyText.copyWith(color: inputBarText),
                  decoration: InputDecoration(
                    hintText: isThinking
                        ? L.pick(
                            en: 'Waiting for reply…',
                            zhTW: '對方正在思考…',
                            zhCN: '对方正在思考…',
                          )
                        : L.pick(
                            en: 'Type text for voice reply…',
                            zhTW: '輸入文字，對方將用語音回覆…',
                            zhCN: '输入文字，对方将用语音回复…',
                          ),
                    hintMaxLines: 1,
                    hintStyle: YanciTheme.bodyText.copyWith(
                      color: inputBarText.withValues(alpha: 0.42),
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedBuilder(
              animation: _typedInputController,
              builder: (_, _) {
                final hasText = _typedInputController.text.trim().isNotEmpty;
                final canSend = hasText && !isThinking;
                return GestureDetector(
                  key: const ValueKey('call-type-send'),
                  onTap: canSend ? _submitTypedInput : null,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: AnimatedContainer(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: YanciTheme.accent.withValues(
                            alpha: canSend ? 0.90 : 0.28,
                          ),
                          shape: BoxShape.circle,
                          boxShadow: canSend
                              ? [
                                  BoxShadow(
                                    color: YanciTheme.accent.withValues(
                                      alpha: 0.26,
                                    ),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 19,
                          color: Colors.white.withValues(
                            alpha: canSend ? 0.98 : 0.65,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: isDarkGlass ? 0.28 : 0.08,
                ),
                blurRadius: 18,
                spreadRadius: 0.5,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: useNativeGlass
                ? Stack(
                    fit: StackFit.passthrough,
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: UiKitView(
                            viewType: 'com.yanci.holt/native_glass_view',
                            hitTestBehavior:
                                PlatformViewHitTestBehavior.transparent,
                            creationParams: <String, Object>{
                              'isDark': isDarkGlass,
                              'cornerRadius': radius,
                            },
                            creationParamsCodec: const StandardMessageCodec(),
                          ),
                        ),
                      ),
                      surfaceBody,
                    ],
                  )
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                    child: surfaceBody,
                  ),
          ),
        ),
      ),
    );
  }

  /// 通話中直接打字送出：和語音說話走同一條管線，對方照樣用語音回覆。
  /// 對方仍在思考時禁止重複送出，並清理舊字幕計時器避免字幕混亂。
  void _submitTypedInput() {
    if (_micState == _MicState.thinking || _sendingUserTurn) return;
    final typed = _typedInputController.text.trim();
    if (typed.isEmpty || !mounted || _popped) return;
    HapticFeedback.selectionClick();
    _typedInputController.clear();
    // 對方正在說就先停下來聽；並清空舊字幕與計時器，避免新舊字幕疊加。
    _interrupt();
    _captionLineTimer?.cancel();
    _captionLineTimer = null;
    _clearCapturedTranscript();
    _submittedTranscript = typed;
    setState(() {
      _liveCharacterCaption = '';
      _captionFollowsAudio = false;
      _captionWaitForAudio = false;
      _micState = _MicState.thinking;
      _statusText = L.get('call_thinking');
    });
    unawaited(_sendToAI(typed));
  }

  Widget _callControlSlot({
    required String label,
    required Widget child,
    double width = 84,
  }) {
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: _callSecondary.withValues(alpha: 0.78),
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMicControl({required bool compact}) {
    final listening = _micState == _MicState.listening;
    final size = compact ? 64.0 : 70.0;
    final button = ValueListenableBuilder<double>(
      valueListenable: _userMicLevel,
      builder: (context, level, child) {
        final halo = listening ? level.clamp(0.0, 1.0) : 0.0;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          width: size + halo * 14,
          height: size + halo * 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: halo <= 0
                ? null
                : [
                    BoxShadow(
                      color: _callAccent.withValues(alpha: 0.12 + halo * 0.18),
                      blurRadius: 8 + halo * 14,
                      spreadRadius: halo * 4,
                    ),
                  ],
          ),
          alignment: Alignment.center,
          child: child,
        );
      },
      child: CallActionButton(
        icon: _micMode == 'auto' && _muted
            ? Icons.mic_off_rounded
            : listening
            ? Icons.mic_rounded
            : Icons.mic_none_rounded,
        color: _muted ? _callSecondary : _callAccent,
        outlined: !listening && !_muted,
        size: size,
        semanticLabel: _micMode == 'hold'
            ? L.get('call_mode_hold')
            : (_muted ? L.get('call_unmute') : L.get('call_mute')),
        onTap: _micMode == 'auto' ? _toggleMute : () {},
      ),
    );
    if (_micMode != 'hold') return button;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _onMicDown(),
      onPointerUp: (_) => _onMicUp(),
      onPointerCancel: (_) => _onMicUp(),
      child: IgnorePointer(child: button),
    );
  }

  Widget _buildLogItem(_CallMessage msg) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 20),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: msg.isError
                  ? CallPalette.hangupRed.withValues(alpha: 0.14)
                  : msg.isUser
                  ? YanciTheme.userBubble.withValues(alpha: 0.35)
                  : YanciTheme.accent.withValues(alpha: 0.14),
            ),
            child: Text(
              msg.isUser ? L.get('call_pronoun_me') : L.get('call_pronoun_her'),
              style: TextStyle(
                fontSize: 10,
                color: msg.isUser
                    ? YanciTheme.textSecondary
                    : YanciTheme.accent,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  msg.isUser ? msg.text : TtsService.spokenCaption(msg.text),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    fontFamily: YanciTheme.fontFamily,
                    color: msg.isError
                        ? CallPalette.hangupRed.withValues(alpha: 0.85)
                        : YanciTheme.textPrimary.withValues(
                            alpha: msg.isUser ? 0.65 : 0.85,
                          ),
                  ),
                ),
                if (!msg.isError) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _buildLogMetaChip(
                        label: msg.inCachePrefix
                            ? L.pick(
                                en: '⚡ Cached',
                                zhTW: '⚡ 已快取',
                                zhCN: '⚡ 已缓存',
                              )
                            : (!msg.isUser && msg.cacheHit)
                            ? (msg.cacheReadTokens > 0
                                  ? L.pick(
                                      en: '⚡ Hit ${_formatCompactTokens(msg.cacheReadTokens)}',
                                      zhTW:
                                          '⚡ 命中 ${_formatCompactTokens(msg.cacheReadTokens)}',
                                      zhCN:
                                          '⚡ 命中 ${_formatCompactTokens(msg.cacheReadTokens)}',
                                    )
                                  : L.pick(
                                      en: '⚡ Cache hit',
                                      zhTW: '⚡ 命中快取',
                                      zhCN: '⚡ 命中缓存',
                                    ))
                            : L.pick(
                                en: '○ Uncached',
                                zhTW: '○ 未快取',
                                zhCN: '○ 未缓存',
                              ),
                        highlight:
                            msg.inCachePrefix || (!msg.isUser && msg.cacheHit),
                      ),
                      if (msg.interrupted)
                        _buildLogMetaChip(
                          label: L.pick(
                            en: 'Interrupted',
                            zhTW: '已打斷',
                            zhCN: '已打断',
                          ),
                          warning: true,
                        ),
                      if (msg.thinking.isNotEmpty)
                        GestureDetector(
                          onTap: () => _openCallThinkingSheet(msg.thinking),
                          child: _buildLogMetaChip(
                            label: L.pick(
                              en: '💭 Thinking',
                              zhTW: '💭 思考過程',
                              zhCN: '💭 思考过程',
                            ),
                            highlight: true,
                          ),
                        ),
                      if (msg.searchQuery != null &&
                          msg.searchQuery!.isNotEmpty)
                        GestureDetector(
                          onTap: () => _openCallSearchDetailSheet(
                            msg.searchQuery!,
                            msg.searchEntries,
                          ),
                          child: _buildLogMetaChip(
                            label: L.pick(
                              en: '🔍 ${msg.searchQuery} (${msg.searchEntries.length})',
                              zhTW:
                                  '🔍 ${msg.searchQuery}（${msg.searchEntries.length}）',
                              zhCN:
                                  '🔍 ${msg.searchQuery}（${msg.searchEntries.length}）',
                            ),
                            highlight: true,
                          ),
                        ),
                    ],
                  ),
                ],
                if (msg.memoryEntries.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: () => _openCallMemoryDetailSheet(msg.memoryEntries),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: YanciTheme.accent.withValues(alpha: 0.08),
                        border: Border.all(
                          color: YanciTheme.accent.withValues(alpha: 0.2),
                          width: 0.7,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final line in msg.memoryEntries)
                            Text(
                              line,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.4,
                                color: YanciTheme.textSecondary,
                                fontFamily: YanciTheme.fontFamily,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogMetaChip({
    required String label,
    bool highlight = false,
    bool warning = false,
  }) {
    final color = warning
        ? CallPalette.hangupRed
        : highlight
        ? YanciTheme.accent
        : YanciTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: highlight || warning ? 0.12 : 0.08),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: color.withValues(alpha: highlight || warning ? 0.92 : 0.72),
          fontFamily: YanciTheme.fontFamily,
        ),
      ),
    );
  }
}

class _CallCaptionBackdrop extends StatelessWidget {
  const _CallCaptionBackdrop();

  /// 柔光漸層往字幕上下各多鋪這麼高，自然羽化融入背景，不會出現硬邊、錯位或重繪閃爍。
  static const double feather = 28;

  @override
  Widget build(BuildContext context) {
    final tint = YanciTheme.surfacePanel.withValues(
      alpha: YanciTheme.isDark ? 0.36 : 0.44,
    );
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stop = (feather / math.max(1.0, constraints.maxHeight))
              .clamp(0.15, 0.45)
              .toDouble();
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.transparent,
                  tint,
                  tint,
                  Colors.transparent,
                ],
                stops: <double>[0, stop, 1 - stop, 1],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 使用者即時辨識字幕：短的時候照常置中；超過 [maxVisibleLines] 行就變成
/// 固定高度、貼底捲動的小窗，頂部淡出，往上滑可以看前面說了什麼。
class _UserLiveCaption extends StatelessWidget {
  const _UserLiveCaption({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  static const int maxVisibleLines = 4;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final body = Text(text, textAlign: TextAlign.center, style: style);
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textAlign: TextAlign.center,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final lineCount = painter.computeLineMetrics().length;
        final lineHeight = painter.preferredLineHeight;
        painter.dispose();
        if (lineCount <= maxVisibleLines) return body;
        return SizedBox(
          height: lineHeight * maxVisibleLines,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Colors.transparent, Colors.white],
              stops: <double>[0, 0.3],
            ).createShader(bounds),
            child: SingleChildScrollView(
              // reverse：永遠貼著最新的字，不用自己算捲動位置。
              reverse: true,
              physics: const ClampingScrollPhysics(),
              child: SizedBox(width: double.infinity, child: body),
            ),
          ),
        );
      },
    );
  }
}

class _PendingAssistantTurn {
  final int serial;
  final String fullText;
  final String thinking;
  final int cacheRead;
  final String providerName;
  final String model;
  final String memoryLog;
  final List<String> memoryEntries;
  final List<String> proposalIds;
  final String? searchQuery;
  final List<String> searchEntries;
  bool committed = false;

  _PendingAssistantTurn({
    required this.serial,
    required this.fullText,
    this.thinking = '',
    required this.cacheRead,
    required this.providerName,
    required this.model,
    required this.memoryLog,
    required this.memoryEntries,
    required this.proposalIds,
    this.searchQuery,
    this.searchEntries = const <String>[],
  });
}

class _CallMessage {
  final String text;
  final bool isUser;
  final bool isError;
  final bool cacheHit;
  final int cacheReadTokens;
  bool inCachePrefix = false;
  final bool interrupted;
  final List<String> memoryEntries;
  final String thinking;
  final String? searchQuery;
  final List<String> searchEntries;

  _CallMessage({
    required this.text,
    required this.isUser,
    this.isError = false,
    this.cacheHit = false,
    this.cacheReadTokens = 0,
    this.interrupted = false,
    this.memoryEntries = const <String>[],
    this.thinking = '',
    this.searchQuery,
    this.searchEntries = const <String>[],
  });
}

/// 防誤觸打斷膠囊：需按住 420ms 填滿進度條才觸發打斷，輕點誤觸不會切斷角色講話。
class _HoldToInterruptPill extends StatefulWidget {
  const _HoldToInterruptPill({
    required this.accent,
    required this.primary,
    required this.label,
    required this.onInterrupted,
  });

  final Color accent;
  final Color primary;
  final String label;
  final VoidCallback onInterrupted;

  @override
  State<_HoldToInterruptPill> createState() => _HoldToInterruptPillState();
}

class _HoldToInterruptPillState extends State<_HoldToInterruptPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _triggered = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 420),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && !_triggered) {
            _triggered = true;
            widget.onInterrupted();
          }
        });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startHold() {
    _triggered = false;
    HapticFeedback.selectionClick();
    _controller.forward(from: _controller.value);
  }

  void _cancelHold() {
    if (_triggered) return;
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _startHold(),
      onPointerUp: (_) => _cancelHold(),
      onPointerCancel: (_) => _cancelHold(),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final progress = _controller.value;
          return ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    color: YanciTheme.surfacePanel.withValues(
                      alpha: YanciTheme.isDark ? 0.52 : 0.68,
                    ),
                    border: Border.all(
                      color: widget.accent.withValues(
                        alpha: 0.25 + progress * 0.45,
                      ),
                      width: 0.85,
                    ),
                  ),
                  child: child,
                ),
                if (progress > 0)
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: widget.accent.withValues(alpha: 0.24),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.pan_tool_alt_outlined,
              size: 13.5,
              color: widget.primary.withValues(alpha: 0.8),
            ),
            const SizedBox(width: 6),
            Text(
              widget.label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: widget.primary.withValues(alpha: 0.85),
                fontFamily: YanciTheme.fontFamily,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
