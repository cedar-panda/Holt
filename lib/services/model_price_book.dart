import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum ModelPriceSource { manual, aihubmix, openrouter }

/// 一個模型的單價，單位都是美元／每百萬 token。
class ModelPrice {
  const ModelPrice({
    required this.input,
    required this.output,
    required this.cacheRead,
    required this.cacheWrite,
    required this.source,
  });

  final double input;
  final double output;
  final double cacheRead;

  /// 一般（5 分鐘）快取寫入。
  final double cacheWrite;
  final ModelPriceSource source;

  /// 只有 Claude 會回報 1 小時快取寫入；官方定價是輸入價的 2 倍，5 分鐘是
  /// 1.25 倍，所以固定差 1.6 倍，不另外要使用者填一格。
  static const double _oneHourWriteRatio = 1.6;

  /// [promptTokens] 不含快取；[cacheWriteTokens] 已含 [cacheWrite1hTokens]。
  double costOf({
    required int promptTokens,
    required int completionTokens,
    required int cacheReadTokens,
    required int cacheWriteTokens,
    required int cacheWrite1hTokens,
  }) =>
      (promptTokens * input +
          completionTokens * output +
          cacheReadTokens * cacheRead +
          (cacheWriteTokens - cacheWrite1hTokens) * cacheWrite +
          cacheWrite1hTokens * cacheWrite * _oneHourWriteRatio) /
      1000000;

  Map<String, Object?> _toJson() => <String, Object?>{
    'in': input,
    'out': output,
    'read': cacheRead,
    'write': cacheWrite,
    'source': source.name,
  };

  static ModelPrice? _fromJson(Object? raw) {
    if (raw is! Map) return null;
    final input = raw['in'];
    final output = raw['out'];
    final read = raw['read'];
    final write = raw['write'];
    final source = ModelPriceSource.values.asNameMap()[raw['source']];
    if (input is! num ||
        output is! num ||
        read is! num ||
        write is! num ||
        source == null) {
      return null;
    }
    return ModelPrice(
      input: input.toDouble(),
      output: output.toDouble(),
      cacheRead: read.toDouble(),
      cacheWrite: write.toDouble(),
      source: source,
    );
  }
}

/// 模型單價表，給沒有在回覆裡帶金額的渠道估算用。
///
/// 不內建任何價錢：公開牌價從 AiHubMix／OpenRouter 的公開清單抓，使用者自己
/// 填的永遠優先，更新牌價不會蓋掉。
abstract final class ModelPriceBook {
  static const String _key = 'model_prices_v1';
  static const String _fetchedAtKey = 'model_prices_fetched_at';
  static const Duration _maxAge = Duration(days: 1);
  static final Uri _aihubmixUri = Uri.parse(
    'https://aihubmix.com/api/v1/models?type=llm',
  );
  static final Uri _openRouterUri = Uri.parse(
    'https://openrouter.ai/api/v1/models?output_modalities=all',
  );

  /// 牌價清單裡找不到的模型，這次開 App 期間不重複去問。
  static final Set<String> _notFound = <String>{};

  static String keyOf(String provider, String model) =>
      '${provider.toLowerCase()}|$model';

