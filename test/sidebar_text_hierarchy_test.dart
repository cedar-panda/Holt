import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/theme/theme_presets.dart';
import 'package:project_yanci/widgets/sidebar/sidebar_visual_tokens.dart';

void main() {
  double contrast(Color foreground, Color background) {
    final foregroundLuminance = foreground.computeLuminance();
    final backgroundLuminance = background.computeLuminance();
    final lighter = foregroundLuminance > backgroundLuminance
        ? foregroundLuminance
        : backgroundLuminance;
    final darker = foregroundLuminance > backgroundLuminance
        ? backgroundLuminance
        : foregroundLuminance;
    return (lighter + 0.05) / (darker + 0.05);
  }

  test('sidebar text hierarchy keeps every theme readable', () {
    final originalPreset = YanciTheme.presetId;
    addTearDown(() => YanciTheme.setPreset(originalPreset));

    for (final preset in <ThemePreset>[...presets, swallowPreset]) {
      YanciTheme.setPreset(preset.id);
      final surface = SidebarVisualTokens.panelSurface.withValues(alpha: 1);

      expect(
        contrast(SidebarVisualTokens.sectionTitle, surface),
        greaterThanOrEqualTo(4.6),
        reason: '${preset.id} section title',
      );
      expect(
        contrast(SidebarVisualTokens.itemTitle, surface),
        greaterThanOrEqualTo(7.5),
        reason: '${preset.id} item title',
      );
      expect(
        contrast(SidebarVisualTokens.itemSubtitle, surface),
        greaterThanOrEqualTo(4.8),
        reason: '${preset.id} item subtitle',
      );
    }
  });
}
