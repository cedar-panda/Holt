import 'dart:async';

import 'package:flutter/material.dart';

import '../memory/database.dart';
import '../services/locale_strings.dart';
import '../services/settings_manager.dart';
import '../services/tts_service.dart';
import '../services/tts_synthesizer.dart';
import '../theme/app_theme.dart';
import '../theme/holt_page_transitions.dart';

/// 聲音庫上半部：這個角色用哪個聲音，以及全部角色共用的 Voice ID 清單。
///
/// 2026-12 起這裡是聲音的唯一入口：人設卡不再有 TTS 欄位，
/// 其他功能模型只留「聲音模型」（來源、模型、Key）。
/// 綁定直接寫回角色表，不經過人設卡的儲存流程，所以兩邊不會互相覆蓋。
class VoiceBindingSection extends StatefulWidget {
  const VoiceBindingSection({
    super.key,
    required this.characterId,
    this.sharedExpanded = false,
  });

  final String characterId;

  /// 「通用聲音」那一組一開始要不要攤開。
  final bool sharedExpanded;

  @override
  State<VoiceBindingSection> createState() => _VoiceBindingSectionState();
}

class _VoiceBindingSectionState extends State<VoiceBindingSection> {
  final TextEditingController _newIdController = TextEditingController();
  bool _loading = true;
  String _provider = TtsProviders.elevenlabs;
  String _characterName = '';
  Map<String, String> _bindings = const <String, String>{};
  List<String> _voiceIds = const <String>[];
  Map<String, String> _labels = const <String, String>{};
  String _defaultVoice = '';
  late bool _sharedOpen = widget.sharedExpanded;
  bool _savedOpen = false;

