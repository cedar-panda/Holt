import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/screens/theme_workshop_screen.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/settings/theme_settings.dart';
import 'package:project_yanci/services/sky_constellation_service.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/theme/theme_presets.dart';
import 'package:project_yanci/widgets/ambient_particles.dart';
import 'package:project_yanci/widgets/ascii_effects.dart';
import 'package:project_yanci/widgets/holt_switch.dart';
import 'package:project_yanci/widgets/neural_field.dart';
import 'package:project_yanci/widgets/rain_painter.dart';
import 'package:project_yanci/widgets/starfield_painter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    YanciTheme.setPreset('ivory');
    YanciTheme.starEnabled = true;
    YanciTheme.starDensity = 12;
    YanciTheme.particleEffectOverride = null;
    YanciTheme.cloudStyle = 'soft';
    YanciTheme.skyConstellationsEnabled = false;
    YanciTheme.aquariumColorful = false;
  });

  test(
    'particle density uses the whole slider range without changing anchors',
    () {
      expect(AmbientParticleField.densityScaleFor(1), 0.4);
      expect(AmbientParticleField.densityScaleFor(12), 1.0);
      expect(AmbientParticleField.densityScaleFor(50), 1.6);
      expect(
        AmbientParticleField.densityScaleFor(6),
        lessThan(AmbientParticleField.densityScaleFor(12)),
      );
      expect(
        AmbientParticleField.densityScaleFor(30),
        greaterThan(AmbientParticleField.densityScaleFor(12)),
      );
    },
  );

  test('emoji rain keeps at most five unique graphemes', () {
    final emojis = YanciTheme.normalizeParticleEmojis('🦦🦦 🐾👨‍👩‍👧🍃🌙✨⭐');
    expect(emojis, ['🦦', '🐾', '👨‍👩‍👧', '🍃', '🌙']);
    expect(YanciTheme.normalizeParticleEmojis('   '), isEmpty);
  });

  test('cloud style persists and ignores unknown values', () async {
    expect(await ThemeSettings.getCloudStyle(), 'soft');
    await ThemeSettings.saveCloudStyle('hard');
    expect(await ThemeSettings.getCloudStyle(), 'hard');
    await ThemeSettings.saveCloudStyle('bogus');
    expect(await ThemeSettings.getCloudStyle(), 'hard');
  });

  test('sky constellation switch persists independently', () async {
    expect(await ThemeSettings.getSkyConstellationsEnabled(), isFalse);
    await ThemeSettings.saveSkyConstellationsEnabled(true);
    expect(await ThemeSettings.getSkyConstellationsEnabled(), isTrue);
  });

  test('constellation schedule stays stable for 20 to 45 minutes', () async {
    YanciTheme.particleEffectOverride = 'sky';
    YanciTheme.skyConstellationsEnabled = true;
    final now = DateTime(2026, 11, 6, 12);

    final first = await SkyConstellationService.current(
      now: now,
      random: Random(9),
    );
    final minutes = first.nextChangeAt.difference(now).inMinutes;
    expect(minutes, inInclusiveRange(20, 45));

    final second = await SkyConstellationService.current(
      now: now.add(const Duration(minutes: 10)),
      random: Random(1),
    );
    expect(second.pattern?.id, first.pattern?.id);
    expect(second.nextChangeAt, first.nextChangeAt);
  });

  test('constellation stays beside the celestial body in the top sky band', () {
    const size = Size(390, 844);
    for (final hour in <int>[0, 6, 12, 18]) {
      final at = DateTime(2026, 11, 7, hour);
      final body = SkyWidget.celestialBodyPosition(size, at);
      final bounds = SkyWidget.constellationBounds(size, at);

      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(size.width));
      expect(bounds.center.dy, lessThanOrEqualTo(size.height * .27));
      expect((bounds.center - body).distance, lessThan(150));
    }
  });

  test('dynamic sky context exists only for a visible constellation', () async {
    await L.setLocale('zh_TW');
    final next = DateTime.now().add(const Duration(minutes: 30));
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sky_constellation_current_v1': 'orion',
      'sky_constellation_next_change_v1': next.millisecondsSinceEpoch,
    });
    YanciTheme.particleEffectOverride = 'sky';
    YanciTheme.skyConstellationsEnabled = true;

    expect(await SkyConstellationService.dynamicPrompt(), contains('獵戶座'));

    YanciTheme.particleEffectOverride = 'rain';
    expect(await SkyConstellationService.dynamicPrompt(), isEmpty);
  });

  testWidgets('crisp clouds render through the sky effect', (tester) async {
    YanciTheme.setCloudStyle('hard');
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox.expand(child: AmbientParticleField(effect: 'sky')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SkyWidget), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sky paints the persisted constellation without motion', (
    tester,
  ) async {
    final next = DateTime.now().add(const Duration(minutes: 30));
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sky_constellation_current_v1': 'cassiopeia',
      'sky_constellation_next_change_v1': next.millisecondsSinceEpoch,
    });
    YanciTheme.particleEffectOverride = 'sky';
    YanciTheme.skyConstellationsEnabled = true;

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox.expand(child: AmbientParticleField(effect: 'sky')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const ValueKey('sky-constellation-cassiopeia')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('particles stay distinguishable from every theme background', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    for (final preset in presets) {
      YanciTheme.setPreset(preset.id);
      final bg = YanciTheme.particleBackdrop;
      final star = YanciTheme.starColor;
      expect(
        contrast(star.withValues(alpha: 1), bg),
        greaterThanOrEqualTo(YanciTheme.particleMinContrast - 0.01),
        reason: preset.id,
      );
      if (!preset.isDark) {
        expect(star.a, greaterThanOrEqualTo(0.5), reason: preset.id);
      }
    }
    YanciTheme.setPreset('ivory');
  });

  test('particleTone keeps the requested alpha', () {
    YanciTheme.setPreset('changan');
    final toned = YanciTheme.particleTone(
      const Color(0x40FFFFFF),
      minContrast: 1.5,
    );
    expect(toned.a, closeTo(0x40 / 255, 0.01));
    YanciTheme.setPreset('ivory');
  });

  test('new particle styles are registered', () {
    for (final id in ['gold', 'spark', 'sky', 'firework', 'emoji']) {
      expect(YanciTheme.particleEffectIds, contains(id));
    }
  });

  testWidgets('ambient particle field exposes every supported style', (
    tester,
  ) async {
    final expectedTypes = <String, Type>{
      'neural': NeuralFieldWidget,
      'stars': StarfieldWidget,
      'rain': RainWidget,
      'ripple': RippleParticleWidget,
      'ember': EmberParticleWidget,
      'dandelion': DandelionParticleWidget,
      'gold': GoldDustWidget,
      'spark': SparkBurstWidget,
      'sky': SkyWidget,
      'firework': FireworkWidget,
      'emoji': EmojiRainWidget,
      'ascii_heart': AsciiHeartWidget,
      'ascii_ecg': AsciiEcgWidget,
      'aquarium': AquariumWidget,
      'thread_chime': ThreadChimeWidget,
    };

    for (final entry in expectedTypes.entries) {
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox.expand(child: AmbientParticleField(effect: entry.key)),
        ),
      );
      await tester.pump();
      expect(find.byType(entry.value), findsOneWidget, reason: entry.key);
    }
  });

  testWidgets(
    'ambient particle field rebuilds when the selected style changes',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: SizedBox.expand(child: AmbientParticleField())),
      );
      await tester.pump();
      expect(find.byType(NeuralFieldWidget), findsOneWidget);

      YanciTheme.setParticleEffect('ember');
      await tester.pump();

      expect(find.byType(NeuralFieldWidget), findsNothing);
      expect(find.byType(EmberParticleWidget), findsOneWidget);
    },
  );

  testWidgets('theme workshop particle tabs persist the selected style', (
    tester,
  ) async {
    await L.setLocale('zh_TW');
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: ThemeWorkshopScreen()));
    await tester.pump();

    final particleContent = tester.widget<AnimatedCrossFade>(
      find.byKey(const ValueKey('theme-particle-section-content')),
    );
    expect(particleContent.crossFadeState, CrossFadeState.showFirst);
    await tester.tap(
      find.byKey(const ValueKey('theme-particle-section-toggle')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('particle-effect-tabs')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('particle-effect-neural')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('particle-effect-dandelion')),
      findsOneWidget,
    );
    // 一排三個：neural / rain / ripple 第一排，ember 起換到第二排。
    Offset center(String id) =>
        tester.getCenter(find.byKey(ValueKey('particle-effect-$id')));
    expect(center('rain').dy, center('neural').dy);
    expect(center('ripple').dy, center('neural').dy);
    expect(center('ember').dy, greaterThan(center('neural').dy));
    expect(center('dandelion').dy, center('ember').dy);
    // 工坊內直接顯示粒子層。
    expect(find.byType(AmbientParticleField), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('particle-effect-ember')));
    await tester.pump();
    // 按鍵動畫跑完才換粒子。
    await tester.pump(const Duration(milliseconds: 200));

    expect(YanciTheme.particleEffect, 'ember');
    expect(await ThemeSettings.getParticleEffect(), 'ember');
  });

  testWidgets('sky options expose and persist the constellation switch', (
    tester,
  ) async {
    await L.setLocale('zh_TW');
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: ThemeWorkshopScreen()));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('theme-particle-section-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('particle-effect-sky')));
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      find.byKey(const ValueKey('sky-constellations-switch')),
      findsOneWidget,
    );
    final switchFinder = find.byKey(
      const ValueKey('sky-constellations-switch'),
    );
    tester.widget<HoltSwitch>(switchFinder).onChanged!(true);
    await tester.pump(const Duration(milliseconds: 100));

    expect(YanciTheme.skyConstellationsEnabled, isTrue);
    expect(await ThemeSettings.getSkyConstellationsEnabled(), isTrue);
  });

  testWidgets('aquarium options switch to colorful and persist it', (
    tester,
  ) async {
    await L.setLocale('zh_TW');
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: ThemeWorkshopScreen()));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('theme-particle-section-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('particle-effect-aquarium')));
    await tester.pump(const Duration(milliseconds: 200));
    AquariumWidget tank() => tester.widget(find.byType(AquariumWidget));
    expect(tank().colorful, isFalse);

    await tester.tap(find.byKey(const ValueKey('aquarium-color-colorful')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tank().colorful, isTrue);
    expect(await ThemeSettings.getAquariumColorful(), isTrue);
  });

  testWidgets('avatar glow settings use a compact collapsible section', (
    tester,
  ) async {
    await L.setLocale('zh_TW');
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: ThemeWorkshopScreen()));
    await tester.pump();

    final toggle = find.byKey(
      const ValueKey('theme-avatar-glow-section-toggle'),
    );
    await tester.scrollUntilVisible(
      toggle,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('theme-chat-avatar-switch')).hitTestable(),
      findsNothing,
    );
    expect(tester.widget<Text>(find.text('頭像與流光')).style?.fontSize, 13);

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('theme-chat-avatar-switch')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('theme-particle-section-toggle')),
      findsOneWidget,
    );
  });

  testWidgets('bokeh is gone and old fog settings fall back to neural', (
    tester,
  ) async {
    await L.setLocale('zh_TW');
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    YanciTheme.particleEffectOverride = 'fog';
    expect(YanciTheme.particleEffect, 'neural');
    YanciTheme.particleEffectOverride = null;

    await tester.pumpWidget(const MaterialApp(home: ThemeWorkshopScreen()));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('theme-particle-section-toggle')),
    );
    await tester.pumpAndSettle();

    expect(find.text('流螢光斑'), findsNothing);
    expect(find.byKey(const ValueKey('particle-effect-fog')), findsNothing);
    expect(find.text('飛花'), findsOneWidget);
  });

  testWidgets('turning effects off removes the drawing, not just its motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: AmbientParticleField(effect: 'stars')),
    );
    expect(find.byType(StarfieldWidget), findsOneWidget);

    YanciTheme.setStarEnabled(false);
    await tester.pump();
    expect(find.byType(StarfieldWidget), findsNothing);

    YanciTheme.setStarEnabled(true);
    await tester.pump();
    expect(find.byType(StarfieldWidget), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
