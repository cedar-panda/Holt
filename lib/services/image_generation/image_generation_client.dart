import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../utils/endpoint_security.dart';
import '../aihubmix_service.dart';
import '../gemini_service.dart';
import '../model_info.dart';
import '../openai_compatible_service.dart';
import 'image_generation_provider.dart';

class ImageGenerationClient {
  ImageGenerationClient({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static const Duration _requestTimeout = Duration(seconds: 240);
  static const Duration _downloadTimeout = Duration(seconds: 60);
  static const int _maxImageBytes = 30 * 1024 * 1024;

  final http.Client _client;
  final bool _ownsClient;

  Future<GeneratedImage> generate({
    required ImageGenerationConfig config,
    required String prompt,
  }) async {
    if (!config.isConfigured) {
      throw Exception('${config.provider.displayName} 畫圖設定不完整');
    }
    if (prompt.trim().isEmpty) throw Exception('空白畫圖描述');

    return switch (config.provider) {
      ImageGenerationProvider.openRouter => _generateOpenRouter(config, prompt),
      ImageGenerationProvider.gemini => _generateGemini(config, prompt),
      ImageGenerationProvider.xai => _generateOpenAIImages(
        config,
        prompt,
        Uri.parse('https://api.x.ai/v1/images/generations'),
        requestBase64: false,
      ),
      ImageGenerationProvider.qwen => _generateQwen(config, prompt),
      ImageGenerationProvider.aihubMix => _generateAihubMix(config, prompt),
      ImageGenerationProvider.openAICompatible ||
      ImageGenerationProvider.localApi => _generateOpenAIImages(
        config,
        prompt,
        imagesUriForBase(config.baseUrl),
        requestBase64: true,
      ),
    };
  }

  Future<List<ModelInfo>> fetchModels(ImageGenerationConfig config) async {
    return switch (config.provider) {
      ImageGenerationProvider.openRouter => _fetchOpenRouterModels(
        config.apiKey,
      ),
      ImageGenerationProvider.gemini => _fetchGeminiModels(config.apiKey),
      ImageGenerationProvider.xai => _fetchXaiModels(config.apiKey),
      ImageGenerationProvider.qwen => _qwenModels,
      ImageGenerationProvider.aihubMix => _fetchAihubMixModels(config.apiKey),
      ImageGenerationProvider.openAICompatible ||
      ImageGenerationProvider.localApi => _fetchCompatibleModels(config),
    };
  }

  Future<GeneratedImage> _generateOpenRouter(
    ImageGenerationConfig config,
    String prompt,
  ) async {
    final response = await _client
        .post(
          Uri.parse('https://openrouter.ai/api/v1/images'),
          headers: _bearerHeaders(config.apiKey),
          body: jsonEncode(<String, Object>{
            'model': config.model,
            'prompt': prompt,
            'n': 1,
          }),
        )
        .timeout(_requestTimeout);
    final decoded = _decodeSuccess(response, 'OpenRouter 畫圖失敗');
    return _imageFromOpenAIData(decoded, config.provider);
  }

  Future<GeneratedImage> _generateOpenAIImages(
    ImageGenerationConfig config,
    String prompt,
    Uri endpoint, {
    required bool requestBase64,
    bool downloadWithBearer = false,
  }) async {
    final response = await _client
        .post(
          endpoint,
          headers: _bearerHeaders(config.apiKey),
          body: jsonEncode(<String, Object>{
            'model': config.model,
            'prompt': prompt,
            'n': 1,
            if (requestBase64) 'response_format': 'b64_json',
          }),
        )
        .timeout(_requestTimeout);
    final decoded = _decodeSuccess(
      response,
      '${config.provider.displayName} 畫圖失敗',
    );
    return _imageFromOpenAIData(
      decoded,
      config.provider,
      downloadApiKey: downloadWithBearer ? config.apiKey : null,
    );
  }

  Future<GeneratedImage> _generateAihubMix(
    ImageGenerationConfig config,
    String prompt,
  ) async {
    if (!_usesAihubMixChatImageEndpoint(config.model)) {
      return _generateOpenAIImages(
        config,
        prompt,
        _aihubMixImagesEndpoint(config.model),
        requestBase64: false,
        downloadWithBearer: true,
      );
    }

    final response = await _client
        .post(
          Uri.parse(AihubMixService.chatCompletionsUrl),
          headers: _bearerHeaders(config.apiKey),
          body: jsonEncode(<String, Object>{
            'model': config.model,
            'messages': <Object>[
              <String, String>{'role': 'user', 'content': prompt},
            ],
            'modalities': <String>['image', 'text'],
            'stream': false,
          }),
        )
        .timeout(_requestTimeout);
    final decoded = _decodeSuccess(response, 'AIHubMix 畫圖失敗');
    return _imageFromAihubMixChat(decoded, config.apiKey);
  }

  static bool _usesAihubMixChatImageEndpoint(String model) {
    final normalized = model.trim().toLowerCase();
    return normalized.contains('gemini') ||
        normalized.contains('nano-banana') ||
        normalized.contains('nanobanana');
  }

  static Uri _aihubMixImagesEndpoint(String model) {
    final normalized = model.trim().toLowerCase();
    return normalized.contains('gpt-image-2.6')
        ? Uri.parse(AihubMixService.advancedImagesUrl)
        : Uri.parse(AihubMixService.imagesUrl);
  }

  Future<GeneratedImage> _imageFromAihubMixChat(
    Map<String, dynamic> decoded,
    String apiKey,
  ) async {
    final choices = decoded['choices'];
    final first = choices is List && choices.isNotEmpty ? choices.first : null;
    final message = first is Map ? first['message'] : null;
    if (message is! Map) throw Exception('AIHubMix 模型未返回圖片');

    for (final field in const <String>[
      'multi_mod_content',
      'images',
      'content',
    ]) {
      final raw = message[field];
      final parts = raw is List ? raw : <Object>[?raw];
      for (final part in parts) {
        final image = await _imageFromAihubMixPart(part, apiKey);
        if (image != null) return image;
      }
    }
    throw Exception('AIHubMix 模型未返回圖片');
  }

  Future<GeneratedImage?> _imageFromAihubMixPart(
    Object? part,
    String apiKey,
  ) async {
    if (part is String) return _imageFromDataOrUrl(part, apiKey);
    if (part is! Map) return null;

    final inline = part['inline_data'] ?? part['inlineData'];
    if (inline is Map) {
      final data = '${inline['data'] ?? ''}'.trim();
      if (data.isNotEmpty) {
        return _fromBase64(
          data,
          '${inline['mime_type'] ?? inline['mimeType'] ?? 'image/png'}',
        );
      }
    }

    final imageUrl = part['image_url'] ?? part['imageUrl'];
    final rawUrl = imageUrl is Map
        ? '${imageUrl['url'] ?? ''}'.trim()
        : '${imageUrl ?? part['url'] ?? ''}'.trim();
    return _imageFromDataOrUrl(rawUrl, apiKey);
  }

  Future<GeneratedImage?> _imageFromDataOrUrl(String raw, String apiKey) async {
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('data:image/')) {
      final separator = value.indexOf(',');
      if (separator <= 5) return null;
      final metadata = value.substring(5, separator);
      if (!metadata.toLowerCase().endsWith(';base64')) return null;
      final mimeType = metadata.substring(0, metadata.length - 7);
      return _fromBase64(value.substring(separator + 1), mimeType);
    }
    if (value.startsWith('https://')) {
      return _downloadImage(value, apiKey: apiKey);
    }
    return null;
  }

  Future<GeneratedImage> _generateGemini(
    ImageGenerationConfig config,
    String prompt,
  ) async {
    final normalizedModel = normalizeGeminiModelId(config.model);
    if (!looksLikeImageModel(normalizedModel)) {
      throw Exception('Gemini 畫圖失敗：目前選擇的不是圖片生成模型');
    }
    final model = Uri.encodeComponent(normalizedModel);
    final endpoint = Uri.parse(
      'https://generativelanguage.googleapis.com/v1/models/'
      '$model:generateContent',
    );
    final response = await _client
        .post(
          endpoint,
          headers: <String, String>{
            'x-goog-api-key': config.apiKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, Object>{
            'contents': <Object>[
              <String, Object>{
                'parts': <Object>[
                  <String, String>{'text': prompt},
                ],
              },
            ],
            'generationConfig': <String, Object>{
              'responseModalities': <String>['IMAGE'],
            },
          }),
        )
        .timeout(_requestTimeout);
    final decoded = _decodeSuccess(response, 'Gemini 畫圖失敗');
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw Exception(_geminiNoImageReason(decoded));
    }
    final first = candidates.first;
    final content = first is Map ? first['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) throw Exception(_geminiNoImageReason(decoded));
    for (final rawPart in parts.whereType<Map>()) {
      final inline = rawPart['inlineData'] ?? rawPart['inline_data'];
      if (inline is! Map) continue;
      final data = '${inline['data'] ?? ''}'.trim();
      if (data.isEmpty) continue;
      return _fromBase64(
        data,
        '${inline['mimeType'] ?? inline['mime_type'] ?? 'image/png'}',
      );
    }
    throw Exception(_geminiNoImageReason(decoded));
  }

  Future<GeneratedImage> _generateQwen(
    ImageGenerationConfig config,
    String prompt,
  ) async {
    final response = await _client
        .post(
          Uri.parse(
            'https://dashscope.aliyuncs.com/api/v1/services/aigc/'
            'multimodal-generation/generation',
          ),
          headers: _bearerHeaders(config.apiKey),
          body: jsonEncode(<String, Object>{
            'model': config.model,
            'input': <String, Object>{
              'messages': <Object>[
                <String, Object>{
                  'role': 'user',
                  'content': <Object>[
                    <String, String>{'text': prompt},
                  ],
                },
              ],
            },
            'parameters': <String, Object>{'prompt_extend': true},
          }),
        )
        .timeout(_requestTimeout);
    final decoded = _decodeSuccess(response, 'Qwen 畫圖失敗');
    final output = decoded['output'];
    final choices = output is Map ? output['choices'] : null;
    final first = choices is List && choices.isNotEmpty ? choices.first : null;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content'] : null;
    if (content is List) {
      for (final item in content.whereType<Map>()) {
        final url = '${item['image'] ?? ''}'.trim();
        if (url.isNotEmpty) return _downloadImage(url);
      }
    }
    throw Exception('Qwen 模型未返回圖片');
  }

  Future<GeneratedImage> _imageFromOpenAIData(
    Map<String, dynamic> decoded,
    ImageGenerationProvider provider, {
    String? downloadApiKey,
  }) async {
    final data = decoded['data'];
    if (data is! List || data.isEmpty || data.first is! Map) {
      throw Exception('${provider.displayName} 模型未返回圖片');
    }
    final first = data.first as Map;
    final base64 = '${first['b64_json'] ?? ''}'.trim();
    if (base64.isNotEmpty) {
      return _fromBase64(
        base64,
        '${first['media_type'] ?? first['mime_type'] ?? 'image/png'}',
      );
    }
    final url = '${first['url'] ?? ''}'.trim();
    if (url.isNotEmpty) {
      return _downloadImage(url, apiKey: downloadApiKey);
    }
    throw Exception('${provider.displayName} 圖片格式不可解析');
  }

  Future<List<ModelInfo>> _fetchOpenRouterModels(String apiKey) async {
    final response = await _client
        .get(
          Uri.parse('https://openrouter.ai/api/v1/images/models'),
          headers: <String, String>{'Authorization': 'Bearer $apiKey'},
        )
        .timeout(const Duration(seconds: 20));
    final decoded = _decodeSuccess(response, '無法獲取 OpenRouter 畫圖模型');
    return _parseModelList(decoded['data']);
  }

  Future<List<ModelInfo>> _fetchXaiModels(String apiKey) async {
    final response = await _client
        .get(
          Uri.parse('https://api.x.ai/v1/image-generation-models'),
          headers: <String, String>{'Authorization': 'Bearer $apiKey'},
        )
        .timeout(const Duration(seconds: 20));
    final decoded = _decodeSuccess(response, '無法獲取 xAI 畫圖模型');
    return _parseModelList(decoded['models']);
  }

  Future<List<ModelInfo>> _fetchGeminiModels(String apiKey) async {
    final models = await GeminiService.fetchModels(apiKey, client: _client);
    return models.where(_isImageModel).toList();
  }

  Future<List<ModelInfo>> _fetchAihubMixModels(String apiKey) async {
    final models = await AihubMixService.fetchModels(apiKey, client: _client);
    return models.where(_isImageModel).toList();
  }

  Future<List<ModelInfo>> _fetchCompatibleModels(
    ImageGenerationConfig config,
  ) async {
    final models = await OpenAICompatibleService.fetchModels(
      baseUrl: config.baseUrl,
      apiKey: config.apiKey,
      client: _client,
    );
    return models.where(_isImageModel).toList();
  }

  static bool _isImageModel(ModelInfo model) =>
      model.supportsImageOutput ||
      looksLikeImageModel('${model.id} ${model.name}');

  List<ModelInfo> _parseModelList(Object? raw) {
    if (raw is! List) return const <ModelInfo>[];
    final unique = <String, ModelInfo>{};
    for (final item in raw.whereType<Map>()) {
      final id = '${item['id'] ?? ''}'.trim();
      if (id.isEmpty) continue;
      final name = '${item['name'] ?? id}'.trim();
      unique[id] = ModelInfo(id: id, name: name.isEmpty ? id : name);
    }
    return unique.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  static bool looksLikeImageModel(String modelId) {
    final value = modelId.toLowerCase();
    return value.contains('image') ||
        value.contains('imagen') ||
        value.contains('imagine') ||
        value.contains('nano-banana') ||
        value.contains('nanobanana') ||
        value.contains('flux') ||
        value.contains('seedream') ||
        value.contains('recraft') ||
        value.contains('dall-e') ||
        value.contains('dalle') ||
        value.contains('stable-diffusion') ||
        value.contains('wan2.') ||
        value.contains('z-image');
  }

  static String normalizeGeminiModelId(String rawModel) {
    var model = rawModel.trim();
    if (model.startsWith('models/')) {
      model = model.substring('models/'.length);
    }
    final alias = model
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_]+'), '-')
        .replaceAll(RegExp(r'-+'), '-');
    return switch (alias) {
      'nano-banana-2' || 'nanobanana2' => 'gemini-3.1-flash-image',
      'nano-banana-2-lite' ||
      'nanobanana2-lite' => 'gemini-3.1-flash-lite-image',
      'nano-banana-pro' || 'nanobanana-pro' => 'gemini-3-pro-image',
      _ => model,
    };
  }

  static String _geminiNoImageReason(Map<String, dynamic> decoded) {
    final details = <String>[];
    final promptFeedback = decoded['promptFeedback'];
    if (promptFeedback is Map) {
      final blockReason = '${promptFeedback['blockReason'] ?? ''}'.trim();
      if (blockReason.isNotEmpty) details.add(blockReason);
      final blockMessage = '${promptFeedback['blockReasonMessage'] ?? ''}'
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (blockMessage.isNotEmpty) details.add(blockMessage);
    }
    final candidates = decoded['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final first = candidates.first;
      if (first is Map) {
        final finishReason = '${first['finishReason'] ?? ''}'.trim();
        if (finishReason.isNotEmpty) details.add(finishReason);
        final safetyRatings = first['safetyRatings'];
        if (safetyRatings is List) {
          for (final rating in safetyRatings.whereType<Map>()) {
            if (rating['blocked'] != true) continue;
            final category = '${rating['category'] ?? 'SAFETY'}'.trim();
            if (category.isNotEmpty) details.add(category);
          }
        }
        final content = first['content'];
        final parts = content is Map ? content['parts'] : null;
        if (parts is List) {
          for (final part in parts.whereType<Map>()) {
            final text = '${part['text'] ?? ''}'
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
            if (text.isNotEmpty) {
              details.add(
                text.length > 160 ? '${text.substring(0, 160)}…' : text,
              );
              break;
            }
          }
        }
      }
    }
    final unique = details.toSet().take(3).join(' / ');
    return unique.isEmpty ? 'Gemini 模型未返回圖片' : 'Gemini 模型未返回圖片：$unique';
  }

  static Uri imagesUriForBase(String baseUrl) {
    final base = EndpointSecurity.parseAndValidate(baseUrl);
    var path = base.path.replaceFirst(RegExp(r'/+$'), '');
    for (final suffix in const <String>[
      '/chat/completions',
      '/images/generations',
      '/images',
    ]) {
      if (path.endsWith(suffix)) {
        path = path.substring(0, path.length - suffix.length);
        break;
      }
    }
    if (!path.endsWith('/v1')) path = '$path/v1';
    return base.replace(path: '$path/images/generations', query: null);
  }

  Map<String, dynamic> _decodeSuccess(
    http.Response response,
    String operation,
  ) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        OpenAICompatibleService.httpErrorMessage(
          response.statusCode,
          utf8.decode(response.bodyBytes, allowMalformed: true),
          operation: operation,
        ),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('$operation：回應不是 JSON 物件');
    }
    return decoded;
  }

  GeneratedImage _fromBase64(String encoded, String mimeType) {
    final normalizedMime = mimeType.toLowerCase().split(';').first.trim();
    if (normalizedMime == 'image/svg+xml') {
      throw Exception('目前聊天圖片不支援 SVG，請改用 PNG、JPEG 或 WebP 模型');
    }
    Uint8List bytes;
    try {
      bytes = base64Decode(encoded);
    } catch (_) {
      throw Exception('圖片 Base64 格式不可解析');
    }
    _validateBytes(bytes);
    return GeneratedImage(
      bytes: bytes,
      mimeType: _normalizeMimeType(normalizedMime, bytes),
    );
  }

  Future<GeneratedImage> _downloadImage(String rawUrl, {String? apiKey}) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !_isSafeRemoteImageUri(uri)) {
      throw Exception('圖片下載網址不安全或格式無效');
    }
    final response = await _client
        .get(
          uri,
          headers: <String, String>{
            if (apiKey?.trim().isNotEmpty == true)
              'Authorization': 'Bearer ${apiKey!.trim()}',
          },
        )
        .timeout(_downloadTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('圖片下載失敗 ${response.statusCode}');
    }
    final bytes = response.bodyBytes;
    _validateBytes(bytes);
    final contentType = response.headers['content-type'] ?? '';
    return GeneratedImage(
      bytes: bytes,
      mimeType: _normalizeMimeType(contentType, bytes),
    );
  }

  bool _isSafeRemoteImageUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local')) {
      return false;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null) return true;
    if (address.isLoopback || address.isLinkLocal) return false;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return !(bytes[0] == 10 ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168));
    }
    return !(bytes[0] == 0xfc || bytes[0] == 0xfd);
  }

  void _validateBytes(Uint8List bytes) {
    if (bytes.isEmpty) throw Exception('圖片內容為空');
    if (bytes.length > _maxImageBytes) {
      throw Exception('圖片超過 30 MB 安全上限');
    }
  }

  String _normalizeMimeType(String raw, Uint8List bytes) {
    final value = raw.toLowerCase().split(';').first.trim();
    if (value == 'image/png' ||
        value == 'image/jpeg' ||
        value == 'image/webp') {
      return value;
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
      return 'image/webp';
    }
    throw Exception('只支援 PNG、JPEG 或 WebP 圖片');
  }

  Map<String, String> _bearerHeaders(String apiKey) => <String, String>{
    if (apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
    'Content-Type': 'application/json',
  };

  void close() {
    if (_ownsClient) _client.close();
  }

  static const List<ModelInfo> _qwenModels = <ModelInfo>[
    ModelInfo(id: 'qwen-image-3.0-pro', name: 'Qwen Image 3.0 Pro'),
    ModelInfo(id: 'qwen-image-3.0', name: 'Qwen Image 3.0'),
    ModelInfo(id: 'qwen-image-2.0-pro', name: 'Qwen Image 2.0 Pro'),
    ModelInfo(id: 'qwen-image-2.0', name: 'Qwen Image 2.0'),
    ModelInfo(id: 'qwen-image-max', name: 'Qwen Image Max'),
    ModelInfo(id: 'qwen-image-plus', name: 'Qwen Image Plus'),
    ModelInfo(id: 'qwen-image', name: 'Qwen Image'),
  ];
}
