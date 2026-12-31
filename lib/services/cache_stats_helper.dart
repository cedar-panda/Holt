import 'api_adapter.dart';

/// 各 provider 緩存統計的統一讀取（chat_screen / call_screen 共用）
class CacheStatsHelper {
  /// 命中讀取的 token 數（>0 = 命中）
  static int readTokens(ApiUsage usage) => usage.cacheReadTokens;
}
