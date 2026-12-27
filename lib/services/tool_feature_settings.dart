import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/context_mode.dart';
import 'body_sense_service.dart';
import 'ios_eventkit_service.dart';
import 'settings/memory_settings.dart';
import 'settings/web_search_settings.dart';
import 'weather_sense_service.dart';

/// 「預設開關」清單的一份勾選。每一欄就是該功能自己的開關，沒有第二份。
@immutable
class ToolFeatureState {
  const ToolFeatureState({
    this.memoryEnabled = true,
    this.emotionEnabled = true,
    this.bioclockEnabled = true,
    this.webSearchEnabled = true,
    this.stickersEnabled = true,
    this.voiceStripEnabled = true,
    this.voiceCallEnabled = true,
    this.characterToolsEnabled = true,
    this.imageGenerationEnabled = true,
    this.shellEconomyEnabled = true,
    this.diaryEnabled = true,
    this.modelGreetingEnabled = true,
    this.emailDraftEnabled = true,
    this.bodySenseEnabled = false,
    this.weatherEnabled = false,
    this.remindersEnabled = false,
    this.unhurriedEnabled = true,
    this.rpDailyLifeToolsEnabled = false,
  });

  /// 只管 TA 能不能記新的事；已有的記憶照常召回。
  final bool memoryEnabled;
  final bool emotionEnabled;
  final bool bioclockEnabled;
  final bool webSearchEnabled;
  final bool stickersEnabled;
  final bool voiceStripEnabled;
  final bool voiceCallEnabled;

  /// 悄悄話、改自己的角色卡、發 X、遞結婚證：各角色另有設定，這裡是全域閘門。
  final bool characterToolsEnabled;
  final bool imageGenerationEnabled;
  final bool shellEconomyEnabled;
  final bool diaryEnabled;
  final bool modelGreetingEnabled;
  final bool emailDraftEnabled;

  /// 下面三項要手機權限，所以預設關，「全部打開」也不碰。
  final bool bodySenseEnabled;
  final bool weatherEnabled;
  final bool remindersEnabled;

  /// 「不催你」：這是約束不是能力，關掉只會變囉嗦，所以「全部關掉」和
  /// 「只留記憶」都不動它。
  final bool unhurriedEnabled;

  /// RP 是平行時空：貝殼經濟、首頁便箋、郵件草稿、X 發文、婚姻等
  /// 日常生活類工具預設不注入 RP。開啟後 RP 與日常相同。
  final bool rpDailyLifeToolsEnabled;

  ToolFeatureState withAll(bool value) => copyWith(
    memoryEnabled: value,
    emotionEnabled: value,
    bioclockEnabled: value,
    webSearchEnabled: value,
    stickersEnabled: value,
    voiceStripEnabled: value,
    voiceCallEnabled: value,
    characterToolsEnabled: value,
    imageGenerationEnabled: value,
    shellEconomyEnabled: value,
    diaryEnabled: value,
    modelGreetingEnabled: value,
    emailDraftEnabled: value,
    bodySenseEnabled: value && bodySenseEnabled,
    weatherEnabled: value && weatherEnabled,
    remindersEnabled: value && remindersEnabled,
    unhurriedEnabled: value || unhurriedEnabled,
  );

  /// 本輪實際可用的工具狀態（只用於 prompt 組裝，不寫回全域 state）。
  ToolFeatureState forContext(ContextMode mode) {
    if (mode != ContextMode.rp) return this;
    final daily = rpDailyLifeToolsEnabled;
    return copyWith(
      bioclockEnabled: false,
      shellEconomyEnabled: shellEconomyEnabled && daily,
      modelGreetingEnabled: modelGreetingEnabled && daily,
      emailDraftEnabled: emailDraftEnabled && daily,
    );
  }

  /// X 發文、婚姻提示等不在上述欄位裡的日常工具，用這個判斷。
  bool dailyLifeToolsAllowed(ContextMode mode) =>
      mode != ContextMode.rp || rpDailyLifeToolsEnabled;

  // Keep the old accessors as compatibility aliases while the app migrates
  // from four visible switches to one capability switch.
  bool get shopEnabled => shellEconomyEnabled;
  bool get scratchEnabled => shellEconomyEnabled;
  bool get transferEnabled => shellEconomyEnabled;
  bool get coinSnapshotEnabled => shellEconomyEnabled;

