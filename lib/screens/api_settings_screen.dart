import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../theme/app_theme.dart';
import '../services/locale_strings.dart';
import '../services/aihubmix_service.dart';
import '../services/openai_compatible_service.dart';
import '../services/model_info.dart';
import '../services/provider_model_catalog.dart';
import '../services/sakana_service.dart';
import '../services/zenmux_service.dart';
import '../services/thinking_machines_service.dart';
import '../services/model_cost_policy.dart';
import '../services/settings_manager.dart';
import '../services/token_estimator.dart';
import '../widgets/gradient_background.dart';
import '../services/google_service_account_auth.dart';
import '../widgets/api_aws_bedrock_settings_card.dart';
import '../widgets/api_vertex_ai_settings_card.dart';
import '../widgets/api_compatible_provider_settings_card.dart';
import '../widgets/api_model_picker.dart';
import '../widgets/api_provider_key_settings_card.dart';
import '../widgets/api_provider_picker.dart';
import '../widgets/first_visit_hint.dart';
import '../widgets/thinking_machines_settings_card.dart';
import '../widgets/faded_scroll_body.dart';
import '../widgets/section_title.dart';
import '../widgets/themed_notice.dart';
import '../theme/holt_page_transitions.dart';

class ApiSettingsScreen extends StatefulWidget {
  const ApiSettingsScreen({super.key});

  static String favoriteProviderLabel(String provider) => switch (provider) {
    'openai_compatible' => L.pick(
      en: 'Custom relay',
      zhTW: '自訂中轉站',
      zhCN: '自定义中转站',
    ),
    'thinking_machines' => 'Inkling',
    'gemini' => 'Gemini',
    'local' => L.pick(en: 'Local model', zhTW: '本地模型', zhCN: '本地模型'),
    'local_api' => L.pick(en: 'Local API', zhTW: '本地 API', zhCN: '本地 API'),
    'bedrock' => 'AWS Bedrock',
    'vertex_ai' => 'Vertex AI',
    'qwen' => 'Qwen',
    _ => ProviderModelCatalog.label(provider),
  };

