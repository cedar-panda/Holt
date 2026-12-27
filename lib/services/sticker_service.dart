import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../memory/database.dart';
import 'api_adapter.dart';
import 'image_service.dart';
import 'settings_manager.dart';
import 'locale_strings.dart';
import 'token_tracker.dart';
import '../utils/app_directories.dart';

/// 表情包管理服務
/// 上傳 → 三種描述 → AI 挑選 → 台詞注入 prompt
class StickerService {
  static const String userBucket = 'user';
  static const String legacyDefaultBucket = 'default';
  static const String _userPersonaBucketPrefix = 'user_persona:';

  /// The original user sticker library belongs to the default persona. New
  /// personas receive their own bucket without a database migration because
  /// the existing character_id column is already the sticker ownership key.
  static String userBucketForPersona(String? personaId) {
    final id = personaId?.trim() ?? '';
    if (id.isEmpty || id == legacyDefaultBucket) return userBucket;
    return '$_userPersonaBucketPrefix$id';
  }

  static bool isUserBucket(String bucketId) {
    final id = bucketId.trim();
    return id == userBucket || id.startsWith(_userPersonaBucketPrefix);
  }

  /// 預設情緒標籤
  static const List<String> presetLabels = [
    '開心',
    '害羞',
    '生氣',
    '委屈',
    '無語',
    '撒嬌',
    '得意',
    '震驚',
    '心動',
    '嫌棄',
    '困',
    '哭',
    '笑哭',
    '期待',
    '拒絕',
    '心疼',
    '發呆',
    '嘴硬',
    '偷看',
    '裝死',
  ];

  /// 取得 tag 的顯示文字（翻譯後）
  static String tagDisplay(String tag) => L.get('tag_$tag');

  // ═══════════════════════════════════
  // 表情包 CRUD
  // ═══════════════════════════════════

