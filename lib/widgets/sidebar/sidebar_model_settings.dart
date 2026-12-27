import 'dart:async';

import 'package:flutter/material.dart';

import '../../main.dart' show themeNotifier;

import '../../screens/api_settings_screen.dart';
import '../../services/locale_strings.dart';
import '../../services/image_generation/image_generation_provider.dart';
import '../../services/openai_compatible_service.dart';
import '../../services/provider_model_catalog.dart';
import '../../services/settings_manager.dart';
import '../../services/tts_service.dart';
import '../../theme/app_theme.dart';
import '../api_memory_settings_card.dart';
import '../image_generation_settings_card.dart';
import '../option_picker.dart';
import 'sidebar_accordion.dart';
import 'sidebar_visual_tokens.dart';
import '../pressable_scale.dart';

/// 模型選擇。每一格放在它管的那件事旁邊（畫畫、聲音、摘要……），
/// 所以一個實例只畫一格。
enum SidebarModelPart {
  summary,
  rpSummary,
  embedding,
  image,
  sticker,
  voice,
  search,
}

class SidebarModelSettings extends StatefulWidget {
  const SidebarModelSettings({super.key, required this.part, this.onChanged});

  final SidebarModelPart part;

  /// 摘要模型換過之後呼叫：同頁的摘要觸發要重讀。
  final VoidCallback? onChanged;

  @override
  State<SidebarModelSettings> createState() => _SidebarModelSettingsState();
}

class _SidebarModelSettingsState extends State<SidebarModelSettings> {
  SidebarInk get ink => SidebarInk.of(context);

  static const String _separator = '\u0000';

  /// 收藏改過就通知同頁其他格重讀清單。
  static final ValueNotifier<int> _favoritesRevision = ValueNotifier<int>(0);

  List<StarredModelEntry> _starred = const <StarredModelEntry>[];
  List<StarredModelEntry> _embeddingModels = const <StarredModelEntry>[];
  String _summaryProvider = '';
  String _summaryModel = '';
  String _embeddingProvider = '';
  String _embeddingModel = '';
  String _stickerProvider = '';
  String _stickerModel = '';
  String _imageProvider = '';
  String _imageModel = '';
  String _ttsProvider = 'openai';
  String _ttsElevenlabsModel = 'eleven_multilingual_v2';
  String _ttsOpenaiVoice = 'nova';
  String _ttsFishModel = TtsSettings.defaultFishAudioModel;

  /// 目前來源（ElevenLabs 或 Fish Audio）選中的預設 Voice ID。
  String _ttsElevenlabsVoiceId = '';
  Map<String, String> _ttsVoiceLabels = const <String, String>{};
  final TextEditingController _ttsFishKeyController = TextEditingController();
  final TextEditingController _ttsOpenaiKeyController = TextEditingController();
  final TextEditingController _ttsElevenlabsKeyController =
      TextEditingController();
  final TextEditingController _webSearchRelayEndpointController =
      TextEditingController();
  final TextEditingController _webSearchRelayKeyController =
      TextEditingController();
  Timer? _webSearchRelaySaveTimer;
  bool _webSearchRelayDirty = false;
  bool _obscureWebSearchRelayKey = true;
  bool _obscureTtsKey = true;

  bool get _isFishTts => _ttsProvider == TtsSettings.fishAudioProvider;

  /// Voice ID 清單屬於哪一家（OpenAI 用固定聲音，不走清單）。
  String get _voiceListProvider => _isFishTts
      ? TtsSettings.fishAudioProvider
      : TtsSettings.elevenlabsProvider;

  static const List<String> _ttsProviderIds = <String>[
    'openai',
    TtsSettings.elevenlabsProvider,
    TtsSettings.fishAudioProvider,
  ];
  WebSearchMode _webSearchMode = WebSearchMode.auto;
  String _webSearchModel = '';
  bool _loaded = false;
  String _currentChatModel = '';

  bool get _needsModelLists => widget.part != SidebarModelPart.rpSummary;

  @override
  void initState() {
    super.initState();
    L.localeNotifier.addListener(_handleLocaleChanged);
    themeNotifier.addListener(_handleLocaleChanged);
    if (_needsModelLists) {
      _favoritesRevision.addListener(_handleFavoritesChanged);
      unawaited(_load());
    }
    unawaited(_loadCurrentChatModel());
  }

  void _handleFavoritesChanged() => unawaited(_load());

  void _handleLocaleChanged() {
    if (mounted) setState(() {});
  }

  /// 「聊天模型」行直接顯示目前選中的模型，不用點進去才知道。
  Future<void> _loadCurrentChatModel() async {
    try {
      final model = (await ApiSettings.getModel()).trim();
      if (!mounted || model == _currentChatModel) return;
      setState(() => _currentChatModel = model);
    } catch (_) {
      // 讀不到就維持說明文字。
    }
  }

