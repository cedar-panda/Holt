import 'dart:convert';

import 'package:crypto/crypto.dart';

/// AIHubMix-specific cache controls for its OpenAI-compatible chat endpoint.
///
/// AIHubMix routes several model families through one API. Claude uses
/// Anthropic `cache_control` (handled by [ClaudeCachePolicy]), while GPT 5.6+
/// uses a stable `prompt_cache_key` to improve automatic prefix matching.
abstract final class AihubMixCachePolicy {
  static bool supportsPromptCacheKey(String model) {
    final normalized = model.trim().toLowerCase();
    final match = RegExp(
      r'(?:^|[/_-])gpt[-_.]?([0-9]+)(?:[-_.]([0-9]+))?',
    ).firstMatch(normalized);
    if (match == null) return false;
    final major = int.tryParse(match.group(1) ?? '') ?? 0;
    final minor = int.tryParse(match.group(2) ?? '') ?? 0;
    return major > 5 || (major == 5 && minor >= 6);
  }

  static String promptCacheKey({
    required String namespace,
    required String channel,
    required String model,
  }) {
    final canonical = <String>[
      namespace.trim(),
      channel.trim().toLowerCase(),
      model.trim().toLowerCase(),
    ].join('\u0000');
    final digest = sha256.convert(utf8.encode(canonical)).toString();
    return 'holt-aihubmix-${digest.substring(0, 24)}';
  }
}