  ToolFeatureState copyWith({
    bool? memoryEnabled,
    bool? emotionEnabled,
    bool? bioclockEnabled,
    bool? webSearchEnabled,
    bool? stickersEnabled,
    bool? voiceStripEnabled,
    bool? voiceCallEnabled,
    bool? characterToolsEnabled,
    bool? imageGenerationEnabled,
    bool? shellEconomyEnabled,
    bool? diaryEnabled,
    bool? modelGreetingEnabled,
    bool? emailDraftEnabled,
    bool? bodySenseEnabled,
    bool? weatherEnabled,
    bool? remindersEnabled,
    bool? unhurriedEnabled,
    bool? rpDailyLifeToolsEnabled,
  }) {
    return ToolFeatureState(
      memoryEnabled: memoryEnabled ?? this.memoryEnabled,
      emotionEnabled: emotionEnabled ?? this.emotionEnabled,
      bioclockEnabled: bioclockEnabled ?? this.bioclockEnabled,
      webSearchEnabled: webSearchEnabled ?? this.webSearchEnabled,
      stickersEnabled: stickersEnabled ?? this.stickersEnabled,
      voiceStripEnabled: voiceStripEnabled ?? this.voiceStripEnabled,
      voiceCallEnabled: voiceCallEnabled ?? this.voiceCallEnabled,
      characterToolsEnabled:
          characterToolsEnabled ?? this.characterToolsEnabled,
      imageGenerationEnabled:
          imageGenerationEnabled ?? this.imageGenerationEnabled,
      shellEconomyEnabled: shellEconomyEnabled ?? this.shellEconomyEnabled,
      diaryEnabled: diaryEnabled ?? this.diaryEnabled,
      modelGreetingEnabled: modelGreetingEnabled ?? this.modelGreetingEnabled,
      emailDraftEnabled: emailDraftEnabled ?? this.emailDraftEnabled,
      bodySenseEnabled: bodySenseEnabled ?? this.bodySenseEnabled,
      weatherEnabled: weatherEnabled ?? this.weatherEnabled,
      remindersEnabled: remindersEnabled ?? this.remindersEnabled,
      unhurriedEnabled: unhurriedEnabled ?? this.unhurriedEnabled,
      rpDailyLifeToolsEnabled:
          rpDailyLifeToolsEnabled ?? this.rpDailyLifeToolsEnabled,
    );
  }

  static const String _unhurriedField = 'unhurried';

  Map<String, Object?> toJson() => <String, Object?>{
    'memory': memoryEnabled,
    'emotion': emotionEnabled,
    'bioclock': bioclockEnabled,
    'web_search': webSearchEnabled,
    'stickers': stickersEnabled,
    'voice_strip': voiceStripEnabled,
    'voice_call': voiceCallEnabled,
    'character_tools': characterToolsEnabled,
    'image_generation': imageGenerationEnabled,
    'shell_economy': shellEconomyEnabled,
    'diary': diaryEnabled,
    'model_greeting': modelGreetingEnabled,
    'email_draft': emailDraftEnabled,
    'body_sense': bodySenseEnabled,
    'weather': weatherEnabled,
    'reminders': remindersEnabled,
    _unhurriedField: unhurriedEnabled,
    'rp_daily_life_tools': rpDailyLifeToolsEnabled,
  };