  /// 新增表情包
  static Future<int> addSticker({
    required String filePath,
    String characterId = userBucket,
    String? line,
    String? scene,
    String? mood,
    String? tags,
    String descriptionMethod = 'label',
    String source = 'user',
  }) async {
    final sourceFile = File(filePath);
    if (!await sourceFile.exists()) return -1;
    final documents = await getAppDocumentsDirectory();
    final stickerDir = Directory(p.join(documents.path, 'stickers'));
    await stickerDir.create(recursive: true);
    final rawExt = p.extension(filePath).toLowerCase();
    final ext = RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(rawExt) ? rawExt : '.png';
    final storedPath = p.join(
      stickerDir.path,
      'sticker_${DateTime.now().microsecondsSinceEpoch}$ext',
    );
    await sourceFile.copy(storedPath);
    try {
      return await DatabaseHelper.insertSticker({
        'character_id': characterId,
        'file_path': storedPath,
        'line': line,
        'scene': scene,
        'mood': mood,
        'tags': tags,
        'description_method': descriptionMethod,
        'source': source,
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {
      final copied = File(storedPath);
      if (await copied.exists()) await copied.delete();
      rethrow;
    }
  }

  // ═══════════════════════════════════
  // 模型自主收藏聊天圖片進專屬表情庫
  // ═══════════════════════════════════

  static const String toolNameCollect = 'sticker.collect';
  static const int defaultModelCollectLimit = 15;
  static const List<int> modelCollectLimitPresets = <int>[
    5,
    10,
    15,
    20,
    30,
    50,
  ];
  static const String _globalCollectEnabledKey =
      'sticker_model_collect_global_enabled';
  static const String _collectEnabledPrefix = 'sticker_model_collect_enabled_';
  static const String _collectLimitPrefix = 'sticker_model_collect_limit_';

  static Future<bool> isGlobalModelCollectEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_globalCollectEnabledKey) ?? false;
  }

  static Future<void> setGlobalModelCollectEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_globalCollectEnabledKey, enabled);
  }

  /// 回傳該角色的獨立覆寫（`null` 表示跟隨側邊欄全域開關）。
  static Future<bool?> getCharacterModelCollectOverride(
    String characterId,
  ) async {
    final id = characterId.trim();
    if (id.isEmpty || isUserBucket(id) || id == legacyDefaultBucket) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    final key = '$_collectEnabledPrefix$id';
    return prefs.containsKey(key) ? prefs.getBool(key) : null;
  }

  static Future<void> setCharacterModelCollectOverride(
    String characterId,
    bool? enabled,
  ) async {
    final id = characterId.trim();
    if (id.isEmpty || isUserBucket(id) || id == legacyDefaultBucket) return;
    final prefs = await SharedPreferences.getInstance();
    final key = '$_collectEnabledPrefix$id';
    if (enabled == null) {
      await prefs.remove(key);
    } else {
      await prefs.setBool(key, enabled);
    }
  }

  static Future<bool> isModelCollectEnabled(String characterId) async {
    final id = characterId.trim();
    if (id.isEmpty || isUserBucket(id) || id == legacyDefaultBucket) {
      return false;
    }
    final override = await getCharacterModelCollectOverride(id);
    if (override != null) return override;
    return isGlobalModelCollectEnabled();
  }

  static Future<void> setModelCollectEnabled(
    String characterId,
    bool enabled,
  ) => setCharacterModelCollectOverride(characterId, enabled);

  static Future<int> getModelCollectLimit(String characterId) async {
    final id = characterId.trim();
    if (id.isEmpty) return defaultModelCollectLimit;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt('$_collectLimitPrefix$id');
    if (saved == null || saved < 1) return defaultModelCollectLimit;
    return saved.clamp(1, 200);
  }

  static Future<void> setModelCollectLimit(
    String characterId,
    int limit,
  ) async {
    final id = characterId.trim();
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_collectLimitPrefix$id', limit.clamp(1, 200));
  }

  static Future<List<StickerInfo>> modelCollectedStickersFor(
    String characterId,
  ) async {
    final own = await ownStickersFor(characterId);
    return own.where((s) => s.isModelCollected).toList(growable: false);
  }

  /// 模型在對話中收藏 user 發送的圖片進自己專屬的表情包庫。
  /// 只會計算與替換 `source == 'model'` 的項目，絕不動 user 手動加入的表情包。
  static Future<StickerCollectOutcome> collectStickerFromImage({
    required String characterId,
    required String imagePath,
    required String desc,
    required String scene,
    int? replaceId,
  }) async {
    if (!await isModelCollectEnabled(characterId)) {
      return const StickerCollectOutcome(status: StickerCollectStatus.disabled);
    }
    final cleanDesc = desc.trim();
    final cleanScene = scene.trim();
    if (cleanDesc.isEmpty && cleanScene.isEmpty) {
      return const StickerCollectOutcome(
        status: StickerCollectStatus.invalidArgs,
      );
    }
    if (!File(imagePath).existsSync()) {
      return const StickerCollectOutcome(
        status: StickerCollectStatus.missingImage,
      );
    }
    final limit = await getModelCollectLimit(characterId);
    final modelStickers = await modelCollectedStickersFor(characterId);
    final used = modelStickers.length;

    if (used >= limit) {
      // 只允許替換模型自己收藏過的表情，絕對不能動 user 手動加的。
      final targetReplace = replaceId == null
          ? null
          : modelStickers.where((s) => s.id == replaceId).firstOrNull;
      if (targetReplace == null) {
        return StickerCollectOutcome(
          status: StickerCollectStatus.limitReached,
          used: used,
          limit: limit,
        );
      }
      await deleteSticker(targetReplace.id);
    }

    final insertedId = await addSticker(
      filePath: imagePath,
      characterId: characterId,
      line: cleanDesc.isNotEmpty ? cleanDesc : cleanScene,
      scene: cleanScene,
      descriptionMethod: 'model_collect',
      source: 'model',
    );
    if (insertedId < 0) {
      return const StickerCollectOutcome(
        status: StickerCollectStatus.missingImage,
      );
    }
    return StickerCollectOutcome(
      status: replaceId != null && used >= limit
          ? StickerCollectStatus.replaced
          : StickerCollectStatus.collected,
      stickerId: insertedId,
      desc: cleanDesc.isNotEmpty ? cleanDesc : cleanScene,
      used: (used >= limit ? limit : used + 1),
      limit: limit,
    );
  }

  /// 更新表情包描述
  static Future<void> updateSticker(
    int id, {
    String? line,
    String? scene,
    String? mood,
    String? tags,
    String? descriptionMethod,
  }) async {
    final db = await DatabaseHelper.database;
    final updates = <String, dynamic>{};
    if (line != null) updates['line'] = line;
    if (scene != null) updates['scene'] = scene;
    if (mood != null) updates['mood'] = mood;
    if (tags != null) updates['tags'] = tags;
    if (descriptionMethod != null) {
      updates['description_method'] = descriptionMethod;
    }
    if (updates.isNotEmpty) {
      await db.update('stickers', updates, where: 'id = ?', whereArgs: [id]);
    }
  }

  /// 獲取指定表情桶的所有表情包。
  static Future<List<StickerInfo>> getStickers({
    String characterId = userBucket,
  }) async {
    final maps = await DatabaseHelper.getStickers(characterId: characterId);
    return maps.map((m) => StickerInfo.fromMap(m)).toList();
  }

  /// 「我的表情」：正式桶為 user，兼容尚未遷移的舊 default 桶。
  static Future<List<StickerInfo>> getUserStickers({
    String? userPersonaId,
    bool includeLegacyDefault = true,
  }) async {
    final personaBucket = userBucketForPersona(userPersonaId);
    final buckets = <String>[
      personaBucket,
      if (personaBucket == userBucket && includeLegacyDefault)
        legacyDefaultBucket,
    ];
    return _getMergedStickers(buckets);
  }

  /// Sticker ids are globally unique. Resolving by id keeps old messages
  /// renderable even when their user persona is no longer selected.
  static Future<StickerInfo?> getStickerById(int id) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'stickers',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : StickerInfo.fromMap(rows.first);
  }

  static Future<List<StickerInfo>> _getMergedStickers(
    List<String> bucketIds,
  ) async {
    final seen = <int>{};
    final merged = <StickerInfo>[];
    for (final bucket in bucketIds) {
      final trimmed = bucket.trim();
      if (trimmed.isEmpty) continue;
      for (final sticker in await getStickers(characterId: trimmed)) {
        if (seen.add(sticker.id)) merged.add(sticker);
      }
    }
    return merged;
  }

  /// 刪除表情包
  static Future<void> deleteSticker(int id) async {
    await DatabaseHelper.deleteSticker(id);
  }

  /// 替單一缺圖表情補回本地圖片。只改 file_path，ID/描述/標籤不變，
  /// 因此 buildStickerPrompt 逐字不變，不會影響 prompt cache。
  static Future<bool> repairStickerImage({
    required int stickerId,
    required String sourcePath,
    required String sourceName,
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) return false;

    final documents = await getAppDocumentsDirectory();
    final stickerDir = Directory(p.join(documents.path, 'stickers'));
    await stickerDir.create(recursive: true);
    final rawExt = p.extension(sourceName).toLowerCase();
    final ext = RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(rawExt) ? rawExt : '.png';
    final targetPath = p.join(stickerDir.path, 'sticker_$stickerId$ext');
    await sourceFile.copy(targetPath);
    await DatabaseHelper.updateStickerFilePath(stickerId, targetPath);
    return true;
  }

  // ═══════════════════════════════════
  // Vision API 描述
  // ═══════════════════════════════════

  /// 建立表情包 Vision 提示詞。字數滑條只控制這條指令，不會被誤用成
  /// API max_tokens，也不會在回傳後硬截斷模型內容。
  static String buildVisionPrompt({
    required String characterName,
    int maxCharacters = 20,
  }) {
    final characterLimit = maxCharacters.clamp(20, 100).toInt();

    // 精簡 prompt — 不注入完整人設，省 input token
    final visionTemplate = L.pick(
      en:
          '''
You are “\u{E000}”. Read this sticker's conversational mood and infer what feeling it represents and when it would be used.
Do not describe the image. Keep the output content within $characterLimit characters.
Output JSON only, with no other text or Markdown:
{"line":"a line \u{E000} would say","scene":"usage context","mood":"3-5 emotion words, comma-separated"}''',
      zhTW:
          '''
你是「\u{E000}」。看這張表情包，讀空氣：它在對話裡代表什麼心情、什麼場景下會用。
不要描述畫面內容。輸出內容務必控制在 $characterLimit 字數內。
直接輸出 JSON，不加任何其他文字或 markdown：
{"line":"一句\u{E000} 會說的台詞","scene":"使用場景","mood":"3-5個情緒詞,逗號分隔"}''',
      zhCN:
          '''
你是「\u{E000}」。看这张表情包，读空气：它在对话里代表什么心情、什么场景下会用。
不要描述画面内容。输出内容务必控制在 $characterLimit 字数内。
直接输出 JSON，不加任何其他文字或 markdown：
{"line":"一句\u{E000} 会说的台词","scene":"使用场景","mood":"3-5个情绪词,逗号分隔"}''',
    );
    return visionTemplate.replaceAll('\u{E000}', characterName);
  }

  /// 用 Vision API 描述表情包（結合角色人設）
  /// 返回 {line, scene, mood}
  static Future<Map<String, String>> describeWithVision({
    required String imagePath,
    required String characterName,
    required String characterPrompt,
    int maxCharacters = 20,
  }) async {
    final file = File(imagePath);
    if (!file.existsSync()) {
      throw Exception('圖片不存在：$imagePath');
    }

    final ext = imagePath.toLowerCase();
    String dataUrl;
    if (ext.endsWith('.gif')) {
      // Gemini 官方與部分供應商不接受 image/gif；GIF 表情包在 AI Vision 生成描述時
      // 透過 ImageService 轉為單幀 PNG/JPEG，原檔仍保留為動態 GIF 給 user 觀看。
      final converted = await ImageService.toBase64DataUrl(imagePath);
      if (converted == null) {
        throw Exception('無法讀取 GIF 圖片：$imagePath');
      }
      dataUrl = converted;
    } else {
      final bytes = await file.readAsBytes();
      final base64Image = base64Encode(bytes);
      String mediaType = 'image/png';
      if (ext.endsWith('.jpg') || ext.endsWith('.jpeg')) {
        mediaType = 'image/jpeg';
      } else if (ext.endsWith('.webp')) {
        mediaType = 'image/webp';
      }
      dataUrl = 'data:$mediaType;base64,$base64Image';
    }

    final visionPrompt = buildVisionPrompt(
      characterName: characterName,
      maxCharacters: maxCharacters,
    );

    // 優先用表情包專用模型（便宜的），沒設就用主模型
    var model = await UserSettings.getStickerVisionModel();
    final followsMainModel = model.isEmpty;
    final configuredProvider = await UserSettings.getStickerVisionProvider();
    if (followsMainModel) model = await ApiSettings.getModel();
    final provider = followsMainModel
        ? await ApiSettings.getApiProvider()
        : configuredProvider.isNotEmpty
        ? configuredProvider
        : await ApiSettings.resolveStarredModelProvider(model);

    // 工具模型按星標保存的來源建 adapter，不能借目前主 provider 承載。
    final adapter = followsMainModel
        ? await ApiSettings.buildAdapter()
        : configuredProvider.isEmpty
        ? await ApiSettings.buildAdapterForModel(model)
        : await ApiSettings.buildAdapter(
            overrideProvider: configuredProvider,
            overrideModel: model,
          );
    ApiUsage? usage;
    final response = await adapter.sendMessage(
      messages: [
        {'role': 'user', 'content': visionPrompt, 'image_data_url': dataUrl},
      ],
      model: model,
      onUsage: (value) => usage = value,
    );
    await TokenTracker().recordRealUsage(
      provider: provider,
      model: model,
      usage: usage ?? const ApiUsage(),
      requestKind: ApiRequestKind.sticker,
    );

    return _parseVisionResponse(response);
  }

  /// 解析 Vision 回覆 JSON
  static Map<String, String> _parseVisionResponse(String raw) {
    try {
      // 嘗試直接解析
      var cleaned = raw.trim();
      // 去掉可能的 markdown 包裹
      if (cleaned.startsWith('```')) {
        cleaned = cleaned.replaceAll(RegExp(r'^```\w*\n?'), '');
        cleaned = cleaned.replaceAll(RegExp(r'\n?```$'), '');
        cleaned = cleaned.trim();
      }
      final json = jsonDecode(cleaned);
      return {
        'line': json['line']?.toString() ?? '',
        'scene': json['scene']?.toString() ?? '',
        'mood': json['mood']?.toString() ?? '',
      };
    } catch (_) {
      // 解析失敗，把整段當台詞
      return {
        'line': raw.trim().length > 50
            ? raw.trim().substring(0, 50)
            : raw.trim(),
        'scene': '',
        'mood': '',
      };
    }
  }

  // ═══════════════════════════════════
  // Prompt 注入（聊天用）
  // ═══════════════════════════════════

  /// 組裝表情包 prompt 注入文字
  /// 角色自己能發的表情（提示詞「你有以下表情包可以使用」那段就是這份）。
  static Future<List<StickerInfo>> ownStickersFor(String characterId) async {
    final own = await getStickers(characterId: characterId);
    // fallback：舊版角色共用表情可能仍在 default；新資料不再寫入 default。
    if (own.isEmpty &&
        characterId != legacyDefaultBucket &&
        characterId != userBucket) {
      return getStickers(characterId: legacyDefaultBucket);
    }
    return own;
  }

  static final RegExp _stickerTagRe = RegExp(r'\[sticker:(?:ID:)?(\d+)\]');

  /// 拿掉不在 [allowed] 裡的表情標記：提示詞裡也列了 user 的表情（讓角色看得懂），
  /// 模型偶爾就把 user 的表情當成自己的發；找不到圖的 ID 也會變成空氣泡。
  static String dropStickersOutside(String text, Set<int> allowed) =>
      text.replaceAllMapped(
        _stickerTagRe,
        (m) => allowed.contains(int.tryParse(m.group(1)!)) ? m.group(0)! : '',
      );

  /// 單聊回覆存檔前用：只留這個角色自己的表情。沒有表情標記就不查庫。
  static Future<String> keepOwnStickers(String text, String characterId) async {
    if (!_stickerTagRe.hasMatch(text)) return text;
    final own = await ownStickersFor(characterId);
    return dropStickersOutside(text, {for (final s in own) s.id});
  }

  static Future<String> buildStickerPrompt({
    String characterId = legacyDefaultBucket,
    String? userPersonaId,
    int? maxEntries,
    int? maxCharacters,
  }) async {
    final ownStickers = await ownStickersFor(characterId);
    final userStickers = await getUserStickers(userPersonaId: userPersonaId);
    if (ownStickers.isEmpty && userStickers.isEmpty) return '';

    final buffer = StringBuffer();
    var remainingEntries = maxEntries ?? 1 << 30;

    String buildSection(List<StickerInfo> stickers, {required bool own}) {
      if (stickers.isEmpty || remainingEntries <= 0) return '';
      final section = StringBuffer();
      section.writeln(
        L.pick(
          en: own
              ? 'You can use the following stickers. Insert one at an appropriate moment with [sticker:ID].'
              : 'The other person (user) may send the following stickers. When [sticker:ID] appears, interpret it as a sticker rather than ordinary text.',
          zhTW: own
              ? '你有以下表情包可以使用。在回覆中適當的時機，用 [sticker:ID] 來插入表情包。'
              : '對方（user）可能發以下表情包。看到 [sticker:ID] 時按表情含義理解，不要把 ID 當普通文字回覆。',
          zhCN: own
              ? '你有以下表情包可以使用。在回复中适当的时机，用 [sticker:ID] 来插入表情包。'
              : '对方（user）可能发以下表情包。看到 [sticker:ID] 时按表情含义理解，不要把 ID 当普通文字回复。',
        ),
      );
      if (own) {
        section.writeln(
          L.pick(
            en: 'Use them only for strong emotion or nonverbal expression, not in every reply.',
            zhTW: '只在情緒強烈或想表達非文字情感時使用，不要每句話都用。',
          ),
        );
      }
      section.writeln('---');
      final sectionLimit = maxCharacters == null
          ? null
          : maxCharacters - buffer.length;
      final emitted = _writeStickerLines(
        section,
        stickers,
        maxEntries: remainingEntries,
        maxCharacters: sectionLimit,
      );
      if (emitted == 0) return '';
      remainingEntries -= emitted;
      section.writeln('---');
      return section.toString();
    }

    for (final section in <String>[
      buildSection(ownStickers, own: true),
      buildSection(userStickers, own: false),
    ]) {
      if (section.isEmpty) continue;
      if (maxCharacters != null &&
          buffer.length + section.length > maxCharacters) {
        break;
      }
      buffer.write(section);
    }
    return buffer.toString();
  }

  static int _writeStickerLines(
    StringBuffer buffer,
    List<StickerInfo> stickers, {
    required int maxEntries,
    int? maxCharacters,
  }) {
    var emitted = 0;
    for (final s in stickers) {
      if (emitted >= maxEntries) break;
      final parts = <String>[];
      if (s.line != null && s.line!.isNotEmpty) parts.add('「${s.line}」');
      if (s.mood != null && s.mood!.isNotEmpty) {
        parts.add('${L.pick(en: 'Mood', zhTW: '情緒')}:${s.mood}');
      }
      if (s.scene != null && s.scene!.isNotEmpty) {
        parts.add('${L.pick(en: 'Scene', zhTW: '場景')}:${s.scene}');
      }
      if (s.tags != null && s.tags!.isNotEmpty) parts.add('#${s.tags}');
      if (parts.isEmpty) continue;
      final line = 'ID:${s.id} ${parts.join(' ')}\n';
      if (maxCharacters != null &&
          buffer.length + line.length + 4 > maxCharacters) {
        break;
      }
      buffer.write(line);
      emitted += 1;
    }
    return emitted;
  }

  /// 從 AI 回覆中解析表情包標記
  /// 支持格式：[sticker:5]、[sticker:ID:5]（本地模型常見變體）
  ///
  /// 標記裡的數字沒有位數上限，模型（尤其本地小模型）可能吐出超出 int
  /// 範圍的 ID。這個方法跑在 ChatBubble 的 build 期，拋錯會讓該訊息永久
  /// 紅屏，所以解析失敗時不推進 lastEnd，整段非法標記原樣留在文字裡。
  static List<ChatSegment> parseResponse(String response) {
    final segments = <ChatSegment>[];
    final pattern = RegExp(r'\[sticker:(?:ID:)?(\d+)\]');
    int lastEnd = 0;

    for (final match in pattern.allMatches(response)) {
      final stickerId = int.tryParse(match.group(1)!);
      if (stickerId == null) continue;

      if (match.start > lastEnd) {
        segments.add(TextSegment(response.substring(lastEnd, match.start)));
      }
      segments.add(StickerSegment(stickerId));
      lastEnd = match.end;
    }

    if (lastEnd < response.length) {
      segments.add(TextSegment(response.substring(lastEnd)));
    }

    return segments.isEmpty ? [TextSegment(response)] : segments;
  }
}

