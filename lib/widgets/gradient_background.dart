import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter, TileMode;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/background_preset.dart';
import '../services/background_foreground_service.dart';
import '../theme/app_theme.dart';

/// 歷史抽屜整片文字底下的模糊。
const double panelBackgroundBlur = 34;

enum YanciBackgroundScope { none, home, chat }

enum BackgroundTransitionDirection { leftToRight, rightToLeft }

class BackgroundSwipeTransition {
  const BackgroundSwipeTransition({
    this.leftPreset,
    this.rightPreset,
    this.progress = 0,
    this.onlineReady = true,
  });

  final BackgroundPreset? leftPreset;
  final BackgroundPreset? rightPreset;
  final double progress;
  final bool onlineReady;
}

/// 一天裡的光：06:00～18:00 保持主題原色，夜間才逐漸偏冷。
/// 每個關鍵點是（小時, 顏色含透明度），中間線性過渡。
const List<(double, Color)> _dayLightKeys = <(double, Color)>[
  (0, Color(0x121B2540)),
  (6, Color(0x00FFFFFF)),
  (18, Color(0x00FFFFFF)),
  (21, Color(0x121B2540)),
  (24, Color(0x121B2540)),
];

Color timeOfDayTint(DateTime now) {
  final hour = now.hour + now.minute / 60;
  for (var i = 0; i < _dayLightKeys.length - 1; i++) {
    final (start, from) = _dayLightKeys[i];
    final (end, to) = _dayLightKeys[i + 1];
    if (hour <= end) {
      return Color.lerp(from, to, (hour - start) / (end - start))!;
    }
  }
  return _dayLightKeys.last.$2;
}

/// 全 app 共用的漸變背景（以 2-stop 浮點解析漸變避免多段 LUT 色帶）
class GradientBackground extends StatelessWidget {
  final Widget child;
  final YanciBackgroundScope scope;
  final BackgroundPreset? presetOverride;
  final ChatBubblePalette? chatPaletteOverride;
  final BackgroundForegroundPalette? foregroundOverride;
  final BackgroundTransitionDirection transitionDirection;
  final int transitionRevision;
  final Duration transitionDuration;

  /// 自訂背景退到後面：失焦並罩上主題底色，讓照主題配色的頁面疊上來。
  /// 圖不整張拿掉，深色圖配淺色主題時才不會一下全白。
  final bool customBackgroundVeiled;

  /// 退到後面時要不要罩主題底色；false＝只模糊，圖原本的顏色留著。
  final bool customBackgroundVeilTinted;
  final ValueListenable<BackgroundSwipeTransition>? swipeTransition;

  const GradientBackground({
    super.key,
    required this.child,
    this.scope = YanciBackgroundScope.none,
    this.presetOverride,
    this.chatPaletteOverride,
    this.foregroundOverride,
    this.transitionDirection = BackgroundTransitionDirection.rightToLeft,
    this.transitionRevision = 0,
    this.transitionDuration = const Duration(seconds: 1),
    this.customBackgroundVeiled = false,
    this.customBackgroundVeilTinted = true,
    this.swipeTransition,
  });

  /// 比分頁內容（520ms）再慢一點：亮度變化放緩，眼睛才跟得上。
  static const Duration _veilDuration = Duration(milliseconds: 720);

  @override
  Widget build(BuildContext context) {
    // 光隨時間：把一層很淡的時段色調進漸變底色（不加圖層、不動自訂背景圖）。
    final tint = timeOfDayTint(DateTime.now());
    final base = YanciTheme.backgroundGradient
        .map((color) => Color.alphaBlend(tint, color))
        .toList(growable: false);
    const baseStops = <double>[0.0, 0.35, 0.65, 1.0];

    final customBackground = scope == YanciBackgroundScope.home
        ? swipeTransition != null
              ? _SwipeDrivenBackgroundTransition(transition: swipeTransition!)
              : _FeatheredBackgroundTransition(
                  preset: presetOverride,
                  direction: transitionDirection,
                  revision: transitionRevision,
                  duration: transitionDuration,
                )
        : _backgroundImage(scope, presetOverride);

    final surface = CustomPaint(
      painter: _AnalyticalGradientPainter(colors: base, stops: baseStops),
      child: Stack(
        fit: StackFit.expand,
        children: [
          customBackground,
          if (scope == YanciBackgroundScope.home)
            AnimatedOpacity(
              key: const ValueKey('custom-background-veil'),
              opacity: customBackgroundVeiled ? 1 : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : _veilDuration,
              curve: Curves.easeInOut,
              child: _BackgroundVeil(
                preset: presetOverride,
                colors: customBackgroundVeilTinted ? base : const <Color>[],
                stops: baseStops,
              ),
            ),
          child,
        ],
      ),
    );
    // Keep the inherited scope mounted for the whole chat page, including
    // windows without a bound background. Chat bubbles depend on this scope;
    // conditionally removing the inherited widget while descendants are
    // rebuilding can trigger Flutter's `_dependents.isEmpty` assertion.
    if (scope == YanciBackgroundScope.chat) {
      return ChatBackgroundPresetScope(
        preset: presetOverride,
        palette: chatPaletteOverride,
        foreground: foregroundOverride,
        child: _ChatBackdropAnchor(child: surface),
      );
    }
    return surface;
  }
}

