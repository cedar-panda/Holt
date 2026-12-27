import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:audioplayers/audioplayers.dart';
import '../memory/database.dart';
import '../models/message_extras.dart';
import 'api_adapter.dart';
import 'protocol_tags.dart';
import 'tts_synthesizer.dart';
import '../utils/app_directories.dart';
import '../utils/mp3_duration.dart';

/// TTS 播放狀態
enum TtsState { idle, connecting, playing }

/// TTS 統一服務 — OpenAI + ElevenLabs
class TtsService {
  static final AudioPlayer _player = AudioPlayer();
  static bool _listenerBound = false;

  /// 三態通知 — idle → connecting → playing → idle
  static final ValueNotifier<TtsState> stateNotifier = ValueNotifier(
    TtsState.idle,
  );

  /// 當前正在播放的訊息 ID（用來讓特定氣泡高亮）
  static final ValueNotifier<String?> playingMessageId = ValueNotifier(null);

  // 向下相容
  static final ValueNotifier<bool> playingNotifier = _PlayingProxy();

  static bool get isPlaying => stateNotifier.value == TtsState.playing;
  static bool get isConnecting => stateNotifier.value == TtsState.connecting;

  static void _ensureListener() {
    if (_listenerBound) return;
    _listenerBound = true;
    // 只聽「自然播完」。不聽 stopped：換下一段時舊那段的 stopped 會晚到，
    // 把新那段剛設好的狀態洗掉。
    _player.onPlayerComplete.listen((_) {
      if (isPlaying) _goIdle();
    });
  }

  /// 每次要播東西就換一張新票。合成要等好幾秒，等到時票已經不是最新的，
  /// 就代表使用者改播別的或按了停止，那段聲音不能再放出來。
  static int _ticket = 0;

  /// 播放與停止排隊做，不然兩段前後腳載入會互相蓋掉。
  static Future<void> _playerQueue = Future<void>.value();