  Future<void> _load() async {
    final starred = await ApiSettings.getRankedStarredModelEntries();
    final activeProvider = await ApiSettings.getApiProvider();
    final activeModel = await ApiSettings.getModelForProvider(activeProvider);
    final activeReady = await ApiSettings.hasUsableProviderConfiguration(
      activeProvider,
    );
    final selectableModels = <String, StarredModelEntry>{
      for (final entry in starred) entry.identity: entry,
      if (activeReady && activeModel.trim().isNotEmpty)
        StarredModelEntry(
          provider: activeProvider,
          modelId: activeModel.trim(),
        ).identity: StarredModelEntry(
          provider: activeProvider,
          modelId: activeModel.trim(),
        ),
    }.values.toList(growable: false);
    final summaryModel = await MemorySettings.getSummaryModel();
    var summaryProvider = await MemorySettings.getSummaryProvider();
    if (summaryModel.isNotEmpty && summaryProvider.isEmpty) {
      summaryProvider = await ApiSettings.resolveStarredModelProvider(
        summaryModel,
      );
    }
    final embedding = await MemorySettings.getEmbeddingSelection();
    final stickerModel = await UserSettings.getStickerVisionModel();
    var stickerProvider = await UserSettings.getStickerVisionProvider();
    if (stickerModel.isNotEmpty && stickerProvider.isEmpty) {
      stickerProvider = await ApiSettings.resolveStarredModelProvider(
        stickerModel,
      );
    }
    final imageProvider = ImageGenerationProvider.fromId(
      await ApiSettings.getImageGenProvider(),
    );
    final imageModel = await ApiSettings.getImageGenModel(
      provider: imageProvider.id,
    );
    final webMode = await WebSearchSettings.getMode();
    var webModel = await _loadWebSearchModel(webMode);
    var webSearchRelayEndpoint = await WebSearchSettings.getRelayEndpoint();
    var webSearchRelayKey = await WebSearchSettings.getRelayApiKey();
    var webSearchRelayModel = await WebSearchSettings.getRelayModel();
    final hasDedicatedSearchRelay =
        webSearchRelayEndpoint.trim().isNotEmpty ||
        webSearchRelayKey.trim().isNotEmpty ||
        webSearchRelayModel.trim().isNotEmpty;
    if (!hasDedicatedSearchRelay) {
      final fallbackBase = await ApiSettings.getOaiCompatBaseUrl();
      webSearchRelayKey = await ApiSettings.getOaiCompatApiKey();
      webSearchRelayModel = await ApiSettings.getOaiCompatModel();
      if (fallbackBase.trim().isNotEmpty) {
        try {
          webSearchRelayEndpoint =
              OpenAICompatibleService.completionsUriForBase(
                fallbackBase,
              ).toString();
        } catch (_) {
          webSearchRelayEndpoint = fallbackBase;
        }
      }
    }
    if (webMode == WebSearchMode.relay && webModel.trim().isEmpty) {
      webModel = webSearchRelayModel;
    }
    final ttsProvider = await TtsSettings.getTtsProvider();
    final ttsElevenlabsModel = await TtsSettings.getTtsElevenlabsModel();
    final ttsOpenaiVoice = await TtsSettings.getTtsVoice();
    final ttsFishModel = await TtsSettings.getTtsFishAudioModel();
    final ttsFishKey = await TtsSettings.getTtsFishAudioKey();
    final ttsOpenaiKey = await TtsSettings.getTtsOpenaiKey();
    final ttsElevenlabsKey = await TtsSettings.getTtsElevenlabsKey();
    final listProvider = ttsProvider == TtsSettings.fishAudioProvider
        ? TtsSettings.fishAudioProvider
        : TtsSettings.elevenlabsProvider;
    final ttsElevenlabsVoiceId = listProvider == TtsSettings.fishAudioProvider
        ? await TtsSettings.getTtsFishAudioVoiceId()
        : await TtsSettings.getTtsElevenlabsVoiceId();
    final ttsVoiceLabels = await TtsSettings.getVoiceIdLabels();
    if (!mounted) return;
    setState(() {
      _starred = selectableModels;
      _summaryProvider = summaryProvider;
      _summaryModel = summaryModel;
      _embeddingProvider = embedding.provider;
      _embeddingModel = embedding.model;
      _stickerProvider = stickerProvider;
      _stickerModel = stickerModel;
      _imageProvider = imageProvider.id;
      _imageModel = imageModel;
      _ttsProvider = _ttsProviderIds.contains(ttsProvider)
          ? ttsProvider
          : 'openai';
      _ttsElevenlabsModel = ttsElevenlabsModel;
      _ttsFishModel = ttsFishModel;
      _ttsFishKeyController.text = ttsFishKey;
      _ttsOpenaiKeyController.text = ttsOpenaiKey;
      _ttsElevenlabsKeyController.text = ttsElevenlabsKey;
      _ttsOpenaiVoice = TtsService.openaiVoices.contains(ttsOpenaiVoice)
          ? ttsOpenaiVoice
          : 'nova';
      _ttsElevenlabsVoiceId = ttsElevenlabsVoiceId;
      _ttsVoiceLabels = ttsVoiceLabels;
      _webSearchMode = webMode;
      _webSearchModel = webModel;
      _webSearchRelayEndpointController.text = webSearchRelayEndpoint;
      _webSearchRelayKeyController.text = webSearchRelayKey;
      _loaded = true;
    });
    if (widget.part == SidebarModelPart.embedding) {
      unawaited(_discoverEmbeddingModels());
    }
  }