/// 罩在首頁自訂背景上的那層：同一張圖的重模糊，再蓋主題底色
/// （[colors] 空的就不蓋）。進出只動透明度，模糊不重烤。
class _BackgroundVeil extends StatelessWidget {
  const _BackgroundVeil({
    required this.preset,
    required this.colors,
    required this.stops,
  });

  /// 主題底色蓋多濃。照主題配的字要讀得清楚，又要留一點原圖的明暗。
  static const double _themeAlpha = 0.86;

  /// 作者定案：糊到剛好還認得出是同一張圖，切頁才像原圖往後退。
  static const double _minBlur = 10;

  final BackgroundPreset? preset;
  final List<Color> colors;
  final List<double> stops;

  @override
  Widget build(BuildContext context) {
    final preset = this.preset;
    final file = File(preset?.homePath ?? '');
    if (preset == null || preset.homePath.isEmpty || !file.existsSync()) {
      return const SizedBox.shrink();
    }
    return CustomPaint(
      foregroundPainter: colors.isEmpty
          ? null
          : _AnalyticalGradientPainter(
              colors: [
                for (final color in colors)
                  color.withValues(alpha: color.a * _themeAlpha),
              ],
              stops: stops,
            ),
      child: LayoutBuilder(
        builder: (context, constraints) => _BakedBlurBackground(
          file: file,
          scale: preset.homeScale,
          offsetX: preset.homeOffsetX,
          offsetY: preset.homeOffsetY,
          // 首頁自己調得更糊時跟著它，切過去不會反而變清楚。
          blur: max(preset.homeBlur, _minBlur),
          size: constraints.biggest,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          // 還沒烤好就先只有主題底色罩在原圖上。
          live: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// 滑動角色卡時的背景過渡：手勢進度直接驅動方向羽化與模糊。
class _SwipeDrivenBackgroundTransition extends StatelessWidget {
  const _SwipeDrivenBackgroundTransition({required this.transition});

  final ValueListenable<BackgroundSwipeTransition> transition;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BackgroundSwipeTransition>(
      valueListenable: transition,
      builder: (context, frame, _) {
        final progress = frame.progress.clamp(0.0, 1.0);
        final settled = progress <= .001 || progress >= .999;
        final settledPreset = progress < .5
            ? frame.leftPreset
            : frame.rightPreset;
        if (MediaQuery.disableAnimationsOf(context)) {
          return _backgroundImage(YanciBackgroundScope.home, settledPreset);
        }
        if (settled && frame.onlineReady) {
          return _backgroundImage(YanciBackgroundScope.home, settledPreset);
        }

        final left = _backgroundImage(
          YanciBackgroundScope.home,
          frame.leftPreset,
        );
        final right = _backgroundImage(
          YanciBackgroundScope.home,
          frame.rightPreset,
        );
        final hasLeftImage = left is! SizedBox;
        final hasRightImage = right is! SizedBox;

        // Full-screen crossfade keeps both backgrounds spatially stable while
        // the user's finger controls the handoff. Blur peaks at mid-swipe.
        final curvedProgress = Curves.easeInOutCubic.transform(progress);
        final swipeBlur = (pow(sin(pi * progress), 0.75) * 10).toDouble();
        // Blur belongs only to the swipe itself. Once the carousel reaches
        // either endpoint it must keep resolving toward zero; reintroducing a
        // dwell blur here causes a clear -> blurred -> clear flash.
        final targetBlur = swipeBlur;

        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: targetBlur),
          duration: settled ? const Duration(milliseconds: 280) : Duration.zero,
          curve: Curves.easeOutCubic,
          builder: (context, blur, child) => Positioned.fill(
            child: ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: blur,
                  sigmaY: blur,
                  tileMode: TileMode.clamp,
                ),
                child: child,
              ),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Keep the outgoing image opaque beneath the incoming one.
              // Fading both layers exposes the theme gradient mid-swipe.
              Opacity(
                opacity: hasLeftImage && hasRightImage ? 1 : 1 - curvedProgress,
                child: left,
              ),
              Opacity(opacity: curvedProgress, child: right),
            ],
          ),
        );
      },
    );
  }
}