  bool get _isOpenai => _provider == TtsProviders.openai;
  bool get _isFish => _provider == TtsProviders.fishAudio;
  String get _boundVoice => _bindings[_provider] ?? '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant VoiceBindingSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) {
      setState(() => _loading = true);
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _newIdController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final provider = TtsProviders.normalize(await TtsSettings.getTtsProvider());
    final char = await DatabaseHelper.getCharacter(widget.characterId);
    final bindings = CharacterVoiceBindings.bindingsOf(char);
    final ids = _isOpenaiProvider(provider)
        ? TtsService.openaiVoices
        : await TtsSettings.getVoiceIdList(provider: provider);
    final labels = await TtsSettings.getVoiceIdLabels();
    final defaultVoice = switch (provider) {
      TtsProviders.openai => await TtsSettings.getTtsVoice(),
      TtsProviders.fishAudio => await TtsSettings.getTtsFishAudioVoiceId(),
      _ => await TtsSettings.getTtsElevenlabsVoiceId(),
    };
    if (!mounted) return;
    setState(() {
      _provider = provider;
      _characterName = char?['name']?.toString() ?? '';
      _bindings = bindings;
      _voiceIds = TtsSettings.normalizeVoiceIdOptions(
        ids,
        boundVoiceId: bindings[provider] ?? '',
      );
      _labels = labels;
      _defaultVoice = defaultVoice;
      _loading = false;
    });
  }

  static bool _isOpenaiProvider(String p) => p == TtsProviders.openai;

  Future<void> _bind(String voice) async {
    final next = CharacterVoiceBindings.withVoice(_bindings, _provider, voice);
    await DatabaseHelper.updateCharacter(widget.characterId, {
      CharacterVoiceBindings.column: CharacterVoiceBindings.encode(next),
      // 舊欄位鏡像目前這一家的值，給舊備份／舊版讀（同人設卡原本的寫法）。
      CharacterVoiceBindings.legacyColumn: voice,
    });
    if (mounted) setState(() => _bindings = next);
  }

  Future<void> _setDefault(String voice) async {
    await (_isFish
        ? TtsSettings.saveTtsFishAudioVoiceId(voice)
        : TtsSettings.saveTtsElevenlabsVoiceId(voice));
    if (mounted) setState(() => _defaultVoice = voice);
  }

  Future<void> _addVoiceId() async {
    final value = _newIdController.text.trim();
    if (value.isEmpty) return;
    await TtsSettings.addVoiceId(value, provider: _provider);
    _newIdController.clear();
    await _load();
  }

  Future<void> _removeVoiceId(String voiceId) async {
    await TtsSettings.removeVoiceId(voiceId, provider: _provider);
    // 正綁著這個聲音的話一起解除，免得留下一個清單裡已經沒有的 ID。
    if (_boundVoice == voiceId) await _bind('');
    await _load();
  }

  Future<void> _renameVoiceId(String voiceId) async {
    final controller = TextEditingController(text: _labels[voiceId] ?? '');
    final value = await showHoltDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: YanciTheme.surfacePanel,
        title: Text(L.pick(en: 'Voice name', zhTW: '聲音名稱', zhCN: '声音名称')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: YanciTheme.themedInputDecoration(
            hintText: L.pick(
              en: 'For example: soft Cantonese',
              zhTW: '例如：溫柔粵語',
              zhCN: '例如：温柔粤语',
            ),
          ),
          onSubmitted: (text) => Navigator.of(dialogContext).pop(text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(L.pick(en: 'Cancel', zhTW: '取消', zhCN: '取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: Text(L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存')),
          ),
        ],
      ),
    );
    // 延後釋放，避免彈窗退場動畫期間觸發已釋放物件的監聽警告。
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 250),
        controller.dispose,
      ),
    );
    if (value == null) return;
    await TtsSettings.saveVoiceIdLabel(voiceId, value);
    await _load();
  }

  String _name(String id) => TtsSettings.voiceIdDisplayName(id, _labels);

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox(height: 120);
    final providerName = switch (_provider) {
      TtsProviders.openai => 'OpenAI',
      TtsProviders.fishAudio => 'Fish Audio',
      _ => 'ElevenLabs',
    };
    final who = _characterName.isEmpty
        ? L.pick(en: 'This character', zhTW: '這個角色', zhCN: '这个角色')
        : _characterName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(
          L.pick(
            en: '$who\'s voice · $providerName',
            zhTW: '$who的聲音 · $providerName',
            zhCN: '$who的声音 · $providerName',
          ),
        ),
        _dropdown(
          value: _boundVoice,
          emptyLabel: L.pick(
            en: 'Use the shared default',
            zhTW: '使用通用預設',
            zhCN: '使用通用默认',
          ),
          onChanged: _bind,
        ),
        if (!_isOpenai) ...[
          const SizedBox(height: 22),
          _collapsible(
            key: const ValueKey('voice-library-shared'),
            title: L.pick(en: 'Shared voices', zhTW: '通用聲音', zhCN: '通用声音'),
            open: _sharedOpen,
            onToggle: () => setState(() => _sharedOpen = !_sharedOpen),
            children: [
              _dropdown(
                value: _defaultVoice,
                emptyLabel: L.pick(
                  en: 'Choose the shared default',
                  zhTW: '選擇通用預設',
                  zhCN: '选择通用默认',
                ),
                onChanged: _setDefault,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('voice_library_voice_id_input'),
                      controller: _newIdController,
                      style: YanciTheme.bodyText.copyWith(fontSize: 13),
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => unawaited(_addVoiceId()),
                      decoration: YanciTheme.themedInputDecoration(
                        hintText: L.pick(
                          en: 'Paste a new Voice ID',
                          zhTW: '貼上新的 Voice ID',
                          zhCN: '粘贴新的 Voice ID',
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: L.pick(
                      en: 'Add Voice ID',
                      zhTW: '新增 Voice ID',
                      zhCN: '新增 Voice ID',
                    ),
                    onPressed: () => unawaited(_addVoiceId()),
                    icon: Icon(
                      Icons.add_circle_outline_rounded,
                      color: YanciTheme.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_voiceIds.isNotEmpty) ...[
                _collapsible(
                  key: const ValueKey('voice-library-saved-ids'),
                  title: L.pick(
                    en: 'Saved Voice IDs · ${_voiceIds.length}',
                    zhTW: '已保存的 Voice ID · ${_voiceIds.length}',
                    zhCN: '已保存的 Voice ID · ${_voiceIds.length}',
                  ),
                  open: _savedOpen,
                  onToggle: () => setState(() => _savedOpen = !_savedOpen),
                  children: [
                    for (final id in _voiceIds)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  YanciTheme.radiusSm,
                                ),
                                onTap: () => unawaited(_renameVoiceId(id)),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.edit_rounded,
                                        size: 14,
                                        color: YanciTheme.textSecondary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _name(id),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: YanciTheme.bodyText.copyWith(
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: L.pick(
                                en: 'Remove',
                                zhTW: '移除',
                                zhCN: '移除',
                              ),
                              onPressed: () => unawaited(_removeVoiceId(id)),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: YanciTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(
          L.pick(
            en: 'Each voice source keeps its own binding. Unbound characters use the shared default.',
            zhTW: '每個聲音來源各自綁定；沒綁定的角色用通用預設。',
            zhCN: '每个声音来源各自绑定；没绑定的角色用通用默认。',
          ),
          style: YanciTheme.bodySmall.copyWith(
            fontSize: 11,
            color: YanciTheme.textSecondary,
          ),
        ),
      ],
    );
  }

  /// 重點色標題，點一下展開或收起底下那幾項。
  Widget _collapsible({
    required Key key,
    required String title,
    required bool open,
    required VoidCallback onToggle,
    required List<Widget> children,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: YanciTheme.bodySmall.copyWith(
                    color: YanciTheme.accent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: YanciTheme.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: open
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              )
            : const SizedBox(width: double.infinity),
      ),
    ],
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: YanciTheme.bodySmall.copyWith(color: YanciTheme.textSecondary),
    ),
  );

  Widget _dropdown({
    required String value,
    required String emptyLabel,
    required Future<void> Function(String) onChanged,
  }) {
    final selected = value.isNotEmpty && _voiceIds.contains(value) ? value : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: YanciTheme.glassInputBg,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
      ),
      child: DropdownButton<String>(
        value: selected,
        isExpanded: true,
        underline: const SizedBox(),
        borderRadius: BorderRadius.circular(18),
        dropdownColor: YanciTheme.surfacePanel,
        style: YanciTheme.bodyText.copyWith(fontSize: 13),
        items: [
          DropdownMenuItem(
            value: '',
            child: Text(
              emptyLabel,
              style: TextStyle(fontSize: 13, color: YanciTheme.textSecondary),
            ),
          ),
          for (final id in _voiceIds)
            DropdownMenuItem(value: id, child: Text(_name(id))),
        ],
        onChanged: (v) {
          if (v != null) unawaited(onChanged(v));
        },
      ),
    );
  }
}