  static Future<void> _onPlayer(Future<void> Function() action) {
    final result = _playerQueue.then((_) => action());
    // 這次的錯誤由呼叫端處理，隊伍要繼續走。
    _playerQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  static void _goIdle() {
    stateNotifier.value = TtsState.idle;
    playingMessageId.value = null;
  }

  static int _beginRequest(String? id) {
    final ticket = ++_ticket;
    if (isPlaying) unawaited(_onPlayer(_player.stop));
    stateNotifier.value = TtsState.connecting;
    playingMessageId.value = id;
    return ticket;
  }

  static Future<void> _play(int ticket, String path) => _onPlayer(() async {
    if (ticket != _ticket) return;
    stateNotifier.value = TtsState.playing;
    await _player.play(DeviceFileSource(path));
  });

  static void _failRequest(int ticket) {
    if (ticket == _ticket) _goIdle();
  }

  /// 朗讀文字（帶訊息 ID 用於 UI 高亮）
  /// [conversationId] / [conversationTitle] 用於語音庫標注來源
  static Future<void> speak(
    String text, {
    String? messageId,
    String? conversationId,
    String? conversationTitle,
    String? characterId,
  }) async {
    _ensureListener();

    if (text.isEmpty || !hasSpeakableContent(text)) return;
    if (isPlaying || isConnecting) {
      await stop();
      return;
    }

    final ticket = _beginRequest(messageId);
    try {
      // ═══ 緩存命中 → 直接播本地文件 ═══
      final cachedPath = messageId == null
          ? null
          : await DatabaseHelper.getVoicePathByMessageId(
              messageId,
              name: voiceName(text),
            );
      if (cachedPath != null) {
        await _play(ticket, cachedPath);
        return;
      }

      // 供應商請求在 [TtsSynthesizer]（與通話共用），這裡只管播放狀態。
      final config = await TtsSynthesizer.resolve(characterId: characterId);
      final bytes = await TtsSynthesizer.synthesize(
        config,
        text,
        characterId: characterId,
        recordUsage: true,
      );

      // 只寫一份：直接播語音庫裡那個檔。舊版另外寫一份 tmp/tts_*.mp3
      // 播完從不刪，每次朗讀都多佔一份。語音庫存失敗才退回暫存檔。
      unawaited(_purgeLegacyTempAudio());
      final playPath =
          await _saveToLibrary(
            bytes,
            text,
            messageId: messageId,
            conversationId: conversationId,
            conversationTitle: conversationTitle,
            characterId: characterId,
          ) ??
          await _writeTempAudio(bytes);

      await _play(ticket, playPath);
    } catch (_) {
      _failRequest(ticket);
      rethrow;
    }
  }

  /// 保存語音 bytes 到語音庫（通話管線也用）
  static Future<void> saveBytesToLibrary(
    Uint8List bytes,
    String text, {
    String? messageId,
    String? conversationId,
    String? conversationTitle,
    String? characterId,
  }) => _saveToLibrary(
    bytes,
    text,
    messageId: messageId,
    conversationId: conversationId,
    conversationTitle: conversationTitle,
    characterId: characterId,
  );

  // ═══════════════════════════════════════════
  //  氣泡內嵌語音條（背景預合成 / 點播快取 / 單獨收藏）
  // ═══════════════════════════════════════════

  /// 正在合成的語音條；畫面用它決定要不要轉圈。
  static final ValueNotifier<Set<String>> generatingStrips =
      ValueNotifier<Set<String>>(const <String>{});

  /// 同一條同時只合成一次，預載與點播共用結果。
  static final Map<String, Future<String>> _stripJobs =
      <String, Future<String>>{};

  static Future<Directory> _voiceStripCacheDir() async {
    final appDir = await getAppDocumentsDirectory();
    final cacheDir = Directory('${appDir.path}/voice_strip_cache');
    if (!await cacheDir.exists()) await cacheDir.create(recursive: true);
    return cacheDir;
  }

  static Future<({String text, TtsVoiceConfig config})?> _prepareVoiceStrip(
    String text, {
    String? characterId,
  }) async {
    final config = await TtsSynthesizer.resolve(characterId: characterId);
    final clean = extractSpeechContent(
      config.keepsAudioTags ? text : text.replaceAll(voiceStripTagRe, ''),
      keepAudioTags: config.keepsAudioTags,
    );
    return hasSpeakableContent(clean) ? (text: clean, config: config) : null;
  }

  /// 這條語音的音檔；沒有就合成。檔名帶文字的雜湊：重新生成的回覆訊息 id
  /// 不變，只認 id 會播到上一版的聲音。
  static Future<String> _voiceStripAudio(
    String clean, {
    required String stripKey,
    required TtsVoiceConfig config,
    String? characterId,
  }) => _stripJobs.putIfAbsent('$stripKey\n$clean', () async {
    try {
      final cacheDir = await _voiceStripCacheDir();
      final safeKey = stripKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final textHash = md5.convert(utf8.encode(clean)).toString();
      final file = File('${cacheDir.path}/${safeKey}_$textHash.mp3');
      if (await file.exists()) return file.path;

      // 以前短標籤會先被剝掉才合成；那些音檔照用，不重花錢合成。
      final untagged = extractSpeechContent(clean.replaceAll(audioTagRe, ''));
      if (untagged != clean) {
        final hash = md5.convert(utf8.encode(untagged)).toString();
        final old = File('${cacheDir.path}/${safeKey}_$hash.mp3');
        if (await old.exists()) return old.path;
      }

      // 舊版檔名沒有雜湊：第一次用到時改名認領，不必重花錢合成。
      final legacy = File('${cacheDir.path}/$safeKey.mp3');
      if (!audioTagRe.hasMatch(clean) && await legacy.exists()) {
        await legacy.rename(file.path);
        return file.path;
      }
      final saved = await DatabaseHelper.getVoicePathByMessageId(
        stripKey,
        name: voiceName(clean),
      );
      if (saved != null) return saved;

      generatingStrips.value = <String>{...generatingStrips.value, stripKey};
      final bytes = await TtsSynthesizer.synthesize(
        config,
        clean,
        characterId: characterId,
        recordUsage: true,
      );
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } finally {
      _stripJobs.remove('$stripKey\n$clean');
      generatingStrips.value = <String>{...generatingStrips.value}
        ..remove(stripKey);
    }
  });

  static Future<void> preloadVoiceStrip(
    String text, {
    required String stripKey,
    String? characterId,
  }) async {
    try {
      final prepared = await _prepareVoiceStrip(text, characterId: characterId);
      if (prepared == null) return;
      await _voiceStripAudio(
        prepared.text,
        stripKey: stripKey,
        config: prepared.config,
        characterId: characterId,
      );
    } catch (_) {
      // 預載失敗不打擾；使用者點播放時會重試並看到錯誤。
    }
  }

  static Future<void> playVoiceStrip(
    String text, {
    required String stripKey,
    String? characterId,
  }) async {
    _ensureListener();
    if (generatingStrips.value.contains(stripKey)) return;
    if ((isPlaying || isConnecting) && playingMessageId.value == stripKey) {
      await stop();
      return;
    }
    final ticket = _beginRequest(stripKey);
    try {
      final prepared = await _prepareVoiceStrip(text, characterId: characterId);
      if (prepared == null) {
        _failRequest(ticket);
        return;
      }
      final path = await _voiceStripAudio(
        prepared.text,
        stripKey: stripKey,
        config: prepared.config,
        characterId: characterId,
      );
      await _play(ticket, path);
    } catch (_) {
      _failRequest(ticket);
      rethrow;
    }
  }

  static Future<bool> isVoiceStripFavorited(String stripKey) async {
    final saved = await DatabaseHelper.getVoicePathByMessageId(stripKey);
    return saved != null && saved.isNotEmpty;
  }

  static Future<bool> favoriteVoiceStrip(
    String text, {
    required String stripKey,
    String? conversationId,
    String? conversationTitle,
    String? characterId,
  }) async {
    if (await isVoiceStripFavorited(stripKey)) return true;
    final prepared = await _prepareVoiceStrip(text, characterId: characterId);
    if (prepared == null) return false;
    final path = await _voiceStripAudio(
      prepared.text,
      stripKey: stripKey,
      config: prepared.config,
      characterId: characterId,
    );
    final bytes = await File(path).readAsBytes();
    final savedPath = await _saveToLibrary(
      bytes,
      prepared.text,
      messageId: stripKey,
      conversationId: conversationId,
      conversationTitle: conversationTitle,
      characterId: characterId,
    );
    return savedPath != null;
  }

  static Future<String> _writeTempAudio(Uint8List bytes) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/tts_playback.mp3');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  static bool _legacyTempPurged = false;

  /// 清掉舊版留下的 tmp/tts_<時間戳>.mp3（每次啟動只跑一次）。
  static Future<void> _purgeLegacyTempAudio() async {
    if (_legacyTempPurged) return;
    _legacyTempPurged = true;
    try {
      final dir = await getTemporaryDirectory();
      await for (final entity in dir.list()) {
        final name = entity.uri.pathSegments.last;
        if (entity is File && RegExp(r'^tts_\d+\.mp3$').hasMatch(name)) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  /// 語音名稱：取前 20 字。
  static String voiceName(String text) =>
      text.length > 20 ? '${text.substring(0, 20)}…' : text;

  /// 保存語音到持久目錄 + DB；回傳檔案路徑，失敗回 null。
  static Future<String?> _saveToLibrary(
    Uint8List bytes,
    String text, {
    String? messageId,
    String? conversationId,
    String? conversationTitle,
    String? characterId,
  }) async {
    try {
      final appDir = await getAppDocumentsDirectory();
      final voiceDir = Directory('${appDir.path}/voices');
      if (!await voiceDir.exists()) await voiceDir.create(recursive: true);

      final ts = DateTime.now().millisecondsSinceEpoch;
      final filePath = '${voiceDir.path}/voice_$ts.mp3';
      await File(filePath).writeAsBytes(bytes);

      await DatabaseHelper.saveVoice(
        filePath: filePath,
        name: voiceName(text),
        messageId: messageId,
        sourceConversationId: conversationId,
        sourceConversationTitle: conversationTitle,
        characterId: characterId ?? 'default',
        fileSize: bytes.length,
        durationMs:
            mp3Duration(bytes, fileSize: bytes.length)?.inMilliseconds ?? 0,
      );
      return filePath;
    } catch (_) {
      // 保存失敗不影響播放
      return null;
    }
  }

  static Future<void> stop() {
    _ticket++;
    _goIdle();
    return _onPlayer(_player.stop);
  }

  // ═══════════════════════════════════════════
  //  語音文字預處理 — 只保留說話內容
  // ═══════════════════════════════════════════

  /// 從 AI 回覆中擷取「說話內容」，剝除動作描述
  ///
  /// 剝除順序：
  /// 1. `<think>` / `<thinking>` 思考鏈
  /// 2. [sticker:N] 表情包標記
  /// 2.5 情緒標記 [sigh] 等
  /// 2.7 括號動作描寫 () （）
  /// 3. *動作描寫*（markdown 斜體整行）— 明確標記
  /// 4. 動作描述行（啟發式匹配）
  /// 5. 殘留 markdown 符號
  /// 語音標籤（ElevenLabs v3 audio tags 及模型自造的中文變體）
  /// 排除功能性標記 [sticker:] [transfer:] [scratch_gift:] [call_event:]
  static final audioTagRe = RegExp(
    r'\[(?!sticker:|transfer:|scratch_gift:|call_event)[^\[\]\n]{1,20}\]\s?',
  );

  /// 語音條裡的標籤。語音條只有台詞，方括號一定是演出指令，不必限長度；
  /// 正文用的 [audioTagRe] 限 20 字，長一點的英文標籤會漏掉。
  static final voiceStripTagRe = RegExp(r'\[[^\[\]\n]*\]\s?');

  /// 給人看的口語台詞（通話字幕、通話紀錄）：標籤不論長短都不顯示。
  static String spokenCaption(String raw) =>
      extractSpeechContent(raw.replaceAll(voiceStripTagRe, '')).trim();

  /// 判斷文字在剝除 `[audioTag]`、emoji 與標點後，是否還剩可朗讀的字元。
  /// ElevenLabs 會剝掉語音標籤與 emoji，若只剩空白會回 400 `input_text_empty`。
  static bool hasSpeakableContent(String text) {
    final withoutTags = text.replaceAll(audioTagRe, '');
    return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(withoutTags);
  }

  /// Removes app-owned inline action markers while preserving ordinary prose.
  ///
  /// Hidden XML/tool blocks are stripped only by [VisibleModelOutput.finalOnly]
  /// and its shared [ProtocolTags] registry. Notifications reuse this narrow
  /// helper instead of duplicating protocol-tag regular expressions.
  static String stripFunctionalMarkers(String raw) {
    var text = MessageStamp.strip(VisibleModelOutput.finalOnly(raw));
    if (text.startsWith(MessageStamp.userEventPrefix)) return '';
    text = text.replaceAll(RegExp(r'\[sticker:\d+\]'), '');
    text = text.replaceAll(RegExp(r'\[transfer:\d+\]'), '');
    text = text.replaceAll(RegExp(r'\[gift:[^\]]*\]'), '');
    text = text.replaceAll(RegExp(r'\[gift_received:[^\]]*\]'), '');
    text = text.replaceAll(RegExp(r'\[scratch_gift:[^\]]*\]'), '');
    text = text.replaceAll(RegExp(r'\[call_event:[^\]]*\]'), '');
    text = text.replaceAll(
      RegExp(r'</?voice\b[^>]*>', caseSensitive: false),
      '',
    );
    return text.trim();
  }

  /// [keepAudioTags] = true 時保留 [sigh]/[happy] 等語音標籤——
  /// ElevenLabs v3 靠這些控制語氣，剝掉反而失去表現力。
  /// 顯示用文本永遠剝（chat_bubble 那邊處理）。
  static String extractSpeechContent(String raw, {bool keepAudioTags = false}) {
    var text = stripFunctionalMarkers(raw);

    // 思考鏈與所有協議標籤已由 finalOnly 剝除（清單見 ProtocolTags）。

    // 2.3) 裸 JSON 動作區塊已由 finalOnly 剝除（ProtocolTags.stripBareJsonActions）。
    //      這裡只拿掉模型的英文自我修正句，例如「Wait — I need to redo this.」
    text = VisibleModelOutput.removeSelfCorrectionMarkers(text);

    // 2.5) 情緒標記（[sigh] [laughing] [whispers] 等）
    //      v3 模式保留——它們是給 TTS 的演出指令
    if (!keepAudioTags) {
      text = text.replaceAll(audioTagRe, '');
    }

    // 2.7) 括號動作描寫（半形 () 和全形 （）中的動作指示）
    text = text.replaceAll(RegExp(r'[（(][^)）]*[)）]\s?'), '');

    // 3) *動作描寫* 整行（明確標記的動作）
    //    匹配整行被 * 包裹的內容，如 *低頭不語*、*輕輕笑了*
    text = text.replaceAll(RegExp(r'^\*[^*]+\*\s*$', multiLine: true), '');

    // 4) 啟發式動作行剝除
    final lines = text.split('\n');
    final speechLines = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (_isActionLine(trimmed)) continue;
      speechLines.add(trimmed);
    }

    text = speechLines.join('\n');

    // 5) 清理殘留 markdown（粗體、代碼、標題、引用）
    text = text.replaceAll(RegExp(r'\*{2,3}'), ''); // **粗體** 但不動單個 *
    text = text.replaceAll(RegExp(r'`{1,3}'), '');
    text = text.replaceAll(RegExp(r'^#+\s*', multiLine: true), '');
    text = text.replaceAll(RegExp(r'^\>\s*', multiLine: true), '');

    return text.trim();
  }

  /// 判斷是否為動作描述行
  ///
  /// 兩層匹配：
  /// A. 明確動作模式（高信度）
  /// B. 敘事風格判斷（中信度）
  ///
  /// 不匹配：直接對話中的「你」（你是我的、你怎麼了）
  static bool _isActionLine(String line) {
    // ══ A. 明確動作模式 ══

    // ── 第二人稱感官敘事 ──
    if (RegExp(
      r'^你(感覺|感受|看到|看見|望見|瞥見|聽到|聽見|'
      r'注意到|發現|能感|能看|能聽|能聞|嗅到|聞到|'
      r'被[^\s，。]+[了著过])',
    ).hasMatch(line)) {
      return true;
    }

    // ── 純動作起始（放寬：不要求特定結尾）──
    if (RegExp(
      r'^(低[下了]|抬[起頭眼了]|伸[手出了]|縮[回了]|轉[過身頭了]|'
      r'側[過頭身了]|靠[過近了]|退[後開了]|湊[過近了]|'
      r'閉[上了]|張[開了]|握[住了]|放[開下了]|鬆[開了]|'
      r'拉[住過了]|推[開了]|按[住了]|碰[了到]|摸[了到]|'
      r'拍[了到]|搖[了頭]|點[了頭]|挪[開了]|移[開了]|'
      r'坐[下了在]|站[起了在]|蹲[下了]|躺[下了在]|'
      r'趴[下了在]|跪[下了在]|歪[了著]|垂[下了著])',
    ).hasMatch(line)) {
      return true;
    }

    // ── 副詞開頭的動作描寫 ──
    if (RegExp(
      r'^(微微|輕輕|慢慢|緩緩|悄悄|偷偷|默默|靜靜|'
      r'輕聲|低聲|小聲|無聲|柔聲|啞聲|含糊|'
      r'安靜地|沉默地|小聲地|無聲地|輕聲地|低聲地)'
      r'(笑|歎|嘆|吸|呼|捏|碰|摸|拍|握|放|拉|推|按|'
      r'低|抬|伸|縮|轉|側|靠|退|湊|閉|張|搖|點|挪|移|'
      r'吻|親|蹭|靠|貼|摟|抱|牽|勾|扯|撥|掃|撫|揉|捲|'
      r'彎|曲|仰|俯|傾|斜|偏|歪|垂|落|滑|'
      r'應|嗯|哼|嘟|噘|咬|舔|眨|瞇|皺|蹙|愣|頓|'
      r'說|道|問|答|回|喚|喊|呢喃|嘀咕|囁嚅|咕噥)',
    ).hasMatch(line)) {
      return true;
    }

    // ── 身體部位起始的動作描寫 ──
    if (RegExp(
      r'^(手指|指尖|指腹|手掌|手背|手腕|手臂|'
      r'嘴唇|唇|嘴角|鼻尖|額頭|額|眼睫|睫毛|眉|眼|目光|視線|'
      r'肩膀|肩|鎖骨|脖頸|頸|下巴|臉頰|頰|'
      r'腰|背|胸口|膝|腳|髮絲|髮尾|瀏海|呼吸|心跳|脈搏|體溫)',
    ).hasMatch(line)) {
      return true;
    }

    // ── 環境/氛圍描寫 ──
    if (RegExp(
      r'^(空氣|房間|窗外|光線|風|陽光|月光|燈光|'
      r'影子|氣氛|沉默|安靜|寂靜|溫度|氣息|聲音)',
    ).hasMatch(line)) {
      return true;
    }

    // ══ B. 敘事風格判斷 ══

    // ── 以「——」破折號結尾的敘事句（常見動作描寫斷句）──
    // 不剝除，因為說話也可能用破折號

    // ── 整行是 *斜體*（已在上面處理）──

    // ── 「沒有說話」「沒有回答」等描寫沉默的行 ──
    if (RegExp(
      r'^(沒有說話|沒有回答|沒有出聲|沒說話|不說話|不出聲|'
      r'沒回答|沒接話|沒開口|不開口|不回答)',
    ).hasMatch(line)) {
      return true;
    }

    return false;
  }

  static const elevenlabsModels = {
    'eleven_flash_v2_5': 'Flash v2.5（低延遲）',
    'eleven_multilingual_v2': 'Multilingual v2（高品質）',
    'eleven_v3': 'Eleven v3（表現力）',
    'eleven_v4': 'Eleven v4（最高品質）',
  };

  /// OpenAI 可選聲音
  static const openaiVoices = [
    'alloy',
    'echo',
    'fable',
    'onyx',
    'nova',
    'shimmer',
  ];
}

/// 向下相容：讓 `playingNotifier.value` 回傳 bool
/// call_screen 用 `TtsService.playingNotifier.addListener` 監聽結束
class _PlayingProxy extends ValueNotifier<bool> {
  _PlayingProxy() : super(false) {
    TtsService.stateNotifier.addListener(_sync);
  }
  void _sync() {
    value = TtsService.stateNotifier.value == TtsState.playing;
  }
}