/// 表情包資訊
class StickerInfo {
  final int id;
  final String characterId;
  final String filePath;
  final String? line;
  final String? scene;
  final String? mood;
  final String? tags;
  final String descriptionMethod;
  final String source;

  bool get isModelCollected => source == 'model';

  StickerInfo({
    required this.id,
    required this.characterId,
    required this.filePath,
    this.line,
    this.scene,
    this.mood,
    this.tags,
    this.descriptionMethod = 'label',
    this.source = 'user',
  });

  factory StickerInfo.fromMap(Map<String, dynamic> map) {
    return StickerInfo(
      id: map['id'] as int,
      characterId: map['character_id'] as String? ?? 'default',
      filePath: map['file_path'] as String,
      line: map['line'] as String?,
      scene: map['scene'] as String?,
      mood: map['mood'] as String?,
      tags: map['tags'] as String?,
      descriptionMethod: map['description_method'] as String? ?? 'label',
      source: map['source'] as String? ?? 'user',
    );
  }
}

enum StickerCollectStatus {
  collected,
  replaced,
  limitReached,
  disabled,
  invalidArgs,
  missingImage,
}

class StickerCollectOutcome {
  const StickerCollectOutcome({
    required this.status,
    this.stickerId,
    this.desc = '',
    this.used = 0,
    this.limit = 0,
  });

  final StickerCollectStatus status;
  final int? stickerId;
  final String desc;
  final int used;
  final int limit;

  bool get saved =>
      status == StickerCollectStatus.collected ||
      status == StickerCollectStatus.replaced;
}

/// 聊天內容片段
abstract class ChatSegment {}

class TextSegment extends ChatSegment {
  final String text;
  TextSegment(this.text);
}

class StickerSegment extends ChatSegment {
  final int stickerId;
  StickerSegment(this.stickerId);
}
