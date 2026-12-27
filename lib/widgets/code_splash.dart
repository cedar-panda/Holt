import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'splash_effects.dart';

/// 從開始打字到退場。
const Duration codeSplashDuration = Duration(milliseconds: 3500);

/// 水獺的輪廓圖；讀不到就 null，開屏改放平常的畫面，不能擋住啟動。
Future<ui.Image?> loadCodeSplashLogo() async {
  Future<ui.Image> decode() async {
    final data = await rootBundle.load('assets/images/holt_logo.png');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  try {
    return await decode().timeout(const Duration(seconds: 1));
  } catch (error) {
    debugPrint('Code splash logo unavailable: $error');
    return null;
  }
}

/// 代碼水獺：整個螢幕一行一行打出代碼，水獺從字裡亮起來。
class CodeSplash extends StatefulWidget {
  const CodeSplash({
    super.key,
    required this.logo,
    required this.seconds,
    required this.accent,
    required this.light,
    required this.titleStyle,
  });

  final ui.Image logo;
  final double seconds;
  final Color accent;
  final bool light;

  /// 「Holt」字樣，跟其他開屏同一套。
  final TextStyle titleStyle;

  @override
  State<CodeSplash> createState() => _CodeSplashState();
}

class _CodeSplashState extends State<CodeSplash> {
  _CodeField? _field;

  @override
  void dispose() {
    _field?.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Holt',
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        var field = _field;
        if (field == null || field.size != size) {
          field?.image.dispose();
          field = _field = _CodeField.render(
            size,
            MediaQuery.devicePixelRatioOf(context),
          );
        }
        return CustomPaint(
          size: size,
          painter: _CodeSplashPainter(field: field, splash: widget),
        );
      },
    ),
  );
}

/// 鋪滿螢幕的代碼。上萬個字每幀重排太慢，先畫成一張圖，上色再疊。
class _CodeField {
  const _CodeField(this.image, this.size, this.rows, this.columns);

  factory _CodeField.render(Size size, double devicePixelRatio) {
    const style = TextStyle(
      fontFamily: 'Menlo',
      fontFamilyFallback: <String>['monospace', 'Courier New'],
      fontSize: _fontSize,
      fontWeight: FontWeight.w600,
      height: rowHeight / _fontSize,
      color: Colors.white,
    );
    TextPainter layout(String text) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
    )..layout();

    const sampleLength = 20;
    final sample = layout('0' * sampleLength);
    final columns = (size.width / (sample.width / sampleLength)).ceil();
    sample.dispose();
    final rows = (size.height / rowHeight).ceil();
    final source = _code.replaceAll('\n', ' ');
    final text = StringBuffer();
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        text.write(source[(row * columns + column) % source.length]);
      }
      text.write('\n');
    }
    final painter = layout(text.toString());
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder)..scale(devicePixelRatio), Offset.zero);
    painter.dispose();
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (size.width * devicePixelRatio).ceil(),
      (size.height * devicePixelRatio).ceil(),
    );
    picture.dispose();
    return _CodeField(image, size, rows, columns);
  }

  static const double _fontSize = 6.2;
  static const double rowHeight = 7.6;

  final ui.Image image;
  final Size size;
  final int rows;
  final int columns;
}

class _CodeSplashPainter extends CustomPainter {
  const _CodeSplashPainter({required this.field, required this.splash});

  final _CodeField field;
  final CodeSplash splash;

  static double _ease(double x) => Curves.easeInOutSine.transform(x);