  @override
  void dispose() {
    L.localeNotifier.removeListener(_handleLocaleChanged);
    themeNotifier.removeListener(_handleLocaleChanged);
    _favoritesRevision.removeListener(_handleFavoritesChanged);
    _flushPendingWebSearchRelaySave();
    _ttsFishKeyController.dispose();
    _ttsOpenaiKeyController.dispose();
    _ttsElevenlabsKeyController.dispose();
    _webSearchRelayEndpointController.dispose();
    _webSearchRelayKeyController.dispose();
    super.dispose();
  }

  /// 切換聲音來源：ElevenLabs／Fish Audio 各自的清單與預設要重新載入。
  Future<void> _switchTtsProvider(String provider) async {
    setState(() => _ttsProvider = provider);
    await TtsSettings.saveTtsProvider(provider);
    if (provider == 'openai') return;
    final listProvider = _voiceListProvider;
    final selected = listProvider == TtsSettings.fishAudioProvider
        ? await TtsSettings.getTtsFishAudioVoiceId()
        : await TtsSettings.getTtsElevenlabsVoiceId();
    if (!mounted || _voiceListProvider != listProvider) return;
    setState(() => _ttsElevenlabsVoiceId = selected);
  }

  Future<void> _discoverEmbeddingModels() async {
    final openRouterKey = await ApiSettings.getOpenRouterApiKey();
    final geminiKey = await ApiSettings.getGeminiApiKey();
    final deepInfraKey = await ApiSettings.getDeepInfraApiKey();
    final relayKey = await ApiSettings.getOaiCompatApiKey();
    final relayBase = await ApiSettings.getOaiCompatBaseUrl();
    final requests = <Future<List<StarredModelEntry>>>[];

    void add(String provider, String key, {String baseUrl = ''}) {
      if (provider == 'openai_compatible') {
        if (baseUrl.trim().isEmpty) return;
      } else if (key.trim().isEmpty) {
        return;
      }
      requests.add(() async {
        try {
          final models = await ProviderModelCatalog.fetchEmbeddingModels(
            provider: provider,
            apiKey: key.trim(),
            baseUrl: baseUrl.trim(),
          );
          return models
              .map(
                (model) =>
                    StarredModelEntry(provider: provider, modelId: model.id),
              )
              .toList(growable: false);
        } catch (_) {
          return const <StarredModelEntry>[];
        }
      }());
    }

    add('openrouter', openRouterKey);
    add('gemini', geminiKey);
    add('deepinfra', deepInfraKey);
    add('openai_compatible', relayKey, baseUrl: relayBase);
    final discovered = await Future.wait(requests);
    if (!mounted) return;
    final unique = <String, StarredModelEntry>{};
    for (final entry in discovered.expand((group) => group)) {
      unique[entry.identity] = entry;
    }
    setState(() => _embeddingModels = unique.values.toList(growable: false));
  }

  Future<String> _loadWebSearchModel(WebSearchMode mode) => switch (mode) {
    WebSearchMode.openRouter => WebSearchSettings.getOpenRouterSearchModel(),
    WebSearchMode.gemini => WebSearchSettings.getGeminiSearchModel(),
    WebSearchMode.xai => WebSearchSettings.getXaiSearchModel(),
    WebSearchMode.relay => WebSearchSettings.getRelayModel(),
    _ => Future<String>.value(''),
  };

  Future<void> _saveWebSearchModel(String value) => switch (_webSearchMode) {
    WebSearchMode.openRouter => WebSearchSettings.saveOpenRouterSearchModel(
      value,
    ),
    WebSearchMode.gemini => WebSearchSettings.saveGeminiSearchModel(value),
    WebSearchMode.xai => WebSearchSettings.saveXaiSearchModel(value),
    WebSearchMode.relay => _saveWebSearchRelay(model: value),
    _ => Future<void>.value(),
  };

  Future<void> _persistWebSearchRelayValues({
    required String endpoint,
    required String apiKey,
    required String model,
  }) async {
    await Future.wait<void>([
      WebSearchSettings.saveRelayEndpoint(endpoint),
      WebSearchSettings.saveRelayApiKey(apiKey),
      WebSearchSettings.saveRelayModel(model),
    ]);
  }

  Future<void> _saveWebSearchRelay({String? model}) {
    _webSearchRelaySaveTimer?.cancel();
    _webSearchRelaySaveTimer = null;
    _webSearchRelayDirty = false;
    return _persistWebSearchRelayValues(
      endpoint: _webSearchRelayEndpointController.text,
      apiKey: _webSearchRelayKeyController.text,
      model: model ?? _webSearchModel,
    );
  }

