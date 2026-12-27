import 'dart:math';

import 'package:flutter/material.dart';
import 'theme_presets.dart';
import 'holt_page_transitions.dart';

/// Project Yanci 設計系統 — 主題預設驅動
class YanciTheme {
  static final ValueNotifier<int> particleRevision = ValueNotifier<int>(0);
  static ThemePreset _preset = presets[0]; // 默認「晨光」
  static String _fontChinese = 'Lora';
  static String _fontEnglish = 'LXGW WenKai TC';
  static double _fontScale = 1.0;

  // 自定義微調（覆蓋 preset）
  static double bubbleOpacity = 1.0;

  /// 氣泡明度微調 -1.0 ~ 1.0，實際偏移限幅 ±6% 明度。
  /// 限幅是有意的：全部主題的文字對比都是按 WCAG AA 校過的，
  /// 給無限滑桿等於發一把能把可讀性調碎的錘子。±6% 內最差對比仍 >4.5。
  static double bubbleBrightness = 0.0;
  static double bubbleRadius = 20.0;

  /// 聊天室只有一個「圓角」控制項，因此 AI / User 必須讀同一個值。
  /// 說話方向與群組內側角的差異由氣泡形狀處理，不再藏一個固定的
  /// User 半徑，避免主題工坊看得到變化、實際 User 氣泡卻不動。
  static double get bubbleRadiusUser => bubbleRadius;
  static bool starEnabled = true;

  /// 「角色」頁直接用目前的首頁背景（只多一層模糊）；關掉就罩回主題底色。
  static bool characterPageBackground = true;
  static int starDensity = 12; // 粒子數
  static String? particleEffectOverride;
  static bool aiBubbleFlat = false; // true = AI 訊息無氣泡（平鋪）
  static String sendButtonStyle = 'leaf';
  static String sendButtonCustomPath = '';
  static String homeBackgroundImagePath = '';
  static double homeBackgroundImageScale = 1.0;
  static double homeBackgroundImageOffsetX = 0.0;
  static double homeBackgroundImageOffsetY = 0.0;
  static double homeBackgroundImageBlur = 0.0;
  static String chatBackgroundImagePath = '';
  static double chatBackgroundImageScale = 1.0;
  static double chatBackgroundImageOffsetX = 0.0;
  static double chatBackgroundImageOffsetY = 0.0;
  static double chatBackgroundImageBlur = 0.0;
  static Color? chatBackgroundAiBubbleOverride;
  static Color? chatBackgroundUserBubbleOverride;
  static Color? chatBackgroundBubbleTextOverride;
  static Color? chatBackgroundThinkingTextOverride;
  static double? chatBackgroundBubbleOpacityOverride;

  // 自動從背景圖推導的配色（手動覆蓋優先）
  static Color? chatBackgroundAutoAiBubble;
  static Color? chatBackgroundAutoUserBubble;
  static Color? chatBackgroundAutoBubbleText;
  static Color? chatBackgroundAutoThinkingText;
  static double? chatBackgroundAutoOpacity;
  static Color? chatBackgroundAutoInputBarBg;
  static Color? chatBackgroundAutoInputBarBorder;
  static Color? chatBackgroundAutoInputBarText;
  static final Map<String, Color> _aiBubbleOverrides = <String, Color>{};
  static final Map<String, Color> _userBubbleOverrides = <String, Color>{};
  static final Map<String, Color> _bubbleTextOverrides = <String, Color>{};

  // ═══ Getters ═══
  static ThemePreset get preset => _preset;
  static String get presetId => _preset.id;
  static bool get isDark => _preset.isDark;
  static String get fontChinese => _fontChinese;
  static String get fontEnglish => _fontEnglish;
  static double get fontScale => _fontScale;

  // ═══ Setters ═══
  static void setPreset(String id) {
    _preset = findPreset(id);
    particleRevision.value++;
  }

  static void setStarEnabled(bool enabled) {
    if (starEnabled == enabled) return;
    starEnabled = enabled;
    particleRevision.value++;
  }

  static void setStarDensity(int value) {
    starDensity = value.clamp(1, 50);
    particleRevision.value++;
  }

  static void setFont(String cn, String en) {
    _fontChinese = cn;
    _fontEnglish = en;
  }

  static void setFontScale(double v) => _fontScale = v;