  void _drawImage(
    Canvas canvas,
    ui.Image image,
    Rect at,
    Color color, {
    double blur = 0,
  }) => canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    at,
    Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn)
      ..imageFilter = blur > 0
          ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
          : null,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final t = splash.seconds;
    final accent = splash.accent;
    final flash = Color.lerp(
      accent,
      splash.light ? Colors.black : Colors.white,
      0.5 * (1 - splashPhase(t, 1.9, 2.6)),
    )!;
    final screen = Offset.zero & size;

    // 打字：打滿的行，加上正在打的那半行。
    final typed = _ease(splashPhase(t, 0.1, 1.35)) * field.rows;
    final row = typed.floor();
    final rowTop = row * _CodeField.rowHeight;
    final cursor =
        ((typed - row) * field.columns).floor() / field.columns * size.width;
    final settled = _ease(splashPhase(t, 1.6, 2.4));
    canvas
      ..save()
      ..clipPath(
        Path()
          ..addRect(Rect.fromLTWH(0, 0, size.width, rowTop))
          ..addRect(Rect.fromLTWH(0, rowTop, cursor, _CodeField.rowHeight)),
      );
    // 打完不全退，整面牆留一層淡淡的字。
    _drawImage(
      canvas,
      field.image,
      screen,
      accent.withValues(alpha: 0.28 - 0.18 * settled),
    );
    canvas.restore();
    if (t > 0.1 && row < field.rows) {
      canvas.drawRect(
        Rect.fromLTWH(cursor, rowTop + 1, 4, _CodeField.rowHeight - 2),
        Paint()..color = flash,
      );
    }

    final wake = _ease(splashPhase(t, 1.25, 2));
    if (wake <= 0) return;
    final side = math.min(size.width * 0.84, 360.0);
    final otter = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.43),
      width: side,
      height: side,
    );
    final pulse = 1 + 0.6 * math.sin(math.pi * splashPhase(t, 1.6, 2.5));
    _drawImage(
      canvas,
      splash.logo,
      otter,
      accent.withValues(alpha: 0.16 * wake * pulse),
      blur: 9,
    );
    // 筆畫先鋪一層淡底把字縫連起來，再讓筆畫裡的字亮起來。
    _drawImage(
      canvas,
      splash.logo,
      otter,
      accent.withValues(alpha: 0.34 * wake),
    );
    // 先裁到輪廓圖裡面：dstIn 只管它蓋到的地方，外面的字會漏出來。
    // 往內多收兩點，圖的邊緣落在半個像素上時擦不乾淨，會留一條細線；
    // 輪廓圖四周本來就是空的，裁不到水獺。
    canvas
      ..save()
      ..clipRect(otter.deflate(2))
      ..saveLayer(otter, Paint());
    _drawImage(canvas, field.image, screen, flash.withValues(alpha: wake));
    canvas
      ..drawImageRect(
        splash.logo,
        Rect.fromLTWH(
          0,
          0,
          splash.logo.width.toDouble(),
          splash.logo.height.toDouble(),
        ),
        otter,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.dstIn,
      )
      ..restore()
      ..restore();

    final shown = _ease(splashPhase(t, 1.9, 2.5));
    if (shown <= 0) return;
    final title = TextPainter(
      text: TextSpan(
        text: 'Holt',
        style: splash.titleStyle.copyWith(
          color: accent.withValues(alpha: shown),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    title.paint(
      canvas,
      Offset((size.width - title.width) / 2, otter.center.dy + side * 0.42),
    );
    title.dispose();
  }

  @override
  bool shouldRepaint(_CodeSplashPainter oldDelegate) =>
      oldDelegate.splash.seconds != splash.seconds ||
      oldDelegate.field != field ||
      oldDelegate.splash.accent != splash.accent;
}

/// 牆上的字：Holt 自己開屏那支檔案的一段，換行只是為了好讀。
const String _code = r'''
class _SplashScreenState extends State<SplashScreen> with
TickerProviderStateMixin { late AnimationController _logoCtrl; late
Animation<double> _logoScale; late Animation<double> _logoOpacity; late
Animation<Offset> _logoSlide; late AnimationController _textCtrl; late
AnimationController _starCtrl; late AnimationController _exitCtrl; late
Animation<double> _exitOpacity; static const double _sceneSeconds = 5; late
AnimationController _sceneCtrl; SplashStyle _scene = SplashStyle.classic;
late final DateTime _today = widget.today ?? DateTime.now(); late final
NewYearNumerals _numerals = NewYearNumerals.forDate(_today); late final
SolarTerm _term = widget.previewTerm ?? SolarTerm.current(_today); late
final bool _isTermDay = widget.previewTerm != null ||
SolarTerm.startingOn(_today) != null; late Listenable _animationListenable;
final List<_StarParticle> _particles = []; bool _navigationStarted = false;
bool _showLanguagePicker = false; bool _choosingLanguage = false; bool
_reduceMotion = false; String? _selectedLocale; @override void initState() {
super.initState(); _showLanguagePicker = widget.showLanguagePicker;
_selectedLocale = widget.showLanguagePicker ? L.locale : null;
_initAnimations(); _animationListenable = Listenable.merge([ _logoCtrl,
_textCtrl, _starCtrl, _sceneCtrl, _exitCtrl, ]); _generateParticles();
WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted)
_startSequence(); }); } void _initAnimations() { _logoCtrl =
AnimationController( vsync: this, duration: const Duration(milliseconds:
900), ); _logoSlide = Tween<Offset>( begin: const Offset(0, -0.15), end:
Offset.zero, ).animate(CurvedAnimation(parent: _logoCtrl, curve:
Curves.easeOutBack)); _logoScale = Tween<double>( begin: 0.8, end: 1.0,
).animate(CurvedAnimation(parent: _logoCtrl, curve: Curves.easeOutBack));
_logoOpacity = Tween<double>(begin: 0, end: 1).animate( CurvedAnimation(
parent: _logoCtrl, curve: const Interval(0, 0.6, curve: Curves.easeOut), ),
); _textCtrl = AnimationController( vsync: this, duration: const
Duration(milliseconds: 800), ); _starCtrl = AnimationController( vsync:
this, duration: const Duration(milliseconds: 1200), ); _sceneCtrl =
AnimationController( vsync: this, duration: Duration(milliseconds:
(_sceneSeconds * 1000).round()), ); _exitCtrl = AnimationController( vsync:
this, duration: const Duration(milliseconds: 500), ); _exitOpacity =
Tween<double>( begin: 1, end: 0, ).animate(CurvedAnimation(parent:
_exitCtrl, curve: Curves.easeIn)); } void _generateParticles() { final rng =
Random(); for (var i = 0; i < 12; i++) { final angle = (i / 12) * 2 * pi +
rng.nextDouble() * 0.5; final distance = 80.0 + rng.nextDouble() * 60;
_particles.add( _StarParticle( angle: angle, distance: distance, size: 2.2 +
rng.nextDouble() * 3.0, delay: rng.nextDouble() * 0.4, ), ); } }
Future<SplashStyle> _loadScene() async { final festival = _festivalScene();
try { final (style, followsFestivals) = await (
ThemeSettings.getSplashStyle(), ThemeSettings.getSplashFollowsFestivals(),
).wait.timeout(const Duration(seconds: 1)); return followsFestivals ?
festival ?? style : style; } catch (error) { debugPrint('Splash style
unavailable: $error'); return festival ?? SplashStyle.classic; } }
SplashStyle? _festivalScene() { if (isChristmas(_today)) return
SplashStyle.christmas; if (isNewYearsEve(_today) || isNewYearsDay(_today)) {
return SplashStyle.newYear; } return _isTermDay ? SplashStyle.solarTerm :
null; } int get _holdMilliseconds => switch (_scene) { SplashStyle.christmas
=> 1500, SplashStyle.newYear => isNewYearsEve(_today) ? 1500 : 2300,
SplashStyle.solarTerm => (_term.sceneSeconds * 1000).round() - 1500,
SplashStyle.classic => 400, }; Future<void> _startSequence() async { if
(_navigationStarted) return; final shouldChooseLanguage =
widget.showLanguagePicker || widget.previewStyle == null && await
UserSettings.shouldShowFirstLaunchLanguage() .timeout( const
Duration(seconds: 3), onTimeout: () { debugPrint( 'First-launch language
check timed out; continuing with ' 'the current locale.', ); return false;
}, ) .catchError((Object error, StackTrace stackTrace) {
debugPrint('First-launch language check failed: $error'); return false; });
''';