  void _flushPendingWebSearchRelaySave() {
    final hasActiveTimer = _webSearchRelaySaveTimer?.isActive ?? false;
    _webSearchRelaySaveTimer?.cancel();
    _webSearchRelaySaveTimer = null;
    if (!hasActiveTimer && !_webSearchRelayDirty) return;
    _webSearchRelayDirty = false;
    final endpoint = _webSearchRelayEndpointController.text;
    final apiKey = _webSearchRelayKeyController.text;
    final model = _webSearchModel;
    unawaited(
      _persistWebSearchRelayValues(
        endpoint: endpoint,
        apiKey: apiKey,
        model: model,
      ),
    );
  }

  void _scheduleWebSearchRelaySave() {
    _webSearchRelayDirty = true;
    _webSearchRelaySaveTimer?.cancel();
    _webSearchRelaySaveTimer = Timer(
      const Duration(milliseconds: 450),
      () => unawaited(_saveWebSearchRelay()),
    );
  }

  String _selection(String provider, String model) => model.trim().isEmpty
      ? ''
      : '${provider.trim()}$_separator${model.trim()}';

  String _providerLabel(String provider) => switch (provider) {
    'openrouter' => 'OpenRouter',
    'gemini' => 'Gemini',
    'xai' => 'xAI',
    'deepseek' => 'DeepSeek',
    'deepinfra' => 'DeepInfra',
    'qwen' => 'Qwen',
    'sakana' => 'Sakana AI',
    'zenmux' => 'ZenMux',
    'aihubmix' => 'AIHubMix',
    'bedrock' => 'AWS Bedrock',
    'thinking_machines' => 'Inkling',
    'openai_compatible' => L.pick(
      en: 'Custom Relay',
      zhTW: '自訂中轉站',
      zhCN: '自定义中转站',
    ),
    'local_api' => L.pick(en: 'Local API', zhTW: '本地 API', zhCN: '本地 API'),
    'local' => L.pick(en: 'On-device', zhTW: '裝置本地', zhCN: '设备本地'),
    _ => provider.isEmpty ? '—' : provider,
  };

  Widget _functionalTitle(String text) => Text(
    text,
    style: YanciTheme.bodyText.copyWith(
      color: ink.itemTitle,
      fontSize: 14,
      fontWeight: FontWeight.w500,
    ),
  );

  /// [followsChat]：這格沒選自己的模型、跟著聊天模型走。用重點色寫出
  /// 現在的聊天模型是誰——貴不貴看用的是哪個模型，由使用者自己判斷。
  Widget _functionalSubtitle(String text, {bool followsChat = false}) => Text(
    followsChat
        ? L.pick(
            en: 'Follows chat · ${_currentChatModel.isEmpty ? '—' : _currentChatModel}',
            zhTW:
                '跟隨聊天 · ${_currentChatModel.isEmpty ? '—' : _currentChatModel}',
            zhCN:
                '跟随聊天 · ${_currentChatModel.isEmpty ? '—' : _currentChatModel}',
          )
        : text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: YanciTheme.bodySmall.copyWith(
      color: followsChat ? ink.accent : ink.itemSubtitle,
      fontSize: 12,
    ),
  );