  static Future<void> showFavoriteModelsDialog(
    BuildContext context, {
    ValueChanged<List<StarredModelEntry>>? onChanged,
    void Function(Object error)? onError,
    bool showOpenApiSettingsAction = false,
  }) async {
    final models = await ApiSettings.getStarredModelEntries();
    if (!context.mounted) return;

    var saveTail = Future<void>.value();
    await showHoltDialog<void>(
      context: context,
      builder: (dialogContext) {
        final favorites = List<StarredModelEntry>.from(models);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void persistOrder() {
              final snapshot = List<StarredModelEntry>.from(favorites);
              saveTail = saveTail.then((_) async {
                try {
                  await ApiSettings.saveStarredModelEntryOrder(snapshot);
                  onChanged?.call(snapshot);
                } catch (error) {
                  if (onError != null) {
                    onError(error);
                  } else if (dialogContext.mounted) {
                    showThemedPillNotice(
                      dialogContext,
                      L.pick(
                        en: 'Settings could not be saved: $error',
                        zhTW: '設定保存失敗：$error',
                        zhCN: '设置保存失败：$error',
                      ),
                      duration: const Duration(seconds: 4),
                      tone: ThemedNoticeTone.error,
                    );
                  }
                }
              });
            }

            return AlertDialog(
              key: const Key('api_settings_favorite_models_dialog'),
              backgroundColor: YanciTheme.overlaySurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
              ),
              title: Text(
                L.pick(en: 'Favorite models', zhTW: '收藏模型', zhCN: '收藏模型'),
                style: YanciTheme.headingMedium,
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.58,
                  ),
                  child: favorites.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            L.pick(
                              en: 'No favorite models yet. Add a star from the model list.',
                              zhTW: '尚未收藏模型，請先在模型列表點擊星標。',
                              zhCN: '尚未收藏模型，请先在模型列表点击星标。',
                            ),
                            textAlign: TextAlign.center,
                            style: YanciTheme.bodySmall.copyWith(
                              color: YanciTheme.textSecondary,
                            ),
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                L.pick(
                                  en: 'Long-press a row to reorder the chat model picker.',
                                  zhTW: '長按條目拖動，可調整對話框內的模型順序。',
                                  zhCN: '长按条目拖动，可调整对话框内的模型顺序。',
                                ),
                                style: YanciTheme.bodySmall.copyWith(
                                  fontSize: 11,
                                  color: YanciTheme.textSecondary,
                                ),
                              ),
                            ),
                            Flexible(
                              child: ReorderableListView.builder(
                                shrinkWrap: true,
                                buildDefaultDragHandles: false,
                                itemCount: favorites.length,
                                onReorderItem: (oldIndex, newIndex) {
                                  setDialogState(() {
                                    final entry = favorites.removeAt(oldIndex);
                                    favorites.insert(newIndex, entry);
                                  });
                                  persistOrder();
                                },
                                itemBuilder: (context, index) {
                                  final favorite = favorites[index];
                                  final model = favorite.modelId;
                                  final provider = favorite.provider;
                                  return Container(
                                    key: ValueKey<String>(
                                      'favorite_model_${favorite.identity}',
                                    ),
                                    decoration: const BoxDecoration(),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: ReorderableDelayedDragStartListener(
                                            index: index,
                                            child: Tooltip(
                                              message: L.pick(
                                                en: 'Long-press to reorder',
                                                zhTW: '長按拖動排序',
                                                zhCN: '长按拖动排序',
                                              ),
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      minHeight: 52,
                                                    ),
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                      Icons.drag_handle,
                                                      size: 20,
                                                      color: YanciTheme
                                                          .textSecondary
                                                          .withValues(
                                                            alpha: 0.55,
                                                          ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .center,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            model,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: YanciTheme
                                                                .bodyText
                                                                .copyWith(
                                                                  fontSize: 12,
                                                                ),
                                                          ),
                                                          if (provider
                                                              .isNotEmpty)
                                                            Text(
                                                              favoriteProviderLabel(
                                                                provider,
                                                              ),
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: YanciTheme
                                                                  .bodySmall
                                                                  .copyWith(
                                                                    fontSize:
                                                                        10,
                                                                    color: YanciTheme
                                                                        .textSecondary,
                                                                  ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          key: ValueKey<String>(
                                            'delete_favorite_model_${favorite.identity}',
                                          ),
                                          tooltip: L.pick(
                                            en: 'Remove from favorites',
                                            zhTW: '取消收藏',
                                            zhCN: '取消收藏',
                                          ),
                                          onPressed: () {
                                            setDialogState(
                                              () => favorites.removeAt(index),
                                            );
                                            persistOrder();
                                          },
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            color: Colors.redAccent.withValues(
                                              alpha: 0.75,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                ),
              ),
              actions: [
                if (showOpenApiSettingsAction)
                  TextButton(
                    onPressed: () async {
                      await saveTail;
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop();
                      if (!context.mounted) return;
                      await Navigator.of(context).pushNamed('/api_settings');
                    },
                    child: Text(
                      L.pick(
                        en: 'Add in API Settings',
                        zhTW: '前往 API 設定新增',
                        zhCN: '前往 API 设置添加',
                      ),
                    ),
                  ),
                TextButton(
                  onPressed: () async {
                    await saveTail;
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: Text(L.pick(en: 'Done', zhTW: '完成', zhCN: '完成')),
                ),
              ],
            );
          },
        );
      },
    );
    await saveTail;
  }

  @override
  State<ApiSettingsScreen> createState() => _ApiSettingsScreenState();
}

class _ApiSettingsScreenState extends State<ApiSettingsScreen> {
  Timer? _saveTimer;
  Timer? _modelFetchTimer;
  String _provider = 'openrouter';
  bool _settingsLoaded = false;
  bool _settingsDirty = false;
  bool _isPopping = false;
  Future<void>? _saveLoop;
  int _modelFetchGeneration = 0;
  bool _lastPolicySelectionWasClaude = false;

  void _debouncedSave() {
    if (!_settingsLoaded) return;
    _settingsDirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_flushPendingSave().catchError(_reportSaveError));
    });
  }

  void _reportSaveError(Object error) {
    if (!mounted) return;
    showThemedPillNotice(
      context,
      L.pick(
        en: 'Settings could not be saved: $error',
        zhTW: '設定保存失敗：$error',
        zhCN: '设置保存失败：$error',
      ),
      duration: const Duration(seconds: 4),
      tone: ThemedNoticeTone.error,
    );
  }

  Future<void> _flushPendingSave() async {
    _saveTimer?.cancel();
    if (!_settingsLoaded) return;

    final running = _saveLoop;
    if (running != null) {
      await running;
      return;
    }

    final loop = _drainPendingSaves();
    _saveLoop = loop;
    try {
      await loop;
    } finally {
      if (identical(_saveLoop, loop)) _saveLoop = null;
    }
  }

  Future<void> _drainPendingSaves() async {
    while (_settingsDirty) {
      _settingsDirty = false;
      try {
        await _saveSettings();
      } catch (_) {
        _settingsDirty = true;
        rethrow;
      }
    }
  }

  Future<void> _handleBack() async {
    if (_isPopping) return;
    _isPopping = true;
    try {
      await _flushPendingSave();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _reportSaveError(e);
      _isPopping = false;
    }
  }

  Future<void> _saveNow() async {
    if (!_settingsLoaded) return;
    _settingsDirty = true;
    try {
      await _flushPendingSave();
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Settings saved', zhTW: '設定已儲存', zhCN: '设置已保存'),
        duration: const Duration(seconds: 4),
      );
    } catch (error) {
      _reportSaveError(error);
    }
  }

  final _apiKeyController = TextEditingController();
  final _xaiKeyCtrl = TextEditingController();

  final _geminiKeyCtrl = TextEditingController();
  final _deepseekKeyCtrl = TextEditingController();
  final _deepInfraKeyCtrl = TextEditingController();
  final _qwenKeyCtrl = TextEditingController();
  final _sakanaKeyCtrl = TextEditingController();
  final _zenMuxKeyCtrl = TextEditingController();
  final _aihubMixKeyCtrl = TextEditingController();

  final _awsAccessKeyIdCtrl = TextEditingController();
  final _awsSecretAccessKeyCtrl = TextEditingController();
  final _awsRegionCtrl = TextEditingController();

  final _vertexServiceAccountJsonCtrl = TextEditingController();
  final _vertexProjectIdCtrl = TextEditingController();
  final _vertexLocationCtrl = TextEditingController();

  final _oaiCompatBaseUrlCtrl = TextEditingController();
  final _oaiCompatKeyCtrl = TextEditingController();
  final _oaiCompatModelCtrl = TextEditingController();
  bool _oaiCompatDeveloperRole = false;
  bool _oaiCompatMidSystem = true;
  bool _oaiCompatCacheControl = true;
  bool _oaiCompatTools = false;
  bool _oaiCompatVision = true;

  final _thinkingMachinesKeyCtrl = TextEditingController();
  final _thinkingMachinesModelCtrl = TextEditingController();
  String _thinkingMachinesEffort = 'high';

  String _selectedModel = '';
  String _summaryProvider = MemorySettings.defaultSummaryProvider;
  String _summaryModel = MemorySettings.defaultSummaryModel;
  String _embeddingProvider = '';
  String _embeddingModel = '';
  bool _dreamCurationEnabled = false;
  int _dreamCurationThreshold = MemorySettings.defaultDreamThreshold;
  List<ModelInfo> _models = [];
  List<StarredModelEntry> _starredModelEntries = const <StarredModelEntry>[];
  final _modelSearchController = TextEditingController();

  bool _isFetchingModels = false;
  bool _isTestingApi = false;
  String? _modelError;
  String? _modelErrorProvider;
  bool _showOtherProviders = false;
  bool _showApiKeySection = true;
  bool _obscureProviderKeys = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final apiKey = await ApiSettings.getOpenRouterApiKey();
    final xaiKey = await ApiSettings.getXaiApiKey();
    final provider = await ApiSettings.getApiProvider();

    final gm = await ApiSettings.getGeminiApiKey();
    final ds = await ApiSettings.getDeepseekApiKey();
    final deepInfra = await ApiSettings.getDeepInfraApiKey();
    final qw = await ApiSettings.getQwenApiKey();
    final sakana = await ApiSettings.getSakanaApiKey();
    final zenMux = await ApiSettings.getZenMuxApiKey();
    final aihubMix = await ApiSettings.getAihubMixApiKey();

    final awsId = await ApiSettings.getAwsAccessKeyId();
    final awsSec = await ApiSettings.getAwsSecretAccessKey();
    final awsReg = await ApiSettings.getAwsRegion();

    final vertexSaJson = await ApiSettings.getVertexServiceAccountJson();
    final vertexProjectId = await ApiSettings.getVertexProjectId();
    final vertexLocation = await ApiSettings.getVertexLocation();

    final oaiBase = await ApiSettings.getOaiCompatBaseUrl();
    final oaiKey = await ApiSettings.getOaiCompatApiKey();
    final oaiMod = await ApiSettings.getOaiCompatModel();
    final oaiCapabilities = await ApiSettings.getOaiCompatCapabilities();

    final thinkingMachinesKey = await ApiSettings.getThinkingMachinesApiKey();
    final thinkingMachinesModel = await ApiSettings.getThinkingMachinesModel();
    final thinkingMachinesEffort =
        await ApiSettings.getThinkingMachinesEffort();

    final starredEntries = await ApiSettings.getStarredModelEntries();
    final summaryModel = await MemorySettings.getSummaryModel();
    final embeddingSelection = await MemorySettings.getEmbeddingSelection();
    var summaryProvider = await MemorySettings.getSummaryProvider();
    if (summaryModel.isNotEmpty && summaryProvider.isEmpty) {
      summaryProvider = await ApiSettings.resolveStarredModelProvider(
        summaryModel,
      );
    }
    final dreamEnabled = await MemorySettings.getDreamCurationEnabled();
    final dreamThreshold = await MemorySettings.getDreamCurationThreshold();
    final savedModel = await ApiSettings.getModelForProvider(provider);

    if (mounted) {
      setState(() {
        _apiKeyController.text = apiKey;
        _xaiKeyCtrl.text = xaiKey;
        _provider = provider;

        _geminiKeyCtrl.text = gm;
        _deepseekKeyCtrl.text = ds;
        _deepInfraKeyCtrl.text = deepInfra;
        _qwenKeyCtrl.text = qw;
        _sakanaKeyCtrl.text = sakana;
        _zenMuxKeyCtrl.text = zenMux;
        _aihubMixKeyCtrl.text = aihubMix;

        _awsAccessKeyIdCtrl.text = awsId;
        _awsSecretAccessKeyCtrl.text = awsSec;
        _awsRegionCtrl.text = awsReg;

        _vertexServiceAccountJsonCtrl.text = vertexSaJson;
        _vertexProjectIdCtrl.text = vertexProjectId;
        _vertexLocationCtrl.text = vertexLocation;

        _oaiCompatBaseUrlCtrl.text = oaiBase;
        _oaiCompatKeyCtrl.text = oaiKey;
        _oaiCompatModelCtrl.text = oaiMod;
        _oaiCompatDeveloperRole = oaiCapabilities.supportsDeveloperRole;
        _oaiCompatMidSystem = oaiCapabilities.supportsMidConversationSystem;
        _oaiCompatCacheControl = oaiCapabilities.supportsCacheControl;
        _oaiCompatTools = oaiCapabilities.supportsTools;
        _oaiCompatVision = oaiCapabilities.supportsVision;

        _thinkingMachinesKeyCtrl.text = thinkingMachinesKey;
        _thinkingMachinesModelCtrl.text = thinkingMachinesModel;
        _thinkingMachinesEffort = thinkingMachinesEffort;

        _starredModelEntries = starredEntries;
        _selectedModel = savedModel;
        _summaryProvider = summaryProvider;
        _summaryModel = summaryModel;
        _embeddingProvider = embeddingSelection.provider;
        _embeddingModel = embeddingSelection.model;
        _dreamCurationEnabled = dreamEnabled;
        _dreamCurationThreshold = dreamThreshold;
        _lastPolicySelectionWasClaude = TokenEstimator.isClaudePromptCacheModel(
          provider: provider,
          model: savedModel,
        );
        _settingsLoaded = true;
      });
      if (_provider == 'openrouter' && apiKey.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'xai' && xaiKey.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'gemini' && gm.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'deepseek' && ds.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'deepinfra' && deepInfra.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'sakana' && sakana.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'zenmux' && zenMux.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'aihubmix' && aihubMix.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'openai_compatible' && oaiBase.isNotEmpty) {
        _fetchModels();
      } else if (_provider == 'vertex_ai' && vertexSaJson.isNotEmpty) {
        _fetchModels();
      }
      if (provider == 'thinking_machines' && thinkingMachinesKey.isNotEmpty) {
        await _applyCostPolicy(
          provider: provider,
          model: savedModel,
          apiKey: thinkingMachinesKey,
        );
      }
    }
  }

  Future<void> _fetchModels() async {
    final provider = _provider;
    final requestGeneration = ++_modelFetchGeneration;
    final isCompatible = provider == 'openai_compatible';
    final isXai = provider == 'xai';
    final isGemini = provider == 'gemini';
    final isDeepSeek = provider == 'deepseek';
    final isDeepInfra = provider == 'deepinfra';
    final isSakana = provider == 'sakana';
    final isZenMux = provider == 'zenmux';
    final isAihubMix = provider == 'aihubmix';
    final isVertex = provider == 'vertex_ai';
    if (!ProviderModelCatalog.supports(provider)) {
      if (mounted && requestGeneration == _modelFetchGeneration) {
        setState(() {
          _isFetchingModels = false;
          _modelError = null;
          _modelErrorProvider = null;
          _models = const <ModelInfo>[];
        });
      }
      return;
    }
    final apiKey = isVertex
        ? _vertexServiceAccountJsonCtrl.text.trim()
        : isCompatible
        ? _oaiCompatKeyCtrl.text.trim()
        : isXai
        ? _xaiKeyCtrl.text.trim()
        : isGemini
        ? _geminiKeyCtrl.text.trim()
        : isDeepSeek
        ? _deepseekKeyCtrl.text.trim()
        : isDeepInfra
        ? _deepInfraKeyCtrl.text.trim()
        : isSakana
        ? _sakanaKeyCtrl.text.trim()
        : isZenMux
        ? _zenMuxKeyCtrl.text.trim()
        : isAihubMix
        ? _aihubMixKeyCtrl.text.trim()
        : _apiKeyController.text.trim();
    final baseUrl = _oaiCompatBaseUrlCtrl.text.trim();
    if ((!isCompatible && apiKey.isEmpty) ||
        (isCompatible && baseUrl.isEmpty)) {
      if (mounted) {
        setState(() {
          _isFetchingModels = false;
          _modelError = isCompatible
              ? L.pick(
                  en: 'Enter a Base URL first',
                  zhTW: '請先輸入 Base URL',
                  zhCN: '请先输入 Base URL',
                )
              : isVertex
              ? L.pick(
                  en: 'Enter or import Service Account JSON first',
                  zhTW: '請先輸入或匯入 Service Account JSON',
                  zhCN: '请先输入或导入 Service Account JSON',
                )
              : L.pick(
                  en: 'Enter a ${ProviderModelCatalog.label(provider)} API key first',
                  zhTW: '請先輸入 ${ProviderModelCatalog.label(provider)} API Key',
                  zhCN: '请先输入 ${ProviderModelCatalog.label(provider)} API Key',
                );
          _modelErrorProvider = provider;
        });
      }
      return;
    }
    setState(() {
      _isFetchingModels = true;
      _modelError = null;
      _modelErrorProvider = null;
    });

    try {
      final models = await ProviderModelCatalog.fetch(
        provider: provider,
        apiKey: apiKey,
        baseUrl: baseUrl,
        projectId: isVertex ? _vertexProjectIdCtrl.text.trim() : '',
      );
      if (mounted &&
          requestGeneration == _modelFetchGeneration &&
          _provider == provider) {
        await ApiSettings.rememberStarredModelProviders(
          models.map((model) => model.id),
          ProviderModelCatalog.providerTag(provider),
        );
        if (!mounted || requestGeneration != _modelFetchGeneration) return;
        setState(() {
          _models = models;
          _isFetchingModels = false;
          _modelErrorProvider = null;
        });
      }
    } catch (e) {
      if (mounted &&
          requestGeneration == _modelFetchGeneration &&
          _provider == provider) {
        setState(() {
          _isFetchingModels = false;
          _modelError = '${L.get('settings_model_error_fetch')}: $e';
          _modelErrorProvider = provider;
        });
      }
    }
  }

  void _scheduleProviderModelFetch(String provider, String key) {
    _modelFetchTimer?.cancel();
    final normalizedKey = key.trim();
    final looksUsable = ProviderModelCatalog.looksUsableKey(
      provider,
      normalizedKey,
    );
    if (_provider != provider || !looksUsable) {
      _modelFetchGeneration++;
      if (mounted) {
        setState(() {
          _isFetchingModels = false;
          if (_modelErrorProvider == provider) {
            _modelError = null;
            _modelErrorProvider = null;
          }
        });
      }
      return;
    }
    _modelFetchTimer = Timer(
      const Duration(milliseconds: 700),
      () => unawaited(_fetchModels()),
    );
  }

  void _scheduleCompatibleModelFetch(String baseUrl) {
    _modelFetchTimer?.cancel();
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
    _modelFetchTimer = Timer(
      const Duration(milliseconds: 700),
      () => unawaited(_fetchModels()),
    );
  }

  Future<void> _handleProviderChanged(String? value) async {
    if (value == null) return;
    _modelFetchTimer?.cancel();
    _modelFetchGeneration++;
    setState(() {
      _provider = value;
      _showOtherProviders = false;
      _showApiKeySection = true;
      _models = const <ModelInfo>[];
      _modelSearchController.clear();
      _modelError = null;
      _modelErrorProvider = null;
      _isFetchingModels = false;
    });
    final savedModel = await ApiSettings.getModelForProvider(value);
    if (!mounted) return;
    setState(() {
      _selectedModel = savedModel;
    });
    if (value == 'openrouter' ||
        value == 'gemini' ||
        value == 'deepseek' ||
        value == 'deepinfra' ||
        value == 'sakana' ||
        value == 'zenmux' ||
        value == 'aihubmix' ||
        value == 'xai' ||
        value == 'vertex_ai' ||
        value == 'openai_compatible') {
      _fetchModels();
    } else {
      setState(() => _models = []);
    }
    await _applyCostPolicy(
      provider: value,
      model: savedModel,
      apiKey: value == 'thinking_machines'
          ? _thinkingMachinesKeyCtrl.text
          : null,
    );
    _debouncedSave();
  }

  List<ApiProviderOption> _providerOptions() => [
    ApiProviderOption(
      id: 'openai_compatible',
      label: L.pick(en: 'Custom Relay', zhTW: '自訂中轉站', zhCN: '自定义中转站'),
    ),
    const ApiProviderOption(id: 'xai', label: 'xAI (Grok)'),
    const ApiProviderOption(id: 'gemini', label: 'Gemini'),
    const ApiProviderOption(id: 'openrouter', label: 'OpenRouter'),
    const ApiProviderOption(id: 'deepseek', label: 'DeepSeek'),
    const ApiProviderOption(id: 'deepinfra', label: 'DeepInfra'),
    const ApiProviderOption(id: 'qwen', label: 'Qwen'),
    const ApiProviderOption(id: 'sakana', label: 'Sakana AI'),
    const ApiProviderOption(id: 'zenmux', label: 'ZenMux'),
    const ApiProviderOption(id: 'aihubmix', label: 'AIHubMix'),
    ApiProviderOption(
      id: 'vertex_ai',
      label: ProviderModelCatalog.label('vertex_ai'),
    ),
    // AWS Bedrock 先收起來（沒接思考、沒人在用）；已經選著它的人還看得到，才能切走。
    if (_provider == 'bedrock')
      const ApiProviderOption(id: 'bedrock', label: 'AWS Bedrock'),
    const ApiProviderOption(id: 'thinking_machines', label: 'Inkling'),
    ApiProviderOption(
      id: 'local',
      label: L.pick(en: 'Local Model', zhTW: '本地模型', zhCN: '本地模型'),
    ),
    ApiProviderOption(
      id: 'local_api',
      label: L.pick(en: 'Local API', zhTW: '本地 API', zhCN: '本地 API'),
    ),
  ];

  Widget _buildProviderPicker() {
    return ApiProviderPicker(
      options: _providerOptions(),
      selectedId: _provider,
      showOtherProviders: _showOtherProviders,
      onChanged: _handleProviderChanged,
      onExpandedChanged: (expanded) {
        setState(() => _showOtherProviders = expanded);
      },
    );
  }

  Widget _buildProviderSectionHeader() {
    return SectionTitle.inline(L.get('settings_api_source'));
  }

  Widget _buildApiKeySectionHeader() {
    return Semantics(
      button: true,
      expanded: _showApiKeySection,
      label: L.pick(
        en: 'API Key settings',
        zhTW: 'API Key 設定',
        zhCN: 'API Key 设置',
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
        onTap: () => setState(() => _showApiKeySection = !_showApiKeySection),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: SectionTitle.inline(
                  L.pick(en: 'API Key', zhTW: 'API Key', zhCN: 'API Key'),
                ),
              ),
              AnimatedRotation(
                turns: _showApiKeySection ? 0.5 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Icon(
                  Icons.expand_more_rounded,
                  size: 21,
                  color: YanciTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _testApiConnection(String provider, String keyStr) async {
    if (keyStr.isEmpty && provider != 'openai_compatible') {
      if (mounted) {
        showThemedPillNotice(
          context,
          L.pick(
            en: 'Enter an API key first',
            zhTW: '請先輸入 API Key',
            zhCN: '请先输入 API Key',
          ),
          duration: const Duration(seconds: 4),
          tone: ThemedNoticeTone.error,
        );
      }
      return;
    }
    setState(() {
      _isTestingApi = true;
    });

    try {
      http.Response? response;
      if (provider == 'gemini') {
        response = await http
            .get(
              Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models',
              ),
              headers: {'x-goog-api-key': keyStr},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'deepseek') {
        response = await http
            .get(
              Uri.parse('https://api.deepseek.com/models'),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'deepinfra') {
        response = await http
            .get(
              Uri.parse('https://api.deepinfra.com/v1/openai/models'),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'qwen') {
        response = await http
            .get(
              Uri.parse(
                'https://dashscope.aliyuncs.com/api/v1/deployments/models?page_no=1&page_size=1&version=v1.0&model_source=base',
              ),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'zenmux') {
        response = await http
            .get(
              Uri.parse(ZenMuxService.modelsUrl),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'aihubmix') {
        response = await http
            .get(
              Uri.parse(AihubMixService.modelsUrl),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'sakana') {
        response = await http
            .get(
              Uri.parse(SakanaService.modelsUrl),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'openai_compatible') {
        final rawBase = _oaiCompatBaseUrlCtrl.text.trim();
        final modelsUri = OpenAICompatibleService.modelsUriForBase(rawBase);
        response = await http
            .get(
              modelsUri,
              headers: {
                if (keyStr.isNotEmpty) 'Authorization': 'Bearer $keyStr',
              },
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'thinking_machines') {
        await ThinkingMachinesService.testConnection(
          apiKey: keyStr,
          model: _thinkingMachinesModelCtrl.text.trim(),
        );
        response = http.Response('{}', 200);
      } else if (provider == 'openai') {
        response = await http
            .get(
              Uri.parse('https://api.openai.com/v1/models'),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'openrouter') {
        response = await http
            .get(
              Uri.parse('https://openrouter.ai/api/v1/models'),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      } else if (provider == 'xai') {
        response = await http
            .get(
              Uri.parse('https://api.x.ai/v1/language-models'),
              headers: {'Authorization': 'Bearer $keyStr'},
            )
            .timeout(const Duration(seconds: 20));
      }

      if (response != null) {
        if (response.statusCode == 200) {
          if (mounted) {
            showThemedPillNotice(
              context,
              L.pick(
                en: 'Connection successful ☑️',
                zhTW: '連線成功 ☑️',
                zhCN: '连接成功 ☑️',
              ),
              duration: const Duration(seconds: 4),
            );
          }
        } else {
          throw Exception('Status ${response.statusCode}: ${response.body}');
        }
      } else {
        throw UnsupportedError(
          L.pick(
            en: 'Connection testing is not implemented for this service.',
            zhTW: '尚未實作此服務的連線測試',
            zhCN: '尚未实现此服务的连接测试',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showThemedPillNotice(
          context,
          '${L.pick(en: 'Connection failed', zhTW: '連線失敗', zhCN: '连接失败')}: $e',
          duration: const Duration(seconds: 4),
          tone: ThemedNoticeTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isTestingApi = false);
    }
  }

  void _filterModels(String query) {
    // Rebuilds the compact field so its clear affordance follows the input.
    setState(() {});
  }

  String _modelValueForProvider() {
    if (_provider == 'openai_compatible') {
      return _oaiCompatModelCtrl.text.trim();
    }
    if (_provider == 'thinking_machines') {
      return _thinkingMachinesModelValue;
    }
    return _selectedModel;
  }

  String get _thinkingMachinesModelValue =>
      _normalizeThinkingMachinesModel(_thinkingMachinesModelCtrl.text);

  String _normalizeThinkingMachinesModel(String value) {
    final model = value.trim();
    return model.isEmpty ? ThinkingMachinesService.defaultModel : model;
  }

  void _showCostPolicyNotice(ModelCostPolicyNotice notice) {
    if (!mounted || notice == ModelCostPolicyNotice.none) return;
    final message = switch (notice) {
      ModelCostPolicyNotice.inklingContextLimitRecommended => L.pick(
        en: 'Inkling does not use prompt cache. You can enable the context send limit instead.',
        zhTW: 'Inkling 不使用提示詞緩存，可以改為開啟上下文發送限制。',
        zhCN: 'Inkling 不使用提示词缓存，可以改为开启上下文发送限制。',
      ),
      ModelCostPolicyNotice.claudeCacheRecommended => L.pick(
        en: 'Enable cache hits to reduce Claude costs.',
        zhTW: '請開啟緩存命中以節省 Claude 費用。',
        zhCN: '请开启缓存命中以节省 Claude 费用。',
      ),
      ModelCostPolicyNotice.none => '',
    };
    showThemedPillNotice(
      context,
      message,
      duration: const Duration(seconds: 4),
    );
  }

  Future<ModelCostPolicyResult> _applyCostPolicy({
    required String provider,
    required String model,
    String? apiKey,
  }) async {
    final result = await ModelCostPolicy.applySelection(
      provider: provider,
      model: model,
      apiKey: apiKey ?? '',
    );
    _lastPolicySelectionWasClaude = TokenEstimator.isClaudePromptCacheModel(
      provider: provider,
      model: model,
    );
    if (!mounted) return result;
    if (result.changed) setState(() {});
    _showCostPolicyNotice(result.notice);
    return result;
  }

  Future<void> _selectModel(String modelId) async {
    setState(() {
      _selectedModel = modelId;
      if (_provider == 'openai_compatible') {
        _oaiCompatModelCtrl.text = modelId;
      }
      _modelSearchController.clear();
    });
    _debouncedSave();
    await _applyCostPolicy(
      provider: _provider,
      model: modelId,
      apiKey: _provider == 'thinking_machines'
          ? _thinkingMachinesKeyCtrl.text
          : null,
    );
  }

  Future<void> _saveSettings() async {
    // 先取完整快照；保存途中繼續輸入時，下一輪會再保存新快照，
    // 不會讓同一輪混入新舊欄位值。
    final openRouterKey = _apiKeyController.text.trim();
    final xaiKey = _xaiKeyCtrl.text.trim();
    final provider = _provider;
    final model = _modelValueForProvider();
    final geminiKey = _geminiKeyCtrl.text.trim();
    final deepseekKey = _deepseekKeyCtrl.text.trim();
    final deepInfraKey = _deepInfraKeyCtrl.text.trim();
    final qwenKey = _qwenKeyCtrl.text.trim();
    final sakanaKey = _sakanaKeyCtrl.text.trim();
    final zenMuxKey = _zenMuxKeyCtrl.text.trim();
    final aihubMixKey = _aihubMixKeyCtrl.text.trim();
    final awsAccessKeyId = _awsAccessKeyIdCtrl.text.trim();
    final awsSecretAccessKey = _awsSecretAccessKeyCtrl.text.trim();
    final awsRegion = _awsRegionCtrl.text.trim();
    final vertexSaJson = _vertexServiceAccountJsonCtrl.text.trim();
    final vertexProjectId = _vertexProjectIdCtrl.text.trim();
    final vertexLocation = _vertexLocationCtrl.text.trim();
    final oaiBaseUrl = _oaiCompatBaseUrlCtrl.text.trim();
    final oaiKey = _oaiCompatKeyCtrl.text.trim();
    final oaiModel = _oaiCompatModelCtrl.text.trim();
    final thinkingMachinesKey = _thinkingMachinesKeyCtrl.text.trim();
    final thinkingMachinesModel = _thinkingMachinesModelCtrl.text.trim();
    final thinkingMachinesEffort = _thinkingMachinesEffort;
    final summaryProvider = _summaryProvider;
    final summaryModel = _summaryModel;
    final embeddingProvider = _embeddingProvider;
    final embeddingModel = _embeddingModel;
    final dreamCurationEnabled = _dreamCurationEnabled;
    final dreamCurationThreshold = _dreamCurationThreshold;

    await ApiSettings.saveOpenRouterApiKey(openRouterKey);
    await ApiSettings.saveXaiApiKey(xaiKey);
    await ApiSettings.saveProviderModelSelection(provider, model);
    await ApiSettings.saveGeminiApiKey(geminiKey);
    await ApiSettings.saveDeepseekApiKey(deepseekKey);
    await ApiSettings.saveDeepInfraApiKey(deepInfraKey);
    await ApiSettings.saveQwenApiKey(qwenKey);
    await ApiSettings.saveSakanaApiKey(sakanaKey);
    await ApiSettings.saveZenMuxApiKey(zenMuxKey);
    await ApiSettings.saveAihubMixApiKey(aihubMixKey);
    await ApiSettings.saveAwsAccessKeyId(awsAccessKeyId);
    await ApiSettings.saveAwsSecretAccessKey(awsSecretAccessKey);
    await ApiSettings.saveAwsRegion(awsRegion);
    await ApiSettings.saveVertexServiceAccountJson(vertexSaJson);
    await ApiSettings.saveVertexProjectId(vertexProjectId);
    await ApiSettings.saveVertexLocation(vertexLocation);
    await ApiSettings.saveOaiCompatBaseUrl(oaiBaseUrl);
    await ApiSettings.saveOaiCompatApiKey(oaiKey);
    await ApiSettings.saveOaiCompatModel(oaiModel);
    await ApiSettings.saveOaiCompatCapabilities(
      OpenAICompatibleCapabilities(
        supportsDeveloperRole: _oaiCompatDeveloperRole,
        supportsMidConversationSystem: _oaiCompatMidSystem,
        supportsCacheControl: _oaiCompatCacheControl,
        supportsTools: _oaiCompatTools,
        supportsVision: _oaiCompatVision,
      ),
    );
    await ApiSettings.saveThinkingMachinesApiKey(thinkingMachinesKey);
    await ApiSettings.saveThinkingMachinesModel(thinkingMachinesModel);
    await ApiSettings.saveThinkingMachinesEffort(thinkingMachinesEffort);
    await MemorySettings.saveSummarySelection(
      provider: summaryProvider,
      model: summaryModel,
    );
    await MemorySettings.saveEmbeddingSelection(
      provider: embeddingProvider,
      model: embeddingModel,
    );
    await MemorySettings.saveDreamCurationEnabled(dreamCurationEnabled);
    await MemorySettings.saveDreamCurationThreshold(dreamCurationThreshold);
    if (provider == 'thinking_machines' && thinkingMachinesKey.isNotEmpty) {
      await _applyCostPolicy(
        provider: provider,
        model: model,
        apiKey: thinkingMachinesKey,
      );
    } else {
      final isClaude = TokenEstimator.isClaudePromptCacheModel(
        provider: provider,
        model: model,
      );
      if (isClaude && !_lastPolicySelectionWasClaude) {
        await _applyCostPolicy(provider: provider, model: model);
      } else {
        _lastPolicySelectionWasClaude = isClaude;
      }
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _modelFetchTimer?.cancel();
    _modelFetchGeneration++;
    _apiKeyController.dispose();
    _xaiKeyCtrl.dispose();
    _geminiKeyCtrl.dispose();
    _deepseekKeyCtrl.dispose();
    _deepInfraKeyCtrl.dispose();
    _qwenKeyCtrl.dispose();
    _sakanaKeyCtrl.dispose();
    _zenMuxKeyCtrl.dispose();
    _aihubMixKeyCtrl.dispose();
    _awsAccessKeyIdCtrl.dispose();
    _awsSecretAccessKeyCtrl.dispose();
    _awsRegionCtrl.dispose();
    _vertexServiceAccountJsonCtrl.dispose();
    _vertexProjectIdCtrl.dispose();
    _vertexLocationCtrl.dispose();
    _oaiCompatBaseUrlCtrl.dispose();
    _oaiCompatKeyCtrl.dispose();
    _oaiCompatModelCtrl.dispose();
    _thinkingMachinesKeyCtrl.dispose();
    _thinkingMachinesModelCtrl.dispose();
    _modelSearchController.dispose();
    super.dispose();
  }

  Future<void> _importVertexServiceAccountJson() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['json'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.first;
      String rawText = '';
      if (file.bytes != null) {
        rawText = utf8.decode(file.bytes!);
      } else if (file.path != null && file.path!.isNotEmpty) {
        rawText = await File(file.path!).readAsString();
      }
      final trimmed = rawText.trim();
      if (trimmed.isEmpty) return;
      final parsed = GoogleServiceAccountCredentials.parse(trimmed);
      if (!mounted) return;
      setState(() {
        _vertexServiceAccountJsonCtrl.text = trimmed;
        if ((parsed.projectId ?? '').isNotEmpty) {
          _vertexProjectIdCtrl.text = parsed.projectId!;
        }
      });
      _debouncedSave();
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Imported Service Account: ${parsed.clientEmail}',
          zhTW: '已匯入服務帳戶：${parsed.clientEmail}',
          zhCN: '已导入服务账号：${parsed.clientEmail}',
        ),
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Failed to import JSON: $e',
          zhTW: '匯入 JSON 失敗：$e',
          zhCN: '导入 JSON 失败：$e',
        ),
        duration: const Duration(seconds: 4),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Widget _buildGlassCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YanciTheme.spacingMd,
        vertical: YanciTheme.spacingXs,
      ),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
      ),
      child: child,
    );
  }

  Color get _settingsBorderColor => Color.lerp(
    YanciTheme.textSecondary,
    YanciTheme.accent,
    YanciTheme.isDark ? 0.38 : 0.28,
  )!.withValues(alpha: 0.41);

  Color get _selectionSuccessColor =>
      Color.lerp(const Color(0xFF4CAF6A), YanciTheme.accent, 0.24)!;

  Widget _buildModelSectionHeader() {
    final model = _modelValueForProvider();
    return Column(
      key: const Key('api_settings_model_section_toggle'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: L.pick(
            en: 'Current model ${model.isEmpty ? 'not selected' : model}',
            zhTW: '當前模型 ${model.isEmpty ? '尚未選擇' : model}',
            zhCN: '当前模型 ${model.isEmpty ? '尚未选择' : model}',
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: L.pick(en: 'Current: ', zhTW: '當前為 ', zhCN: '当前为 '),
                  style: YanciTheme.bodySmall.copyWith(
                    color: YanciTheme.textSecondary,
                  ),
                ),
                TextSpan(
                  text: model.isEmpty
                      ? L.pick(en: 'Not selected', zhTW: '尚未選擇', zhCN: '尚未选择')
                      : model,
                  style: YanciTheme.bodyText.copyWith(
                    color: _selectionSuccessColor,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          key: const Key('api_settings_favorite_models_button'),
          onPressed: () => unawaited(_showFavoriteModelsDialog()),
          style: TextButton.styleFrom(
            foregroundColor: YanciTheme.accent,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 44),
          ),
          child: Text(
            L.pick(en: 'My favorites', zhTW: '我的收藏模型', zhCN: '我的收藏模型'),
            style: YanciTheme.bodySmall.copyWith(
              color: YanciTheme.accent,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showFavoriteModelsDialog() =>
      ApiSettingsScreen.showFavoriteModelsDialog(
        context,
        onChanged: (snapshot) {
          if (!mounted) return;
          setState(() {
            _starredModelEntries = snapshot;
          });
        },
        onError: _reportSaveError,
      );

  Widget _buildModelPicker() {
    return ApiModelPicker(
      searchController: _modelSearchController,
      isFetchingModels: _isFetchingModels,
      // 能拉模型列表的來源：只能從已載入的候選裡選，回車不直接套用文字。
      modelIds: _models.map((model) => model.id).toList(growable: false),
      allowManualEntry: !ProviderModelCatalog.supports(_provider),
      onFilter: _filterModels,
      onSelectModel: (modelId) => unawaited(_selectModel(modelId)),
      onLoadModels: () => unawaited(_loadAndShowModelList()),
    );
  }

  Future<void> _loadAndShowModelList() async {
    await _fetchModels();
    if (!mounted || _models.isEmpty) return;
    final sourceProvider = _provider;

    final searchController = TextEditingController(
      text: _modelSearchController.text,
    );
    var visibleModels = List<ModelInfo>.from(_models);

    void applyFilter(String query) {
      final normalized = query.trim().toLowerCase();
      visibleModels = normalized.isEmpty
          ? List<ModelInfo>.from(_models)
          : _models
                .where(
                  (model) =>
                      model.id.toLowerCase().contains(normalized) ||
                      model.name.toLowerCase().contains(normalized),
                )
                .toList(growable: false);
    }

    applyFilter(searchController.text);
    await showHoltDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final starred = <String>{
              for (final entry in _starredModelEntries)
                if (entry.provider == sourceProvider) entry.modelId,
            };
            return AlertDialog(
              key: const Key('api_settings_loaded_models_dialog'),
              backgroundColor: YanciTheme.overlaySurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(YanciTheme.radiusLg),
                side: BorderSide(color: _settingsBorderColor, width: 1),
              ),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 10, 8),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      L.pick(en: 'Loaded models', zhTW: '載入的模型', zhCN: '载入的模型'),
                      style: YanciTheme.headingMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: L.pick(en: 'Close', zhTW: '關閉', zhCN: '关闭'),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              content: SizedBox(
                width: double.maxFinite,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.64,
                  ),
                  child: Column(
                    children: [
                      TextField(
                        key: const Key('api_settings_loaded_models_search'),
                        controller: searchController,
                        autofocus: false,
                        style: YanciTheme.bodyText.copyWith(fontSize: 13),
                        decoration: InputDecoration(
                          hintText: L.pick(
                            en: 'Search loaded models',
                            zhTW: '搜尋已載入模型',
                            zhCN: '搜索已载入模型',
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 19,
                          ),
                          isDense: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                        onChanged: (value) {
                          setDialogState(() => applyFilter(value));
                        },
                      ),
                      const SizedBox(height: YanciTheme.spacingSm),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          L.pick(
                            en: '${visibleModels.length} models',
                            zhTW: '${visibleModels.length} 個模型',
                            zhCN: '${visibleModels.length} 个模型',
                          ),
                          style: YanciTheme.bodySmall.copyWith(
                            color: YanciTheme.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: YanciTheme.spacingXs),
                      Expanded(
                        child: visibleModels.isEmpty
                            ? Center(
                                child: Text(
                                  L.pick(
                                    en: 'No matching models',
                                    zhTW: '沒有符合的模型',
                                    zhCN: '没有符合的模型',
                                  ),
                                  style: YanciTheme.bodySmall,
                                ),
                              )
                            : ListView.separated(
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                itemCount: visibleModels.length,
                                separatorBuilder: (_, _) => Divider(
                                  height: 1,
                                  color: YanciTheme.textSecondary.withValues(
                                    alpha: 0.12,
                                  ),
                                ),
                                itemBuilder: (context, index) {
                                  final model = visibleModels[index];
                                  final selected =
                                      model.id == _modelValueForProvider();
                                  final isStarred = starred.contains(model.id);
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    minVerticalPadding: 8,
                                    title: Text(
                                      model.id,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: YanciTheme.bodyText.copyWith(
                                        fontSize: 13,
                                        color: selected
                                            ? YanciTheme.accent
                                            : YanciTheme.textPrimary,
                                      ),
                                    ),
                                    onTap: () async {
                                      await _selectModel(model.id);
                                      if (dialogContext.mounted) {
                                        Navigator.of(dialogContext).pop();
                                      }
                                    },
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (selected)
                                          Icon(
                                            Icons.check_rounded,
                                            size: 18,
                                            color: YanciTheme.accent,
                                          ),
                                        IconButton(
                                          constraints: const BoxConstraints(
                                            minWidth: 44,
                                            minHeight: 44,
                                          ),
                                          tooltip: isStarred
                                              ? L.pick(
                                                  en: 'Remove from favorites',
                                                  zhTW: '取消收藏',
                                                  zhCN: '取消收藏',
                                                )
                                              : L.pick(
                                                  en: 'Add to favorites',
                                                  zhTW: '加入收藏',
                                                  zhCN: '加入收藏',
                                                ),
                                          onPressed: () async {
                                            await _toggleStarModel(
                                              model.id,
                                              provider: sourceProvider,
                                            );
                                            if (dialogContext.mounted) {
                                              setDialogState(() {});
                                            }
                                          },
                                          icon: Icon(
                                            isStarred
                                                ? Icons.star_rounded
                                                : Icons.star_border_rounded,
                                            color: isStarred
                                                ? YanciTheme.accent
                                                : YanciTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    searchController.dispose();
  }

  Future<void> _toggleStarModel(String modelId, {String? provider}) async {
    await ApiSettings.toggleStarModel(modelId, provider: provider ?? _provider);
    final entries = await ApiSettings.getStarredModelEntries();
    if (!mounted) return;
    setState(() {
      _starredModelEntries = entries;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 允許右滑返回：頁面已經 500ms debounce 自動存，右滑時再補存一次
      // 尚未落盤的修改（錯誤進 _reportSaveError，頁面已卸載時會略過提示）。
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          if (!_isPopping) {
            _isPopping = true;
            unawaited(_flushPendingSave().catchError(_reportSaveError));
          }
        } else {
          unawaited(_handleBack());
        }
      },
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: YanciTheme.spacingSm,
                    vertical: YanciTheme.spacingXs,
                  ),
                  child: SizedBox(
                    height: 48,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Center(
                          child: Text(
                            L.pick(
                              en: 'API Settings',
                              zhTW: 'API 設定',
                              zhCN: 'API 设置',
                            ),
                            textAlign: TextAlign.center,
                            style: YanciTheme.headingMedium,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: IconButton(
                            icon: Icon(
                              Icons.arrow_back_ios_rounded,
                              size: 20,
                              color: YanciTheme.textPrimary,
                            ),
                            onPressed: _handleBack,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.phone_android_rounded,
                                  size: 20,
                                ),
                                color: YanciTheme.textSecondary,
                                onPressed: () => Navigator.of(
                                  context,
                                ).pushNamed('/local_models'),
                                tooltip: L.pick(
                                  en: 'Local Models & Local API',
                                  zhTW: '本地模型與本地 API',
                                  zhCN: '本地模型与本地 API',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _settingsLoaded
                      ? FadedScrollBody(
                          builder: (controller) => ListView(
                            controller: controller,
                            padding: const EdgeInsets.fromLTRB(
                              YanciTheme.spacingMd,
                              YanciTheme.spacingXs,
                              YanciTheme.spacingMd,
                              YanciTheme.spacingMd,
                            ),
                            children: [
                              FirstVisitHint(
                                id: 'api_settings',
                                visibleKey: const ValueKey(
                                  'api-settings-weak-guidance',
                                ),
                                body: L.pick(
                                  en: 'Choose a provider, enter its API key, then select a chat model. Window summaries are optional until chat works.',
                                  zhTW:
                                      '先選來源、輸入 API Key，再選聊天模型。窗口摘要是選配，先讓聊天正常回覆即可。',
                                  zhCN:
                                      '先选来源、输入 API Key，再选聊天模型。窗口摘要是选配，先让聊天正常回复即可。',
                                ),
                                guideQuestion: L.pick(
                                  en: 'How do I configure an API?',
                                  zhTW: 'API 要怎麼設定？',
                                  zhCN: 'API 要怎么设置？',
                                ),
                              ),
                              _buildProviderSectionHeader(),
                              const SizedBox(height: YanciTheme.spacingSm),
                              _buildProviderPicker(),
                              const SizedBox(height: YanciTheme.spacingMd),
                              _buildApiKeySectionHeader(),
                              if (_showApiKeySection) ...[
                                const SizedBox(height: YanciTheme.spacingXs),
                                if (_provider == 'thinking_machines') ...[
                                  ThinkingMachinesSettingsCard(
                                    keyController: _thinkingMachinesKeyCtrl,
                                    modelController: _thinkingMachinesModelCtrl,
                                    modelValue: _thinkingMachinesModelValue,
                                    defaultModel:
                                        ThinkingMachinesService.defaultModel,
                                    isTesting: _isTestingApi,
                                    obscureKey: _obscureProviderKeys,
                                    isStarred: _starredModelEntries.any(
                                      (entry) =>
                                          entry.provider ==
                                              'thinking_machines' &&
                                          entry.modelId ==
                                              _thinkingMachinesModelValue,
                                    ),
                                    effort: _thinkingMachinesEffort,
                                    borderColor: _settingsBorderColor,
                                    onKeyChanged: (_) => _debouncedSave(),
                                    onModelChanged: (value) {
                                      _selectedModel =
                                          _normalizeThinkingMachinesModel(
                                            value,
                                          );
                                      setState(() {});
                                      _debouncedSave();
                                    },
                                    onEffortChanged: (value) {
                                      setState(
                                        () => _thinkingMachinesEffort = value,
                                      );
                                      _debouncedSave();
                                    },
                                    onTestConnection: (key) =>
                                        _testApiConnection(
                                          'thinking_machines',
                                          key,
                                        ),
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onToggleStar: _toggleStarModel,
                                  ),
                                ],
                                if (_provider == 'openrouter') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _apiKeyController,
                                    hintText: L.get('settings_api_key_hint'),
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'openrouter',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'openrouter',
                                      _apiKeyController.text.trim(),
                                    ),
                                  ),
                                ],
                                if (_provider == 'xai') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _xaiKeyCtrl,
                                    hintText: 'xAI API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch('xai', value);
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    testTooltip: L.pick(
                                      en: 'Test xAI connection',
                                      zhTW: '測試 xAI 連線',
                                      zhCN: '测试 xAI 连接',
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'xai',
                                      _xaiKeyCtrl.text.trim(),
                                    ),
                                  ),
                                  const SizedBox(height: YanciTheme.spacingXs),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Text(
                                      L.pick(
                                        en: 'Grok prompt cache is automatic. Holt keeps a private append-only context ledger and sends x-grok-conv-id; no Anthropic cache_control is used.',
                                        zhTW:
                                            'Grok 使用官方自動 Prompt Cache。Holt 會保存本機隱藏的只追加背景並傳送 x-grok-conv-id；不會套用 Claude 的 cache_control。',
                                        zhCN:
                                            'Grok 使用官方自动 Prompt Cache。Holt 会保存本机隐藏的只追加背景并传送 x-grok-conv-id；不会套用 Claude 的 cache_control。',
                                      ),
                                      style: YanciTheme.bodySmall.copyWith(
                                        color: YanciTheme.textSecondary
                                            .withValues(alpha: 0.65),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ],
                                if (_provider == 'gemini') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _geminiKeyCtrl,
                                    hintText: 'Gemini API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'gemini',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'gemini',
                                      _geminiKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'deepseek') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _deepseekKeyCtrl,
                                    hintText: 'DeepSeek API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'deepseek',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'deepseek',
                                      _deepseekKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'deepinfra') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _deepInfraKeyCtrl,
                                    hintText: 'DeepInfra API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'deepinfra',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'deepinfra',
                                      _deepInfraKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'qwen') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _qwenKeyCtrl,
                                    hintText: 'Qwen API Key (DashScope)',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (_) => _debouncedSave(),
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'qwen',
                                      _qwenKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'sakana') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _sakanaKeyCtrl,
                                    hintText: 'Sakana AI API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'sakana',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'sakana',
                                      _sakanaKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'zenmux') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _zenMuxKeyCtrl,
                                    hintText: 'ZenMux API Key',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'zenmux',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'zenmux',
                                      _zenMuxKeyCtrl.text,
                                    ),
                                  ),
                                ],
                                if (_provider == 'aihubmix') ...[
                                  ApiProviderKeySettingsCard(
                                    controller: _aihubMixKeyCtrl,
                                    hintText: 'AIHubMix API Key (sk-…)',
                                    obscureText: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    borderColor: _settingsBorderColor,
                                    onChanged: (value) {
                                      _scheduleProviderModelFetch(
                                        'aihubmix',
                                        value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToggleObscure: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'aihubmix',
                                      _aihubMixKeyCtrl.text,
                                    ),
                                  ),
                                  const SizedBox(height: YanciTheme.spacingXs),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Text(
                                      L.pick(
                                        en: 'Uses the fixed AIHubMix gateway. The same key is available to the AIHubMix image source. Prompt cache support depends on the routed upstream model, so Holt does not attach explicit cache_control.',
                                        zhTW:
                                            '使用固定的 AIHubMix 網關；同一把 Key 也可供 AIHubMix 生圖來源使用。提示詞緩存取決於實際上游，Holt 不會主動附加 cache_control。',
                                        zhCN:
                                            '使用固定的 AIHubMix 网关；同一把 Key 也可供 AIHubMix 生图来源使用。提示词缓存取决于实际上游，Holt 不会主动附加 cache_control。',
                                      ),
                                      style: YanciTheme.bodySmall.copyWith(
                                        color: YanciTheme.textSecondary
                                            .withValues(alpha: 0.65),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ],
                                if (_provider == 'vertex_ai') ...[
                                  ApiVertexAiSettingsCard(
                                    serviceAccountJsonController:
                                        _vertexServiceAccountJsonCtrl,
                                    projectIdController: _vertexProjectIdCtrl,
                                    locationController: _vertexLocationCtrl,
                                    obscureServiceAccountJson:
                                        _obscureProviderKeys,
                                    borderColor: _settingsBorderColor,
                                    onServiceAccountJsonChanged: (value) {
                                      final parsed =
                                          GoogleServiceAccountCredentials.tryParse(
                                            value,
                                          );
                                      if (parsed?.projectId != null &&
                                          parsed!.projectId!.isNotEmpty &&
                                          _vertexProjectIdCtrl.text
                                              .trim()
                                              .isEmpty) {
                                        _vertexProjectIdCtrl.text =
                                            parsed.projectId!;
                                      }
                                      setState(() {});
                                      _debouncedSave();
                                    },
                                    onProjectIdChanged: (_) => _debouncedSave(),
                                    onLocationChanged: (_) {
                                      setState(() {});
                                      _debouncedSave();
                                    },
                                    onToggleObscureServiceAccountJson: () =>
                                        setState(
                                          () => _obscureProviderKeys =
                                              !_obscureProviderKeys,
                                        ),
                                    onImportJsonFile: () => unawaited(
                                      _importVertexServiceAccountJson(),
                                    ),
                                  ),
                                ],
                                if (_provider == 'bedrock') ...[
                                  ApiAwsBedrockSettingsCard(
                                    accessKeyIdController: _awsAccessKeyIdCtrl,
                                    secretAccessKeyController:
                                        _awsSecretAccessKeyCtrl,
                                    regionController: _awsRegionCtrl,
                                    obscureSecretAccessKey:
                                        _obscureProviderKeys,
                                    borderColor: _settingsBorderColor,
                                    onAccessKeyIdChanged: (_) =>
                                        _debouncedSave(),
                                    onSecretAccessKeyChanged: (_) =>
                                        _debouncedSave(),
                                    onRegionChanged: (_) => _debouncedSave(),
                                    onToggleObscureSecretAccessKey: () =>
                                        setState(
                                          () => _obscureProviderKeys =
                                              !_obscureProviderKeys,
                                        ),
                                  ),
                                ],
                                if (_provider == 'openai_compatible') ...[
                                  ApiCompatibleProviderSettingsCard(
                                    baseUrlController: _oaiCompatBaseUrlCtrl,
                                    apiKeyController: _oaiCompatKeyCtrl,
                                    modelController: _oaiCompatModelCtrl,
                                    obscureApiKey: _obscureProviderKeys,
                                    isTesting: _isTestingApi,
                                    isFetchingModels: _isFetchingModels,
                                    borderColor: _settingsBorderColor,
                                    onBaseUrlChanged: (value) {
                                      _scheduleCompatibleModelFetch(value);
                                      _debouncedSave();
                                    },
                                    onApiKeyChanged: (_) {
                                      _scheduleCompatibleModelFetch(
                                        _oaiCompatBaseUrlCtrl.text,
                                      );
                                      _debouncedSave();
                                    },
                                    onModelChanged: (value) {
                                      _selectedModel = value.trim();
                                      _debouncedSave();
                                    },
                                    onToggleObscureApiKey: () => setState(
                                      () => _obscureProviderKeys =
                                          !_obscureProviderKeys,
                                    ),
                                    onTestConnection: () => _testApiConnection(
                                      'openai_compatible',
                                      _oaiCompatKeyCtrl.text,
                                    ),
                                    onFetchModels: _fetchModels,
                                    supportsDeveloperRole:
                                        _oaiCompatDeveloperRole,
                                    supportsMidConversationSystem:
                                        _oaiCompatMidSystem,
                                    supportsCacheControl:
                                        _oaiCompatCacheControl,
                                    supportsTools: _oaiCompatTools,
                                    supportsVision: _oaiCompatVision,
                                    onDeveloperRoleChanged: (value) {
                                      setState(
                                        () => _oaiCompatDeveloperRole = value,
                                      );
                                      _debouncedSave();
                                    },
                                    onMidConversationSystemChanged: (value) {
                                      setState(
                                        () => _oaiCompatMidSystem = value,
                                      );
                                      _debouncedSave();
                                    },
                                    onCacheControlChanged: (value) {
                                      setState(
                                        () => _oaiCompatCacheControl = value,
                                      );
                                      _debouncedSave();
                                    },
                                    onToolsChanged: (value) {
                                      setState(() => _oaiCompatTools = value);
                                      _debouncedSave();
                                    },
                                    onVisionChanged: (value) {
                                      setState(() => _oaiCompatVision = value);
                                      _debouncedSave();
                                    },
                                  ),
                                ],
                                if (_provider == 'local_api' ||
                                    _provider == 'local') ...[
                                  _buildGlassCard(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: <Widget>[
                                        Text(
                                          L.pick(
                                            en: _provider == 'local'
                                                ? 'On-device models are selected on the Local Models page.'
                                                : 'Local API is configured on the Local Models page.',
                                            zhTW: _provider == 'local'
                                                ? '裝置本地模型在「本地模型」頁面選擇。'
                                                : '本地 API 在「本地模型」頁面設定。',
                                            zhCN: _provider == 'local'
                                                ? '设备本地模型在“本地模型”页面选择。'
                                                : '本地 API 在“本地模型”页面设置。',
                                          ),
                                          style: YanciTheme.bodySmall.copyWith(
                                            color: YanciTheme.textSecondary
                                                .withValues(alpha: 0.7),
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          onPressed: () => Navigator.of(
                                            context,
                                          ).pushNamed('/local_models'),
                                          icon: const Icon(
                                            Icons.arrow_forward_rounded,
                                            size: 17,
                                          ),
                                          label: Text(
                                            L.pick(
                                              en: 'Open Local Models & Local API settings',
                                              zhTW: '前往本地模型與本地 API 設定',
                                              zhCN: '前往本地模型与本地 API 设置',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],

                              const SizedBox(height: YanciTheme.spacingLg),
                              SectionTitle.inline(
                                L.get('settings_model_label'),
                              ),
                              const SizedBox(height: YanciTheme.spacingXs),
                              _buildModelSectionHeader(),
                              if (_modelError != null &&
                                  _modelErrorProvider == _provider)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: YanciTheme.spacingXs,
                                  ),
                                  child: Text(
                                    _modelError!,
                                    key: const Key('api_settings_model_error'),
                                    style: YanciTheme.bodySmall.copyWith(
                                      color: Colors.red[300],
                                    ),
                                  ),
                                ),
                              _buildModelPicker(),

                              const SizedBox(height: YanciTheme.spacingLg),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  key: const Key('api_settings_save_button'),
                                  onPressed: _saveNow,
                                  icon: const Icon(
                                    Icons.save_outlined,
                                    size: 17,
                                  ),
                                  label: Text(
                                    L.pick(
                                      en: 'Save settings',
                                      zhTW: '儲存設定',
                                      zhCN: '保存设置',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