/// 背景圖的解碼尺寸只在這裡算：預先載入時尺寸差一點就是另一張圖，等於白載。
ImageProvider backgroundImageProvider(
  File file, {
  required double height,
  required double devicePixelRatio,
  required double scale,
}) => ResizeImage(
  FileImage(file),
  height: (height * devicePixelRatio * scale.clamp(1.0, 2.0)).ceil(),
  allowUpscaling: false,
);

/// 開窗前把聊天背景會用到的圖都備好：底圖、模糊底圖、輸入框那層模糊。
/// 留到開窗後才做，解碼和烘焙會跟轉場動畫搶同一段時間。
Future<void> prepareChatBackgroundImages(
  BuildContext context,
  BackgroundPreset preset,
) async {
  final file = File(preset.chatPath);
  if (!file.existsSync()) return;
  final size = MediaQuery.sizeOf(context);
  final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
  await precacheImage(
    backgroundImageProvider(
      file,
      height: size.height,
      devicePixelRatio: devicePixelRatio,
      scale: preset.chatScale,
    ),
    context,
    // 圖壞了聊天頁自己會退回主題底色，這裡不用再報一次。
    onError: (_, _) {},
  );
  final blurs = <double>{
    if (preset.chatBlur > 0.01) preset.chatBlur,
    ChatBackdropBlur.blurFor(preset),
  };
  for (final blur in blurs) {
    await _BlurBake(
      file: file,
      scale: preset.chatScale,
      offsetX: preset.chatOffsetX,
      offsetY: preset.chatOffsetY,
      blur: blur,
      size: size,
      devicePixelRatio: devicePixelRatio,
    ).bake();
  }
}

Widget _backgroundImage(YanciBackgroundScope scope, BackgroundPreset? preset) {
  final path = switch (scope) {
    // Home and chat images share the same character binding. Without a
    // binding, keep the selected theme gradient instead of leaking the
    // globally active image set into every character.
    YanciBackgroundScope.home => preset?.homePath ?? '',
    YanciBackgroundScope.chat => preset?.chatPath ?? '',
    YanciBackgroundScope.none => '',
  };
  if (path.isEmpty) return const SizedBox.shrink();
  final file = File(path);
  if (!file.existsSync()) return const SizedBox.shrink();

  final scale = switch (scope) {
    YanciBackgroundScope.home =>
      preset?.homeScale ?? YanciTheme.homeBackgroundImageScale,
    YanciBackgroundScope.chat =>
      preset?.chatScale ?? YanciTheme.chatBackgroundImageScale,
    YanciBackgroundScope.none => 1.0,
  };
  final offsetX = switch (scope) {
    YanciBackgroundScope.home =>
      preset?.homeOffsetX ?? YanciTheme.homeBackgroundImageOffsetX,
    YanciBackgroundScope.chat =>
      preset?.chatOffsetX ?? YanciTheme.chatBackgroundImageOffsetX,
    YanciBackgroundScope.none => 0.0,
  };
  final offsetY = switch (scope) {
    YanciBackgroundScope.home =>
      preset?.homeOffsetY ?? YanciTheme.homeBackgroundImageOffsetY,
    YanciBackgroundScope.chat =>
      preset?.chatOffsetY ?? YanciTheme.chatBackgroundImageOffsetY,
    YanciBackgroundScope.none => 0.0,
  };
  final blur = switch (scope) {
    YanciBackgroundScope.home =>
      preset?.homeBlur ?? YanciTheme.homeBackgroundImageBlur,
    YanciBackgroundScope.chat =>
      preset?.chatBlur ?? YanciTheme.chatBackgroundImageBlur,
    YanciBackgroundScope.none => 0.0,
  };

  final image = LayoutBuilder(
    builder: (context, constraints) {
      final provider = backgroundImageProvider(
        file,
        height: constraints.maxHeight,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        scale: scale,
      );
      return Transform.translate(
        offset: Offset(
          offsetX.clamp(-0.5, 0.5).toDouble() * constraints.maxWidth,
          offsetY.clamp(-0.5, 0.5).toDouble() * constraints.maxHeight,
        ),
        child: Transform.scale(
          scale: scale.clamp(0.8, 2.0).toDouble(),
          child: Image(
            image: provider,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
            gaplessPlayback: true,
            isAntiAlias: true,
          ),
        ),
      );
    },
  );
  if (blur <= 0.01) {
    return RepaintBoundary(child: ClipRect(child: image));
  }
  final live = ImageFiltered(
    imageFilter: ImageFilter.blur(
      sigmaX: blur.clamp(0.0, 20.0).toDouble(),
      sigmaY: blur.clamp(0.0, 20.0).toDouble(),
      tileMode: TileMode.clamp,
    ),
    child: image,
  );
  return RepaintBoundary(
    child: ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) => _BakedBlurBackground(
          file: file,
          scale: scale,
          offsetX: offsetX,
          offsetY: offsetY,
          blur: blur,
          size: constraints.biggest,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          live: live,
        ),
      ),
    ),
  );
}