  /// 每套主題各自保存氣泡配色，切換主題時不會把上一套主題的微調帶過去。
  static void setBubbleColorOverride(
    String presetId,
    ThemeBubbleColorRole role,
    Color? color,
  ) {
    final overrides = switch (role) {
      ThemeBubbleColorRole.aiBubble => _aiBubbleOverrides,
      ThemeBubbleColorRole.userBubble => _userBubbleOverrides,
      ThemeBubbleColorRole.textOnBubble => _bubbleTextOverrides,
    };
    if (color == null) {
      overrides.remove(presetId);
    } else {
      overrides[presetId] = color;
    }
  }

  static Color? bubbleColorOverride(
    String presetId,
    ThemeBubbleColorRole role,
  ) => switch (role) {
    ThemeBubbleColorRole.aiBubble => _aiBubbleOverrides[presetId],
    ThemeBubbleColorRole.userBubble => _userBubbleOverrides[presetId],
    ThemeBubbleColorRole.textOnBubble => _bubbleTextOverrides[presetId],
  };

  // 兼容舊代碼
  static void setDark(bool v) {
    // 如果當前 preset 的明暗不對，切到默認暗/亮
    if (v && !_preset.isDark) setPreset('nightlamp');
    if (!v && _preset.isDark) setPreset('ivory');
  }

  // ═══════════════════════════════════
  // 顏色（全部從 preset 讀）
  // ═══════════════════════════════════

  static Color get bgPink => _preset.bg1;
  static Color get bgLavender => _preset.bg2;
  static Color get bgSkyBlue => _preset.bg3;
  static Color get bgMint => _preset.bg4;
  static List<Color> get backgroundGradient => _preset.gradient;

  /// 氣泡明度偏移（見 bubbleBrightness 註釋）
  static Color applyBubbleBrightness(Color c) {
    if (bubbleBrightness == 0) return c;
    final hsl = HSLColor.fromColor(c);
    final l = (hsl.lightness + bubbleBrightness * 0.06).clamp(0.0, 1.0);
    return hsl.withLightness(l).toColor();
  }

  static Color get aiBubble => applyBubbleBrightness(
    _aiBubbleOverrides[_preset.id] ?? _preset.aiBubble,
  ).withValues(alpha: bubbleOpacity);
  static Color get userBubble => applyBubbleBrightness(
    _userBubbleOverrides[_preset.id] ?? _preset.userBubble,
  ).withValues(alpha: bubbleOpacity);

