/// Anthropic prompt-cache capability detection.
///
/// Keep this class declarative: the established Claude transport and rolling
/// breakpoints remain in their provider adapters. This policy only answers
/// whether a selected route/model belongs to that existing implementation.
abstract final class ClaudeCachePolicy {
  static const Set<String> _providers = <String>{
    'aihubmix',
    'openrouter',
    'openai_compatible',
    'bedrock',
    'aws_bedrock',
    'vertex_ai',
    'vertex',
    'anthropic',
    'claude',
  };

  static const List<String> _familyKeywords = <String>[
    'claude',
    'anthropic',
    'opus',
    'sonnet',
    'haiku',
    'fable',
    'mythos',
  ];

  static bool isFamilyModel(String model) {
    final normalized = model.trim().toLowerCase();
    return normalized.isNotEmpty && _familyKeywords.any(normalized.contains);
  }

  static bool supportsRoute(String provider) =>
      _providers.contains(provider.trim().toLowerCase());

  /// Claude prompt-cache routes (including AIHubMix Claude) use 1-hour TTL.
  static bool supportsOneHour({
    required String provider,
    required String model,
  }) => matches(provider: provider, model: model);

  static bool matches({required String provider, required String model}) =>
      supportsRoute(provider) && isFamilyModel(model);

  static Map<String, String>? cacheControl({
    required String provider,
    required String model,
  }) {
    if (!matches(provider: provider, model: model)) return null;
    if (!supportsOneHour(provider: provider, model: model)) {
      return const <String, String>{'type': 'ephemeral'};
    }
    return const <String, String>{'type': 'ephemeral', 'ttl': '1h'};
  }
}
