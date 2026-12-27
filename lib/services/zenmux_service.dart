import 'dart:convert';
import 'package:http/http.dart' as http;
import 'model_info.dart';
import 'openai_style_chat_service.dart';

/// ZenMux 直連（docs.zenmux.ai，OpenAI 兼容 Chat Completions）。
///
/// - endpoint：`POST https://zenmux.ai/api/v1/chat/completions`
/// - 認證：`Authorization: Bearer <ZENMUX_API_KEY>`
/// - 模型 slug 格式：`供應商/模型名`，例如 `openai/gpt-5`
///
/// 走 [OpenAiStyleChatService] 純文字骨架（不送 cache_control／tools／圖片）。
/// ZenMux 不在 Claude 顯式緩存路由內，經它呼叫 Claude 不會加 cache_control。
/// ⚠️ 未真機驗證：/v1/models 格式、usage 中的緩存欄位、流式結束標記。
class ZenMuxService extends OpenAiStyleChatService {
  static const String baseUrl = 'https://zenmux.ai/api/v1';
  static const String chatUrl = '$baseUrl/chat/completions';
  static const String modelsUrl = '$baseUrl/models';
  static const String defaultModel = 'openai/gpt-5';

  static Map<String, int> lastCacheStats = {};

  ZenMuxService({required super.apiKey, super.thinkingEnabled});

  @override
  String get providerLabel => 'ZenMux';

  @override
  String get debugProviderId => 'zenmux';

  @override
  String get chatCompletionsUrl => chatUrl;

  @override
  String get fallbackModelId => defaultModel;

  @override
  String requestModelId(String model) => model;

  @override
  bool supportsVisionForModel(String model) {
    final normalized = model.toLowerCase();
    return !normalized.contains('deepseek') &&
        !normalized.contains('/qwq') &&
        !normalized.startsWith('qwq');
  }

  @override
  void onRequestStart() => lastCacheStats = {};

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
      if (response.statusCode != 200) {
        throw Exception('無法獲取 ZenMux 模型列表：${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      final rawModels = decoded is Map ? decoded['data'] : null;
      if (rawModels is! List) {
        throw const FormatException('ZenMux 模型列表格式不正確');
      }
      final models = rawModels
          .whereType<Map>()
          .map((raw) {
            final id = raw['id']?.toString().trim() ?? '';
            final name =
                raw['display_name']?.toString().trim() ??
                raw['name']?.toString().trim() ??
                '';
            return ModelInfo(id: id, name: name.isEmpty ? id : name);
          })
          .where((model) => model.id.isNotEmpty)
          .toList();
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
      'prompt_tokens': _intValue(usage['prompt_tokens']),
      'completion_tokens': _intValue(usage['completion_tokens']),
      'cache_read': promptDetails is Map
          ? _intValue(promptDetails['cached_tokens'])
          : 0,
    };
    lastCacheStats = Map<String, int>.from(stats);
    return stats;
  }

  static int _intValue(dynamic value) => value is num ? value.toInt() : 0;
}
