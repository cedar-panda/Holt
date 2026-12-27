import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api_adapter.dart';
import 'api_error_localizer.dart';
import 'gemini_service.dart';
import 'google_service_account_auth.dart';
import 'model_info.dart';
import 'openai_compatible_service.dart';
import 'reasoning_effort.dart';
import 'settings/memory_settings.dart';
import 'stream_transport.dart';
import 'system_context_debug.dart';
import 'token_estimator.dart';

class VertexClaudeService implements ApiAdapter {
  static const String defaultLocation = 'global';
  static const String anthropicVersion = 'vertex-2023-10-16';
  static const Duration defaultStreamIdleTimeout = Duration(seconds: 90);

  static const List<String> commonLocations = <String>[
    'global',
    'us',
    'eu',
    'us-east5',
    'asia-southeast1',
  ];

  static Map<String, int> lastCacheStats = <String, int>{};

  static void resetCacheStats() {
    lastCacheStats = <String, int>{};
  }

  static void clearAuthCache() {
    GoogleServiceAccountAuth.clearCache();
  }

  final String serviceAccountJson;
  final String projectId;
  final String location;
  final String modelId;
  final bool thinkingEnabled;
  final String reasoningEffort;
  final Duration streamIdleTimeout;

  /// 走 Anthropic 原生 Messages API 的中轉（AIHubMix 等）。有 base URL 就
  /// 用 x-api-key 認證、打 `{base}/v1/messages`，不碰 GCP。
  final String gatewayApiKey;
  final String gatewayBaseUrl;
  final String providerId;
  final http.Client? _injectedClient;
  final DateTime Function()? _clock;
  http.Client? _activeClient;
  ApiAdapter? _activeDelegate;