  /// AI 氣泡漸變（頂粉→底白），null 則純色
  static Gradient? get aiBubbleGradient {
    if (_aiBubbleOverrides.containsKey(_preset.id)) return null;
    if (_preset.aiBubbleTop == null) return null;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        applyBubbleBrightness(
          _preset.aiBubbleTop!,
        ).withValues(alpha: bubbleOpacity),
        applyBubbleBrightness(
          _preset.aiBubble,
        ).withValues(alpha: bubbleOpacity),
      ],
    );
  }

  static Color get aiBubbleBorder => _preset.aiBubbleBorder;
  static String? get bgEffect => _preset.bgEffect;
  static String get particleEffect {
    var candidate = particleEffectOverride ?? bgEffect ?? 'neural';
    // 星光、流螢光斑都已移除；舊設定一律回到預設的神經網路。
    if (candidate == 'stars' || candidate == 'fog') candidate = 'neural';
    // 絲綢聲波上線當天就換成魚缸：選過它的直接接到魚缸。
    if (candidate == 'silk') candidate = 'aquarium';
    return particleEffectIds.contains(candidate) ? candidate : 'neural';
  }

  static const Set<String> particleEffectIds = {
    'neural',
    'stars',
    'rain',
    'ripple',
    'ember',
    'dandelion',
    'gold',
    'spark',
    'sky',
    'firework',
    'emoji',
    'ascii_heart',
    'ascii_ecg',
    'aquarium',
    'thread_chime',
  };

  /// emoji 雨：使用者自選，最多 5 種同時落下。
  static const List<String> defaultParticleEmojis = <String>[
    '🦦',
    '🐾',
    '🍃',
    '🌙',
    '✨',
  ];
  static const int maxParticleEmojis = 5;
  static List<String> particleEmojis = defaultParticleEmojis;

  /// 雲朵日月的雲：soft = 柔邊漸層，hard = 硬邊卡通雲（遠層仍保留柔邊）。
  static const List<String> cloudStyleIds = <String>['soft', 'hard'];
  static String cloudStyle = 'soft';
  static bool skyConstellationsEnabled = false;

  /// 字元魚缸：false = 跟主題色，true = 彩色。
  static bool aquariumColorful = false;

  static void setAquariumColorful(bool colorful) {
    if (aquariumColorful == colorful) return;
    aquariumColorful = colorful;
    particleRevision.value++;
  }

  static void setCloudStyle(String style) {
    if (!cloudStyleIds.contains(style) || style == cloudStyle) return;
    cloudStyle = style;
    particleRevision.value++;
  }

  static void setSkyConstellationsEnabled(bool enabled) {
    if (skyConstellationsEnabled == enabled) return;
    skyConstellationsEnabled = enabled;
    particleRevision.value++;
  }

  /// 依字素（grapheme）切開，去掉空白與重複，最多取 [maxParticleEmojis] 個。
  /// 組合 emoji（膚色、家庭、旗幟）算一個。
  static List<String> normalizeParticleEmojis(String raw) {
    final seen = <String>{};
    for (final glyph in raw.characters) {
      if (glyph.trim().isEmpty) continue;
      seen.add(glyph);
      if (seen.length >= maxParticleEmojis) break;
    }
    return List<String>.unmodifiable(seen);
  }

  static void setParticleEmojis(List<String> emojis) {
    final next = emojis.isEmpty
        ? defaultParticleEmojis
        : List<String>.unmodifiable(emojis.take(maxParticleEmojis));
    if (next.join() == particleEmojis.join()) return;
    particleEmojis = next;
    particleRevision.value++;
  }

  static void setParticleEffect(String effect) {
    if (!particleEffectIds.contains(effect)) return;
    particleEffectOverride = effect;
    particleRevision.value++;
  }

  static Color get userBubbleBorder => _preset.userBubbleBorder;

  static Color get textPrimary => _preset.textPrimary;
  static Color get textSecondary => _preset.textSecondary;
  static Color get textAccent => accent;
  static Color get textOnBubble =>
      _bubbleTextOverrides[_preset.id] ?? _preset.textOnBubble;

  /// 對話圖片背景專用配色。沒有覆蓋時仍跟隨目前主題預設；一般漸層背景
  /// 不讀取這些值，避免自訂圖片的可讀性調整污染全域主題。
  static double get chatBackgroundBubbleOpacity =>
      chatBackgroundBubbleOpacityOverride ??
      chatBackgroundAutoOpacity ??
      bubbleOpacity;
  static Color get chatBackgroundAiBubbleColor {
    final custom = chatBackgroundAiBubbleOverride ?? chatBackgroundAutoAiBubble;
    return (custom == null ? aiBubble : applyBubbleBrightness(custom))
        .withValues(alpha: chatBackgroundBubbleOpacity);
  }

  static Color get chatBackgroundUserBubbleColor {
    final custom =
        chatBackgroundUserBubbleOverride ?? chatBackgroundAutoUserBubble;
    return (custom == null ? userBubble : applyBubbleBrightness(custom))
        .withValues(alpha: chatBackgroundBubbleOpacity);
  }

  static Color get chatBackgroundBubbleTextColor =>
      chatBackgroundBubbleTextOverride ??
      chatBackgroundAutoBubbleText ??
      textOnBubble;
  static Color get chatBackgroundThinkingTextColor =>
      chatBackgroundThinkingTextOverride ??
      chatBackgroundAutoThinkingText ??
      Color.lerp(textSecondary, textPrimary, 0.34)!;

  // ── 對話背景圖 · 輸入框自適應配色 ──
  static Color get chatBackgroundInputBarBg =>
      chatBackgroundAutoInputBarBg ?? glassInputBg;
  static Color get chatBackgroundInputBarBorder =>
      chatBackgroundAutoInputBarBorder ?? glassBorder;
  static Color get chatBackgroundInputBarText =>
      chatBackgroundBubbleTextOverride ??
      bubbleColorOverride(presetId, ThemeBubbleColorRole.textOnBubble) ??
      chatBackgroundAutoInputBarText ??
      textOnBubble;

  /// 角色卡資源提示與自我註記正文使用的次要文字。
  /// 必須留在主題字色階梯內（不再往純白推，否則淺色主題白底上會完全看不見）。
  static Color get characterResourceLabel =>
      Color.lerp(textSecondary, textPrimary, isDark ? 0.22 : 0.12)!;

  /// 婚姻標記的淡金色；亮暗主題都維持足夠辨識度，僅用於文字、icon 和細邊框。
  static Color get characterMarriageGold =>
      isDark ? const Color(0xFFF3D995) : const Color(0xFFE2C978);

  static Color get accent => _preset.accent;
  static Color get accentLight => _preset.accentLight;
  static Color get accentGlow => _preset.accentGlow;

  /// 紅線：兩個頭像之間那條線、切頁時新頁邊緣那一道，同一個顏色。
  static const Color redThread = Color(0xFFE0525F);

  static Color get glassWhite => _preset.glassWhite;
  static Color get glassBorder => _preset.glassBorder;
  static Color get glassInputBg => _preset.glassInputBg;

  static Color get navBarBg => _preset.navBarBg;
  static Color get navActive => accent;
  static Color get navInactive => _preset.navInactive;

  /// 粒子色。任何主題都保證和背景拉得開：淺色主題（尤其長安這類暖灰底）
  /// 的預設粒子色跟底色太近，會融在一起；這裡沿主題色調深或調亮到夠對比。
  static Color get starColor {
    _refreshParticleTones();
    return _starTone!;
  }

  static Color get starGlow {
    _refreshParticleTones();
    return _glowTone!;
  }

  /// 粒子主色對底色的最低對比（不透明比較；粒子本身半透明，所以要高一點）。
  static const double particleMinContrast = 3.0;

  /// 淺色主題粒子的最低不透明度，避免整片太淡。
  static const double _lightParticleMinAlpha = 0.5;

  static ThemePreset? _toneCachePreset;
  static Color? _starTone;
  static Color? _glowTone;
  static Color? _backdropTone;

  static void _refreshParticleBackdrop() {
    if (identical(_toneCachePreset, _preset) && _backdropTone != null) return;
    final bg = _preset.gradient;
    _backdropTone = Color.fromRGBO(
      (bg.map((c) => c.r).reduce((a, b) => a + b) / bg.length * 255).round(),
      (bg.map((c) => c.g).reduce((a, b) => a + b) / bg.length * 255).round(),
      (bg.map((c) => c.b).reduce((a, b) => a + b) / bg.length * 255).round(),
      1,
    );
    _toneCachePreset = _preset;
    _starTone = null;
    _glowTone = null;
  }

  static void _refreshParticleTones() {
    _refreshParticleBackdrop();
    if (_starTone != null && _glowTone != null) return;
    final star = particleTone(_preset.starColor);
    _starTone = isDark
        ? star
        : star.withValues(alpha: max(star.a, _lightParticleMinAlpha));
    _glowTone = particleTone(
      _preset.starGlow,
      minContrast: particleMinContrast * 0.8,
    );
  }

  /// 粒子背後的主題底色（漸層四色平均）。自訂背景圖不在計算內。
  static Color get particleBackdrop {
    _refreshParticleBackdrop();
    return _backdropTone!;
  }

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
  }

  /// 把 [color] 調到和主題底色至少有 [minContrast] 對比，保留原本透明度。
  /// 比底色亮就先往白推；推到白還不夠，改往深處走（主題強調色 → 正文色），
  /// 所以顏色一路都帶著主題色調，不會變成死黑死白。
  static Color particleTone(Color color, {double? minContrast}) {
    final target = minContrast ?? particleMinContrast;
    final bg = particleBackdrop;
    final solid = color.withValues(alpha: 1);
    if (_contrast(solid, bg) >= target) return color;

    final accentSolid = _preset.accent.withValues(alpha: 1);
    final inkSolid = _preset.textPrimary.withValues(alpha: 1);
    final lighterFirst = solid.computeLuminance() >= bg.computeLuminance();
    final lightChain = <Color>[solid, Colors.white];
    final darkChain = <Color>[solid, accentSolid, inkSolid];
    final chains = lighterFirst
        ? [lightChain, darkChain]
        : [darkChain, lightChain];

    Color best = solid;
    var bestContrast = _contrast(solid, bg);
    for (final chain in chains) {
      for (var i = 0; i < chain.length - 1; i++) {
        for (var step = 1; step <= 10; step++) {
          final c = Color.lerp(chain[i], chain[i + 1], step / 10)!;
          final k = _contrast(c, bg);
          if (k >= target) return c.withValues(alpha: color.a);
          if (k > bestContrast) {
            best = c;
            bestContrast = k;
          }
        }
      }
    }
    return best.withValues(alpha: color.a);
  }

  // 氣泡裝飾 PNG（特色主題用）
  static String? get bubbleAiAsset => _preset.bubbleAiAsset;
  static String? get bubbleUserAsset => _preset.bubbleUserAsset;

  // ═══════════════════════════════════
  // 衍生色（配色協調層）
  // ═══════════════════════════════════

  /// 面板/卡片基底色 — 淺色主題維持明亮通透的白底，暗色主題融合底欄與氣泡色避免跟純黑背景融成一片。
  static Color get surfacePanel => isDark
      ? Color.lerp(
          _preset.navBarBg.withValues(alpha: 1.0),
          _preset.aiBubble.withValues(alpha: 1.0),
          0.56,
        )!.withValues(alpha: 0.96)
      : Colors.white.withValues(alpha: 0.92);

  /// 蓋在頁面上的不透明底：上拉面板、對話框、下拉選單。
  /// 淺色主題的 [surfacePanel] 是純白、看不出是哪套主題，改用該主題原本的角色氣泡色；
  /// 不讀使用者改過的氣泡色，字色不是照那個配的。
  static Color get overlaySurface =>
      (isDark ? surfacePanel : _preset.aiBubble).withValues(alpha: 1);

  /// 心電圖主線 — 與背景拉開對比，但留在主題色系內：
  /// 暗色 → accentLight 大幅向白提亮（輕、清爽的亮線）
  /// 亮色 → accentLight 再提亮，透亮清爽不壓沉
  static Color get ecgLine => isDark
      ? Color.lerp(_preset.accentLight, Colors.white, 0.65)!
      : Color.lerp(_preset.accentLight, Colors.white, 0.3)!;

  /// 心電圖掃描頭亮點 — 比主線再亮半階
  static Color get ecgHead => isDark
      ? Colors.white
      : Color.lerp(_preset.accentLight, Colors.white, 0.55)!;

  /// 心電圖光暈色 — 亮色主題用更輕盈的發光，不壓沉背景
  static Color get ecgGlow => isDark
      ? _preset.accent.withValues(alpha: 0.5)
      : _preset.accentLight.withValues(alpha: 0.45);

  // ═══════════════════════════════════
  // 間距
  // ═══════════════════════════════════
  static const double spacingXs = 4.0;
  static const double spacingSm = 8.0;
  static const double spacingMd = 16.0;
  static const double spacingLg = 24.0;
  static const double spacingXl = 32.0;
  static const double spacingXxl = 48.0;

  // ═══════════════════════════════════
  // 圓角
  // ═══════════════════════════════════
  static const double radiusSm = 8.0;
  static const double radiusMd = 16.0;
  static const double radiusLg = 24.0;
  static const double radiusXl = 32.0;
  // 語義化圓角供新元件使用；保留既有尺寸 token，避免舊頁面被連帶改形。
  static const double radiusInput = 14.0;
  static const double radiusCard = 22.0;
  static const double radiusSheet = 22.0;
  static const double radiusPill = 999.0;
  static double get radiusBubble => bubbleRadius;

  /// Shared low-cost translucent surface. It deliberately does not use a
  /// BackdropFilter, so stacked settings cards do not force the animated
  /// background to be blurred again every frame.
  static Color themedCardBackground({bool? isDark}) {
    final dark = isDark ?? YanciTheme.isDark;
    return surfacePanel.withValues(alpha: dark ? 0.76 : 0.74);
  }

  /// 彈窗／選單／底部面板共用底色：面板色帶一點主題色調，
  /// 不再是跟主題無關的純白或純灰。
  static Color get themedOverlaySurface => Color.lerp(
    surfacePanel,
    accent,
    isDark ? 0.08 : 0.05,
  )!.withValues(alpha: 0.98);

  /// 彈窗／選單細邊：主題色淡線，取代 Material 預設陰影與色調。
  static Color get themedOverlayBorder =>
      accent.withValues(alpha: isDark ? 0.26 : 0.20);

  /// 所有提示卡／浮動提示藥丸／Tooltip／SnackBar 共用的 100% 實色主題底板。
  static Color get solidNoticeSurface => Color.lerp(
    surfacePanel.withValues(alpha: 1.0),
    accentLight.withValues(alpha: 1.0),
    isDark ? 0.14 : 0.10,
  )!.withValues(alpha: 1.0);

  /// 錯誤提示專用的 100% 實色底板，避免在圖片或漸層背景上透底。
  static Color get solidErrorNoticeSurface => Color.lerp(
    surfacePanel.withValues(alpha: 1.0),
    isDark ? const Color(0xFF4D232A) : const Color(0xFFFFD9DD),
    isDark ? 0.36 : 0.24,
  )!.withValues(alpha: 1.0);

  static Color themedCardBorder({bool? isDark}) {
    final dark = isDark ?? YanciTheme.isDark;
    return Color.lerp(
      glassBorder,
      accent,
      dark ? 0.12 : 0.08,
    )!.withValues(alpha: dark ? 0.38 : 0.30);
  }

  /// Shared filled-field treatment for secondary pages and sheets.
  /// This creates a themed surface only; callers must not add BackdropFilter.
  static InputDecoration themedInputDecoration({
    String? labelText,
    String? hintText,
    Widget? prefixIcon,
    Widget? suffixIcon,
    String? errorText,
    String? counterText,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 11,
    ),
    double radius = radiusInput,
  }) {
    final enabledSide = BorderSide(color: glassBorder, width: 0.7);
    final focusedSide = BorderSide(
      color: accent.withValues(alpha: 0.55),
      width: 1.1,
    );
    final corners = BorderRadius.circular(radius);
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      errorText: errorText,
      counterText: counterText,
      filled: true,
      fillColor: glassInputBg.withValues(alpha: isDark ? 0.45 : 0.65),
      contentPadding: contentPadding,
      labelStyle: bodySmall.copyWith(color: textSecondary),
      hintStyle: bodySmall.copyWith(
        color: textSecondary.withValues(alpha: 0.62),
      ),
      prefixIconColor: textSecondary.withValues(alpha: 0.72),
      suffixIconColor: textSecondary.withValues(alpha: 0.72),
      border: OutlineInputBorder(
        borderRadius: corners,
        borderSide: enabledSide,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: enabledSide,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: focusedSide,
      ),
    );
  }

  /// Adds a very small top-light/bottom-shade shift while preserving the
  /// bubble's source alpha. This is a paint-only glaze, not backdrop blur.
  static LinearGradient bubbleGlazeGradient(
    Color baseColor, {
    required bool isDark,
  }) {
    final alpha = baseColor.a;
    final top = Color.lerp(
      baseColor,
      Colors.white,
      isDark ? 0.045 : 0.065,
    )!.withValues(alpha: alpha);
    final bottom = Color.lerp(
      baseColor,
      Colors.black,
      isDark ? 0.035 : 0.020,
    )!.withValues(alpha: alpha);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[top, bottom],
    );
  }

  static Color bubbleGlazeBorderColor(
    Color baseBorder, {
    required bool isDark,
  }) {
    final mixed = Color.lerp(baseBorder, Colors.white, isDark ? 0.14 : 0.28)!;
    return mixed.withValues(
      alpha: (baseBorder.a * (isDark ? 0.72 : 0.82)).clamp(0.0, 1.0),
    );
  }

  /// A single restrained shadow keeps the bubble readable over imagery
  /// without multiplying blur passes for every message.
  static List<BoxShadow> bubbleGlazeShadows({required bool isDark}) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.045),
      blurRadius: 10,
      spreadRadius: -1,
      offset: const Offset(0, 3),
    ),
  ];

  // ═══════════════════════════════════
  // 字體
  // ═══════════════════════════════════
  static String get fontFamily => _fontChinese;
  static List<String> get _fontFallback => [_fontEnglish];

  static const Map<String, String> fontPairings = {
    'Lora': 'LXGW WenKai TC',
    'LXGW WenKai TC': 'Lora',
  };

  static const Map<String, String> fontDisplayNames = {
    'Lora': 'Lora',
    'LXGW WenKai TC': '落霞文楷',
  };

  static double _s(double base) => base * _fontScale;

  /// 字級滑桿每格 0.1；標題最多跟著放大兩格（1.2 倍），再大就不跟了，
  /// 避免「超級無敵大」的標題擠爆頁首。縮小方向照常跟隨。
  static const double _titleMaxScale = 1.2;
  static double get titleScale =>
      _fontScale < _titleMaxScale ? _fontScale : _titleMaxScale;
  static double _title(double base) => base * titleScale;
  static double _ui(double base) => base;

  /// 襯線展示字：只有拉丁字母與數字會落在它上面，中日韓字照使用者選的字體走。
  /// 字檔只打包 Regular，所以樣式一律 w400，不合成粗體。
  static const String displaySerifFamily = 'Cormorant Garamond';
  static List<String> get _serifFallback => [fontFamily, ..._fontFallback];

  /// 金額、天數、統計這類「要被看見的數字」。
  static TextStyle get numeralSerif => TextStyle(
    fontFamily: displaySerifFamily,
    fontFamilyFallback: _serifFallback,
    fontSize: _ui(18),
    fontWeight: FontWeight.w400,
    color: accent,
    fontFeatures: const [
      FontFeature.liningFigures(),
      FontFeature.tabularFigures(),
    ],
  );

  static TextStyle get headingLarge => TextStyle(
    fontFamily: displaySerifFamily,
    fontFamilyFallback: _serifFallback,
    fontSize: _title(24),
    fontWeight: FontWeight.w300,
    color: textAccent,
    letterSpacing: 2.0,
  );

  static TextStyle get headingMedium => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: _title(18),
    fontWeight: FontWeight.w400,
    color: textPrimary,
  );

  static TextStyle get bodyText => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: _s(15),
    fontWeight: FontWeight.w400,
    color: textOnBubble,
    height: 1.5,
  );

  static TextStyle get bodySmall => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: _s(13),
    fontWeight: FontWeight.w400,
    color: textSecondary,
  );

  static TextStyle get navLabel => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: _ui(11),
    fontWeight: FontWeight.w500,
  );

  // ═══════════════════════════════════
  // ThemeData
  // ═══════════════════════════════════
  static ThemeData get themeData {
    final base = isDark
        ? ThemeData.dark(useMaterial3: true)
        : ThemeData.light(useMaterial3: true);
    return base.copyWith(
      // 以 accent 為種子生成全套 colorScheme：
      // 沒有顯式指定顏色的控件（進度圈、Switch、TextButton、Slider…）
      // 從此跟隨主題強調色，而不是 Material 默認紫
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: isDark ? Brightness.dark : Brightness.light,
      ).copyWith(primary: accent, secondary: accentLight),
      scaffoldBackgroundColor: bgMint,
      // Material 3 在 Android 預設用 InkSparkle：著色器第一次用要即時編譯，
      // 每幀又比較重，按鍵水波會一頓一頓。改用輕量的 InkRipple，全 App 通用。
      splashFactory: InkRipple.splashFactory,
      pageTransitionsTheme: HoltPageTransitionsBuilder.theme,
      // 全 app 的開關與滑桿統一成輕的樣子：細軌、無外框、主題色。
      // 用主題層換外觀，元件型別不變（測試仍以 Switch／Slider 查找）。
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : textSecondary.withValues(alpha: 0.72),
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? accent.withValues(alpha: 0.88)
              : textSecondary.withValues(alpha: 0.16),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        splashRadius: 16,
      ),
      // 對話框與底部面板統一：面板底色、大圓角、細描邊，不再是 Material 預設灰。
      dialogTheme: DialogThemeData(
        backgroundColor: surfacePanel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: glassBorder, width: 0.5),
        ),
        titleTextStyle: headingMedium,
        contentTextStyle: bodySmall.copyWith(
          color: textPrimary,
          fontSize: _s(14),
          height: 1.5,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfacePanel,
        surfaceTintColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 640),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: themedOverlaySurface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.5 : 0.18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: themedOverlayBorder, width: 0.6),
        ),
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        textStyle: bodyText.copyWith(fontSize: _s(14)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: solidNoticeSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.32 : 0.22),
            width: 0.7,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        textStyle: bodySmall.copyWith(color: textPrimary, fontSize: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: solidNoticeSurface,
        contentTextStyle: bodySmall.copyWith(color: textPrimary, fontSize: 13),
        actionTextColor: accent,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: accent.withValues(alpha: isDark ? 0.30 : 0.20),
            width: 0.7,
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: accent,
        inactiveTrackColor: accent.withValues(alpha: 0.18),
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: 0.1),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      textTheme: base.textTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: _fontFallback,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: headingMedium,
        iconTheme: IconThemeData(color: textPrimary),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: navBarBg,
        selectedItemColor: navActive,
        unselectedItemColor: navInactive,
        selectedLabelStyle: navLabel,
        unselectedLabelStyle: navLabel,
        type: BottomNavigationBarType.fixed,
      ),
    );
  }
}

enum ThemeBubbleColorRole { aiBubble, userBubble, textOnBubble }