  static Future<Map<String, ModelPrice>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return <String, ModelPrice>{};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return <String, ModelPrice>{
      for (final entry in decoded.entries)
        entry.key: ?ModelPrice._fromJson(entry.value),
    };
  }

  static Future<void> _save(Map<String, ModelPrice> prices) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(<String, Object?>{
        for (final entry in prices.entries) entry.key: entry.value._toJson(),
      }),
    );
  }

  /// [price] 為 null＝拿掉自己填的，改回公開牌價（下次 [refresh] 補上）。
  static Future<void> setManual(
    String provider,
    String model,
    ModelPrice? price,
  ) async {
    final prices = await load();
    final key = keyOf(provider, model);
    if (price == null) {
      prices.remove(key);
      _notFound.remove(key);
    } else {
      prices[key] = price;
    }
    await _save(prices);
  }

  /// 替 [models] 補上或更新公開牌價，回傳更新後的整張表。
  ///
  /// 兩份清單都不需要金鑰，只送一個 GET，不帶任何使用紀錄。
  static Future<Map<String, ModelPrice>> refresh(
    Iterable<({String provider, String model})> models, {
    http.Client? client,
  }) async {
    final prices = await load();
    final prefs = await SharedPreferences.getInstance();
    final fetchedAt = DateTime.tryParse(prefs.getString(_fetchedAtKey) ?? '');
    final stale =
        fetchedAt == null || DateTime.now().difference(fetchedAt) > _maxAge;
    final wanted = <({String provider, String model})>[
      for (final item in models)
        if (_needsPrice(prices, keyOf(item.provider, item.model), stale)) item,
    ];
    if (wanted.isEmpty) return prices;

    final activeClient = client ?? http.Client();
    try {
      final (aihubmix, openRouter) = await (
        wanted.any((item) => _isAihubmix(item.provider))
            ? _fetchCatalogue(activeClient, _aihubmixUri, _parseAihubmix)
            : Future.value(const <String, ModelPrice>{}),
        _fetchCatalogue(activeClient, _openRouterUri, _parseOpenRouter),
      ).wait;
      if (aihubmix.isEmpty && openRouter.isEmpty) return prices;
      for (final item in wanted) {
        final key = keyOf(item.provider, item.model);
        final price =
            (_isAihubmix(item.provider) ? _find(aihubmix, item.model) : null) ??
            _find(openRouter, item.model);
        if (price == null) {
          _notFound.add(key);
        } else {
          prices[key] = price;
        }
      }
      await _save(prices);
      await prefs.setString(_fetchedAtKey, DateTime.now().toIso8601String());
      return prices;
    } finally {
      if (client == null) activeClient.close();
    }
  }

  static bool _needsPrice(
    Map<String, ModelPrice> prices,
    String key,
    bool stale,
  ) {
    final price = prices[key];
    if (price == null) return stale || !_notFound.contains(key);
    return stale && price.source != ModelPriceSource.manual;
  }

  static bool _isAihubmix(String provider) =>
      provider.toLowerCase() == 'aihubmix';

  /// 抓不到就當這份清單是空的：估算是輔助資訊，不該擋住用量頁。
  static Future<Map<String, ModelPrice>> _fetchCatalogue(
    http.Client client,
    Uri uri,
    ModelPrice? Function(Map<dynamic, dynamic> row) parse,
  ) async {
    try {
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return const <String, ModelPrice>{};
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final rows = decoded is Map ? decoded['data'] : null;
      if (rows is! List) return const <String, ModelPrice>{};
      final result = <String, ModelPrice>{};
      // 有些模型只以帶日期的版本列出（`…-flash-1214`），讓沒寫日期的也找得到。
      final undated = <String, ModelPrice>{};
      for (final row in rows.whereType<Map>()) {
        final id = '${row['model_id'] ?? row['id'] ?? ''}'.trim();
        // `:free` 之類是同一模型的特價變體，不能拿來當牌價。
        if (id.isEmpty || id.contains(':')) continue;
        final price = parse(row);
        if (price == null) continue;
        final name = _normalize(id);
        result.putIfAbsent(name, () => price);
        undated.putIfAbsent(
          name.replaceFirst(RegExp(r'-\d{4,8}$'), ''),
          () => price,
        );
      }
      return <String, ModelPrice>{...undated, ...result};
    } catch (_) {
      return const <String, ModelPrice>{};
    }
  }

  static ModelPrice? _parseAihubmix(Map<dynamic, dynamic> row) => _parsePricing(
    row['pricing'],
    inputKey: 'input',
    outputKey: 'output',
    readKey: 'cache_read',
    writeKey: 'cache_write',
    scale: 1,
    source: ModelPriceSource.aihubmix,
  );

  /// OpenRouter 的單價是「每個 token」的字串。
  static ModelPrice? _parseOpenRouter(Map<dynamic, dynamic> row) =>
      _parsePricing(
        row['pricing'],
        inputKey: 'prompt',
        outputKey: 'completion',
        readKey: 'input_cache_read',
        writeKey: 'input_cache_write',
        scale: 1000000,
        source: ModelPriceSource.openrouter,
      );

  static ModelPrice? _parsePricing(
    Object? pricing, {
    required String inputKey,
    required String outputKey,
    required String readKey,
    required String writeKey,
    required double scale,
    required ModelPriceSource source,
  }) {
    if (pricing is! Map) return null;
    // 負數是動態路由的佔位值，不是價錢。
    double? price(String key) {
      final value = double.tryParse('${pricing[key]}');
      return value == null || value < 0 ? null : value * scale;
    }

    final input = price(inputKey);
    if (input == null) return null;
    // 清單把「沒有快取價」寫成缺欄或 0；沒有就按一般輸入價算。
    double cachePrice(String key) {
      final value = price(key);
      return value == null || value == 0 ? input : value;
    }

    return ModelPrice(
      input: input,
      output: price(outputKey) ?? 0,
      cacheRead: cachePrice(readKey),
      cacheWrite: cachePrice(writeKey),
      source: source,
    );
  }

  static ModelPrice? _find(Map<String, ModelPrice> catalogue, String model) {
    final name = _normalize(model);
    return catalogue[name] ??
        catalogue[name.replaceFirst(RegExp(r'-think(?:ing)?$'), '')];
  }

  /// 各家寫法不同：`anthropic/claude-opus-4.6` 與 `claude-opus-4-6` 是同一個。
  static String _normalize(String model) =>
      model.split('/').last.toLowerCase().replaceAll('.', '-');
}