  /// 缺的欄位沿用 [base]：舊預設只存了六項，沒存到的不去動它。
  factory ToolFeatureState.fromJson(
    Map<String, dynamic> json, {
    ToolFeatureState base = const ToolFeatureState(),
  }) {
    bool? flag(String key) => json[key] is bool ? json[key] as bool : null;
    // 舊預設把總開關存成關：等於清單全部不勾，只有不歸它管的問候語照存的值。
    final legacyOff = json['tool_prompts'] == false;
    final from = legacyOff
        ? base
              .withAll(false)
              .copyWith(
                weatherEnabled: base.weatherEnabled,
                modelGreetingEnabled: base.modelGreetingEnabled,
              )
        : base;
    bool? tool(String key) => legacyOff ? false : flag(key);
    return from.copyWith(
      memoryEnabled: flag('memory'),
      emotionEnabled: flag('emotion'),
      bioclockEnabled: flag('bioclock'),
      webSearchEnabled: flag('web_search'),
      stickersEnabled: flag('stickers'),
      voiceStripEnabled: flag('voice_strip'),
      voiceCallEnabled: flag('voice_call'),
      characterToolsEnabled: flag('character_tools'),
      imageGenerationEnabled: tool('image_generation'),
      shellEconomyEnabled: tool('shell_economy'),
      diaryEnabled: tool('diary'),
      modelGreetingEnabled: flag('model_greeting'),
      emailDraftEnabled: tool('email_draft'),
      bodySenseEnabled: flag('body_sense'),
      weatherEnabled: flag('weather'),
      remindersEnabled: flag('reminders'),
      unhurriedEnabled: flag(_unhurriedField),
      rpDailyLifeToolsEnabled: flag('rp_daily_life_tools'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ToolFeatureState && mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}

@immutable
class FeatureModulePreset {
  FeatureModulePreset({
    required this.id,
    required this.name,
    required ToolFeatureState state,
    this.applyToRp = false,
  }) : _saved = state.toJson();

  const FeatureModulePreset._(this.id, this.name, this._saved, this.applyToRp);

  /// 內建，不存檔、不能刪；名字跟著語言走，由畫面給。
  static final FeatureModulePreset memoryOnly = FeatureModulePreset._(
    'builtin-memory-only',
    '',
    const ToolFeatureState()
        .withAll(false)
        .copyWith(memoryEnabled: true, emotionEnabled: true)
        .toJson()
      // 沒存到的欄位套用時不動。
      ..remove(ToolFeatureState._unhurriedField),
    false,
  );

  final String id;
  final String name;
  final Map<String, dynamic> _saved;
  final bool applyToRp;

  ToolFeatureState stateOver(ToolFeatureState base) =>
      ToolFeatureState.fromJson(_saved, base: base);

  Map<String, Object?> toJson() => <String, Object?>{
    ..._saved,
    'id': id,
    'name': name,
    'apply_to_rp': applyToRp,
  };

  factory FeatureModulePreset.fromJson(Map<String, dynamic> json) =>
      FeatureModulePreset._(
        json['id']?.toString() ?? '',
        json['name']?.toString() ?? '',
        json,
        json['apply_to_rp'] == true,
      );
}

/// Global feature switches shared by settings, prompt assembly and local UI.
/// Existing preference keys are retained so upgrades do not reset user choices.
abstract final class ToolFeatureSettings {
  static const String _presetsKey = 'feature_module_presets_v1';
  static const String _activePresetKey = 'active_feature_module_preset_v1';

  /// 套用預設前後各一份勾選：關掉預設時回到套用前；之後手動改過就不算還在套用。
  static const String _presetSnapshotKey = 'feature_module_preset_snapshot_v1';
  static const String _memoryKey = 'ability_memory_tools_enabled';
  static const String _stickersKey = 'ability_sticker_use_enabled';
  static const String _voiceStripKey = 'ability_voice_strip_enabled';
  static const String _voiceCallKey = 'ability_voice_call_tool_enabled';
  static const String _characterToolsKey = 'ability_character_tools_enabled';
  static const String _imageGenerationKey = 'ability_imagegen_enabled';
  static const String _shellEconomyKey = 'ability_shell_economy_enabled';
  // Legacy keys are read once for migration and mirrored on writes so an
  // older build cannot silently restore a different capability state.
  static const String _shopKey = 'shop_enabled';
  static const String _scratchKey = 'ability_scratch_card_enabled';
  static const String _transferKey = 'ability_transfer_enabled';
  static const String _coinSnapshotKey = 'ability_coin_snapshot_enabled';
  static const String _diaryKey = 'ability_daily_diary_enabled';
  // 已退役的總開關：只在 load() 換算一次。
  static const String _toolPromptsKey = 'ability_tool_prompts_enabled';
  static const String _modelGreetingKey = 'ability_model_greeting_enabled';
  static const String _emailDraftKey = 'ability_email_draft_enabled';
  static const String _unhurriedKey = 'ability_unhurried_enabled';
  static const String _unhurriedCharacterPrefix = 'unhurried_enabled_';
  static const String _rpDailyLifeToolsKey =
      'ability_rp_daily_life_tools_enabled';

  static final ValueNotifier<ToolFeatureState> state =
      ValueNotifier<ToolFeatureState>(const ToolFeatureState());

  static Future<ToolFeatureState> load() async {
    final preferences = await SharedPreferences.getInstance();
    final economy = preferences.containsKey(_shellEconomyKey)
        ? (preferences.getBool(_shellEconomyKey) ?? true)
        : _legacyEconomyValue(preferences);
    final loaded = ToolFeatureState(
      memoryEnabled: preferences.getBool(_memoryKey) ?? true,
      emotionEnabled: await MemorySettings.isAbilityEnabled('emotion'),
      bioclockEnabled: await MemorySettings.isAbilityEnabled('bioclock'),
      webSearchEnabled: await WebSearchSettings.getEnabled(),
      stickersEnabled: preferences.getBool(_stickersKey) ?? true,
      voiceStripEnabled: preferences.getBool(_voiceStripKey) ?? true,
      voiceCallEnabled: preferences.getBool(_voiceCallKey) ?? true,
      characterToolsEnabled: preferences.getBool(_characterToolsKey) ?? true,
      bodySenseEnabled: await BodySenseService.isEnabled(),
      weatherEnabled: await WeatherSenseService.isGlobalEnabled(),
      remindersEnabled: await IosEventKitService.isEnabled(),
      imageGenerationEnabled: preferences.getBool(_imageGenerationKey) ?? true,
      shellEconomyEnabled: economy,
      diaryEnabled: preferences.getBool(_diaryKey) ?? true,
      modelGreetingEnabled: preferences.getBool(_modelGreetingKey) ?? true,
      emailDraftEnabled: preferences.getBool(_emailDraftKey) ?? true,
      unhurriedEnabled: preferences.getBool(_unhurriedKey) ?? true,
      rpDailyLifeToolsEnabled:
          preferences.getBool(_rpDailyLifeToolsKey) ?? false,
    );
    if (!preferences.containsKey(_shellEconomyKey)) {
      await preferences.setBool(_shellEconomyKey, economy);
    }
    // 以前關著總開關的人：底下各項本來就沒在跑，換算成各自沒勾，問候語與天氣
    // 當時不歸它管，照舊。先清掉舊 key，saveState 裡的 load 才不會繞回來。
    if (preferences.getBool(_toolPromptsKey) == false) {
      await preferences.remove(_toolPromptsKey);
      return saveState(
        loaded
            .withAll(false)
            .copyWith(
              modelGreetingEnabled: loaded.modelGreetingEnabled,
              weatherEnabled: loaded.weatherEnabled,
            ),
      );
    }
    if (state.value != loaded) state.value = loaded;
    return loaded;
  }

  /// 角色在窗口面板單獨設過就照自己的，沒有就跟全域。
  static Future<bool> isUnhurriedFor(String characterId) async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool('$_unhurriedCharacterPrefix$characterId') ??
        preferences.getBool(_unhurriedKey) ??
        true;
  }

  static Future<void> setUnhurriedFor(String characterId, bool value) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('$_unhurriedCharacterPrefix$characterId', value);
  }

  static Future<ToolFeatureState> loadForContext(ContextMode mode) async {
    final base = await load();
    if (mode != ContextMode.rp) return base;
    final presets = await loadPresets();
    for (final preset in presets.reversed) {
      if (preset.applyToRp) return preset.stateOver(base).forContext(mode);
    }
    return base.forContext(mode);
  }

  static Future<List<FeatureModulePreset>> loadPresets() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_presetsKey);
    if (raw == null || raw.trim().isEmpty) return const <FeatureModulePreset>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <FeatureModulePreset>[];
      return decoded
          .whereType<Map>()
          .map(
            (row) =>
                FeatureModulePreset.fromJson(Map<String, dynamic>.from(row)),
          )
          .where((preset) => preset.id.isNotEmpty && preset.name.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const <FeatureModulePreset>[];
    }
  }

  static Future<void> savePreset(FeatureModulePreset preset) async {
    final preferences = await SharedPreferences.getInstance();
    final presets = (await loadPresets()).toList(growable: true);
    final index = presets.indexWhere((item) => item.id == preset.id);
    if (index < 0) {
      presets.add(preset);
    } else {
      presets[index] = preset;
    }
    if (preset.applyToRp) {
      for (var i = 0; i < presets.length; i++) {
        final item = presets[i];
        if (item.id != preset.id && item.applyToRp) {
          presets[i] = FeatureModulePreset.fromJson(<String, dynamic>{
            ...item.toJson(),
            'apply_to_rp': false,
          });
        }
      }
    }
    await preferences.setString(
      _presetsKey,
      jsonEncode(presets.map((item) => item.toJson()).toList()),
    );
  }

  static Future<void> deletePreset(String id) async {
    final preferences = await SharedPreferences.getInstance();
    final presets = (await loadPresets())
        .where((item) => item.id != id)
        .toList(growable: false);
    await preferences.setString(
      _presetsKey,
      jsonEncode(presets.map((item) => item.toJson()).toList()),
    );
    if (preferences.getString(_activePresetKey) == id) {
      await preferences.remove(_activePresetKey);
    }
  }

  static Future<String> getActivePresetId() async {
    final preferences = await SharedPreferences.getInstance();
    final id = preferences.getString(_activePresetKey) ?? '';
    final applied = _snapshot(preferences, 'applied');
    return applied == null || applied == await load() ? id : '';
  }

  static ToolFeatureState? _snapshot(
    SharedPreferences preferences,
    String side,
  ) {
    final raw = preferences.getString(_presetSnapshotKey);
    if (raw == null) return null;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return ToolFeatureState.fromJson(decoded[side] as Map<String, dynamic>);
  }

  /// 傳 null＝關掉目前的預設，回到套用前的勾選。
  static Future<ToolFeatureState> activatePreset(
    FeatureModulePreset? preset,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final current = await load();
    // 預設之間直接切換時，「套用前」仍是第一次套用前的那份。
    final stillApplied = (await getActivePresetId()).isNotEmpty;
    final before =
        (stillApplied ? _snapshot(preferences, 'before') : null) ?? current;
    if (preset == null) {
      await preferences.remove(_activePresetKey);
      await preferences.remove(_presetSnapshotKey);
      return saveState(before);
    }
    final applied = await saveState(preset.stateOver(current));
    await preferences.setString(
      _presetSnapshotKey,
      jsonEncode(<String, Object?>{'before': before, 'applied': applied}),
    );
    await preferences.setString(_activePresetKey, preset.id);
    return applied;
  }

  /// 只寫有變的項目，回傳實際結果。要手機權限的三項，從沒開過的不會因為套用
  /// 預設而跳出授權視窗；使用者自己點時才傳 [askPermission]。
  static Future<ToolFeatureState> saveState(
    ToolFeatureState next, {
    bool askPermission = false,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final now = await load();
    bool mayTurnOn(String key) => askPermission || preferences.containsKey(key);
    Future<void> gate(String key, bool before, bool after) async {
      if (before != after) await preferences.setBool(key, after);
    }

    await gate(_memoryKey, now.memoryEnabled, next.memoryEnabled);
    await gate(_stickersKey, now.stickersEnabled, next.stickersEnabled);
    await gate(_voiceStripKey, now.voiceStripEnabled, next.voiceStripEnabled);
    await gate(_voiceCallKey, now.voiceCallEnabled, next.voiceCallEnabled);
    await gate(
      _characterToolsKey,
      now.characterToolsEnabled,
      next.characterToolsEnabled,
    );
    await gate(_unhurriedKey, now.unhurriedEnabled, next.unhurriedEnabled);
    if (now.emotionEnabled != next.emotionEnabled) {
      await MemorySettings.setAbilityEnabled('emotion', next.emotionEnabled);
    }
    if (now.bioclockEnabled != next.bioclockEnabled) {
      await MemorySettings.setAbilityEnabled('bioclock', next.bioclockEnabled);
    }
    if (now.webSearchEnabled != next.webSearchEnabled) {
      await WebSearchSettings.saveEnabled(next.webSearchEnabled);
    }
    if (now.imageGenerationEnabled != next.imageGenerationEnabled) {
      await setImageGenerationEnabled(next.imageGenerationEnabled);
    }
    if (now.shellEconomyEnabled != next.shellEconomyEnabled) {
      await setShellEconomyEnabled(next.shellEconomyEnabled);
    }
    if (now.diaryEnabled != next.diaryEnabled) {
      await setDiaryEnabled(next.diaryEnabled);
    }
    if (now.modelGreetingEnabled != next.modelGreetingEnabled) {
      await setModelGreetingEnabled(next.modelGreetingEnabled);
    }
    if (now.emailDraftEnabled != next.emailDraftEnabled) {
      await setEmailDraftEnabled(next.emailDraftEnabled);
    }
    if (now.rpDailyLifeToolsEnabled != next.rpDailyLifeToolsEnabled) {
      await setRpDailyLifeToolsEnabled(next.rpDailyLifeToolsEnabled);
    }
    if (now.bodySenseEnabled != next.bodySenseEnabled &&
        (!next.bodySenseEnabled || mayTurnOn(BodySenseService.enabledKey))) {
      await BodySenseService.setEnabled(next.bodySenseEnabled);
    }
    if (now.weatherEnabled != next.weatherEnabled &&
        (!next.weatherEnabled || mayTurnOn(WeatherSenseService.enabledKey))) {
      await WeatherSenseService.setGlobalEnabled(next.weatherEnabled);
    }
    if (now.remindersEnabled != next.remindersEnabled &&
        (!next.remindersEnabled || mayTurnOn(IosEventKitService.enabledKey))) {
      await IosEventKitService.setEnabled(next.remindersEnabled);
    }
    return load();
  }

  static Future<void> setImageGenerationEnabled(bool value) =>
      _set(_imageGenerationKey, value, (current) {
        return current.copyWith(imageGenerationEnabled: value);
      });

  static Future<void> setShellEconomyEnabled(bool value) => _setEconomy(value);

  static Future<void> setShopEnabled(bool value) => _setEconomy(value);

  static Future<void> setScratchEnabled(bool value) => _setEconomy(value);

  static Future<void> setTransferEnabled(bool value) => _setEconomy(value);

  static Future<void> setCoinSnapshotEnabled(bool value) => _setEconomy(value);

  static Future<void> setDiaryEnabled(bool value) =>
      _set(_diaryKey, value, (current) {
        return current.copyWith(diaryEnabled: value);
      });

  static Future<void> setModelGreetingEnabled(bool value) =>
      _set(_modelGreetingKey, value, (current) {
        return current.copyWith(modelGreetingEnabled: value);
      });

  static Future<void> setEmailDraftEnabled(bool value) =>
      _set(_emailDraftKey, value, (current) {
        return current.copyWith(emailDraftEnabled: value);
      });

  static Future<void> setRpDailyLifeToolsEnabled(bool value) =>
      _set(_rpDailyLifeToolsKey, value, (current) {
        return current.copyWith(rpDailyLifeToolsEnabled: value);
      });

  static Future<void> _set(
    String key,
    bool value,
    ToolFeatureState Function(ToolFeatureState current) update,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(key, value);
    state.value = update(state.value);
  }

  static bool _legacyEconomyValue(SharedPreferences preferences) {
    final legacyKeys = <String>[
      _shopKey,
      _scratchKey,
      _transferKey,
      _coinSnapshotKey,
    ];
    if (!legacyKeys.any(preferences.containsKey)) return true;
    return legacyKeys.any((key) => preferences.getBool(key) ?? true);
  }

  static Future<void> _setEconomy(bool value) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_shellEconomyKey, value);
    // Keep downgrade behavior deterministic without exposing these as UI
    // controls anymore.
    await Future.wait([
      preferences.setBool(_shopKey, value),
      preferences.setBool(_scratchKey, value),
      preferences.setBool(_transferKey, value),
      preferences.setBool(_coinSnapshotKey, value),
    ]);
    state.value = state.value.copyWith(shellEconomyEnabled: value);
  }
}