/// 一張預烘焙模糊背景的參數。結果放在共用快取，畫面還沒開也能先烤好。
class _BlurBake {
  const _BlurBake({
    required this.file,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
    required this.blur,
    required this.size,
    required this.devicePixelRatio,
  });

  final File file;
  final double scale;
  final double offsetX;
  final double offsetY;
  final double blur;
  final Size size;
  final double devicePixelRatio;

  /// 滑桿最多到 20；面板的底可以更糊。
  static const double _maxBlur = 40;

  /// sigma ≥ 這個值時用半解析度烘焙：模糊後沒有細節，肉眼看不出差別。
  static const double _halfResolutionMinBlur = 3;

  /// 最多保留幾張烘焙結果（首頁／首頁卡片／聊天／聊天浮層，再加換角色時的下一組）。
  static const int _cacheLimit = 8;
  static final Map<String, ui.Image> _cache = <String, ui.Image>{};
  static final Map<String, Future<void>> _baking = <String, Future<void>>{};

  /// 回傳一份 clone，由呼叫方釋放。
  static ui.Image? cached(String key) {
    final image = _cache.remove(key);
    if (image == null) return null;
    _cache[key] = image; // 移到最新（LRU）
    return image.clone();
  }

  /// 同一張正在烤就等它，不重複解碼。
  Future<void> bake() {
    final key = this.key;
    if (_cache.containsKey(key)) return Future<void>.value();
    return _baking[key] ??= _bakeInto(
      key,
    ).whenComplete(() => unawaited(_baking.remove(key)));
  }

  Future<void> _bakeInto(String key) async {
    _cache[key] = await _render();
    while (_cache.length > _cacheLimit) {
      _cache.remove(_cache.keys.first)?.dispose();
    }
  }

  String get key {
    var modified = 0;
    try {
      modified = file.lastModifiedSync().millisecondsSinceEpoch;
    } catch (_) {
      // 讀不到修改時間時只用路徑與參數當 key。
    }
    return <Object>[
      file.path,
      modified,
      scale,
      offsetX,
      offsetY,
      blur,
      size.width,
      size.height,
      devicePixelRatio,
    ].join('|');
  }

  /// 重現 `_backgroundImage` 的版面：cover → 以中心縮放 → 位移 → 模糊。
  /// 全部在物理像素座標下畫，模糊 sigma 同步換算，不依賴畫布矩陣。
  Future<ui.Image> _render() async {
    final w = size.width;
    final h = size.height;
    final dpr = devicePixelRatio;
    final resolution = blur >= _halfResolutionMinBlur ? 0.5 : 1.0;
    final k = dpr * resolution;
    final pixelWidth = max(1, (w * k).round());
    final pixelHeight = max(1, (h * k).round());

    final bytes = await file.readAsBytes();
    final decodeHeight = (h * dpr * scale.clamp(1.0, 2.0)).ceil();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetHeight: decodeHeight,
      allowUpscaling: false,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    final source = frame.image;
    try {
      final imageSize = Size(source.width.toDouble(), source.height.toDouble());
      final box = Offset.zero & Size(w, h);
      final fitted = applyBoxFit(BoxFit.cover, imageSize, box.size);
      final sourceRect = Alignment.center.inscribe(
        fitted.source,
        Offset.zero & imageSize,
      );
      final fittedRect = Alignment.center.inscribe(fitted.destination, box);
      final s = scale.clamp(0.8, 2.0).toDouble();
      final c = box.center;
      final shift = Offset(
        offsetX.clamp(-0.5, 0.5).toDouble() * w,
        offsetY.clamp(-0.5, 0.5).toDouble() * h,
      );
      final logicalRect = Rect.fromLTRB(
        c.dx + (fittedRect.left - c.dx) * s,
        c.dy + (fittedRect.top - c.dy) * s,
        c.dx + (fittedRect.right - c.dx) * s,
        c.dy + (fittedRect.bottom - c.dy) * s,
      ).shift(shift);
      final pixelRect = Rect.fromLTRB(
        logicalRect.left * k,
        logicalRect.top * k,
        logicalRect.right * k,
        logicalRect.bottom * k,
      );
      final sigma = blur.clamp(0.0, _maxBlur).toDouble() * k;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Offset.zero & Size(pixelWidth.toDouble(), pixelHeight.toDouble()),
      );
      canvas.saveLayer(
        null,
        Paint()
          ..imageFilter = ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
      );
      canvas.drawImageRect(
        source,
        sourceRect,
        pixelRect,
        Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true,
      );
      canvas.restore();
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(pixelWidth, pixelHeight);
      } finally {
        picture.dispose();
      }
    } finally {
      source.dispose();
    }
  }
}

