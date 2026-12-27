import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../services/model_price_book.dart';
import '../widgets/gradient_background.dart';
import '../memory/database.dart';
import '../utils/latest_request_gate.dart';
import '../widgets/faded_scroll_body.dart';
import '../widgets/managed_text_controllers.dart';
import '../theme/holt_page_transitions.dart';

/// 用量監控面板
class UsageDashboardScreen extends StatefulWidget {
  const UsageDashboardScreen({super.key});

  @override
  State<UsageDashboardScreen> createState() => _UsageDashboardScreenState();
}

class _UsageDashboardScreenState extends State<UsageDashboardScreen> {
  int _period = 0; // 0=今天 1=本週 2=本月
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _dailyData = [];
  List<Map<String, dynamic>> _modelBreakdown = [];
  List<Map<String, dynamic>> _requestKindBreakdown = [];
  List<Map<String, dynamic>> _unpricedUsage = [];
  Map<String, ModelPrice> _prices = {};
  _CostEstimate _estimate = _CostEstimate();
  bool _isLoading = true;
  final LatestRequestGate _loadGate = LatestRequestGate();

  static List<String> get _periods => [
    L.get('usage_period_today'),
    L.get('usage_period_week'),
    L.get('usage_period_month'),
  ];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  (DateTime, DateTime) _getRange() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (_period) {
      case 0:
        return (today, today.add(const Duration(days: 1)));
      case 1:
        final weekStart = today.subtract(Duration(days: today.weekday - 1));
        return (weekStart, today.add(const Duration(days: 1)));
      case 2:
        final monthStart = DateTime(now.year, now.month, 1);
        return (monthStart, today.add(const Duration(days: 1)));
      default:
        return (today, today.add(const Duration(days: 1)));
    }
  }

  Future<void> _loadData() async {
    final generation = _loadGate.begin();
    final period = _period;
    final (from, to) = _getRange();
    final summary = await DatabaseHelper.getUsageSummary(from, to);
    final daily = await DatabaseHelper.getDailyUsage(from, to);
    final models = await DatabaseHelper.getUsageByModel(from, to);
    final requestKinds = await DatabaseHelper.getUsageByRequestKind(from, to);
    final unpriced = await DatabaseHelper.getUnpricedUsage(from, to);
    final prices = await ModelPriceBook.load();

    if (!mounted || period != _period || !_loadGate.isCurrent(generation)) {
      return;
    }
    setState(() {
      _summary = summary;
      _dailyData = daily;
      _modelBreakdown = models;
      _requestKindBreakdown = requestKinds;
      _unpricedUsage = unpriced;
      _applyPrices(prices);
      _isLoading = false;
    });
    unawaited(_refreshPrices(generation));
  }

  /// 先用手邊的單價顯示，公開牌價抓到再更新數字。
  Future<void> _refreshPrices(int generation) async {
    final prices = await ModelPriceBook.refresh([
      for (final row in _unpricedUsage)
        if ((row['token_requests'] as num) > 0)
          (provider: row['provider'] as String, model: row['model'] as String),
    ]);
    if (!mounted || !_loadGate.isCurrent(generation)) return;
    setState(() => _applyPrices(prices));
  }

  void _applyPrices(Map<String, ModelPrice> prices) {
    _prices = prices;
    _estimate = _CostEstimate.from(_unpricedUsage, prices);
  }

  static String _money(double value) => value == 0
      ? '\$0'
      : value < 0.001
      ? '< \$0.001'
      : '\$${value.toStringAsFixed(value < 1 ? 4 : 2)}';

  /// 只要含估算就加「約」；[known] 為 false 且沒有估算＝不知道，不寫成 0。
  static String _costLabel({
    required bool known,
    required double actual,
    required double? estimated,
  }) {
    if (estimated == null) return known ? _money(actual) : '—';
    final total = _money(actual + estimated);
    return L.pick(en: '~$total', zhTW: '約 $total', zhCN: '约 $total');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              // 頂部
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: YanciTheme.spacingSm,
                  vertical: YanciTheme.spacingXs,
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_ios_rounded,
                        size: 20,
                        color: YanciTheme.textPrimary,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        L.get('usage_header'),
                        textAlign: TextAlign.center,
                        style: YanciTheme.headingMedium,
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
              // 時段切換
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: YanciTheme.spacingMd,
                ),
                child: Row(
                  children: List.generate(3, (i) {
                    final isActive = i == _period;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _period = i;
                            _isLoading = true;
                          });
                          _loadData();
                        },
                        child: Container(
                          margin: EdgeInsets.only(right: i < 2 ? 8 : 0),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: isActive
                                ? YanciTheme.accent.withValues(alpha: 0.15)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(
                              YanciTheme.radiusSm,
                            ),
                          ),
                          child: Text(
                            _periods[i],
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isActive
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: isActive
                                  ? YanciTheme.accent
                                  : YanciTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              const SizedBox(height: YanciTheme.spacingMd),
              // 內容
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : FadedScrollBody(
                        builder: (controller) => ListView(
                          controller: controller,
                          padding: const EdgeInsets.symmetric(
                            horizontal: YanciTheme.spacingMd,
                          ),
                          children: [
                            _buildSummaryCards(),
                            if (_requestKindBreakdown.isNotEmpty) ...[
                              const SizedBox(height: YanciTheme.spacingLg),
                              _buildRequestKindBreakdown(),
                            ],
                            if (_dailyData.length > 1) ...[
                              const SizedBox(height: YanciTheme.spacingLg),
                              _buildChart(),
                            ],
                            const SizedBox(height: YanciTheme.spacingLg),
                            _buildModelBreakdown(),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══ 摘要卡片 ═══
  Widget _buildSummaryCards() {
    final cost = (_summary['total_cost'] as num?)?.toDouble() ?? 0.0;
    final prompt = (_summary['total_prompt'] as num?)?.toInt() ?? 0;
    final completion = (_summary['total_completion'] as num?)?.toInt() ?? 0;
    final cacheRateInput = (_summary['cache_rate_input'] as num?)?.toInt() ?? 0;
    final cacheRateHit = (_summary['cache_rate_hit'] as num?)?.toInt() ?? 0;
    final cacheRate = cacheRateInput <= 0
        ? null
        : (cacheRateHit / cacheRateInput).clamp(0.0, 1.0);
    final requests = (_summary['total_requests'] as num?)?.toInt() ?? 0;
    final knownCostRequests =
        (_summary['known_cost_requests'] as num?)?.toInt() ?? 0;

    return Column(
      children: [
        // 主卡片：費用
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: YanciTheme.aiBubble.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
            border: Border.all(color: YanciTheme.accent.withValues(alpha: 0.2)),
          ),
          child: Column(
            children: [
              Text(
                _costLabel(
                  known: knownCostRequests > 0,
                  actual: cost,
                  estimated: _estimate.total,
                ),
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w300,
                  color: YanciTheme.accent,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                L.fmt('n_period_total', [_periods[_period]]),
                style: YanciTheme.bodySmall,
              ),
              if (_estimate.total case final estimated?) ...[
                const SizedBox(height: 8),
                Text(
                  L.pick(
                    en: 'Billed ${_money(cost)} · estimated ${_money(estimated)}',
                    zhTW: '實際 ${_money(cost)} · 估算 ${_money(estimated)}',
                    zhCN: '实际 ${_money(cost)} · 估算 ${_money(estimated)}',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    color: YanciTheme.textPrimary,
                  ),
                ),
              ],
              if (_estimate.missingRequests > 0) ...[
                const SizedBox(height: 4),
                Text(
                  L.pick(
                    en: '${_estimate.missingRequests} more requests have no price',
                    zhTW: '另有 ${_estimate.missingRequests} 次算不出金額',
                    zhCN: '另有 ${_estimate.missingRequests} 次算不出金额',
                  ),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11,
                    color: YanciTheme.textSecondary.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 三格
        Row(
          children: [
            _miniCard('$requests', L.get('usage_requests')),
            const SizedBox(width: 8),
            _miniCard(_formatK(prompt + completion), 'tokens'),
            const SizedBox(width: 8),
            _miniCard(
              cacheRate == null
                  ? '—'
                  : '${(cacheRate * 100).toStringAsFixed(1)}%',
              L.pick(en: 'Est. cache rate', zhTW: '預估命中率', zhCN: '预估命中率'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          L.get('usage_reference_notice'),
          textAlign: TextAlign.center,
          style: YanciTheme.bodySmall.copyWith(
            color: YanciTheme.textSecondary.withValues(alpha: 0.5),
          ),
        ),
        if (cacheRateInput > 0) ...[
          const SizedBox(height: 4),
          Text(
            L.pick(
              en: 'Estimated from provider-reported chat and call tokens: cache read ÷ (input + cache read + cache write).',
              zhTW: '依服務商回傳的文字與通話 token 估算：快取讀取 ÷（輸入＋快取讀取＋快取寫入）。',
              zhCN: '依服务商返回的文字与通话 token 估算：缓存读取 ÷（输入＋缓存读取＋缓存写入）。',
            ),
            textAlign: TextAlign.center,
            style: YanciTheme.bodySmall.copyWith(
              fontSize: 10,
              color: YanciTheme.textSecondary.withValues(alpha: 0.62),
            ),
          ),
        ],
      ],
    );
  }

  Widget _miniCard(String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: YanciTheme.glassWhite,
          borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: YanciTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 10, color: YanciTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestKindBreakdown() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(L.get('usage_request_breakdown'), style: YanciTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _requestKindBreakdown
              .map((item) {
                final kind = item['request_kind'] as String? ?? 'unknown';
                final requests = (item['requests'] as num?)?.toInt() ?? 0;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: YanciTheme.glassWhite,
                    borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: _requestKindLabel(kind),
                          style: TextStyle(
                            fontSize: 11,
                            color: YanciTheme.textSecondary,
                          ),
                        ),
                        TextSpan(
                          text: '  $requests',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: YanciTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              })
              .toList(growable: false),
        ),
      ],
    );
  }

  String _requestKindLabel(String kind) {
    const keys = <String, String>{
      'chat': 'usage_kind_chat',
      'summary': 'usage_kind_summary',
      'memory': 'usage_kind_memory',
      'embedding': 'usage_kind_embedding',
      'worldbook': 'usage_kind_worldbook',
      'guide': 'usage_kind_guide',
      'image': 'usage_kind_image',
      'signature': 'usage_kind_signature',
      'call': 'usage_kind_call',
      'sticker': 'usage_kind_sticker',
      'conversation_title': 'usage_kind_conversation_title',
      'keep_alive': 'usage_kind_keep_alive',
      'web_search': 'usage_kind_web_search',
      'tts': 'usage_kind_tts',
    };
    return L.get(keys[kind] ?? 'usage_kind_unknown');
  }

  // ═══ 折線圖 ═══
  Widget _buildChart() {
    return Container(
      height: 160,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: YanciTheme.glassWhite,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
      ),
      child: CustomPaint(
        size: const Size(double.infinity, 128),
        painter: _UsageChartPainter(
          data: [
            for (final day in _dailyData)
              <String, dynamic>{
                ...day,
                'cost':
                    ((day['cost'] as num?)?.toDouble() ?? 0) +
                    (_estimate.byDate[day['date']] ?? 0),
              },
          ],
          accentColor: YanciTheme.accent,
          textColor: YanciTheme.textSecondary,
          gridColor: YanciTheme.textSecondary.withValues(alpha: 0.1),
        ),
      ),
    );
  }

  // ═══ 模型分佈 ═══
  Widget _buildModelBreakdown() {
    if (_modelBreakdown.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(YanciTheme.spacingLg),
          child: Text(
            L.get('usage_no_data'),
            style: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.textSecondary.withValues(alpha: 0.5),
            ),
          ),
        ),
      );
    }

    double totalOf(Map<String, dynamic> row) =>
        ((row['cost'] as num?)?.toDouble() ?? 0) +
        (_estimate.byModel[_CostEstimate.rowKey(row)] ?? 0);
    final models = List.of(_modelBreakdown)
      ..sort((a, b) => totalOf(b).compareTo(totalOf(a)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(L.get('usage_model_dist'), style: YanciTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          L.pick(
            en: 'Estimates use public list prices. Tap a model to set your own.',
            zhTW: '估算用的是公開牌價，點模型可以改成自己的單價。',
            zhCN: '估算用的是公开牌价，点模型可以改成自己的单价。',
          ),
          style: TextStyle(fontSize: 10, color: YanciTheme.textSecondary),
        ),
        const SizedBox(height: 8),
        ...models.map((m) {
          final model = m['model'] as String? ?? '?';
          final provider = m['provider'] as String? ?? '';
          final tokens = (m['total_tokens'] as num?)?.toInt() ?? 0;
          final cost = (m['cost'] as num?)?.toDouble() ?? 0.0;
          final reqs = (m['requests'] as num?)?.toInt() ?? 0;
          final knownCostRequests =
              (m['known_cost_requests'] as num?)?.toInt() ?? 0;

          // 短名
          final shortName = model.contains('/') ? model.split('/').last : model;

          final card = Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: YanciTheme.glassWhite,
              borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shortName,
                        style: YanciTheme.bodyText.copyWith(fontSize: 13),
                      ),
                      Text(
                        provider.isEmpty
                            ? L.fmt('n_reqs_tokens', [reqs, _formatK(tokens)])
                            : '$provider · ${L.fmt('n_reqs_tokens', [reqs, _formatK(tokens)])}',
                        style: TextStyle(
                          fontSize: 10,
                          color: YanciTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  _costLabel(
                    known: knownCostRequests > 0,
                    actual: cost,
                    estimated: _estimate.byModel[_CostEstimate.rowKey(m)],
                  ),
                  style: TextStyle(
                    fontSize: 13,
                    color: YanciTheme.accent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          );
          // 每次都有實際金額、或沒有 token 可算的，填單價沒有用。
          if (!_estimate.priceable.contains(_CostEstimate.rowKey(m))) {
            return card;
          }
          return GestureDetector(
            key: ValueKey('usage-price-$provider-$model'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_editPrice(provider, model)),
            child: card,
          );
        }),
      ],
    );
  }

  Future<void> _editPrice(String provider, String model) async {
    final current = _prices[ModelPriceBook.keyOf(provider, model)];
    final result = await showHoltDialog<({ModelPrice? price})>(
      context: context,
      builder: (_) => _ModelPriceDialog(model: model, current: current),
    );
    if (result == null) return;
    await ModelPriceBook.setManual(provider, model, result.price);
    if (mounted) await _loadData();
  }

  String _formatK(int n) {
    if (n < 1000) return '$n';
    if (n < 10000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '${(n / 1000).round()}k';
  }
}

/// 沒回金額的請求按單價估出來的錢。
class _CostEstimate {
  _CostEstimate();

  factory _CostEstimate.from(
    List<Map<String, dynamic>> rows,
    Map<String, ModelPrice> prices,
  ) {
    final result = _CostEstimate();
    for (final row in rows) {
      int count(String key) => (row[key] as num?)?.toInt() ?? 0;
      final key = rowKey(row);
      final tokenRequests = count('token_requests');
      if (tokenRequests > 0) result.priceable.add(key);
      result.missingRequests += count('untracked_requests');

      final price =
          prices[ModelPriceBook.keyOf(
            row['provider'] as String,
            row['model'] as String,
          )];
      final recorded = (row['recorded_cost'] as num?)?.toDouble() ?? 0;
      if (price == null) result.missingRequests += tokenRequests;
      if (recorded == 0 && (price == null || tokenRequests == 0)) continue;

      final cost =
          recorded +
          (price?.costOf(
                promptTokens: count('prompt'),
                completionTokens: count('completion'),
                cacheReadTokens: count('cache_read'),
                cacheWriteTokens: count('cache_write'),
                cacheWrite1hTokens: count('cache_write_1h'),
              ) ??
              0);
      final date = row['date'] as String;
      result
        ..total = (result.total ?? 0) + cost
        ..byModel[key] = (result.byModel[key] ?? 0) + cost
        ..byDate[date] = (result.byDate[date] ?? 0) + cost;
    }
    return result;
  }

  static String rowKey(Map<String, dynamic> row) =>
      '${row['provider']}|${row['model']}';

  /// null＝這段時間沒有任何估得出來的請求。
  double? total;
  int missingRequests = 0;
  final Map<String, double> byModel = {};
  final Map<String, double> byDate = {};
  final Set<String> priceable = {};
}

class _ModelPriceDialog extends StatelessWidget {
  const _ModelPriceDialog({required this.model, required this.current});

  final String model;
  final ModelPrice? current;

  static String _text(double? value) =>
      value == null ? '' : double.parse(value.toStringAsFixed(6)).toString();

  @override
  Widget build(BuildContext context) {
    final labels = <String>[
      L.pick(en: 'Input', zhTW: '輸入', zhCN: '输入'),
      L.pick(en: 'Output', zhTW: '輸出', zhCN: '输出'),
      L.pick(en: 'Cache read', zhTW: '快取讀取', zhCN: '缓存读取'),
      L.pick(en: 'Cache write', zhTW: '快取寫入', zhCN: '缓存写入'),
    ];
    final source = switch (current?.source) {
      null => L.pick(en: 'no price yet', zhTW: '還沒有單價', zhCN: '还没有单价'),
      ModelPriceSource.manual => L.pick(
        en: 'set by you',
        zhTW: '你填的',
        zhCN: '你填的',
      ),
      ModelPriceSource.aihubmix => L.pick(
        en: 'AiHubMix list price',
        zhTW: 'AiHubMix 牌價',
        zhCN: 'AiHubMix 牌价',
      ),
      ModelPriceSource.openrouter => L.pick(
        en: 'OpenRouter list price',
        zhTW: 'OpenRouter 牌價',
        zhCN: 'OpenRouter 牌价',
      ),
    };
    return ManagedTextControllers(
      initialValues: <String>[
        _text(current?.input),
        _text(current?.output),
        _text(current?.cacheRead),
        _text(current?.cacheWrite),
      ],
      builder: (context, controllers) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        scrollable: true,
        title: Text(model.split('/').last, style: YanciTheme.headingMedium),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              L.pick(
                en: 'USD per 1M tokens · $source',
                zhTW: '美元／每百萬 token · $source',
                zhCN: '美元／每百万 token · $source',
              ),
              style: YanciTheme.bodySmall,
            ),
            for (final (index, controller) in controllers.indexed) ...[
              const SizedBox(height: 10),
              TextField(
                key: ValueKey('usage-price-field-$index'),
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: YanciTheme.bodyText,
                decoration: YanciTheme.themedInputDecoration(
                  labelText: labels[index],
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (current?.source == ModelPriceSource.manual)
            TextButton(
              onPressed: () => Navigator.pop(context, (price: null)),
              child: Text(
                L.pick(en: 'Use list price', zhTW: '改回牌價', zhCN: '改回牌价'),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L.get('cancel')),
          ),
          TextButton(
            onPressed: () {
              final values = <double?>[
                for (final controller in controllers)
                  double.tryParse(controller.text.trim().replaceAll(',', '.')),
              ];
              final input = values[0];
              final output = values[1];
              if (input == null || output == null) return;
              Navigator.pop(context, (
                price: ModelPrice(
                  input: input,
                  output: output,
                  // 沒填快取價就按一般輸入價算。
                  cacheRead: values[2] ?? input,
                  cacheWrite: values[3] ?? input,
                  source: ModelPriceSource.manual,
                ),
              ));
            },
            child: Text(L.get('save')),
          ),
        ],
      ),
    );
  }
}

/// 簡易折線圖
class _UsageChartPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final Color accentColor;
  final Color textColor;
  final Color gridColor;

  _UsageChartPainter({
    required this.data,
    required this.accentColor,
    required this.textColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    final costs = data
        .map((d) => (d['cost'] as num?)?.toDouble() ?? 0.0)
        .toList();
    final maxCost = costs.reduce(max);
    if (maxCost == 0) return;

    final chartH = size.height - 20;
    final chartW = size.width - 10;
    final stepX = chartW / (data.length - 1).clamp(1, 999);

    // 網格
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.5;
    for (var i = 0; i < 3; i++) {
      final y = chartH * i / 2;
      canvas.drawLine(Offset(0, y), Offset(chartW, y), gridPaint);
    }

    // 填充
    final fillPath = Path()..moveTo(0, chartH);
    final linePath = Path();

    for (var i = 0; i < costs.length; i++) {
      final x = i * stepX;
      final y = chartH - (costs[i] / maxCost * chartH);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }

    fillPath.lineTo((costs.length - 1) * stepX, chartH);
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accentColor.withValues(alpha: 0.2),
            accentColor.withValues(alpha: 0.02),
          ],
        ).createShader(Rect.fromLTWH(0, 0, chartW, chartH)),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = accentColor
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    // 點
    for (var i = 0; i < costs.length; i++) {
      final x = i * stepX;
      final y = chartH - (costs[i] / maxCost * chartH);
      canvas.drawCircle(Offset(x, y), 3, Paint()..color = accentColor);
    }

    // 日期標籤
    final labelStyle = TextStyle(fontSize: 9, color: textColor);
    for (var i = 0; i < data.length; i++) {
      if (data.length > 7 && i % 2 != 0 && i != data.length - 1) continue;
      final date = (data[i]['date'] as String? ?? '').substring(5);
      final tp = TextPainter(
        text: TextSpan(text: date, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(i * stepX - tp.width / 2, chartH + 4));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
