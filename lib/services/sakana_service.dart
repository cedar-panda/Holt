import 'dart:convert';
import 'package:http/http.dart' as http;
import 'model_info.dart';
import 'openai_style_chat_service.dart';

/// Sakana AI 直連（console.sakana.ai，OpenAI 兼容 Chat Completions）。
///
/// 依官方 Get started：
/// - endpoint：`POST https://api.sakana.ai/v1/chat/completions`
/// - 認證：`Authorization: Bearer <SAKANA_API_KEY>`
/// - 模型：`fugu`、`fugu-max`、`fugu-ultra`（v2.0）、`fugu-ultra-v1.1`、
///   `fugu-ultra-v1.0`、`sakana-namazu`；`fugu-cyber` 需 key 另獲批准。
///
/// 走 [OpenAiStyleChatService] 純文字骨架：不送 cache_control／tools／
/// 圖片，避免送出 Sakana 未公開支援的欄位。reasoning.effort 官方只寫在
/// Responses API，這裡不送，由模型預設決定。
/// ⚠️ 未真機驗證：/v1/models 回傳格式、usage 欄位、流式結束標記。
class SakanaService extends OpenAiStyleChatService {
  static const String baseUrl = 'https://api.sakana.ai/v1';
  static const String chatUrl = '$baseUrl/chat/completions';
  static const String modelsUrl = '$baseUrl/models';
  static const String defaultModel = 'fugu';

  /// 官方文件列出的模型；`/v1/models` 不可用或回空時的後備清單。
  static const List<String> knownModels = <String>[
    'fugu',
    'fugu-max',
    'fugu-ultra',
    'fugu-ultra-v1.1',
    'fugu-ultra-v1.0',
    'sakana-namazu',
  ];

  static Map<String, int> lastCacheStats = {};

  SakanaService({required super.apiKey, super.thinkingEnabled});

  @override
  String get providerLabel => 'Sakana AI';

  @override
  String get debugProviderId => 'sakana';

  @override
  String get chatCompletionsUrl => chatUrl;

  @override
  String get fallbackModelId => defaultModel;

  @override
  void onRequestStart() => lastCacheStats = {};

  static List<ModelInfo> _knownModelInfos() => knownModels
      .map((id) => ModelInfo(id: id, name: id))
      .toList(growable: false);

  static Future<List<ModelInfo>> fetchModels(
    String apiKey, {
    http.Client? client,
  }) async {
    final ownedClient = client == null ? http.Client() : null;
    final activeClient = client ?? ownedClient!;
    try {
      final response = await activeClient
          .get(
            Uri.parse(modelsUrl),
            headers: <String, String>{
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
          )
          .timeout(const Duration(seconds: 20));
      // 列表端點不存在時退回官方清單；401/403 等仍照常報錯，讓使用者知道 key 有問題。
      if (response.statusCode == 404) return _knownModelInfos();
      if (response.statusCode != 200) {
        throw Exception('無法獲取 Sakana AI 模型列表：${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      final rawModels = decoded is Map ? decoded['data'] : null;
      if (rawModels is! List) return _knownModelInfos();
      final models = rawModels
          .whereType<Map>()
          .map((raw) {
            final id = raw['id']?.toString().trim() ?? '';
            return ModelInfo(id: id, name: id);
          })
          .where((model) => model.id.isNotEmpty)
          .toList();
      if (models.isEmpty) return _knownModelInfos();
      models.sort((a, b) => a.id.compareTo(b.id));
      return models;
    } finally {
      ownedClient?.close();
    }
  }

  @override
  Map<String, int>? extractUsage(Map<String, dynamic> data) {
    final usage = data['usage'];
    if (usage is! Map) return null;
    final promptDetails = usage['prompt_tokens_details'];
    final stats = <String, int>{
      'prompt_tokens': _intValue(
        usage['prompt_tokens'] ?? usage['input_tokens'],
      ),
      'completion_tokens': _intValue(
        usage['completion_tokens'] ?? usage['output_tokens'],
      ),
      'cache_read': promptDetails is Map
          ? _intValue(promptDetails['cached_tokens'])
          : 0,
    };
    lastCacheStats = Map<String, int>.from(stats);
    return stats;
  }

  static int _intValue(dynamic value) => value is num ? value.toInt() : 0;
}