  /// 只從收藏裡挑模型的格子，清單底下說一聲，免得以為 Holt 不支援。
  Widget _starredHint() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(0, 44),
        foregroundColor: ink.accent,
      ),
      onPressed: () => unawaited(_openFavorites()),
      child: Text(
        L.pick(
          en: 'Only starred models are listed · Star more ›',
          zhTW: '只列出收藏的模型 · 收藏更多 ›',
          zhCN: '只列出收藏的模型 · 收藏更多 ›',
        ),
        style: YanciTheme.bodySmall.copyWith(fontSize: 11.5, color: ink.accent),
      ),
    ),
  );

  Future<void> _openVoiceLibrary() async {
    final characterId = await UserSettings.getActiveCharacterId();
    if (!mounted) return;
    await Navigator.of(context).pushNamed(
      '/voice_library',
      // 從側邊欄來是要管整個聲音庫：角色與通用聲音一開始就攤開。
      arguments: <String, Object>{
        'characterId': characterId.isEmpty ? 'default' : characterId,
        'expanded': true,
      },
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openFavorites() async {
    await ApiSettingsScreen.showFavoriteModelsDialog(
      context,
      showOpenApiSettingsAction: true,
      onChanged: (_) => _favoritesRevision.value++,
    );
  }

  String _selectedModelSummary(
    String provider,
    String model, {
    required String empty,
  }) => model.trim().isEmpty
      ? empty
      : '${model.trim()} · ${_providerLabel(provider)}';

  String get _voiceSummary {
    if (_ttsProvider == 'openai') return 'OpenAI TTS · $_ttsOpenaiVoice';
    final voice = _ttsElevenlabsVoiceId.trim().isEmpty
        ? L.pick(
            en: 'Default Voice ID',
            zhTW: '預設 Voice ID',
            zhCN: '默认 Voice ID',
          )
        : TtsSettings.voiceIdDisplayName(
            _ttsElevenlabsVoiceId,
            _ttsVoiceLabels,
          );
    return '${_isFishTts ? 'Fish Audio' : 'ElevenLabs'} · $voice';
  }

  String get _searchSummary {
    if (_webSearchMode == WebSearchMode.auto) {
      return L.pick(
        en: 'Automatic (provider default)',
        zhTW: '自動（依來源預設）',
        zhCN: '自动（依来源默认）',
      );
    }
    final provider = switch (_webSearchMode) {
      WebSearchMode.openRouter => 'openrouter',
      WebSearchMode.gemini => 'gemini',
      WebSearchMode.xai => 'xai',
      WebSearchMode.relay => 'openai_compatible',
      _ => '',
    };
    final model = _webSearchModel.trim().isEmpty
        ? L.pick(en: 'Default', zhTW: '預設', zhCN: '默认')
        : _webSearchModel.trim();
    return '${_providerLabel(provider)} · $model';
  }

  Widget _modelDropdown({
    required String title,
    required String provider,
    required String model,
    required List<StarredModelEntry> entries,
    required String emptyLabel,
    required ValueChanged<StarredModelEntry?> onChanged,
  }) {
    final options = <String, StarredModelEntry>{};
    for (final entry in entries) {
      if (entry.provider.isNotEmpty && entry.modelId.isNotEmpty) {
        options[entry.identity] = entry;
      }
    }
    if (model.isNotEmpty && provider.isNotEmpty) {
      final current = StarredModelEntry(provider: provider, modelId: model);
      options[current.identity] = current;
    }
    final selected = _selection(provider, model);
    return OptionPickerField<String>(
      title: title,
      searchable: true,
      selected: options.containsKey(selected) ? selected : '',
      options: [
        PickerOption('', emptyLabel),
        for (final entry in options.values)
          PickerOption(
            entry.identity,
            entry.modelId,
            caption: _providerLabel(entry.provider),
          ),
      ],
      onChanged: (identity) => onChanged(options[identity]),
    );
  }

  Widget _buildSummaryModel() {
    // UI_SLOT: sidebar_summary_model
    return SidebarAccordionSection(
      id: 'summary_model',
      previewSubtitle: true,
      initiallyExpanded: true,
      relationGroup: 'memory_models',
      title: _functionalTitle(
        L.pick(en: 'Summary model', zhTW: '摘要模型', zhCN: '摘要模型'),
      ),
      subtitle: _functionalSubtitle(
        _selectedModelSummary(
          _summaryProvider,
          _summaryModel,
          empty: L.pick(
            en: 'Not selected (choose one to enable automatic summaries)',
            zhTW: '未選擇（請先選擇以啟用自動摘要）',
            zhCN: '未选择（请先选择以启用自动摘要）',
          ),
        ),
      ),
      children: [_memorySettingsCard(rpOptions: false), _starredHint()],
    );
  }

  Widget _buildRpSummary() {
    return SidebarAccordionSection(
      id: 'rp_summary',
      relationGroup: 'memory_models',
      children: [_memorySettingsCard(rpOptions: true)],
    );
  }

  /// 摘要模型（日常與 RP 共用）與 RP 摘要份量是同一張卡的兩半。
  Widget _memorySettingsCard({required bool rpOptions}) {
    return ApiMemorySettingsCard(
      edgeToEdge: true,
      summaryProvider: _summaryProvider,
      summaryModel: _summaryModel,
      embeddingProvider: _embeddingProvider,
      embeddingModel: _embeddingModel,
      embeddingModelEntries: _embeddingModels,
      starredModelEntries: _starred,
      availableModelEntries: _starred,
      dreamCurationEnabled: false,
      dreamCurationThreshold: MemorySettings.defaultDreamThreshold,
      showSummarySelection: !rpOptions,
      showAdvancedMemoryOptions: false,
      showRpSummaryOptions: rpOptions,
      borderColor: Colors.transparent,
      onSummarySelectionChanged: (provider, model) async {
        setState(() {
          _summaryProvider = provider;
          _summaryModel = model;
        });
        await MemorySettings.saveSummarySelection(
          provider: provider,
          model: model,
        );
        if (model.trim().isEmpty) {
          await Future.wait<void>([
            MemorySettings.saveCacheWindowSummaryEnabled(false),
            MemorySettings.saveContextWindowSummaryEnabled(false),
          ]);
        }
        if (mounted) widget.onChanged?.call();
      },
      onEmbeddingSelectionChanged: (_, _) {},
      onDreamCurationChanged: (_) {},
      onDreamCurationThresholdChanged: (_) {},
    );
  }

  Widget _buildEmbeddingModel() {
    final entries = <StarredModelEntry>[
      ..._embeddingModels,
      ..._starred.where(
        (entry) => entry.modelId.toLowerCase().contains('embedding'),
      ),
    ];
    // UI_SLOT: sidebar_embedding_model
    return SidebarAccordionSection(
      id: 'embedding_model',
      previewSubtitle: true,
      initiallyExpanded: true,
      relationGroup: 'memory_models',
      title: _functionalTitle(
        L.pick(
          en: 'Vector recall model (memory only)',
          zhTW: '向量召回模型（記憶專用）',
          zhCN: '向量召回模型（记忆专用）',
        ),
      ),
      subtitle: _functionalSubtitle(
        _selectedModelSummary(
          _embeddingProvider,
          _embeddingModel,
          empty: L.pick(
            en: 'Off · trigram only',
            zhTW: '關閉 · 僅使用 trigram',
            zhCN: '关闭 · 仅使用 trigram',
          ),
        ),
      ),
      children: [
        _modelDropdown(
          title: L.pick(
            en: 'Vector recall model',
            zhTW: '向量召回模型',
            zhCN: '向量召回模型',
          ),
          provider: _embeddingProvider,
          model: _embeddingModel,
          entries: entries,
          emptyLabel: L.pick(
            en: 'Off · trigram only',
            zhTW: '關閉 · 僅使用 trigram',
            zhCN: '关闭 · 仅使用 trigram',
          ),
          onChanged: (entry) {
            final provider = entry?.provider ?? '';
            final model = entry?.modelId ?? '';
            setState(() {
              _embeddingProvider = provider;
              _embeddingModel = model;
            });
            unawaited(
              MemorySettings.saveEmbeddingSelection(
                provider: provider,
                model: model,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildImageModel() {
    // UI_SLOT: sidebar_image_model
    return SidebarAccordionSection(
      id: 'image_model',
      previewSubtitle: true,
      relationGroup: 'media_models',
      title: _functionalTitle(
        L.pick(en: 'Image model', zhTW: '畫圖模型', zhCN: '画图模型'),
      ),
      subtitle: _functionalSubtitle(
        '${ImageGenerationProvider.fromId(_imageProvider).displayName} · '
        '${_imageModel.trim().isEmpty ? ImageGenerationProvider.fromId(_imageProvider).defaultModel : _imageModel.trim()}',
      ),
      children: [
        ImageGenerationSettingsCard(
          compact: true,
          onSelectionChanged: (provider, model) {
            if (!mounted) return;
            setState(() {
              _imageProvider = provider;
              _imageModel = model;
            });
          },
        ),
      ],
    );
  }

  Widget _buildStickerModel() {
    // UI_SLOT: sidebar_sticker_vision_model
    return SidebarAccordionSection(
      id: 'sticker_model',
      previewSubtitle: true,
      relationGroup: 'media_models',
      title: _functionalTitle(
        L.pick(en: 'Sticker recognition model', zhTW: '表情辨識模型', zhCN: '表情识别模型'),
      ),
      subtitle: _functionalSubtitle(
        _selectedModelSummary(_stickerProvider, _stickerModel, empty: ''),
        followsChat: _stickerModel.trim().isEmpty,
      ),
      children: [
        _modelDropdown(
          title: L.pick(
            en: 'Sticker recognition model',
            zhTW: '表情辨識模型',
            zhCN: '表情识别模型',
          ),
          provider: _stickerProvider,
          model: _stickerModel,
          entries: _starred,
          emptyLabel: L.pick(
            en: 'Follow chat model',
            zhTW: '跟隨聊天模型',
            zhCN: '跟随聊天模型',
          ),
          onChanged: (entry) {
            final provider = entry?.provider ?? '';
            final model = entry?.modelId ?? '';
            setState(() {
              _stickerProvider = provider;
              _stickerModel = model;
            });
            unawaited(
              UserSettings.saveStickerVisionSelection(
                provider: provider,
                model: model,
              ),
            );
          },
        ),
        _starredHint(),
      ],
    );
  }

  Widget _buildVoiceModel() {
    // UI_SLOT: functional_tts_model
    final modelNames = _isFishTts
        ? TtsSettings.fishAudioModels
        : _ttsProvider == 'elevenlabs'
        ? TtsService.elevenlabsModels
        : const <String, String>{'tts-1': 'tts-1'};
    final selectedModel = _isFishTts
        ? _ttsFishModel
        : _ttsProvider == 'elevenlabs'
        ? (TtsService.elevenlabsModels.containsKey(_ttsElevenlabsModel)
              ? _ttsElevenlabsModel
              : 'eleven_multilingual_v2')
        : 'tts-1';
    return SidebarAccordionSection(
      id: 'voice_model',
      previewSubtitle: true,
      initiallyExpanded: true,
      relationGroup: 'media_models',
      title: _functionalTitle(
        L.pick(en: 'Voice model', zhTW: '聲音模型', zhCN: '声音模型'),
      ),
      subtitle: _functionalSubtitle(_voiceSummary),
      children: <Widget>[
        OptionPickerField<String>(
          key: const ValueKey('functional_tts_provider'),
          title: L.pick(en: 'Voice source', zhTW: '聲音來源', zhCN: '声音来源'),
          selected: _ttsProvider,
          options: const [
            PickerOption('openai', 'OpenAI TTS'),
            PickerOption(TtsSettings.elevenlabsProvider, 'ElevenLabs'),
            PickerOption(TtsSettings.fishAudioProvider, 'Fish Audio'),
          ],
          onChanged: (provider) => unawaited(_switchTtsProvider(provider)),
        ),
        const SizedBox(height: 10),
        OptionPickerField<String>(
          key: const ValueKey('functional_tts_model'),
          title: L.pick(en: 'Voice model', zhTW: '聲音模型', zhCN: '声音模型'),
          selected: selectedModel,
          options: [
            for (final entry in modelNames.entries)
              PickerOption(entry.key, entry.value),
          ],
          onChanged: _isFishTts
              ? (model) {
                  setState(() => _ttsFishModel = model);
                  unawaited(TtsSettings.saveTtsFishAudioModel(model));
                }
              : _ttsProvider == 'elevenlabs'
              ? (model) {
                  setState(() => _ttsElevenlabsModel = model);
                  unawaited(TtsSettings.saveTtsElevenlabsModel(model));
                }
              : null,
        ),
        const SizedBox(height: 10),
        // 每家各自的 API Key；切換來源時只顯示目前那一家。
        TextField(
          key: ValueKey('functional_tts_key_$_ttsProvider'),
          controller: _isFishTts
              ? _ttsFishKeyController
              : _ttsProvider == 'elevenlabs'
              ? _ttsElevenlabsKeyController
              : _ttsOpenaiKeyController,
          obscureText: _obscureTtsKey,
          style: YanciTheme.bodyText.copyWith(color: ink.primary, fontSize: 13),
          onChanged: (value) => unawaited(
            _isFishTts
                ? TtsSettings.saveTtsFishAudioKey(value)
                : _ttsProvider == 'elevenlabs'
                ? TtsSettings.saveTtsElevenlabsKey(value.trim())
                : TtsSettings.saveTtsOpenaiKey(value.trim()),
          ),
          decoration: YanciTheme.themedInputDecoration(
            hintText: _isFishTts
                ? 'Fish Audio API Key'
                : _ttsProvider == 'elevenlabs'
                ? 'ElevenLabs API Key'
                : 'OpenAI TTS API Key',
            suffixIcon: IconButton(
              tooltip: L.pick(
                en: _obscureTtsKey ? 'Show API Key' : 'Hide API Key',
                zhTW: _obscureTtsKey ? '顯示 API Key' : '隱藏 API Key',
                zhCN: _obscureTtsKey ? '显示 API Key' : '隐藏 API Key',
              ),
              onPressed: () => setState(() => _obscureTtsKey = !_obscureTtsKey),
              icon: Icon(
                _obscureTtsKey
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 18,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_ttsProvider == 'openai')
          OptionPickerField<String>(
            key: const ValueKey('functional_tts_openai_voice'),
            title: L.pick(en: 'Voice', zhTW: '聲音', zhCN: '声音'),
            selected: _ttsOpenaiVoice,
            options: [
              for (final voice in TtsService.openaiVoices)
                PickerOption(voice, voice),
            ],
            onChanged: (voice) {
              setState(() => _ttsOpenaiVoice = voice);
              unawaited(TtsSettings.saveTtsVoice(voice));
            },
          ),
      ],
    );
  }

  Iterable<StarredModelEntry> get _webSearchOptions sync* {
    final provider = switch (_webSearchMode) {
      WebSearchMode.openRouter => 'openrouter',
      WebSearchMode.gemini => 'gemini',
      WebSearchMode.xai => 'xai',
      WebSearchMode.relay => 'openai_compatible',
      _ => '',
    };
    if (provider.isEmpty) return;
    yield* _starred.where((entry) => entry.provider == provider);
  }

  Widget _buildSearchModel() {
    // UI_SLOT: functional_search_model
    return SidebarAccordionSection(
      id: 'search_model',
      previewSubtitle: true,
      relationGroup: 'functional_models',
      title: _functionalTitle(
        L.pick(en: 'Search model', zhTW: '搜尋模型', zhCN: '搜索模型'),
      ),
      subtitle: _functionalSubtitle(_searchSummary),
      children: [
        OptionPickerField<WebSearchMode>(
          key: const ValueKey('functional_search_mode'),
          title: L.pick(en: 'Search source', zhTW: '搜尋來源', zhCN: '搜索来源'),
          selected: _webSearchMode,
          options: [
            PickerOption(
              WebSearchMode.auto,
              L.pick(en: 'Automatic', zhTW: '自動', zhCN: '自动'),
            ),
            const PickerOption(WebSearchMode.gemini, 'Gemini'),
            const PickerOption(WebSearchMode.openRouter, 'OpenRouter'),
            const PickerOption(WebSearchMode.xai, 'xAI'),
            PickerOption(
              WebSearchMode.relay,
              L.pick(en: 'Custom Relay', zhTW: '自訂中轉站', zhCN: '自定义中转站'),
            ),
          ],
          onChanged: (mode) async {
            await WebSearchSettings.saveMode(mode);
            var model = await _loadWebSearchModel(mode);
            if (mode == WebSearchMode.relay && model.trim().isEmpty) {
              model = await ApiSettings.getOaiCompatModel();
            }
            if (!mounted) return;
            setState(() {
              _webSearchMode = mode;
              _webSearchModel = model;
            });
          },
        ),
        if (_webSearchMode != WebSearchMode.auto) ...[
          const SizedBox(height: 8),
          _modelDropdown(
            title: L.pick(en: 'Search model', zhTW: '搜尋模型', zhCN: '搜索模型'),
            provider: switch (_webSearchMode) {
              WebSearchMode.openRouter => 'openrouter',
              WebSearchMode.gemini => 'gemini',
              WebSearchMode.xai => 'xai',
              WebSearchMode.relay => 'openai_compatible',
              _ => '',
            },
            model: _webSearchModel,
            entries: _webSearchOptions.toList(growable: false),
            emptyLabel: L.pick(
              en: 'Use provider default',
              zhTW: '使用來源預設模型',
              zhCN: '使用来源默认模型',
            ),
            onChanged: (entry) {
              final model = entry?.modelId ?? '';
              setState(() => _webSearchModel = model);
              unawaited(_saveWebSearchModel(model));
            },
          ),
        ],
        if (_webSearchMode == WebSearchMode.relay) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('search-relay-endpoint-field'),
            controller: _webSearchRelayEndpointController,
            keyboardType: TextInputType.url,
            onChanged: (_) => _scheduleWebSearchRelaySave(),
            onEditingComplete: _flushPendingWebSearchRelaySave,
            onTapOutside: (_) {
              FocusManager.instance.primaryFocus?.unfocus();
              _flushPendingWebSearchRelaySave();
            },
            style: YanciTheme.bodyText.copyWith(
              color: ink.secondary,
              fontSize: 13,
            ),
            decoration: YanciTheme.themedInputDecoration(
              labelText: L.pick(
                en: 'Search relay endpoint',
                zhTW: '搜尋中轉站端點',
                zhCN: '搜索中转站端点',
              ),
              hintText: 'https://relay.example/v1/chat/completions',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('search-relay-api-key-field'),
            controller: _webSearchRelayKeyController,
            obscureText: _obscureWebSearchRelayKey,
            onChanged: (_) => _scheduleWebSearchRelaySave(),
            onEditingComplete: _flushPendingWebSearchRelaySave,
            onTapOutside: (_) {
              FocusManager.instance.primaryFocus?.unfocus();
              _flushPendingWebSearchRelaySave();
            },
            style: YanciTheme.bodyText.copyWith(
              color: ink.secondary,
              fontSize: 13,
            ),
            decoration: YanciTheme.themedInputDecoration(
              labelText: L.pick(
                en: 'Search relay API Key',
                zhTW: '搜尋中轉站 API Key',
                zhCN: '搜索中转站 API Key',
              ),
              suffixIcon: IconButton(
                tooltip: L.pick(
                  en: _obscureWebSearchRelayKey
                      ? 'Show API Key'
                      : 'Hide API Key',
                  zhTW: _obscureWebSearchRelayKey ? '顯示 API Key' : '隱藏 API Key',
                  zhCN: _obscureWebSearchRelayKey ? '显示 API Key' : '隐藏 API Key',
                ),
                onPressed: () => setState(
                  () => _obscureWebSearchRelayKey = !_obscureWebSearchRelayKey,
                ),
                icon: Icon(
                  _obscureWebSearchRelayKey
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            L.pick(
              en: 'Used only for web search. Blank legacy values continue to fall back to the main custom relay.',
              zhTW: '僅供網路搜尋使用；舊資料未單獨設定時仍會沿用主自訂中轉站。',
              zhCN: '仅供网络搜索使用；旧数据未单独设置时仍会沿用主自定义中转站。',
            ),
            style: YanciTheme.bodySmall.copyWith(
              color: ink.itemSubtitle,
              fontSize: 10.5,
            ),
          ),
        ],
      ],
    );
  }

  Widget _navigationTile({
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: PressableScale(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            minVerticalPadding: 11,
            title: Text(
              title,
              style: YanciTheme.bodyText.copyWith(
                color: ink.itemTitle,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: YanciTheme.bodySmall.copyWith(
                color: ink.itemSubtitle,
                fontSize: 11,
              ),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: ink.secondary.withValues(alpha: 0.62),
            ),
            onTap: onTap,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 清單讀完前留一行高度，避免整頁先塌再彈開。
    if (_needsModelLists && !_loaded) return const SizedBox(height: 56);
    return switch (widget.part) {
      SidebarModelPart.summary => _buildSummaryModel(),
      SidebarModelPart.rpSummary => _buildRpSummary(),
      SidebarModelPart.embedding => _buildEmbeddingModel(),
      SidebarModelPart.image => _buildImageModel(),
      SidebarModelPart.sticker => _buildStickerModel(),
      SidebarModelPart.voice => Column(
        children: [
          _buildVoiceModel(),
          // 聲音 ID、角色綁定都在聲音庫；上面只管來源、模型與 Key。
          _navigationTile(
            title: L.pick(en: 'Voices', zhTW: '聲音庫', zhCN: '声音库'),
            subtitle: L.pick(
              en: 'Voice IDs and which character uses which',
              zhTW: '聲音 ID，以及每個角色用哪個聲音',
              zhCN: '声音 ID，以及每个角色用哪个声音',
            ),
            onTap: () => unawaited(_openVoiceLibrary()),
          ),
        ],
      ),
      SidebarModelPart.search => _buildSearchModel(),
    };
  }
}