/// 靜態背景圖的模糊預烘焙。
///
/// Impeller 沒有 raster cache：粒子或串流每刷一幀，`ImageFiltered` 的全螢幕
/// 模糊就重算一次。這裡在背景／模糊參數改變時把結果畫成一張圖，之後每幀只
/// 貼圖。烘焙完成前（或拖動滑桿時）先顯示即時模糊，不會閃白。
class _BakedBlurBackground extends StatefulWidget {
  const _BakedBlurBackground({
    required this.file,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
    required this.blur,
    required this.size,
    required this.devicePixelRatio,
    required this.live,
  });

  final File file;
  final double scale;
  final double offsetX;
  final double offsetY;
  final double blur;
  final Size size;
  final double devicePixelRatio;
  final Widget live;

  @override
  State<_BakedBlurBackground> createState() => _BakedBlurBackgroundState();
}

class _BakedBlurBackgroundState extends State<_BakedBlurBackground> {
  /// 參數停止變動多久後才烘焙（拖滑桿時只顯示即時模糊）。
  static const Duration _bakeDebounce = Duration(milliseconds: 250);

  ui.Image? _image;
  String? _imageKey;
  String? _pendingKey;
  Timer? _timer;

  _BlurBake get _spec => _BlurBake(
    file: widget.file,
    scale: widget.scale,
    offsetX: widget.offsetX,
    offsetY: widget.offsetY,
    blur: widget.blur,
    size: widget.size,
    devicePixelRatio: widget.devicePixelRatio,
  );

  @override
  void initState() {
    super.initState();
    _schedule(debounce: false, rebuild: false);
  }

  @override
  void didUpdateWidget(_BakedBlurBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    final key = _spec.key;
    if (key != _imageKey && key != _pendingKey) {
      // didUpdateWidget 之後一定會 build，不需要 setState。
      _schedule(debounce: true, rebuild: false);
    }
  }

  void _schedule({required bool debounce, required bool rebuild}) {
    final spec = _spec;
    final key = spec.key;
    _pendingKey = key;
    _timer?.cancel();
    final cached = _BlurBake.cached(key);
    if (cached != null) {
      _pendingKey = null;
      _show(key, cached, rebuild: rebuild);
      return;
    }
    if (widget.size.isEmpty || !widget.size.isFinite) return;
    _timer = Timer(
      debounce ? _bakeDebounce : Duration.zero,
      () => unawaited(_bake(spec, key)),
    );
  }

  Future<void> _bake(_BlurBake spec, String key) async {
    try {
      await spec.bake();
      if (!mounted || _pendingKey != key) return;
      final baked = _BlurBake.cached(key);
      if (baked == null) return;
      _pendingKey = null;
      _show(key, baked, rebuild: true);
    } catch (error) {
      // 烘焙失敗就維持即時模糊，畫面不受影響。
      debugPrint('Background blur bake failed: $error');
    }
  }

