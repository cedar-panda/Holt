import 'dart:async';

import 'package:flutter/material.dart';

import '../services/image_gen_service.dart';
import '../services/app_error_log_service.dart';
import '../services/image_generation/image_generation_client.dart';
import '../services/image_generation/image_generation_provider.dart';
import '../services/locale_strings.dart';
import '../services/model_info.dart';
import '../services/settings/api_settings.dart';
import '../theme/app_theme.dart';
import 'option_picker.dart';

class ImageGenerationSettingsCard extends StatefulWidget {
  const ImageGenerationSettingsCard({
    super.key,
    this.compact = false,
    this.onSelectionChanged,
  });

  final bool compact;
  final void Function(String provider, String model)? onSelectionChanged;

  @override
  State<ImageGenerationSettingsCard> createState() =>
      _ImageGenerationSettingsCardState();
}

class _ImageGenerationSettingsCardState
    extends State<ImageGenerationSettingsCard> {
  final _modelController = TextEditingController();
  ImageGenerationProvider _provider = ImageGenerationProvider.openRouter;
  List<ModelInfo> _sourceModels = const <ModelInfo>[];
  List<StarredModelEntry> _favorites = const <StarredModelEntry>[];
  bool _loading = true;
  String? _notice;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final provider = ImageGenerationProvider.fromId(
      await ApiSettings.getImageGenProvider(),
    );
    final results = await Future.wait<Object>(<Future<Object>>[
      ApiSettings.getImageGenModel(provider: provider.id),
      ApiSettings.getStarredModelEntries(),
    ]);
    final favorites = results[1] as List<StarredModelEntry>;
    if (!mounted) return;
    _provider = provider;
    _modelController.text = results[0] as String;
    _favorites = favorites;
    await _loadModels();
    _notifySelection();
  }

  Future<void> _loadModels() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _notice = null;
        _sourceModels = const <ModelInfo>[];
      });
    }
    try {
      final config = await ImageGenService.loadConfig(provider: _provider.id);
      if (!config.isConfigured && _provider != ImageGenerationProvider.qwen) {
        throw Exception(
          L.pick(
            en: 'Complete this source in API Settings first.',
            zhTW: '請先在 API 設定完成此來源的憑證或 Base URL。',
          ),
        );
      }
      final needsConfiguration = !config.isConfigured;
      final models = await ImageGenService.fetchModels(_provider.id);
      if (!mounted) return;
      setState(() {
        _sourceModels = models;
        _loading = false;
        if (needsConfiguration) {
          _notice = L.pick(
            en: 'Model choices are shown, but this source still needs an API key in API Settings.',
            zhTW: '已顯示模型選項，但仍需先在「API 設定」填入此來源的 API Key。',
          );
        } else if (models.isEmpty) {
          _notice = L.pick(
            en: 'The source did not mark image models. You can still paste an exact model ID.',
            zhTW: '來源清單未標記生圖模型，仍可手動貼上精確模型 ID。',
          );
        }
      });
    } catch (error) {
      await AppErrorLogService.record(
        error: error,
        trigger: 'functional_image_model_list',
        source: 'functional_model_settings',
        provider: _provider.id,
        model: _modelController.text.trim(),
      );
      if (!mounted) return;
      final text = error.toString().replaceFirst('Exception: ', '');
      setState(() {
        _loading = false;
        _notice = text.length > 180 ? '${text.substring(0, 180)}…' : text;
      });
    }
  }

  Future<void> _selectProvider(ImageGenerationProvider provider) async {
    if (_provider == provider) return;
    await _saveCurrentModel();
    await ApiSettings.saveImageGenProvider(provider.id);
    final model = await ApiSettings.getImageGenModel(provider: provider.id);
    if (!mounted) return;
    setState(() {
      _provider = provider;
      _modelController.text = model;
    });
    await _loadModels();
    _notifySelection();
  }

  Future<void> _saveCurrentModel() async {
    final model = _modelController.text.trim();
    if (model.isEmpty) return;
    await ApiSettings.saveImageGenModel(model, provider: _provider.id);
    if (mounted) _notifySelection();
  }

  void _notifySelection() => widget.onSelectionChanged?.call(
    _provider.id,
    _modelController.text.trim(),
  );

  List<ModelInfo> get _options {
    final unique = <String, ModelInfo>{};
    void add(String id, [String? name]) {
      var normalized = id.trim();
      if (_provider == ImageGenerationProvider.localApi &&
          ApiSettings.isLocalApiModelId(normalized)) {
        normalized = ApiSettings.extractLocalApiModel(normalized);
      }
      if (normalized.isEmpty) return;
      if (_provider == ImageGenerationProvider.aihubMix &&
          !ImageGenerationClient.looksLikeImageModel(
            '$normalized ${name ?? ''}',
          )) {
        // AIHubMix exposes chat, vision, and image models from one /models
        // endpoint. Keep non-image entries out of this picker, including old
        // starred Claude/chat selections that would otherwise reappear.
        return;
      }
      unique[normalized] = ModelInfo(
        id: normalized,
        name: name?.trim().isNotEmpty == true ? name!.trim() : normalized,
      );
    }

    add(_modelController.text);
    add(_provider.defaultModel);
    for (final entry in _favorites) {
      if (entry.provider == _provider.id) add(entry.modelId);
    }
    for (final model in _sourceModels) {
      add(model.id, model.name);
    }
    return unique.values.toList(growable: false);
  }

  @override
  void dispose() {
    unawaited(_saveCurrentModel());
    _modelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    final current = _modelController.text.trim();
    final labelStyle = YanciTheme.bodySmall.copyWith(
      fontSize: widget.compact ? 12 : null,
      fontWeight: FontWeight.w500,
    );
    final controlStyle = YanciTheme.bodyText.copyWith(
      fontSize: widget.compact ? 13 : null,
      color: widget.compact ? YanciTheme.textSecondary : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          L.pick(en: 'Image source', zhTW: '生圖來源'),
          style: labelStyle,
        ),
        const SizedBox(height: 6),
        OptionPickerField<ImageGenerationProvider>(
          title: L.pick(en: 'Image source', zhTW: '生圖來源'),
          selected: _provider,
          options: [
            for (final provider in ImageGenerationProvider.values)
              PickerOption(provider, provider.displayName),
          ],
          onChanged: (provider) => unawaited(_selectProvider(provider)),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                L.pick(en: 'Image model', zhTW: '生圖模型'),
                style: labelStyle,
              ),
            ),
            if (_loading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Semantics(
                button: true,
                label: L.pick(en: 'Reload image models', zhTW: '重新獲取生圖模型'),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: L.pick(en: 'Reload models', zhTW: '重新獲取模型'),
                  onPressed: () => unawaited(_loadModels()),
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                ),
              ),
          ],
        ),
        if (options.isNotEmpty) ...<Widget>[
          OptionPickerField<String>(
            title: L.pick(en: 'Image model', zhTW: '生圖模型'),
            searchable: true,
            selected: current,
            options: [
              for (final model in options)
                PickerOption(
                  model.id,
                  model.name,
                  caption: model.name == model.id ? null : model.id,
                ),
            ],
            onChanged: (model) {
              setState(() => _modelController.text = model);
              unawaited(_saveCurrentModel());
            },
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _modelController,
          style: controlStyle,
          onChanged: (_) => setState(() {}),
          onEditingComplete: () {
            unawaited(_saveCurrentModel());
            FocusScope.of(context).unfocus();
          },
          decoration: YanciTheme.themedInputDecoration(
            hintText: _provider.defaultModel,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 8,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          L.pick(
            en: 'Uses this source\'s credentials from API Settings. Source and model are independent from the chat model.',
            zhTW: '沿用「API 設定」中此來源的憑證；生圖來源與模型不跟隨聊天模型切換。',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 10,
            height: 1.4,
            color: YanciTheme.textSecondary.withValues(alpha: 0.65),
          ),
        ),
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            _notice!,
            style: YanciTheme.bodySmall.copyWith(
              fontSize: 10,
              height: 1.35,
              color: Colors.orange.withValues(alpha: 0.78),
            ),
          ),
        ],
      ],
    );
  }
}
