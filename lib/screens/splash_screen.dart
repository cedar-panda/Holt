import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';
import '../services/lunar_festival.dart';
import '../services/settings_manager.dart';
import '../services/solar_term.dart';
import '../widgets/christmas_splash.dart';
import '../widgets/code_splash.dart';
import '../widgets/new_year_splash.dart';
import '../widgets/solar_term_splash.dart';
import '../widgets/splash_effects.dart';
import '../widgets/welcome_splash.dart';

/// 開屏動畫
/// 海獺落下 → Holt 逐字淡入 → 星光散開 → 推進主頁
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.showLanguagePicker = false,
    this.today,
    this.previewStyle,
    this.previewTerm,
    this.previewFestival,
  });

  final bool showLanguagePicker;

  /// 測試或預覽節日開屏時指定日期；null＝裝置今天。
  final DateTime? today;

  /// 主題工坊預覽：只播這個畫面，播完返回，不走啟動流程。
  final SplashStyle? previewStyle;

  /// 預覽「節氣」時指定哪一個，照它交節當天的樣子播；null＝正在過的那個。
  final SolarTerm? previewTerm;

  /// 預覽「春節」時指定哪一天的畫面。
  final LunarFestival? previewFestival;

  static final Completer<void> _finished = Completer<void>();

  /// 開屏已經換成第一個頁面。冷啟動時要疊頁的人先等這個：開屏用
  /// pushReplacement 退場，換掉的是最上面那頁，太早疊上來會被它換走。
  static Future<void> get finished => _finished.future;

  /// Only mark navigation as ready after the local age gate is passed.
  static void markFinished() {
    if (!_finished.isCompleted) _finished.complete();
  }

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  // 主控制器（logo 出現）
  late AnimationController _logoCtrl;
  late Animation<double> _logoScale;
  late Animation<double> _logoOpacity;
  late Animation<Offset> _logoSlide;

  // 文字控制器
  late AnimationController _textCtrl;

  // 星光控制器
  late AnimationController _starCtrl;

  // 退場控制器
  late AnimationController _exitCtrl;
  late Animation<double> _exitOpacity;

  // 節日畫面共用一個時鐘，各段什麼時候發生由畫面自己看秒數決定。
  static const double _sceneSeconds = 5;
  late AnimationController _sceneCtrl;

  /// 水獺吹捲捲笛。只有水獺那塊聽它，不帶著整頁每幀重建。
  late final AnimationController _blowCtrl = AnimationController(
    vsync: this,
    duration: WelcomeOtter.loop,
  );

  /// 這次實際要播的畫面：當天的節日，或常駐的那一個。
  SplashStyle _scene = SplashStyle.classic;
  late final DateTime _today = widget.today ?? DateTime.now();
  late final NewYearNumerals _numerals = NewYearNumerals.forDate(_today);

  /// 使用者指定常駐的那一個；當天被節日換掉時不看它。
  SolarTerm? _savedTerm;
  LunarFestival? _savedLunar;

  SolarTerm get _term =>
      widget.previewTerm ?? _savedTerm ?? SolarTerm.current(_today);
  late final bool _isTermDay =
      widget.previewTerm != null || SolarTerm.startingOn(_today) != null;

  late final LunarFestival? _lunarToday =
      widget.previewFestival ?? LunarFestival.on(_today);

  /// 沒指定、也不是節日當天就放初一那個。
  LunarFestival get _lunar =>
      widget.previewFestival ??
      _savedLunar ??
      _lunarToday ??
      LunarFestival.newYear;

  /// 代碼水獺要的輪廓圖，輪到它才讀。
  ui.Image? _codeLogo;

  late Listenable _animationListenable;

  // 星光粒子
  final List<_StarParticle> _particles = [];
  bool _navigationStarted = false;
  /// 第一次打開要選語言：水獺吹捲捲笛，選項的位置從頭就留著，他不會被頂上去。
  bool _welcoming = false;

  /// 水獺這次叼著喇叭：第一次打開，或開屏選了「喇叭」。
  bool get _hasBlower => _welcoming || _scene == SplashStyle.blower;
  bool _showLanguagePicker = false;
  bool _choosingLanguage = false;
  bool _reduceMotion = false;
  String? _selectedLocale;

  @override
  void initState() {
    super.initState();
    _welcoming = _showLanguagePicker = widget.showLanguagePicker;
    _selectedLocale = widget.showLanguagePicker ? L.locale : null;
    _initAnimations();
    _animationListenable = Listenable.merge([
      _logoCtrl,
      _textCtrl,
      _starCtrl,
      _sceneCtrl,
      _exitCtrl,
    ]);
    _generateParticles();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startSequence();
    });
  }

  void _initAnimations() {
    // ═══ 1. Logo：從上方滑落 + 縮放 + 淡入 ═══
    _logoCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _logoSlide = Tween<Offset>(
      begin: const Offset(0, -0.15),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _logoCtrl, curve: Curves.easeOutBack));
    _logoScale = Tween<double>(
      begin: 0.8,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _logoCtrl, curve: Curves.easeOutBack));
    _logoOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _logoCtrl,
        curve: const Interval(0, 0.6, curve: Curves.easeOut),
      ),
    );

    // ═══ 2. 文字「Holt」逐字淡入 ═══
    _textCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    // ═══ 3. 星光散開 ═══
    _starCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _sceneCtrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (_sceneSeconds * 1000).round()),
    );

    // ═══ 4. 退場 ═══
    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _exitOpacity = Tween<double>(
      begin: 1,
      end: 0,
    ).animate(CurvedAnimation(parent: _exitCtrl, curve: Curves.easeIn));
  }

  void _generateParticles() {
    final rng = Random();
    for (var i = 0; i < 12; i++) {
      final angle = (i / 12) * 2 * pi + rng.nextDouble() * 0.5;
      final distance = 80.0 + rng.nextDouble() * 60;
      _particles.add(
        _StarParticle(
          angle: angle,
          distance: distance,
          size: 2.2 + rng.nextDouble() * 3.0,
          delay: rng.nextDouble() * 0.4,
        ),
      );
    }
  }

  Future<SplashStyle> _loadScene() async {
    final festival = _festivalScene();
    try {
      final (style, detail, followsFestivals) = await (
        ThemeSettings.getSplashStyle(),
        ThemeSettings.getSplashDetail(),
        ThemeSettings.getSplashFollowsFestivals(),
      ).wait.timeout(const Duration(seconds: 1));
      if (followsFestivals && festival != null) return festival;
      _savedTerm = SolarTerm.values.asNameMap()[detail];
      _savedLunar = LunarFestival.values.asNameMap()[detail];
      return style;
    } catch (error) {
      // 開屏只是裝飾，讀不到就用預設，不能擋住啟動。
      debugPrint('Splash style unavailable: $error');
      return festival ?? SplashStyle.classic;
    }
  }

  /// 今天是節日或交節日就回那天的畫面。
  SplashStyle? _festivalScene() {
    if (isChristmas(_today)) return SplashStyle.christmas;
    if (isNewYearsEve(_today) || isNewYearsDay(_today)) {
      return SplashStyle.newYear;
    }
    if (_lunarToday != null) return SplashStyle.lunar;
    return _isTermDay ? SplashStyle.solarTerm : null;
  }

  int get _holdMilliseconds => switch (_scene) {
    SplashStyle.christmas => 1500,
    SplashStyle.newYear => isNewYearsEve(_today) ? 1500 : 2300,
    // 畫面開始之後，停留之前已經走了 1.5 秒。
    SplashStyle.solarTerm => (_term.sceneSeconds * 1000).round() - 1500,
    SplashStyle.lunar =>
      (LunarFestivalScene.sceneSeconds * 1000).round() - 1500,
    // 代碼水獺和喇叭有自己的節奏，不走這裡。
    SplashStyle.classic || SplashStyle.code || SplashStyle.blower => 400,
  };

  Future<void> _startSequence() async {
    if (_navigationStarted) return;
    final shouldChooseLanguage =
        widget.showLanguagePicker ||
        widget.previewStyle == null &&
            await UserSettings.shouldShowFirstLaunchLanguage()
                .timeout(
                  const Duration(seconds: 3),
                  onTimeout: () {
                    debugPrint(
                      'First-launch language check timed out; continuing with '
                      'the current locale.',
                    );
                    return false;
                  },
                )
                .catchError((Object error, StackTrace stackTrace) {
                  debugPrint('First-launch language check failed: $error');
                  return false;
                });
    if (!mounted) return;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);

    if (_reduceMotion) {
      _logoCtrl.value = 1;
      _textCtrl.value = 1;
      if (shouldChooseLanguage) {
        setState(() => _welcoming = _showLanguagePicker = true);
      } else {
        await _navigateAfterSplash();
      }
      return;
    }
    // 第一次開啟要選語言，那次不放節日畫面。
    if (shouldChooseLanguage) {
      await _welcome();
      return;
    }
    var scene = widget.previewStyle ?? await _loadScene();
    if (scene == SplashStyle.code) {
      final logo = await loadCodeSplashLogo();
      if (!mounted) {
        logo?.dispose();
        return;
      }
      _codeLogo = logo;
      if (logo == null) scene = SplashStyle.classic;
    }
    if (!mounted) return;
    setState(() => _scene = scene);
    if (_scene == SplashStyle.code) {
      _sceneCtrl.forward();
      await Future.delayed(codeSplashDuration);
      if (mounted) await _leave();
      return;
    }
    if (_scene == SplashStyle.blower) {
      await _blow();
      // 喇叭捲回去了，再看一會泡泡。
      await Future.delayed(const Duration(milliseconds: 700));
      if (mounted) await _leave();
      return;
    }
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;

    // Logo 落下
    _logoCtrl.forward();
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    // 文字淡入
    _textCtrl.forward();
    if (_scene != SplashStyle.classic) _sceneCtrl.forward();
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    // 星光散開
    _starCtrl.forward();
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;

    // 停留（節日畫面多留一會，等它演完）
    await Future.delayed(Duration(milliseconds: _holdMilliseconds));
    if (!mounted) return;

    await _leave();
  }

  /// 吹完一下，選項才浮現；之後他隔一會再吹，直到選好。
  Future<void> _welcome() async {
    setState(() => _welcoming = true);
    await _blow();
    if (mounted) setState(() => _showLanguagePicker = true);
  }

  /// 落下 → 吹 → 伸直時 Holt 逐字出來 → 捲回去。
  Future<void> _blow() async {
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;
    _logoCtrl.forward();
    await Future.delayed(_logoCtrl.duration!);
    if (!mounted) return;
    unawaited(_blowCtrl.repeat());
    await Future.delayed(WelcomeOtter.untilStraight);
    if (!mounted) return;
    _textCtrl.forward();
    await Future.delayed(
      WelcomeOtter.untilCurled - WelcomeOtter.untilStraight,
    );
  }

  /// 退場：內容淡到一半，下一頁就開始浮上來，中間不會空一拍。
  Future<void> _leave() async {
    _exitCtrl.forward();
    await Future.delayed(const Duration(milliseconds: 300));

    if (mounted) await _navigateAfterSplash();
  }

  Future<void> _navigateAfterSplash() async {
    if (_navigationStarted) return;
    _navigationStarted = true;
    if (widget.previewStyle != null) {
      Navigator.of(context).pop();
      return;
    }
    final route = await _firstRoute();
    if (!mounted) return;
    _openFirstPage(route);
  }

  Future<String> _firstRoute() async {
    if (!await UserSettings.canUseHolt()) return '/age_eligibility';
    return await UserSettings.shouldShowInitialSetup()
        ? '/initial_setup'
        : '/home';
  }

  void _openFirstPage(String route) {
    final page = context
        .findAncestorWidgetOfExactType<MaterialApp>()!
        .routes![route]!;
    Navigator.of(context).pushReplacement(
      _FadeInPageRoute(
        settings: RouteSettings(name: route),
        builder: page,
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 650),
      ),
    );
    if (route != '/age_eligibility') SplashScreen.markFinished();
  }

  Future<void> _selectLanguage(String locale) async {
    if (_choosingLanguage || _navigationStarted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _choosingLanguage = true;
      _selectedLocale = locale;
    });

    try {
      await L.setLocale(locale);
      await UserSettings.completeFirstLaunchLanguage();
      if (!mounted) return;
      _navigationStarted = true;
      if (!_reduceMotion) {
        await _exitCtrl.forward(from: 0);
        if (!mounted) return;
      }
      final route = await _firstRoute();
      if (mounted) _openFirstPage(route);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _choosingLanguage = false;
        _selectedLocale = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L.pick(
              en: 'Could not save the language. Please try again.',
              zhTW: '無法保存語言，請再試一次。',
            ),
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _codeLogo?.dispose();
    _logoCtrl.dispose();
    _textCtrl.dispose();
    _starCtrl.dispose();
    _sceneCtrl.dispose();
    _blowCtrl.dispose();
    _exitCtrl.dispose();
    super.dispose();
  }

  Widget _buildStarBurst({required Color starColor, required Color glowColor}) {
    return Positioned.fill(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: ShaderMask(
            key: const ValueKey('splash-star-feather-mask'),
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const RadialGradient(
              // 中心保持透明，避免星光穿過線稿水獺的腹部；接近水獺
              // 外輪廓時再以柔和羽化帶顯現，最外圈恢復完整亮度。
              center: Alignment.center,
              // RadialGradient 的 radius 以整個繪製範圍為基準；0.5
              // 才約等於從中心到外緣。過大的半徑會讓星點尚未穿過
              // 羽化帶就進入退場淡出，看起來像整段動畫消失。
              radius: 0.5,
              colors: <Color>[
                Colors.transparent,
                Colors.transparent,
                Color(0x88FFFFFF),
                Colors.white,
              ],
              stops: <double>[0, 0.28, 0.50, 0.65],
            ).createShader(bounds),
            child: Stack(
              clipBehavior: Clip.none,
              children: _particles.map((p) {
                final progress = _starCtrl.value;
                final delayed =
                    (progress - p.delay).clamp(0.0, 1.0) / (1.0 - p.delay);
                final ease = Curves.easeOut.transform(delayed.clamp(0.0, 1.0));
                final x = cos(p.angle) * p.distance * ease;
                final y = sin(p.angle) * p.distance * ease;
                final opacity = delayed < 0.3
                    ? delayed / 0.3
                    : delayed > 0.7
                    ? (1 - delayed) / 0.3
                    : 1.0;
                return Positioned(
                  left: 130 + x - p.size / 2,
                  top: 130 + y - p.size / 2,
                  child: Opacity(
                    opacity: opacity.clamp(0.0, 1.0),
                    child: Container(
                      width: p.size,
                      height: p.size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: starColor,
                        boxShadow: [
                          BoxShadow(
                            color: glowColor,
                            blurRadius: p.size * 5,
                            spreadRadius: p.size * 0.35,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedBuilder(
        animation: _animationListenable,
        builder: (context, _) {
          // 開屏 Logo、Holt 字樣與散開星光共用同一 accent。
          // 星點是極小面積元素，需要獨立的最低可見 alpha，不能沿用
          // 主題背景粒子的低透明度，否則部分主題下會近乎消失。
          final splashStarColor = YanciTheme.accentLight.withValues(
            alpha: YanciTheme.isDark ? 0.96 : 0.90,
          );
          final splashStarGlow = YanciTheme.accentLight.withValues(
            alpha: YanciTheme.isDark ? 0.52 : 0.40,
          );
          return Container(
                width: double.infinity,
                height: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: YanciTheme.backgroundGradient,
                  ),
                ),
                child: _scene == SplashStyle.code && _codeLogo != null
                    ? FadeTransition(
                        opacity: _exitOpacity,
                        child: CodeSplash(
                          logo: _codeLogo!,
                          seconds: _seconds,
                          accent: YanciTheme.accent,
                          light: !YanciTheme.isDark,
                          titleStyle: _holtStyle,
                        ),
                      )
                    : Center(
                  // 退場只有內容原地淡掉，底色留著給下一頁疊上來。
                  child: FadeTransition(
                    opacity: _exitOpacity,
                    child: Transform.translate(
                    offset: Offset(0, _sceneDrop(context)),
                    child: CustomPaint(
                    foregroundPainter: _fogPainter(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // ═══ Logo + 星光 ═══
                        SizedBox(
                          width: 260,
                          height: 260,
                          child: Stack(
                            alignment: Alignment.center,
                            clipBehavior: Clip.none,
                            children: [
                              if (_scenePainter() case final painter?)
                                _buildScene(painter),
                              // 星光只在水獺外圍經羽化顯現，Logo 本身不受遮罩。
                              _buildStarBurst(
                                starColor: splashStarColor,
                                glowColor: splashStarGlow,
                              ),
                              // Logo 圖片
                              Transform.translate(
                                offset: Offset(0, _otterDip),
                                child: SlideTransition(
                                  position: _logoSlide,
                                  child: ScaleTransition(
                                    scale: _logoScale,
                                    child: FadeTransition(
                                      opacity: _logoOpacity,
                                      child: RepaintBoundary(
                                        child: _hasBlower
                                            ? WelcomeOtter(
                                                clock: _reduceMotion
                                                    ? null
                                                    : _blowCtrl,
                                                accent: YanciTheme.accent,
                                                light: !YanciTheme.isDark,
                                                logo: _buildLogo(),
                                              )
                                            : CustomPaint(
                                          foregroundPainter: _otterPainter(),
                                          child: ColorFiltered(
                                            // 用 PNG alpha 當蒙版填入與 Holt 文字相同的
                                            // accent；透明背景與抗鋸齒邊緣保持原樣。
                                            colorFilter: ColorFilter.mode(
                                              YanciTheme.accent,
                                              BlendMode.srcIn,
                                            ),
                                            child: _buildLogo(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // ═══ 「Holt」逐字淡入 ═══
                        _buildHoltText(),
                        const SizedBox(height: 6),
                        // 小星星裝飾
                        FadeTransition(
                          opacity: CurvedAnimation(
                            parent: _textCtrl,
                            curve: const Interval(0.6, 1.0),
                          ),
                          child: Icon(
                            Icons.auto_awesome,
                            size: 10,
                            color: YanciTheme.accent.withValues(alpha: 0.5),
                          ),
                        ),
                        if (_greeting() case final greeting?)
                          _buildGreeting(greeting),
                        if (_welcoming)
                          Padding(
                            key: const ValueKey('first-language-picker'),
                            padding: const EdgeInsets.only(top: 30),
                            child: IgnorePointer(
                              ignoring: !_showLanguagePicker,
                              child: ExcludeSemantics(
                                excluding: !_showLanguagePicker,
                                child: _buildLanguagePicker(),
                              ),
                            ),
                          ),
                      ],
                    ),
                    ),
                  ),
                ),
              ),
          );
        },
      ),
    );
  }

  /// 節日畫面往水獺上方長，只照版面置中會整個偏高，所以往下讓一點。
  /// 「平常」和「喇叭」站同一個位置。
  double _sceneDrop(BuildContext context) => switch (_scene) {
    SplashStyle.classic || SplashStyle.blower => 0,
    _ => MediaQuery.sizeOf(context).height * 0.08,
  };

  double get _seconds => _sceneCtrl.value * _sceneSeconds;

  /// 1/1 那種會翻年份、放煙花的；12/31 只忍著。
  bool get _isNewYearFlip =>
      _scene == SplashStyle.newYear && !isNewYearsEve(_today);

  bool get _isSolarTerm => _scene == SplashStyle.solarTerm;

  /// 水獺被東西碰到時上下動多少。
  double get _otterDip => _scene == SplashStyle.lunar
      ? _lunar.otterDip(_seconds)
      : _isSolarTerm
      ? _term.otterDip(_seconds)
      : _isNewYearFlip
      ? newYearOtterDip(_seconds)
      : 0;

  /// 光的金色；淺色主題底下要深一點才看得到。
  static Color get _gold =>
      YanciTheme.isDark ? const Color(0xFFF7D58C) : const Color(0xFFCB8B24);

  /// 水獺背後的畫面。
  CustomPainter? _scenePainter() => switch (_scene) {
    SplashStyle.christmas => ChristmasTreePainter(
      progress: Curves.easeInOutSine.transform(splashPhase(_seconds, 0.3, 1.5)),
      bloom: splashPhase(_seconds, 1.5, 2.2),
      seconds: _seconds,
      lineColor: YanciTheme.accent,
    ),
    SplashStyle.newYear => NewYearPainter(
      numerals: _numerals,
      seconds: _seconds,
      eve: isNewYearsEve(_today),
      accent: YanciTheme.accent,
      gold: _gold,
    ),
    SplashStyle.solarTerm => _solarTermPainter(front: false),
    SplashStyle.lunar => _lunarPainter(front: false),
    SplashStyle.classic || SplashStyle.code || SplashStyle.blower => null,
  };

  LunarFestivalPainter _lunarPainter({required bool front}) =>
      LunarFestivalPainter(
        festival: _lunar,
        seconds: _seconds,
        front: front,
        accent: YanciTheme.accent,
        light: !YanciTheme.isDark,
        fontFamily: YanciTheme.fontFamily,
      );

  SolarTermPainter _solarTermPainter({required bool front}) => SolarTermPainter(
    term: _term,
    seconds: _seconds,
    front: front,
    accent: YanciTheme.accent,
    light: !YanciTheme.isDark,
  );

  /// 小寒的霧，蓋在 logo 和文字上面。
  CustomPainter? _fogPainter() => _isSolarTerm && _term.drawsLabel
      ? MinorColdFogPainter(
          seconds: _seconds,
          accent: YanciTheme.accent,
          background: YanciTheme.backgroundGradient.first,
          light: !YanciTheme.isDark,
          label: _greeting()?.text,
          // 自己排字拿不到 Text 會帶的主題字型和系統字級，這裡補上。
          labelStyle:
              Theme.of(context).textTheme.bodyMedium?.merge(_greetingStyle) ??
              _greetingStyle,
          textScaler: MediaQuery.textScalerOf(context),
        )
      : null;

  /// 畫在水獺身上的東西。
  CustomPainter? _otterPainter() => switch (_scene) {
    SplashStyle.christmas => SantaHatPainter(
      progress: splashPhase(_seconds, 0, 0.9),
      outline: YanciTheme.accent,
    ),
    SplashStyle.newYear when _isNewYearFlip => NewYearNosePainter(
      seconds: _seconds,
      gold: _gold,
    ),
    SplashStyle.solarTerm => _solarTermPainter(front: true),
    SplashStyle.lunar => _lunarPainter(front: true),
    _ => null,
  };

  /// 祝福和節氣名在當天出現；自己指定了哪一個就一直帶著，跟預覽時一樣。
  ({String text, double at})? _greeting() => switch (_scene) {
    SplashStyle.christmas when isChristmas(_today) => (
      text: L.pick(en: 'Merry Christmas', zhTW: '聖誕快樂', zhCN: '圣诞快乐'),
      at: 1.2,
    ),
    SplashStyle.newYear when isNewYearsDay(_today) => (
      text: L.pick(en: 'Happy New Year', zhTW: '新年快樂', zhCN: '新年快乐'),
      at: 2.2,
    ),
    SplashStyle.solarTerm when _isTermDay || _savedTerm != null => (
      text: _term.label,
      at: 1,
    ),
    SplashStyle.lunar when _lunarToday != null || _savedLunar != null => (
      text: _lunar.greeting,
      at: 1,
    ),
    _ => null,
  };

  Widget _buildScene(CustomPainter painter) => Positioned(
    left: (260 - splashSceneSize.width) / 2,
    bottom: 0,
    child: CustomPaint(size: splashSceneSize, painter: painter),
  );

  Widget _buildLogo() {
    final logo = Image.asset(
      'assets/images/holt_logo.png',
      semanticLabel: 'Holt',
      width: 180,
      height: 180,
      fit: BoxFit.contain,
    );
    return _isSolarTerm && _term.drawsEyes
        ? ClipPath(clipper: const SolarTermEyeHoles(), child: logo)
        : logo;
  }

  TextStyle get _greetingStyle => TextStyle(
    fontSize: 15,
    color: YanciTheme.accent,
    letterSpacing: 2,
    fontFamily: YanciTheme.fontFamily,
  );

  Widget _buildGreeting(({String text, double at}) greeting) => Opacity(
    // 霧裡那行字由 [_fogPainter] 畫，這裡只佔住位置。
    opacity: _fogPainter() != null
        ? 0
        : Curves.easeOut.transform(
            splashPhase(_seconds, greeting.at, greeting.at + 0.6),
          ),
    child: Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Text(greeting.text, style: _greetingStyle),
    ),
  );

  TextStyle get _holtStyle => TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w300,
    color: YanciTheme.accent,
    letterSpacing: 6,
    fontFamily: YanciTheme.fontFamily,
  );

  Widget _buildHoltText() {
    const letters = ['H', 'o', 'l', 't'];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(letters.length, (i) {
        final start = i * 0.2;
        final end = (start + 0.5).clamp(0.0, 1.0);
        return FadeTransition(
          opacity: CurvedAnimation(
            parent: _textCtrl,
            curve: Interval(start, end, curve: Curves.easeOut),
          ),
          child: Text(
            letters[i],
            style: _holtStyle,
          ),
        );
      }),
    );
  }

  Widget _buildLanguagePicker() {
    return Semantics(
      label: 'Language · 語言',
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _emerge(0, _languageButton('zh_TW', '繁體中文')),
            const SizedBox(height: 10),
            _emerge(1, _languageButton('zh_CN', '简体中文')),
            const SizedBox(height: 10),
            _emerge(2, _languageButton('en', 'English')),
          ],
        ),
      ),
    );
  }

  /// 三顆由上往下接著浮現。
  Widget _emerge(int order, Widget child) => AnimatedOpacity(
    opacity: _showLanguagePicker ? 1 : 0,
    duration: _reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 620),
    curve: Interval(
      order * 0.18,
      0.64 + order * 0.18,
      curve: Curves.easeOut,
    ),
    child: child,
  );

  Widget _languageButton(String locale, String label) {
    final selected = _selectedLocale == locale;
    return Semantics(
      button: true,
      label: '$label，Language',
      child: SizedBox(
        width: double.infinity,
        height: 54,
        child: OutlinedButton(
          key: ValueKey('first-language-$locale'),
          onPressed: _choosingLanguage ? null : () => _selectLanguage(locale),
          style: OutlinedButton.styleFrom(
            foregroundColor: YanciTheme.textPrimary,
            backgroundColor: YanciTheme.glassInputBg.withValues(alpha: 0.72),
            disabledForegroundColor: YanciTheme.textSecondary,
            side: BorderSide(
              color: YanciTheme.accent.withValues(
                alpha: selected ? 0.60 : 0.20,
              ),
              width: selected ? 1.2 : 0.7,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(YanciTheme.radiusPill),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Center(
                child: Text(
                  label,
                  style: YanciTheme.bodyText.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: selected && _choosingLanguage
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: YanciTheme.accent,
                        ),
                      )
                    : const SizedBox.square(dimension: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 開屏之後的第一頁：原地淡入，不從旁邊滑進來。之後再開別的頁面，
/// 這一頁照常跟著平台的轉場走。
class _FadeInPageRoute extends MaterialPageRoute<void> {
  _FadeInPageRoute({
    required super.builder,
    required super.settings,
    required this.duration,
  });

  final Duration duration;

  @override
  Duration get transitionDuration => duration;

  /// 開屏那一頁留在原地，不要被推著往左移。
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: animation.drive(CurveTween(curve: Curves.easeInOut)),
    child: super.buildTransitions(
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      child,
    ),
  );
}

class _StarParticle {
  final double angle;
  final double distance;
  final double size;
  final double delay;

  _StarParticle({
    required this.angle,
    required this.distance,
    required this.size,
    required this.delay,
  });
}