  void _show(String key, ui.Image image, {required bool rebuild}) {
    final previous = _image;
    _image = image;
    _imageKey = key;
    if (rebuild && mounted) setState(() {});
    previous?.dispose();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null || _imageKey != _spec.key) return widget.live;
    // RawImage 不管理 ui.Image 生命週期；State 持有這份 clone，並在替換或
    // dispose 時釋放。不要在 build 裡再次 clone，否則每次重建都會漏掉
    // 一個 GPU image handle。
    return RawImage(
      image: image,
      width: widget.size.width,
      height: widget.size.height,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// 把一張已預烘焙的全螢幕背景，依螢幕座標裁成卡片內的局部模糊。
///
/// 此元件與首頁背景共用 [_BakedBlurBackground] 的 LRU；每幀只移動／裁切
/// 已完成的 ui.Image，不使用 BackdropFilter 或 ImageFiltered 即時模糊。
class BakedCardRegionBlur extends StatelessWidget {
  const BakedCardRegionBlur({
    super.key,
    required this.file,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
    required this.blur,
    required this.viewportSize,
    required this.regionOffset,
    required this.devicePixelRatio,
    required this.overlayColor,
  });

  final File file;
  final double scale;
  final double offsetX;
  final double offsetY;
  final double blur;
  final Size viewportSize;
  final Offset regionOffset;
  final double devicePixelRatio;
  final Color overlayColor;

  @override
  Widget build(BuildContext context) {
    if (viewportSize.isEmpty || !viewportSize.isFinite || !file.existsSync()) {
      return ColoredBox(color: overlayColor);
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: viewportSize.width,
            maxWidth: viewportSize.width,
            minHeight: viewportSize.height,
            maxHeight: viewportSize.height,
            child: Transform.translate(
              offset: -regionOffset,
              child: SizedBox.fromSize(
                size: viewportSize,
                child: _BakedBlurBackground(
                  file: file,
                  scale: scale,
                  offsetX: offsetX,
                  offsetY: offsetY,
                  blur: blur,
                  size: viewportSize,
                  devicePixelRatio: devicePixelRatio,
                  live: const SizedBox.expand(),
                ),
              ),
            ),
          ),
          ColoredBox(color: overlayColor),
        ],
      ),
    );
  }
}

/// 標出聊天背景鋪滿的那一塊，浮層用它換算自己蓋住背景的哪個位置。
class _ChatBackdropAnchor extends SingleChildRenderObjectWidget {
  const _ChatBackdropAnchor({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderChatBackdropAnchor();
}

class _RenderChatBackdropAnchor extends RenderProxyBox {}

/// 聊天頁浮層（輸入框、Thinking 膠囊與面板）的底：自訂背景在這個位置的模糊
/// 切片，再疊一層 [tint] 保證字讀得清楚。
///
/// 模糊只烘焙一次，之後每幀只貼圖；鍵盤升起、輸入框變高時切片跟著位置走。
class ChatBackdropBlur extends StatelessWidget {
  const ChatBackdropBlur({
    super.key,
    required this.preset,
    required this.tint,
    this.tintAlpha = 0.62,
    this.pinnedToBottom = false,
  });

  static const double _minBlur = 18;

  static double blurFor(BackgroundPreset preset) =>
      max(preset.chatBlur, _minBlur);

  final BackgroundPreset preset;
  final Color tint;

  /// 底色的濃度：背景圖局部比整體亮或暗很多時，字仍要有對比。
  final double tintAlpha;

  /// 底部面板在另一個路由裡，永遠貼齊螢幕底，直接對齊底邊就好。
  final bool pinnedToBottom;

  @override
  Widget build(BuildContext context) {
    final overlay = ColoredBox(color: tint.withValues(alpha: tintAlpha));
    final file = File(preset.chatPath);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, _) {
          final anchor = pinnedToBottom
              ? null
              : context
                    .findAncestorRenderObjectOfType<
                      _RenderChatBackdropAnchor
                    >();
          final viewport =
              anchor?.constraints.biggest ?? MediaQuery.sizeOf(context);
          final image = _BakedBlurBackground(
            file: file,
            scale: preset.chatScale,
            offsetX: preset.chatOffsetX,
            offsetY: preset.chatOffsetY,
            blur: blurFor(preset),
            size: viewport,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            live: const SizedBox.expand(),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              if (pinnedToBottom)
                ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.bottomCenter,
                    minWidth: viewport.width,
                    maxWidth: viewport.width,
                    minHeight: viewport.height,
                    maxHeight: viewport.height,
                    child: image,
                  ),
                )
              else
                _BackdropSlice(
                  anchor: anchor,
                  viewport: viewport,
                  child: image,
                ),
              overlay,
            ],
          );
        },
      ),
    );
  }
}

class _BackdropSlice extends SingleChildRenderObjectWidget {
  const _BackdropSlice({
    required this.anchor,
    required this.viewport,
    required super.child,
  });

  final RenderBox? anchor;
  final Size viewport;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBackdropSlice(anchor, viewport);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBackdropSlice renderObject,
  ) {
    renderObject
      ..anchor = anchor
      ..viewport = viewport;
  }
}

