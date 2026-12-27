/// Provider-neutral reasoning strength shared by settings, UI, and adapters.
abstract final class ReasoningEffort {
  /// Let the provider/model use its native default. No explicit reasoning
  /// strength is sent on the wire.
  static const String auto = 'auto';

  /// Source-compatibility alias. Persisted legacy `off` values are migrated to
  /// [auto] by [normalize] instead of continuing to promise that every model
  /// can actually disable reasoning.
  static const String off = auto;
  static const String low = 'low';
  static const String medium = 'medium';
  static const String high = 'high';

  static const Set<String> values = <String>{auto, low, medium, high};

  static String normalize(String? value, {String fallback = medium}) {
    final normalized = (value ?? '').trim().toLowerCase();
    if (normalized == 'off' ||
        normalized == 'none' ||
        normalized == 'default') {
      return auto;
    }
    if (values.contains(normalized)) return normalized;
    if (normalized == 'xhigh' || normalized == 'max') return high;
    return values.contains(fallback) ? fallback : medium;
  }

  static bool isEnabled(String? value) => normalize(value) != auto;
}

/// 思考鏈要給 user 看哪一種。跟 [ReasoningEffort] 互不影響：
/// 強度是模型自己用多少力，永遠照選的送；這裡只管顯示。
enum ThinkingDisplay {
  /// 不顯示思考（模型照樣按強度想）。
  off,

  /// 顯示模型原生回傳的思考。
  model,

  /// 角色口吻手寫心聲（`<think>`），規則進可快取的 control 層。
  handwritten;

  static ThinkingDisplay parse(String? raw) => ThinkingDisplay.values
      .firstWhere((v) => v.name == raw, orElse: () => ThinkingDisplay.off);

  /// 請求要不要把模型原生思考帶回來。
  bool get showsNativeReasoning => this == ThinkingDisplay.model;

  /// 回覆裡的 `<think>` 要不要留著顯示。
  bool get keepsVisibleThinking => this != ThinkingDisplay.off;
}
