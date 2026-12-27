import 'aihubmix_service.dart';
import 'deepseek_service.dart';
import 'deepinfra_service.dart';
import 'gemini_service.dart';
import 'model_info.dart';
import 'openai_compatible_service.dart';
import 'openrouter_service.dart';
import 'sakana_service.dart';
import 'zenmux_service.dart';
import 'xai_service.dart';
import 'vertex_claude_service.dart';

/// Provider-neutral model discovery used by the API settings screen.
///
/// Keeping dispatch here prevents a provider switch from accidentally reusing
/// another provider's key, endpoint, parser, or error label.
abstract final class ProviderModelCatalog {
  static const Set<String> remoteProviders = <String>{
    'aihubmix',
    'openrouter',
    'xai',
    'gemini',
    'deepseek',
    'deepinfra',
    'sakana',
    'zenmux',
    'openai_compatible',
    'vertex_ai',
  };

  static String _normalize(String provider) {
    final value = provider.trim();
    return value == 'aihubmax' ? 'aihubmix' : value;
  }

  static bool supports(String provider) =>
      remoteProviders.contains(_normalize(provider));

  static String label(String provider) => switch (_normalize(provider)) {
    'aihubmix' => 'AIHubMix',
    'openrouter' => 'OpenRouter',
    'xai' => 'xAI',
    'gemini' => 'Gemini',
    'deepseek' => 'DeepSeek',
    'deepinfra' => 'DeepInfra',
    'sakana' => 'Sakana AI',
    'zenmux' => 'ZenMux',
    'openai_compatible' => 'OpenAI Compatible',
    'bedrock' => 'AWS Bedrock',
    'vertex_ai' => 'Vertex AI',
    'thinking_machines' => 'Inkling',
    'local_api' => 'Local API',
    'local' => 'On-device',
    _ => provider,
  };

  /// Repairs reply metadata written by older builds that fetched provider and
  /// model independently. Inkling model IDs are provider-exclusive, so a
  /// mismatched saved provider can be corrected without guessing.
  static String canonicalReplyProvider({
    required String savedProvider,
    required String model,
  }) {
    final normalizedModel = model.trim().toLowerCase();
    if (normalizedModel == 'inkling' ||
        normalizedModel.startsWith('inkling-') ||
        normalizedModel.startsWith('tinker/inkling') ||
        normalizedModel.startsWith('thinkingmachines/inkling')) {
      return 'thinking_machines';
    }
    return _normalize(savedProvider);
  }

  static String providerTag(String provider) => switch (_normalize(provider)) {
    'aihubmix' => 'aihubmix',
    'openai_compatible' => 'openai_compatible',
    'xai' => 'xai',
    'gemini' => 'gemini',
    'deepseek' => 'deepseek',
    'deepinfra' => 'deepinfra',
    'sakana' => 'sakana',
    'zenmux' => 'zenmux',
    'vertex_ai' => 'vertex_ai',
    _ => 'openrouter',
  };

  static bool looksUsableKey(String provider, String key) {
    provider = _normalize(provider);
    final normalized = key.trim();
    return switch (provider) {
      'aihubmix' =>
        normalized.toLowerCase().startsWith('sk') && normalized.length >= 8,
      'openrouter' => normalized.startsWith('sk-or-'),
      'gemini' ||
      'xai' ||
      'deepseek' ||
      'deepinfra' ||
      'sakana' ||
      'zenmux' => normalized.length >= 8,
      _ => false,
    };
  }

  static Future<List<ModelInfo>> fetch({
    required String provider,
    required String apiKey,
    String baseUrl = '',
    String projectId = '',
  }) => switch (_normalize(provider)) {
    'aihubmix' => AihubMixService.fetchModels(apiKey),
    'openai_compatible' => OpenAICompatibleService.fetchModels(
      baseUrl: baseUrl,
      apiKey: apiKey,
    ),
    'xai' => XaiService.fetchModels(apiKey),
    'gemini' => GeminiService.fetchModels(apiKey),
    'deepseek' => DeepSeekService.fetchModels(apiKey),
    'deepinfra' => DeepInfraService.fetchModels(apiKey),
    'sakana' => SakanaService.fetchModels(apiKey),
    'zenmux' => ZenMuxService.fetchModels(apiKey),
    'openrouter' => OpenRouterService.fetchModels(apiKey),
    'vertex_ai' => VertexClaudeService.fetchModels(
      serviceAccountJson: apiKey,
      projectId: projectId,
    ),
    _ => Future<List<ModelInfo>>.error(
      UnsupportedError('Provider does not expose model discovery: $provider'),
    ),
  };

  /// Embedding discovery is intentionally separate from chat models. Only
  /// entries whose id/name contains "embedding" are exposed to the picker.
  static Future<List<ModelInfo>> fetchEmbeddingModels({
    required String provider,
    required String apiKey,
    String baseUrl = '',
  }) async {
    final discovered = switch (provider) {
      'openrouter' => await OpenRouterService.fetchEmbeddingModels(apiKey),
      'gemini' => await GeminiService.fetchEmbeddingModels(apiKey),
      'deepinfra' => await DeepInfraService.fetchEmbeddingModels(apiKey),
      _ => await fetch(provider: provider, apiKey: apiKey, baseUrl: baseUrl),
    };
    return discovered
        .where((model) {
          if (provider == 'deepinfra') return true;
          final searchable = '${model.id} ${model.name}'.toLowerCase();
          return searchable.contains('embedding');
        })
        .toList(growable: false);
  }
}
