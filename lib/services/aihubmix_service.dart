import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_adapter.dart';
import 'cache/claude_cache_policy.dart';
import 'model_info.dart';
import 'openai_compatible_service.dart';
import 'reasoning_effort.dart';
import 'vertex_claude_service.dart';

/// AIHubMix direct gateway.
///
/// Text chat uses its OpenAI-compatible endpoint. AIHubMix is a multi-upstream
/// router. Cache controls are selected by upstream model family: Claude uses
/// Anthropic `cache_control`, GPT 5.6+ uses a stable `prompt_cache_key`, and
/// other families retain their documented automatic/route-dependent behavior.
class AihubMixService extends OpenAICompatibleService {
  static const String apiBaseUrl = 'https://aihubmix.com/v1';
  static const String chatCompletionsUrl = '$apiBaseUrl/chat/completions';
  static const String modelsUrl = '$apiBaseUrl/models';
  static const String imagesUrl = '$apiBaseUrl/images/generations';
  static const String advancedImagesUrl =
      'https://aihubmix.com/ai/v1/images/generations';
  static const String defaultImageModel = 'gemini-3.1-flash-image';

  /// Claude 走官網文件那條：Anthropic 原生 `/v1/messages`（緩存也照官網放）。
  /// 經 OpenAI 端點硬塞 `cache_control` 時，Opus 會被黏到會整包攔截的上游。
  static const String anthropicBaseUrl = 'https://aihubmix.com';

  AihubMixService({
    required super.apiKey,
    super.thinkingEnabled = false,
    super.reasoningEffort = ReasoningEffort.auto,
  }) : super(
         baseUrl: apiBaseUrl,
         providerId: 'aihubmix',
         providerLabel: 'AIHubMix',
         capabilities: const OpenAICompatibleCapabilities(
           supportsDeveloperRole: false,
           supportsMidConversationSystem: true,
           supportsCacheControl: true,
           supportsTools: true,
         ),
       );

  VertexClaudeService? _claudeDelegate;

  static bool _isClaude(String model) => ClaudeCachePolicy.isFamilyModel(model);

  VertexClaudeService _claude(String model) =>
      _claudeDelegate = VertexClaudeService.anthropicGateway(
        apiKey: apiKey,
        baseUrl: anthropicBaseUrl,
        modelId: model,
        providerId: 'aihubmix',
        thinkingEnabled: thinkingEnabled,
        reasoningEffort: reasoningEffort,
      );

  @override
  Future<String> sendMessage({
    required List<Map<String, String>> messages,
    required String model,
    String? systemPrompt,
    StructuredPrompt? structuredPrompt,
    ApiUsageCallback? onUsage,
  }) {
    if (!_isClaude(model)) {
      return super.sendMessage(
        messages: messages,
        model: model,
        systemPrompt: systemPrompt,
        structuredPrompt: structuredPrompt,
        onUsage: onUsage,
      );
    }
    return _claude(model).sendMessage(
      messages: messages,
      model: model,
      systemPrompt: systemPrompt,
      structuredPrompt: structuredPrompt,
      onUsage: onUsage,
    );
  }

  @override
  Stream<String> sendMessageStream({
    required List<Map<String, String>> messages,
    required String model,
    String? systemPrompt,
    StructuredPrompt? structuredPrompt,
    ApiUsageCallback? onUsage,
  }) {
    if (!_isClaude(model)) {
      return super.sendMessageStream(
        messages: messages,
        model: model,
        systemPrompt: systemPrompt,
        structuredPrompt: structuredPrompt,
        onUsage: onUsage,
      );
    }
    return _claude(model).sendMessageStream(
      messages: messages,
      model: model,
      systemPrompt: systemPrompt,
      structuredPrompt: structuredPrompt,
      onUsage: onUsage,
    );
  }

  @override
  void cancelActive() {
    _claudeDelegate?.cancelActive();
    _claudeDelegate = null;
    super.cancelActive();
  }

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
        throw Exception(
          OpenAICompatibleService.httpErrorMessage(
            response.statusCode,
            response.body,
            operation: '無法獲取 AIHubMix 模型列表',
          ),
        );
      }
      final decoded = jsonDecode(response.body);
      final rawModels = decoded is Map ? decoded['data'] : null;
      if (rawModels is! List) {
        throw const FormatException('AIHubMix 模型列表格式不正確');
      }
      final unique = <String, ModelInfo>{};
      for (final raw in rawModels.whereType<Map>()) {
        final id = '${raw['id'] ?? ''}'.trim();
        if (id.isEmpty) continue;
        final name = '${raw['name'] ?? raw['display_name'] ?? id}'.trim();
        final capabilities = raw['capabilities'];
        final capabilityMap = capabilities is Map ? capabilities : null;
        unique[id] = ModelInfo(
          id: id,
          name: name.isEmpty ? id : name,
          inputModalities: _stringList(
            raw['input_modalities'] ??
                raw['inputModalities'] ??
                capabilityMap?['input_modalities'],
          ),
          outputModalities: _stringList(
            raw['output_modalities'] ??
                raw['outputModalities'] ??
                capabilityMap?['output_modalities'],
          ),
          supportedParameters: _stringList(
            raw['supported_parameters'] ??
                raw['supportedParameters'] ??
                capabilityMap?['supported_parameters'],
          ),
        );
      }
      final models = unique.values.toList(growable: false);
      models.sort((left, right) => left.name.compareTo(right.name));
      return models;
    } finally {
      ownedClient?.close();
    }
  }

  static List<String> _stringList(Object? value) {
    if (value is List) {
      return value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
    }
    if (value is String && value.trim().isNotEmpty) {
      return <String>[value.trim()];
    }
    return const <String>[];
  }
}
