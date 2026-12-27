import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/widgets/neural_generation_box.dart';

void main() {
  testWidgets('image generation animation derives its colors from the theme', (
    tester,
  ) async {
    final originalPreset = YanciTheme.presetId;
    addTearDown(() => YanciTheme.setPreset(originalPreset));

    Future<(Color, Color)> pumpPreset(String presetId) async {
      YanciTheme.setPreset(presetId);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 180,
                child: NeuralGenerationBox(key: ValueKey<String>(presetId)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final customPaint = tester.widget<CustomPaint>(
        find.byKey(const ValueKey<String>('image-generation-neural-paint')),
      );
      final painter = customPaint.painter as dynamic;
      return (painter.lineColor as Color, painter.nodeColor as Color);
    }

    final changan = await pumpPreset('changan');
    expect(
      changan.$1,
      YanciTheme.particleTone(
        YanciTheme.accent.withValues(alpha: 1),
        minContrast: 2.6,
      ),
    );

    final nightlamp = await pumpPreset('nightlamp');
    expect(nightlamp, isNot(changan));
    expect(
      nightlamp.$2,
      YanciTheme.particleTone(
        YanciTheme.accentLight.withValues(alpha: 1),
        minContrast: 3.0,
      ),
    );
  });
}