  VertexClaudeService({
    required this.serviceAccountJson,
    required this.modelId,
    this.projectId = '',
    this.location = defaultLocation,
    this.thinkingEnabled = false,
    this.reasoningEffort = ReasoningEffort.auto,
    this.streamIdleTimeout = defaultStreamIdleTimeout,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : gatewayApiKey = '',
       gatewayBaseUrl = '',
       providerId = 'vertex_ai',
       _injectedClient = httpClient,
       _clock = clock;

  VertexClaudeService.anthropicGateway({
    required String apiKey,
    required String baseUrl,
    required this.modelId,
    required this.providerId,
    this.thinkingEnabled = false,
    this.reasoningEffort = ReasoningEffort.auto,
    this.streamIdleTimeout = defaultStreamIdleTimeout,
    http.Client? httpClient,
  }) : serviceAccountJson = '',
       projectId = '',
       location = defaultLocation,
       gatewayApiKey = apiKey.trim(),
       gatewayBaseUrl = baseUrl,
       _injectedClient = httpClient,
       _clock = null;

  static const String gatewayAnthropicVersion = '2023-06-01';

  bool get _isGateway => gatewayBaseUrl.isNotEmpty;
  bool get _isAihubMixGateway =>
      _isGateway && providerId.trim().toLowerCase() == 'aihubmix';
  String get _label => _isGateway ? 'AIHubMix' : 'Vertex AI';

  Uri _gatewayUri() => Uri.parse(
    '${gatewayBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/messages',
  );

  Future<Map<String, String>> _authHeaders(
    GoogleServiceAccountCredentials? creds,
    http.Client client, {
    required bool forceRefresh,
  }) async {
    if (creds == null) {
      return <String, String>{
        'x-api-key': gatewayApiKey,
        'anthropic-version': gatewayAnthropicVersion,
      };
    }
    final token = await _obtainAccessToken(
      creds,
      client,
      forceRefresh: forceRefresh,
    );
    return <String, String>{'Authorization': 'Bearer $token'};
  }

  static const String _apiDomain = 'googleapis.com';
  static const String _apiServicePrefix = 'aiplatform';

  /// Converts Vertex model names to the stable `publisher/model` form.
  ///
  /// Older builds stored bare Claude IDs, so those remain accepted and are
  /// upgraded to the Anthropic publisher automatically.
  static String normalizeModelId(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final fullMatch = RegExp(
      r'^publishers/([^/]+)/models/([^/]+)$',
    ).firstMatch(trimmed);
    if (fullMatch != null) {
      trimmed = '${fullMatch.group(1)}/${fullMatch.group(2)}';
    }
    if (trimmed.endsWith('@default')) {
      trimmed = trimmed.substring(0, trimmed.length - '@default'.length);
    }
    if (!trimmed.contains('/') && trimmed.startsWith('claude-')) {
      return 'anthropic/$trimmed';
    }
    if (!trimmed.contains('/') && trimmed.startsWith('gemini-')) {
      return 'google/$trimmed';
    }
    return trimmed;
  }

  static ({String publisher, String model}) _modelParts(String raw) {
    final normalized = normalizeModelId(raw);
    final slash = normalized.indexOf('/');
    if (slash <= 0 || slash == normalized.length - 1) {
      return (publisher: '', model: normalized);
    }
    return (
      publisher: normalized.substring(0, slash),
      model: normalized.substring(slash + 1),
    );
  }

  /// Resolves the Vertex AI API host for a given location.
  static String apiHostForLocation(String rawLocation) {
    final loc = rawLocation.trim().toLowerCase();
    if (loc.isEmpty || loc == 'global') {
      return '$_apiServicePrefix.$_apiDomain';
    }
    if (loc == 'us' || loc == 'eu') {
      return '$_apiServicePrefix.$loc.rep.$_apiDomain';
    }
    return '$loc-$_apiServicePrefix.$_apiDomain';
  }

  /// Resolves the GCP Project ID from explicit override or Service Account JSON.
  static String resolveProjectId({
    required String serviceAccountJson,
    String overrideProjectId = '',
  }) {
    final override = overrideProjectId.trim();
    if (override.isNotEmpty) return override;
    final creds = GoogleServiceAccountCredentials.parse(serviceAccountJson);
    final fromJson = (creds.projectId ?? '').trim();
    if (fromJson.isEmpty) {
      throw const FormatException(
        'Project ID is missing in both settings and Service Account JSON.',
      );
    }
    return fromJson;
  }

  /// Builds the Vertex AI `:rawPredict` or `:streamRawPredict` endpoint URI.
  static Uri buildEndpointUri({
    required String projectId,
    required String location,
    required String modelId,
    required bool stream,
  }) {
    final normalizedLocation = location.trim().isEmpty
        ? defaultLocation
        : location.trim();
    final model = _modelParts(modelId);
    if (model.model.isEmpty) {
      throw const FormatException('Vertex AI model ID is empty.');
    }
    if (model.publisher.isNotEmpty && model.publisher != 'anthropic') {
      throw FormatException(
        'Vertex Anthropic endpoint cannot use ${model.publisher} models.',
      );
    }
    final host = apiHostForLocation(normalizedLocation);
    final action = stream ? 'streamRawPredict' : 'rawPredict';
    final segments = <String>[
      'v1',
      'projects',
      Uri.encodeComponent(projectId.trim()),
      'locations',
      Uri.encodeComponent(normalizedLocation),
      'publishers',
      'anthropic',
      'models',
      '${Uri.encodeComponent(model.model)}:$action',
    ];
    return Uri.https(host, '/${segments.join('/')}');
  }

  Future<Map<String, dynamic>> debugBuildBodyForTesting({
    required List<Map<String, String>> messages,
    String? systemPrompt,
    StructuredPrompt? structuredPrompt,
    bool stream = false,
  }) {
    return _buildBody(
      messages,
      systemPrompt,
      structuredPrompt: structuredPrompt,
      stream: stream,
    );
  }

  @override
  void cancelActive() {
    _activeDelegate?.cancelActive();
    _activeDelegate = null;
    final client = _activeClient;
    _activeClient = null;
    if (_injectedClient == null) {
      client?.close();
    }
  }

  String _effectiveModel(String model) {
    final trimmed = model.trim();
    return normalizeModelId(trimmed.isNotEmpty ? trimmed : modelId);
  }

  static Uri buildOpenAiEndpointUri({
    required String projectId,
    required String location,
  }) {
    final normalizedLocation = location.trim().isEmpty
        ? defaultLocation
        : location.trim();
    return Uri.https(
      apiHostForLocation(normalizedLocation),
      '/v1/projects/${Uri.encodeComponent(projectId.trim())}'
      '/locations/${Uri.encodeComponent(normalizedLocation)}'
      '/endpoints/openapi/chat/completions',
    );
  }

  Future<OpenAICompatibleService> _openAiDelegate({
    required String resolvedProject,
    required http.Client authClient,
  }) async {
    final creds = GoogleServiceAccountCredentials.parse(serviceAccountJson);
    final token = await _obtainAccessToken(creds, authClient);
    final delegate = OpenAICompatibleService(
      apiKey: token,
      baseUrl: buildOpenAiEndpointUri(
        projectId: resolvedProject,
        location: location,
      ).toString(),
      thinkingEnabled: thinkingEnabled,
      reasoningEffort: reasoningEffort,
      providerId: 'vertex_ai',
      providerLabel: 'Vertex AI',
      httpClient: _injectedClient,
    );
    _activeDelegate = delegate;
    return delegate;
  }

  GeminiService _geminiDelegate({
    required GoogleServiceAccountCredentials credentials,
    required String resolvedProject,
    required String targetModel,
  }) {
    final normalizedLocation = location.trim().isEmpty
        ? defaultLocation
        : location.trim();
    final delegate = GeminiService.vertex(
      credentials: credentials,
      projectId: resolvedProject,
      location: normalizedLocation,
      apiHost: apiHostForLocation(normalizedLocation),
      modelId: _modelParts(targetModel).model,
      thinkingEnabled: thinkingEnabled,
      reasoningEffort: reasoningEffort,
      httpClient: _injectedClient,
      clock: _clock,
    );
    _activeDelegate = delegate;
    return delegate;
  }

  static bool _isNativeGeminiTarget(({String publisher, String model}) parts) {
    return parts.publisher == 'google' &&
        parts.model.toLowerCase().contains('gemini');
  }

  /// 強度決定預算，跟顯示無關；強度「自動」時只有要顯示思考才開（Claude
  /// 不送 thinking 就是不想，給一個中等預算才拿得到思考）。
  int? _thinkingBudgetTokens() {
    final effort = ReasoningEffort.normalize(reasoningEffort);
    return switch (effort) {
      ReasoningEffort.low => 2048,
      ReasoningEffort.medium => 4096,
      ReasoningEffort.high => 8192,
      _ => thinkingEnabled ? 4096 : null,
    };
  }

  static void _rewriteBlockedAihubMixTags(Object? value) {
    if (value is List) {
      for (var i = 0; i < value.length; i++) {
        final child = value[i];
        if (child is String) {
          value[i] = child
              .replaceAll('<think>', '<inner>')
              .replaceAll('</think>', '</inner>');
        } else {
          _rewriteBlockedAihubMixTags(child);
        }
      }
      return;
    }
    if (value is Map) {
      for (final key in value.keys.toList(growable: false)) {
        final child = value[key];
        if (child is String) {
          value[key] = child
              .replaceAll('<think>', '<inner>')
              .replaceAll('</think>', '</inner>');
        } else {
          _rewriteBlockedAihubMixTags(child);
        }
      }
    }
  }

  Future<Map<String, dynamic>> _buildBody(
    List<Map<String, String>> messages,
    String? systemPrompt, {
    StructuredPrompt? structuredPrompt,
    required bool stream,
    String? effectiveModelOverride,
    bool forceDisableCache = false,
  }) async {
    final targetModel = effectiveModelOverride ?? normalizeModelId(modelId);
    final cacheControl = TokenEstimator.promptCacheControl(
      provider: providerId,
      model: targetModel,
    );
    final cacheEnabled = await MemorySettings.getEnablePromptCaching();
    final enableCache =
        !forceDisableCache && cacheEnabled && cacheControl != null;

    final allMessages = messages.map((m) {
      final role = m['role'] ?? 'user';
      final imageUrls = ApiMessageMedia.imageDataUrls(m);
      final blocks = <Map<String, dynamic>>[];
      if (role == 'user') {
        for (final imageUrl in imageUrls) {
          final media = ApiMessageMedia.splitDataUrl(imageUrl);
          if (media == null) continue;
          blocks.add(<String, dynamic>{
            'type': 'image',
            'source': <String, String>{
              'type': 'base64',
              'media_type': media.mimeType,
              'data': media.base64,
            },
          });
        }
      }
      final content = m['content'] ?? '';
      blocks.add(<String, dynamic>{
        'type': 'text',
        'text': content.isNotEmpty
            ? content
            : imageUrls.isEmpty
            ? ''
            : '（用戶發送了${imageUrls.length}張圖片）',
      });
      return <String, dynamic>{'role': role, 'content': blocks};
    }).toList();

    final latestUserIndex = CacheBreakpoint.latestUserIndex(allMessages);
    if (enableCache) {
      CacheBreakpoint.applyRolling(
        allMessages,
        minIndex: 0,
        maxIndexExclusive: latestUserIndex >= 0
            ? latestUserIndex
            : allMessages.length,
        cacheControl: cacheControl,
      );
    }

    final budget = _thinkingBudgetTokens();
    final maxTokens = budget != null ? budget + 4096 : 4096;

    // Vertex AI requires `anthropic_version: vertex-2023-10-16` and MUST omit
    // `model` from the JSON body (model is specified in the URL path).
    // 原生 Messages API（中轉）反過來：版本走 header，body 一定要有 model。
    final body = <String, dynamic>{
      if (_isGateway)
        'model': _modelParts(targetModel).model
      else
        'anthropic_version': anthropicVersion,
      'max_tokens': maxTokens,
      'messages': allMessages,
      if (stream) 'stream': true,
      if (budget != null)
        'thinking': <String, dynamic>{
          'type': 'enabled',
          'budget_tokens': budget,
        },
    };

    var runtimeTransport = '';
    var runtimeFallback = '';
    var cachePrefixPreserved = true;
    if (structuredPrompt != null) {
      final cacheableBlocks = structuredPrompt.cacheableParts
          .where((part) => part.isNotEmpty)
          .map((part) => <String, dynamic>{'type': 'text', 'text': part})
          .toList();
      if (enableCache && cacheableBlocks.isNotEmpty) {
        cacheableBlocks.last['cache_control'] = Map<String, String>.from(
          cacheControl,
        );
      }
      if (RuntimeContextSidecar.supportsClaudeMidConversationSystem(
        targetModel,
      )) {
        final attached = RuntimeContextSidecar.appendSystemAfterLatestUser(
          allMessages,
          structuredPrompt.requestOnlyPart,
        );
        if (attached) runtimeTransport = 'claude_mid_system';
      } else {
        final attached =
            RuntimeContextSidecar.appendToPreviousAssistantBeforeLatestUser(
              allMessages,
              structuredPrompt.requestOnlyPart,
            );
        if (attached) {
          runtimeTransport = enableCache
              ? 'assistant_state_after_cache_breakpoint'
              : 'assistant_state';
        } else if (RuntimeContextSidecar.appendToSystemBlocks(
          cacheableBlocks,
          structuredPrompt.requestOnlyPart,
        )) {
          runtimeTransport = 'top_level_system_fallback';
          runtimeFallback = 'No previous assistant turn was available.';
          cachePrefixPreserved = !enableCache || latestUserIndex <= 0;
        }
      }
      body['system'] = cacheableBlocks;
    } else if (systemPrompt != null && systemPrompt.isNotEmpty) {
      body['system'] = systemPrompt;
    }

    if (structuredPrompt != null) {
      SystemContextDebug.recordChatRequest(
        provider: providerId,
        model: targetModel,
        cacheChannel: structuredPrompt.cacheChannel,
        sessionId: structuredPrompt.cacheSessionId,
        transport: runtimeTransport,
        sourceMessages: messages,
        requestMessages: allMessages,
        stableContext: structuredPrompt.cacheableParts.join('\n\n'),
        liveState: structuredPrompt.liveStatePart,
        cacheEnabled: enableCache,
        cachePrefixPreserved: cachePrefixPreserved,
        fallbackReason: runtimeFallback,
        topLevelRoles: body.containsKey('system')
            ? const <String>['system']
            : const <String>[],
        cacheBreakpointIndex: enableCache && latestUserIndex > 0
            ? latestUserIndex - 1
            : -1,
        expectTime: structuredPrompt.liveStatePart.trim().isNotEmpty,
      );
    }

    // AIHubMix 的歷史前置規則會在請求到達 Anthropic 前誤攔 `<think>`。
    // 只改網關出站 payload；Holt 內部與其他 provider 仍沿用原協議。
    if (_isAihubMixGateway) _rewriteBlockedAihubMixTags(body);
    return body;
  }

  /// 中轉（AIHubMix）沿用 OpenAI 路線那套診斷：送了緩存標記、請求也達標，
  /// 回來卻是 0／0 時標成「無法確認」，讓聊天頁提示，不要靜默壞掉。
  ApiUsage _usageFor(
    Map<String, int> stats,
    Map<String, dynamic> body,
    String model, {
    bool cacheBypassedForRetry = false,
  }) {
    if (!_isGateway) return ApiUsage.fromStats(stats);
    final markerSent = _containsKey(body, 'cache_control');
    final read = stats['cache_read'] ?? 0;
    final created = stats['cache_creation'] ?? 0;
    final prompt = (stats['prompt_tokens'] ?? 0) + read + created;
    final eligible = TokenEstimator.cacheThresholdInfoForModel(
      provider: providerId,
      model: model,
    ).isEligibleAt(prompt);
    return ApiUsage.fromStats(
      stats,
      diagnostics: <String, Object?>{
        'cache_marker_sent': markerSent,
        'cache_usage_unconfirmed':
            markerSent && eligible && read == 0 && created == 0,
        'cache_bypassed_for_retry': cacheBypassedForRetry,
      },
    );
  }

  Future<Map<String, dynamic>?> _gatewaySafetyRetryBody({
    required int statusCode,
    required String errorBody,
    required Map<String, dynamic> body,
    required List<Map<String, String>> messages,
    required String? systemPrompt,
    required StructuredPrompt? structuredPrompt,
    required bool stream,
    required String targetModel,
  }) {
    if (!_isGateway ||
        providerId.toLowerCase() != 'aihubmix' ||
        (statusCode != 400 && statusCode != 403) ||
        !_containsKey(body, 'cache_control') ||
        !ApiErrorLocalizer.isSafetyFailureText(errorBody)) {
      return Future<Map<String, dynamic>?>.value(null);
    }
    // 保留既有相容性重試，但這不代表 cache marker 是 safety 400 的原因；
    // 已知的 `<think>` 前置誤攔會在 body 完成時先被改寫。
    return _buildBody(
      messages,
      systemPrompt,
      structuredPrompt: structuredPrompt,
      stream: stream,
      effectiveModelOverride: targetModel,
      forceDisableCache: true,
    );
  }

  static bool _containsKey(Object? value, String key) {
    if (value is Map) {
      return value.containsKey(key) ||
          value.values.any((child) => _containsKey(child, key));
    }
    if (value is List) return value.any((child) => _containsKey(child, key));
    return false;
  }

  static bool _containsImage(List<Map<String, String>> messages) => messages
      .any((message) => ApiMessageMedia.imageDataUrls(message).isNotEmpty);

  Map<String, int> _extractUsage(
    Map<String, dynamic> data,
    Map<String, int> base,
  ) {
    final usage = data['usage'];
    if (usage is! Map) return Map<String, int>.from(base);

    final next = Map<String, int>.from(base);
    void update(String target, List<String> candidates) {
      for (final key in candidates) {
        final value = usage[key];
        if (value is int) {
          next[target] = value;
          return;
        }
        if (value is num) {
          next[target] = value.toInt();
          return;
        }
      }
    }

    update('prompt_tokens', const ['input_tokens', 'prompt_tokens']);
    update('completion_tokens', const ['output_tokens', 'completion_tokens']);
    update('cache_creation', const ['cache_creation_input_tokens']);
    update('cache_read', const ['cache_read_input_tokens']);
    final creation = usage['cache_creation'];
    final oneHour = creation is Map
        ? creation['ephemeral_1h_input_tokens']
        : null;
    if (oneHour is num) next['cache_write_1h'] = oneHour.toInt();
    lastCacheStats = Map<String, int>.from(next);
    return next;
  }

  Future<String> _obtainAccessToken(
    GoogleServiceAccountCredentials creds,
    http.Client client, {
    bool forceRefresh = false,
  }) {
    return GoogleServiceAccountAuth.getAccessToken(
      creds,
      httpClient: client,
      clock: _clock,
      forceRefresh: forceRefresh,
    );
  }

  @override
  Future<String> sendMessage({
    required List<Map<String, String>> messages,
    required String model,
    String? systemPrompt,
    StructuredPrompt? structuredPrompt,
    ApiUsageCallback? onUsage,
  }) async {
    resetCacheStats();
    final creds = _isGateway
        ? null
        : GoogleServiceAccountCredentials.parse(serviceAccountJson);
    final resolvedProject = _isGateway
        ? ''
        : resolveProjectId(
            serviceAccountJson: serviceAccountJson,
            overrideProjectId: projectId,
          );
    final targetModel = _effectiveModel(model);
    final targetParts = _modelParts(targetModel);
    if (!_isGateway && _isNativeGeminiTarget(targetParts)) {
      final delegate = _geminiDelegate(
        credentials: creds!,
        resolvedProject: resolvedProject,
        targetModel: targetModel,
      );
      try {
        return await delegate.sendMessage(
          messages: messages,
          model: targetParts.model,
          systemPrompt: systemPrompt,
          structuredPrompt: structuredPrompt,
          onUsage: onUsage,
        );
      } finally {
        _activeDelegate = null;
      }
    }
    if (!_isGateway && targetParts.publisher != 'anthropic') {
      final authClient = _injectedClient ?? http.Client();
      try {
        final delegate = await _openAiDelegate(
          resolvedProject: resolvedProject,
          authClient: authClient,
        );
        return await delegate.sendMessage(
          messages: messages,
          model: targetModel,
          systemPrompt: systemPrompt,
          structuredPrompt: structuredPrompt,
          onUsage: onUsage,
        );
      } finally {
        _activeDelegate = null;
        if (_injectedClient == null) authClient.close();
      }
    }
    final uri = _isGateway
        ? _gatewayUri()
        : buildEndpointUri(
            projectId: resolvedProject,
            location: location,
            modelId: targetModel,
            stream: false,
          );

    final client = _injectedClient ?? http.Client();
    if (_injectedClient == null) {
      _activeClient?.close();
    }
    _activeClient = client;

    try {
      var sentBody = await _buildBody(
        messages,
        systemPrompt,
        structuredPrompt: structuredPrompt,
        stream: false,
        effectiveModelOverride: targetModel,
      );
      Future<http.Response> postWithToken(
        Map<String, dynamic> body, {
        required bool forceRefresh,
      }) async {
        final auth = await _authHeaders(
          creds,
          client,
          forceRefresh: forceRefresh,
        );
        return client
            .post(
              uri,
              headers: <String, String>{
                ...auth,
                'Content-Type': 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 180));
      }

      var response = await postWithToken(sentBody, forceRefresh: false);
      if (response.statusCode == 401) {
        response = await postWithToken(sentBody, forceRefresh: true);
      }

      var cacheBypassedForRetry = false;
      final retryBody = await _gatewaySafetyRetryBody(
        statusCode: response.statusCode,
        errorBody: response.body,
        body: sentBody,
        messages: messages,
        systemPrompt: systemPrompt,
        structuredPrompt: structuredPrompt,
        stream: false,
        targetModel: targetModel,
      );
      if (retryBody != null) {
        sentBody = retryBody;
        cacheBypassedForRetry = true;
        response = await postWithToken(sentBody, forceRefresh: false);
        if (response.statusCode == 401) {
          response = await postWithToken(sentBody, forceRefresh: true);
        }
      }

      if (response.statusCode != 200) {
        if (response.statusCode == 400 &&
            _containsImage(messages) &&
            VisionUnsupportedByModelException.matchesHttp400(response.body)) {
          throw VisionUnsupportedByModelException(
            provider: _isGateway ? _label : 'Google Vertex AI',
            model: targetModel,
            details: response.body,
          );
        }
        throw Exception('$_label 錯誤 ${response.statusCode}: ${response.body}');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw FormatException('$_label 回應格式不正確');
      }
      final requestStats = _extractUsage(decoded, const <String, int>{});
      onUsage?.call(
        _usageFor(
          requestStats,
          sentBody,
          targetModel,
          cacheBypassedForRetry: cacheBypassedForRetry,
        ),
      );

      final content = decoded['content'];
      if (content is! List) return '';

      final thinkingBuf = StringBuffer();
      final textBuf = StringBuffer();
      for (final block in content) {
        if (block is! Map) continue;
        final type = block['type']?.toString();
        if (type == 'thinking') {
          final t = block['thinking']?.toString() ?? '';
          if (t.isNotEmpty) thinkingBuf.write(t);
        } else if (type == 'text') {
          final t = block['text']?.toString() ?? '';
          if (t.isNotEmpty) {
            textBuf.write(
              _isAihubMixGateway ? _AihubMixInnerTagDecoder.complete(t) : t,
            );
          }
        }
      }

      if (thinkingEnabled && thinkingBuf.isNotEmpty) {
        return '<think>${thinkingBuf.toString()}</think>${textBuf.toString()}';
      }
      return textBuf.toString();
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      if (_injectedClient == null) client.close();
    }
  }

  @override
  Stream<String> sendMessageStream({
    required List<Map<String, String>> messages,
    required String model,
    String? systemPrompt,
    StructuredPrompt? structuredPrompt,
    ApiUsageCallback? onUsage,
  }) async* {
    resetCacheStats();
    final creds = _isGateway
        ? null
        : GoogleServiceAccountCredentials.parse(serviceAccountJson);
    final resolvedProject = _isGateway
        ? ''
        : resolveProjectId(
            serviceAccountJson: serviceAccountJson,
            overrideProjectId: projectId,
          );
    final targetModel = _effectiveModel(model);
    final targetParts = _modelParts(targetModel);
    if (!_isGateway && _isNativeGeminiTarget(targetParts)) {
      final delegate = _geminiDelegate(
        credentials: creds!,
        resolvedProject: resolvedProject,
        targetModel: targetModel,
      );
      try {
        yield* delegate.sendMessageStream(
          messages: messages,
          model: targetParts.model,
          systemPrompt: systemPrompt,
          structuredPrompt: structuredPrompt,
          onUsage: onUsage,
        );
      } finally {
        _activeDelegate = null;
      }
      return;
    }
    if (!_isGateway && targetParts.publisher != 'anthropic') {
      final authClient = _injectedClient ?? http.Client();
      try {
        final delegate = await _openAiDelegate(
          resolvedProject: resolvedProject,
          authClient: authClient,
        );
        yield* delegate.sendMessageStream(
          messages: messages,
          model: targetModel,
          systemPrompt: systemPrompt,
          structuredPrompt: structuredPrompt,
          onUsage: onUsage,
        );
      } finally {
        _activeDelegate = null;
        if (_injectedClient == null) authClient.close();
      }
      return;
    }
    final uri = _isGateway
        ? _gatewayUri()
        : buildEndpointUri(
            projectId: resolvedProject,
            location: location,
            modelId: targetModel,
            stream: true,
          );

    final client = _injectedClient ?? http.Client();
    if (_injectedClient == null) {
      _activeClient?.close();
    }
    _activeClient = client;

    try {
      var sentBody = await _buildBody(
        messages,
        systemPrompt,
        structuredPrompt: structuredPrompt,
        stream: true,
        effectiveModelOverride: targetModel,
      );
      Future<http.StreamedResponse> sendWithToken({
        required Map<String, dynamic> body,
        required bool forceRefresh,
      }) async {
        final auth = await _authHeaders(
          creds,
          client,
          forceRefresh: forceRefresh,
        );
        final request = http.Request('POST', uri)
          ..headers.addAll(<String, String>{
            ...auth,
            'Content-Type': 'application/json',
            'Accept': 'text/event-stream',
          })
          ..body = jsonEncode(body);
        return StreamTransport.waitForResponseStart(
          client.send(request),
          provider: _isGateway ? _label : 'Google Vertex AI',
        );
      }

      var response = await sendWithToken(body: sentBody, forceRefresh: false);
      if (response.statusCode == 401) {
        await response.stream.drain<void>();
        response = await sendWithToken(body: sentBody, forceRefresh: true);
      }

      var cacheBypassedForRetry = false;
      String? errorBody;
      if (response.statusCode != 200) {
        errorBody = await response.stream.bytesToString().timeout(
          streamIdleTimeout,
        );
        final retryBody = await _gatewaySafetyRetryBody(
          statusCode: response.statusCode,
          errorBody: errorBody,
          body: sentBody,
          messages: messages,
          systemPrompt: systemPrompt,
          structuredPrompt: structuredPrompt,
          stream: true,
          targetModel: targetModel,
        );
        if (retryBody != null) {
          sentBody = retryBody;
          cacheBypassedForRetry = true;
          response = await sendWithToken(body: sentBody, forceRefresh: false);
          if (response.statusCode == 401) {
            await response.stream.drain<void>();
            response = await sendWithToken(body: sentBody, forceRefresh: true);
          }
          errorBody = response.statusCode == 200
              ? null
              : await response.stream.bytesToString().timeout(
                  streamIdleTimeout,
                );
        }
      }

      if (response.statusCode != 200) {
        final failureBody = errorBody ?? '';
        if (response.statusCode == 400 &&
            _containsImage(messages) &&
            VisionUnsupportedByModelException.matchesHttp400(failureBody)) {
          throw VisionUnsupportedByModelException(
            provider: _isGateway ? _label : 'Google Vertex AI',
            model: targetModel,
            details: failureBody,
          );
        }
        throw Exception('$_label 錯誤 ${response.statusCode}: $failureBody');
      }

      var requestStats = <String, int>{};
      var inThinkingBlock = false;
      var emittedThinkingOpen = false;
      final innerTagDecoder = _isAihubMixGateway
          ? _AihubMixInnerTagDecoder()
          : null;
      final dataLines = <String>[];

      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(streamIdleTimeout);
      await for (final rawLine in _withFinalSseBoundary(lines)) {
        final line = rawLine.trimRight();
        if (line.isEmpty) {
          if (dataLines.isEmpty) continue;
          final payload = dataLines.join('\n').trim();
          dataLines.clear();
          if (payload.isEmpty || payload == '[DONE]') continue;

          final dynamic decoded;
          try {
            decoded = jsonDecode(payload);
          } catch (_) {
            continue;
          }
          if (decoded is! Map<String, dynamic>) continue;

          requestStats = _extractUsage(decoded, requestStats);
          final message = decoded['message'];
          if (message is Map) {
            requestStats = _extractUsage(<String, dynamic>{
              for (final entry in message.entries)
                entry.key.toString(): entry.value,
            }, requestStats);
          }

          final type = decoded['type']?.toString();
          if (type == 'error') {
            final err = decoded['error'];
            final errMsg = err is Map
                ? (err['message']?.toString() ?? err.toString())
                : payload;
            throw Exception('$_label 串流錯誤: $errMsg');
          }

          if (type == 'content_block_start') {
            final block = decoded['content_block'];
            // 不顯示原生思考（關／手寫）：模型照想，只是不往外吐。
            if (thinkingEnabled &&
                block is Map &&
                block['type'] == 'thinking') {
              inThinkingBlock = true;
              if (!emittedThinkingOpen) {
                emittedThinkingOpen = true;
                yield '<think>';
              }
            }
          } else if (type == 'content_block_delta') {
            final delta = decoded['delta'];
            if (delta is Map) {
              final deltaType = delta['type']?.toString();
              if (deltaType == 'thinking_delta') {
                final t = delta['thinking']?.toString() ?? '';
                if (thinkingEnabled && t.isNotEmpty) {
                  if (!emittedThinkingOpen) {
                    emittedThinkingOpen = true;
                    inThinkingBlock = true;
                    yield '<think>';
                  }
                  yield t;
                }
              } else if (deltaType == 'text_delta' || delta['text'] is String) {
                if (inThinkingBlock) {
                  inThinkingBlock = false;
                  yield '</think>';
                }
                final t = delta['text']?.toString() ?? '';
                final restored = innerTagDecoder?.add(t) ?? t;
                if (restored.isNotEmpty) yield restored;
              }
            }
          } else if (type == 'content_block_stop') {
            if (inThinkingBlock) {
              inThinkingBlock = false;
              yield '</think>';
            }
            final pendingText = innerTagDecoder?.flush() ?? '';
            if (pendingText.isNotEmpty) yield pendingText;
          }
          continue;
        }

        if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }

      if (inThinkingBlock) {
        inThinkingBlock = false;
        yield '</think>';
      }
      final pendingText = innerTagDecoder?.flush() ?? '';
      if (pendingText.isNotEmpty) yield pendingText;
      onUsage?.call(
        _usageFor(
          requestStats,
          sentBody,
          targetModel,
          cacheBypassedForRetry: cacheBypassedForRetry,
        ),
      );
    } finally {
      if (identical(_activeClient, client)) _activeClient = null;
      if (_injectedClient == null) client.close();
    }
  }

  static Stream<String> _withFinalSseBoundary(Stream<String> lines) async* {
    yield* lines;
    yield '';
  }

  static String _safeCatalogError(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map) {
          final message = '${error['message'] ?? ''}'.trim();
          if (message.isNotEmpty) return message;
        }
      }
    } catch (_) {}
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (contentType.contains('text/html') ||
        response.body.toLowerCase().contains('<html')) {
      return 'Google API returned an HTML error page.';
    }
    final compact = response.body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.isEmpty) return 'No error details returned.';
    return compact.length <= 240 ? compact : '${compact.substring(0, 240)}…';
  }

  /// Loads managed prediction models from Vertex AI's Model Garden catalog.
  ///
  /// Google Cloud does not expose a list of partner models enabled for one
  /// project, so selection still requires the project to have access/quota.
  static Future<List<ModelInfo>> fetchModels({
    required String serviceAccountJson,
    String projectId = '',
    http.Client? httpClient,
    DateTime Function()? clock,
  }) async {
    final creds = GoogleServiceAccountCredentials.parse(serviceAccountJson);
    final resolvedProject = resolveProjectId(
      serviceAccountJson: serviceAccountJson,
      overrideProjectId: projectId,
    );
    final client = httpClient ?? http.Client();
    final shouldClose = httpClient == null;
    try {
      final token = await GoogleServiceAccountAuth.getAccessToken(
        creds,
        httpClient: client,
        clock: clock,
        forceRefresh: true,
      );
      final models = <String, ModelInfo>{};
      // 列表只在 v1beta1 有（v1 只有 get，打 v1 會回 404 HTML），而且
      // parent 必須是單一 publisher，所以 Claude 和 Gemini 各拉一次。
      for (final publisher in _catalogPublishers) {
        var pageToken = '';
        do {
          final uri = Uri.https(
            'us-central1-aiplatform.googleapis.com',
            '/v1beta1/publishers/$publisher/models',
            <String, String>{
              'filter': 'can_predict(true)',
              'pageSize': '100',
              if (pageToken.isNotEmpty) 'pageToken': pageToken,
            },
          );
          final response = await client
              .get(
                uri,
                headers: <String, String>{
                  'Authorization': 'Bearer $token',
                  'x-goog-user-project': resolvedProject,
                },
              )
              .timeout(const Duration(seconds: 30));
          if (response.statusCode != 200) {
            throw Exception(
              'Vertex AI 模型列表錯誤 ${response.statusCode}: '
              '${_safeCatalogError(response)}',
            );
          }
          final decoded = jsonDecode(response.body) as Map<String, dynamic>;
          final entries = decoded['publisherModels'];
          if (entries is List) {
            for (final entry in entries.whereType<Map>()) {
              final name = '${entry['name'] ?? ''}'.trim();
              final match = RegExp(
                r'^publishers/([^/]+)/models/([^/]+)$',
              ).firstMatch(name);
              if (match == null) continue;
              // ID 取 name 的模型段：versionId 是「001」這類版本號，拼不出可呼叫的模型。
              final id = normalizeModelId(
                '${match.group(1)}/${match.group(2)}',
              );
              if (!_isChatModel(id)) continue;
              final displayName = '${entry['displayName'] ?? ''}'.trim();
              models[id] = ModelInfo(
                id: id,
                name: displayName.isEmpty
                    ? id
                    : '$displayName · ${match.group(1)}',
              );
            }
          }
          pageToken = '${decoded['nextPageToken'] ?? ''}'.trim();
        } while (pageToken.isNotEmpty);
      }
      final result = models.values.toList(growable: false)
        ..sort((a, b) => a.id.compareTo(b.id));
      if (result.isEmpty) {
        throw const FormatException(
          'Vertex AI model catalog returned no chat-capable prediction models.',
        );
      }
      return result;
    } finally {
      if (shouldClose) client.close();
    }
  }

  static const List<String> _catalogPublishers = <String>[
    'anthropic',
    'google',
  ];

  static bool _isChatModel(String modelId) {
    final value = modelId.toLowerCase();
    const excluded = <String>[
      'embedding',
      'embed-',
      'rerank',
      'imagen',
      'imagegeneration',
      'stable-diffusion',
      'virtual-try-on',
      'veo-',
      'video',
      'chirp',
      'speech',
      'text-to-speech',
      'tts-',
      'music',
      'lyria',
    ];
    return !excluded.any(value.contains);
  }
}

class _AihubMixInnerTagDecoder {
  static const Map<String, String> _replacements = <String, String>{
    '<inner>': '<think>',
    '</inner>': '</think>',
  };

  String _pending = '';

  static String complete(String value) {
    var restored = value;
    for (final entry in _replacements.entries) {
      restored = restored.replaceAll(entry.key, entry.value);
    }
    return restored;
  }

  String add(String chunk) {
    final source = '$_pending$chunk';
    _pending = '';
    final output = StringBuffer();
    var index = 0;
    while (index < source.length) {
      MapEntry<String, String>? match;
      for (final entry in _replacements.entries) {
        if (source.startsWith(entry.key, index)) {
          match = entry;
          break;
        }
      }
      if (match != null) {
        output.write(match.value);
        index += match.key.length;
        continue;
      }
      final tail = source.substring(index);
      if (_replacements.keys.any((tag) => tag.startsWith(tail))) {
        _pending = tail;
        break;
      }
      output.writeCharCode(source.codeUnitAt(index));
      index++;
    }
    return output.toString();
  }

  String flush() {
    final value = _pending;
    _pending = '';
    return value;
  }
}