/// 畫的當下才量自己在背景上的位置，所以跟手、不必先畫一幀再修正。
class _RenderBackdropSlice extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderBackdropSlice(this._anchor, this._viewport);

  RenderBox? _anchor;
  set anchor(RenderBox? value) {
    if (identical(value, _anchor)) return;
    _anchor = value;
    markNeedsPaint();
  }

  Size _viewport;
  set viewport(Size value) {
    if (value == _viewport) return;
    _viewport = value;
    markNeedsLayout();
  }

  Offset _paintedOrigin = Offset.zero;
  bool _watching = false;

  Offset _origin() => localToGlobal(Offset.zero, ancestor: _anchor);

  @override
  void performLayout() {
    size = constraints.biggest;
    child?.layout(BoxConstraints.tight(_viewport));
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.translateByDouble(-_paintedOrigin.dx, -_paintedOrigin.dy, 0, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    _paintedOrigin = _origin();
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(child, offset - _paintedOrigin),
    );
    _watch();
  }

  /// 上層若有 RepaintBoundary，只移動圖層不會叫這裡重畫；每次真的有新畫面時
  /// 核對一次位置。不主動要求新的一幀，畫面靜止時不耗電。
  void _watch() {
    if (_watching) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!attached || (_anchor != null && !_anchor!.attached)) return;
      if (_origin() != _paintedOrigin) markNeedsPaint();
      _watch();
    });
  }
}

class _FeatheredBackgroundTransition extends StatefulWidget {
  const _FeatheredBackgroundTransition({
    required this.preset,
    required this.direction,
    required this.revision,
    required this.duration,
  });

  final BackgroundPreset? preset;
  final BackgroundTransitionDirection direction;
  final int revision;
  final Duration duration;

  @override
  State<_FeatheredBackgroundTransition> createState() =>
      _FeatheredBackgroundTransitionState();
}

