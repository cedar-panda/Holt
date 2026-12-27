import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart' show StandardMessageCodec;

/// 玻璃浮層：背景模糊＋半透明底色＋細描邊＋上緣一道高光。
/// 掉幀降級時（[lowPower]）不做模糊，改成較實的半透明底，樣子接近但便宜。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.borderRadius,
    required this.color,
    required this.borderColor,
    required this.highlightColor,
    this.blurSigma = 16,
    this.useNativeIosGlass = false,
    this.isDark,
    this.child,
  });

  /// 由粒子層的掉幀偵測設定；只會從 false 變 true，重啟後歸零。
  static final ValueNotifier<bool> lowPower = ValueNotifier<bool>(false);

  static const double _lowPowerMinAlpha = 0.86;
  static const double _highlightStop = 0.12;

  static bool get canUseNativeIosGlass =>
      !kIsWeb &&
      Platform.isIOS &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  final BorderRadius borderRadius;
  final Color color;
  final Color borderColor;
  final Color highlightColor;
  final double blurSigma;
  final bool useNativeIosGlass;
  final bool? isDark;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: lowPower,
      builder: (context, low, _) {
        final useNative = !low && useNativeIosGlass && canUseNativeIosGlass;
        final effectiveDark =
            isDark ??
            (ThemeData.estimateBrightnessForColor(color) == Brightness.dark);
        final surface = Container(
          decoration: BoxDecoration(
            color: low
                ? color.withValues(alpha: math.max(color.a, _lowPowerMinAlpha))
                : useNative
                ? color.withValues(alpha: math.min(color.a, 0.22))
                : color,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: 0.5),
          ),
          foregroundDecoration: highlightColor.a == 0
              ? null
              : BoxDecoration(
                  borderRadius: borderRadius,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      highlightColor,
                      highlightColor.withValues(alpha: 0),
                    ],
                    stops: const [0, _highlightStop],
                  ),
                ),
          child: child,
        );
        return ClipRRect(
          borderRadius: borderRadius,
          child: low
              ? surface
              : useNative
              ? Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: UiKitView(
                          key: ValueKey<String>(
                            'ios-glass-$effectiveDark-${borderRadius.topLeft.x.toStringAsFixed(1)}',
                          ),
                          viewType: 'com.yanci.holt/native_glass_view',
                          hitTestBehavior:
                              PlatformViewHitTestBehavior.transparent,
                          creationParams: <String, Object>{
                            'isDark': effectiveDark,
                            'cornerRadius': borderRadius.topLeft.x,
                          },
                          creationParamsCodec: const StandardMessageCodec(),
                        ),
                      ),
                    ),
                    surface,
                  ],
                )
              : BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: blurSigma,
                    sigmaY: blurSigma,
                  ),
                  child: surface,
                ),
        );
      },
    );
  }
}
