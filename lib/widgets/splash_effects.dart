import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 節日開屏背景的畫布；水獺在它的下半部，[SplashScreen] 負責對齊。
const Size splashSceneSize = Size(340, 410);

/// 節日開屏共用的光點：中心最亮，往外淡到透明。
void paintSplashGlow(
  Canvas canvas,
  Offset center,
  double radius,
  Color color,
  double alpha,
) => canvas.drawCircle(
  center,
  radius,
  Paint()
    ..shader = ui.Gradient.radial(center, radius, <Color>[
      color.withValues(alpha: alpha.clamp(0.0, 1.0)),
      color.withValues(alpha: 0),
    ]),
);

/// [now] 在 [begin] 到 [end] 之間走到哪，0～1。
double splashPhase(double now, double begin, double end) =>
    ((now - begin) / (end - begin)).clamp(0.0, 1.0);