class _FeatheredBackgroundTransitionState
    extends State<_FeatheredBackgroundTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  BackgroundPreset? _previous;
  BackgroundPreset? _current;
  late BackgroundTransitionDirection _direction;

  @override
  void initState() {
    super.initState();
    _current = widget.preset;
    _direction = widget.direction;
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(_FeatheredBackgroundTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    if (oldWidget.revision != widget.revision) {
      _previous = _current;
      _current = widget.preset;
      _direction = widget.direction;
      _controller.forward(from: 0);
      return;
    }
    if (!_samePreset(_current, widget.preset)) {
      // Initial/theme refreshes are not caused by a carousel gesture.
      _previous = null;
      _current = widget.preset;
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return _backgroundImage(YanciBackgroundScope.home, _current);
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final progress = Curves.easeInOutCubic.transform(_controller.value);
        if (progress >= .999) {
          return _backgroundImage(YanciBackgroundScope.home, _current);
        }
        if (progress <= .001) {
          return _backgroundImage(YanciBackgroundScope.home, _previous);
        }

        final blur = sin(pi * progress) * 7;
        final previous = _backgroundImage(YanciBackgroundScope.home, _previous);
        final current = _backgroundImage(YanciBackgroundScope.home, _current);
        final currentHasImage = _hasHomeBackground(_current);
        final incomingFromRight =
            _direction == BackgroundTransitionDirection.rightToLeft;
        final incoming = FractionalTranslation(
          translation: Offset(
            (incomingFromRight ? 1 : -1) * .035 * (1 - progress),
            0,
          ),
          child: _FeatheredReveal(
            progress: progress,
            direction: _direction,
            child: current,
          ),
        );
        final outgoing = !currentHasImage
            ? _FeatheredReveal(
                progress: 1 - progress,
                direction: _opposite(_direction),
                child: previous,
              )
            : previous;

        return Positioned.fill(
          child: ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[outgoing, if (currentHasImage) incoming],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FeatheredReveal extends StatelessWidget {
  const _FeatheredReveal({
    required this.progress,
    required this.direction,
    required this.child,
  });

  final double progress;
  final BackgroundTransitionDirection direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final value = progress.clamp(0.0, 1.0);
    const feather = .14;
    final boundary = direction == BackgroundTransitionDirection.rightToLeft
        ? 1 - value
        : value;
    final low = (boundary - feather / 2).clamp(0.0, 1.0);
    final high = (boundary + feather / 2).clamp(0.0, 1.0);
    final fromRight = direction == BackgroundTransitionDirection.rightToLeft;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: fromRight
            ? const <Color>[
                Colors.transparent,
                Colors.transparent,
                Colors.white,
                Colors.white,
              ]
            : const <Color>[
                Colors.white,
                Colors.white,
                Colors.transparent,
                Colors.transparent,
              ],
        stops: <double>[0, low, high, 1],
      ).createShader(bounds),
      child: child,
    );
  }
}

BackgroundTransitionDirection _opposite(
  BackgroundTransitionDirection direction,
) => direction == BackgroundTransitionDirection.rightToLeft
    ? BackgroundTransitionDirection.leftToRight
    : BackgroundTransitionDirection.rightToLeft;

bool _samePreset(BackgroundPreset? a, BackgroundPreset? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.slot == b.slot &&
      a.homePath == b.homePath &&
      a.homeScale == b.homeScale &&
      a.homeOffsetX == b.homeOffsetX &&
      a.homeOffsetY == b.homeOffsetY &&
      a.homeBlur == b.homeBlur;
}

bool _hasHomeBackground(BackgroundPreset? preset) {
  final path = preset?.homePath.trim() ?? '';
  return path.isNotEmpty && File(path).existsSync();
}

/// 自訂聊天背景時，浮在上面的小面板用的底色與字色（跟輸入框同一套）。
typedef ChatAdaptiveColors = ({Color surface, Color text});

class ChatBackgroundPresetScope extends InheritedWidget {
  final BackgroundPreset? preset;
  final ChatBubblePalette? palette;
  final BackgroundForegroundPalette? foreground;

  const ChatBackgroundPresetScope({
    super.key,
    required this.preset,
    this.palette,
    this.foreground,
    required super.child,
  });

  /// Adaptive foreground and bubble colors belong to the chat image only.
  /// A home-only image in the same preset must not tint a theme-backed chat.
  bool get hasCustomImage => _hasChatImage(preset);

  static bool _hasChatImage(BackgroundPreset? preset) {
    final path = preset?.chatPath.trim() ?? '';
    return path.isNotEmpty && File(path).existsSync();
  }

  ChatAdaptiveColors? get adaptiveColors => adaptiveColorsFor(preset, palette);

  /// null＝這個窗口沒有自訂背景，照主題色。
  static ChatAdaptiveColors? adaptiveColorsFor(
    BackgroundPreset? preset,
    ChatBubblePalette? palette,
  ) {
    if (!_hasChatImage(preset)) return null;
    final manualText = preset?.chatBubbleTextColor;
    return (
      surface: palette?.inputBarBg ?? YanciTheme.glassInputBg,
      text: manualText != null
          ? Color(manualText)
          : YanciTheme.bubbleColorOverride(
                  YanciTheme.presetId,
                  ThemeBubbleColorRole.textOnBubble,
                ) ??
                palette?.inputBarText ??
                YanciTheme.textOnBubble,
    );
  }

  static ChatBackgroundPresetScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBackgroundPresetScope>();

  static BackgroundPreset? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatBackgroundPresetScope>()
      ?.preset;

  @override
  bool updateShouldNotify(ChatBackgroundPresetScope oldWidget) =>
      oldWidget.preset != preset ||
      oldWidget.palette != palette ||
      oldWidget.foreground != foreground;
}

/// 將多段漸層拆成相鄰的 2-stop 漸層區段繪製：
/// iOS Impeller 對 2-stop LinearGradient 走逐像素浮點解析 shader，
/// 避免原本 13-stop 觸發 8-bit 1D 紋理查表（LUT）在淺色／深色柔和主題下產生橫向色帶。
class _AnalyticalGradientPainter extends CustomPainter {
  const _AnalyticalGradientPainter({required this.colors, required this.stops});

  final List<Color> colors;
  final List<double> stops;

  @override
  void paint(Canvas canvas, Size size) {
    if (colors.isEmpty || size.isEmpty) return;
    if (colors.length == 1) {
      canvas.drawRect(Offset.zero & size, Paint()..color = colors.first);
      return;
    }
    final paint = Paint()..isAntiAlias = false;
    final count = min(colors.length, stops.length);
    for (var i = 0; i < count - 1; i++) {
      final top = size.height * stops[i];
      final bottom = i == count - 2 ? size.height : size.height * stops[i + 1];
      if (bottom <= top) continue;
      final rect = Rect.fromLTRB(0, top, size.width, bottom);
      paint.shader = ui.Gradient.linear(
        Offset(0, top),
        Offset(0, bottom),
        <Color>[colors[i], colors[i + 1]],
      );
      canvas.drawRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AnalyticalGradientPainter oldDelegate) =>
      !listEquals(oldDelegate.colors, colors) ||
      !listEquals(oldDelegate.stops, stops);
}
