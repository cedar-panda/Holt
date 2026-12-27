// ignore_for_file: invalid_use_of_protected_member

part of 'theme_workshop_screen.dart';

extension _ThemeWorkshopAvatarGlow on _ThemeWorkshopScreenState {
  Future<void> _loadAvatarGlowSettings() async {
    final showAvatar = await UserSettings.getShowChatAvatar();
    final blend = await MoodGlowService.getBlend();
    UserPersona? persona;
    UserAvatarGlowConfig? config;
    var hasMultiplePersonas = false;
    try {
      persona = await UserPersonaService.selectedPersona();
      hasMultiplePersonas =
          (await UserPersonaService.listPersonas()).length >= 2;
      config = await UserAvatarGlowService.load(persona.id);
    } catch (error) {
      // Theme previews are also rendered in isolated widget-test and design
      // hosts where the app database is intentionally unavailable. Keep the
      // rest of Theme Workshop usable; the persona controls remain disabled.
      if (!error.toString().contains('databaseFactory not initialized')) {
        debugPrint('Unable to load user avatar glow settings: $error');
      }
    }
    if (!mounted) return;
    setState(() {
      _avatarGlowPersona = persona;
      _hasMultipleAvatarGlowPersonas = hasMultiplePersonas;
      _showChatAvatar = showAvatar;
      _avatarGlowConfig = config;
      if (config != null) _avatarGlowHsv = HSVColor.fromColor(config.color);
      _avatarGlowBlend = blend;
    });
  }

  /// 換一個身分來調流光；只換這張卡正在編輯的對象，不改「目前使用的身分」。
  Future<void> _pickAvatarGlowPersona() async {
    final personas = await UserPersonaService.listPersonas();
    if (!mounted || personas.length < 2) return;
    final picked = await showModalBottomSheet<UserPersona>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: YanciTheme.surfacePanel,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final persona in personas)
              ListTile(
                key: ValueKey('avatar-glow-persona-${persona.id}'),
                title: Text(
                  persona.displayName.trim().isEmpty
                      ? L.pick(en: 'Unnamed', zhTW: '未命名', zhCN: '未命名')
                      : persona.displayName.trim(),
                  style: TextStyle(color: YanciTheme.textPrimary),
                ),
                trailing: persona.id == _avatarGlowPersona?.id
                    ? Icon(Icons.check_rounded, color: YanciTheme.accent)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(persona),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final config = await UserAvatarGlowService.load(picked.id);
    if (!mounted) return;
    setState(() {
      _avatarGlowPersona = picked;
      _avatarGlowConfig = config;
      _avatarGlowHsv = HSVColor.fromColor(config.color);
    });
  }

  Future<void> _setAvatarVisible(bool value) async {
    setState(() => _showChatAvatar = value);
    await UserSettings.saveShowChatAvatar(value);
  }

  Future<void> _saveAvatarGlowConfig(
    UserAvatarGlowConfig next, {
    bool updateHsv = false,
  }) async {
    if (_savingAvatarGlow) return;
    setState(() => _savingAvatarGlow = true);
    try {
      final saved = await UserAvatarGlowService.save(next);
      if (!mounted) return;
      setState(() {
        _avatarGlowConfig = saved;
        if (updateHsv) _avatarGlowHsv = HSVColor.fromColor(saved.color);
      });
    } finally {
      if (mounted) setState(() => _savingAvatarGlow = false);
    }
  }

  Future<void> _setUserAvatarGlowEnabled(bool enabled) async {
    final config = _avatarGlowConfig;
    if (config == null) return;
    if (enabled && _showChatAvatar != true) {
      await UserSettings.saveShowChatAvatar(true);
      if (!mounted) return;
      setState(() => _showChatAvatar = true);
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Chat avatars were turned on for the glow',
          zhTW: '已為 user 流光自動開啟頭像顯示',
          zhCN: '已为 user 流光自动开启头像显示',
        ),
      );
    }
    await _saveAvatarGlowConfig(config.copyWith(enabled: enabled));
  }

  void _updateAvatarGlowHsv(HSVColor value) {
    setState(() => _avatarGlowHsv = value);
  }

  Future<void> _commitAvatarGlowColor() async {
    final config = _avatarGlowConfig;
    if (config == null) return;
    await _saveAvatarGlowConfig(
      config.copyWith(
        colorHex: UserAvatarGlowService.hexFromColor(_avatarGlowHsv.toColor()),
      ),
    );
  }

  Future<void> _setAvatarGlowBlend(MoodGlowBlend blend) async {
    setState(() => _avatarGlowBlend = blend);
    await MoodGlowService.saveBlend(blend);
  }

  Future<void> _saveAvatarGlowPreset() async {
    final config = _avatarGlowConfig;
    if (config == null) return;
    final hex = UserAvatarGlowService.hexFromColor(_avatarGlowHsv.toColor());
    if (config.presets.contains(hex)) return;
    if (config.presets.length >= 6) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'Six colors are already saved. Hold one to remove it.',
          zhTW: '已存滿六色；長按其中一色可移除。',
          zhCN: '已存满六色；长按其中一色可移除。',
        ),
      );
      return;
    }
    await _saveAvatarGlowConfig(
      config.copyWith(presets: <String>[...config.presets, hex]),
    );
  }

  Future<void> _applyAvatarGlowPreset(String hex) async {
    final config = _avatarGlowConfig;
    if (config == null) return;
    final color = UserAvatarGlowService.colorFromHex(hex);
    setState(() => _avatarGlowHsv = HSVColor.fromColor(color));
    await _saveAvatarGlowConfig(
      config.copyWith(colorHex: hex),
      updateHsv: true,
    );
  }

  Future<void> _removeAvatarGlowPreset(String hex) async {
    final config = _avatarGlowConfig;
    if (config == null) return;
    await _saveAvatarGlowConfig(
      config.copyWith(
        presets: config.presets.where((value) => value != hex).toList(),
      ),
    );
  }

  Widget _buildAvatarGlowSection(ThemePreset preset) {
    final persona = _avatarGlowPersona;
    final config = _avatarGlowConfig;
    final color = _avatarGlowHsv.toColor();
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final status = config?.enabled == true
        ? (persona?.displayName.trim().isNotEmpty == true
              ? persona!.displayName.trim()
              : L.pick(en: 'Current user', zhTW: '目前 user', zhCN: '当前 user'))
        : L.pick(en: 'Off', zhTW: '未開啟', zhCN: '未开启');
    final switchTitleStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w400,
      color: preset.textPrimary,
    );
    final helperStyle = TextStyle(
      fontSize: 10.5,
      height: 1.25,
      color: preset.textSecondary.withValues(alpha: .66),
    );
    return Container(
      key: const ValueKey('theme-avatar-glow-section'),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(YanciTheme.radiusCard),
        border: Border.all(
          color: preset.accent.withValues(alpha: .15),
          width: .8,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            Semantics(
              button: true,
              expanded: _avatarGlowExpanded,
              label: L.pick(
                en: 'Avatars and glow',
                zhTW: '頭像與流光',
                zhCN: '头像与流光',
              ),
              child: InkWell(
                key: const ValueKey('theme-avatar-glow-section-toggle'),
                borderRadius: BorderRadius.circular(14),
                onTap: () =>
                    setState(() => _avatarGlowExpanded = !_avatarGlowExpanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.blur_circular_rounded,
                        color: preset.textSecondary.withValues(alpha: .7),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        L.pick(
                          en: 'Avatars & glow',
                          zhTW: '頭像與流光',
                          zhCN: '头像与流光',
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: preset.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: preset.textSecondary.withValues(alpha: .58),
                          ),
                        ),
                      ),
                      const Spacer(),
                      AnimatedRotation(
                        turns: _avatarGlowExpanded ? .5 : 0,
                        duration: reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: preset.textSecondary.withValues(alpha: .5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedCrossFade(
              key: const ValueKey('theme-avatar-glow-section-content'),
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 4, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HoltSwitchListTile(
                      key: const ValueKey('theme-chat-avatar-switch'),
                      dense: true,
                      visualDensity: const VisualDensity(
                        horizontal: -2,
                        vertical: -3,
                      ),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        L.pick(
                          en: 'Show chat avatars',
                          zhTW: '頭像顯示',
                          zhCN: '头像显示',
                        ),
                        style: switchTitleStyle,
                      ),
                      value: _showChatAvatar ?? false,
                      onChanged: _showChatAvatar == null
                          ? null
                          : _setAvatarVisible,
                    ),
                    SidebarFeatureSettings(
                      section: SidebarFeatureSection.moodGlow,
                      onChatAvatarEnabled: () =>
                          setState(() => _showChatAvatar = true),
                    ),
                    HoltSwitchListTile(
                      key: const ValueKey('user-avatar-glow-switch'),
                      dense: true,
                      visualDensity: const VisualDensity(
                        horizontal: -2,
                        vertical: -3,
                      ),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        L.pick(
                          en: 'User avatar glow',
                          zhTW: 'user 頭像流光',
                          zhCN: 'user 头像流光',
                        ),
                        style: switchTitleStyle,
                      ),
                      subtitle: persona == null
                          ? null
                          : Text(
                              persona.displayName.trim().isEmpty
                                  ? L.pick(
                                      en: 'Current user identity',
                                      zhTW: '目前 user 身分',
                                      zhCN: '当前 user 身份',
                                    )
                                  : persona.displayName,
                              style: helperStyle,
                            ),
                      value: config?.enabled ?? false,
                      onChanged: config == null || _savingAvatarGlow
                          ? null
                          : _setUserAvatarGlowEnabled,
                    ),
                    if (persona != null && _hasMultipleAvatarGlowPersonas)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: const ValueKey('avatar-glow-persona-picker'),
                          onPressed: _savingAvatarGlow
                              ? null
                              : _pickAvatarGlowPersona,
                          child: Text(
                            L.pick(
                              en: 'Adjust another identity ›',
                              zhTW: '換一個身分來調 ›',
                              zhCN: '换一个身份来调 ›',
                            ),
                            style: helperStyle.copyWith(color: preset.accent),
                          ),
                        ),
                      ),
                    if (config?.enabled == true) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: AnimatedContainer(
                          duration: reducedMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 260),
                          width: 70,
                          height: 70,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: YanciTheme.surfacePanel,
                            boxShadow: [
                              BoxShadow(
                                color: MoodGlowService.displayColor(
                                  color,
                                ).withValues(alpha: .72),
                                blurRadius: 22,
                                spreadRadius: 5,
                              ),
                            ],
                            image:
                                persona?.avatarPath.trim().isNotEmpty == true &&
                                    File(persona!.avatarPath).existsSync()
                                ? DecorationImage(
                                    image: FileImage(File(persona.avatarPath)),
                                    fit: BoxFit.cover,
                                  )
                                : null,
                          ),
                          child:
                              persona?.avatarPath.trim().isNotEmpty == true &&
                                  File(persona!.avatarPath).existsSync()
                              ? null
                              : Icon(
                                  Icons.person_rounded,
                                  color: YanciTheme.textSecondary,
                                  size: 34,
                                ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Center(
                        child: _SolidHsvColorWheel(
                          key: const ValueKey('user-avatar-color-wheel'),
                          hsv: _avatarGlowHsv,
                          onChanged: _updateAvatarGlowHsv,
                          onChangeEnd: _commitAvatarGlowColor,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _AvatarGlowSlider(
                        key: const ValueKey('user-avatar-saturation-slider'),
                        label: L.pick(
                          en: 'Saturation',
                          zhTW: '飽和度',
                          zhCN: '饱和度',
                        ),
                        value: _avatarGlowHsv.saturation,
                        start: HSVColor.fromAHSV(
                          1,
                          _avatarGlowHsv.hue,
                          0,
                          1,
                        ).toColor(),
                        end: HSVColor.fromAHSV(
                          1,
                          _avatarGlowHsv.hue,
                          1,
                          1,
                        ).toColor(),
                        onChanged: (value) => _updateAvatarGlowHsv(
                          _avatarGlowHsv.withSaturation(value),
                        ),
                        onChangeEnd: (_) => _commitAvatarGlowColor(),
                      ),
                      _AvatarGlowSlider(
                        key: const ValueKey('user-avatar-brightness-slider'),
                        label: L.pick(en: 'Brightness', zhTW: '亮度', zhCN: '亮度'),
                        value: _avatarGlowHsv.value,
                        start: Colors.black,
                        end: HSVColor.fromAHSV(
                          1,
                          _avatarGlowHsv.hue,
                          _avatarGlowHsv.saturation,
                          1,
                        ).toColor(),
                        onChanged: (value) => _updateAvatarGlowHsv(
                          _avatarGlowHsv.withValue(value),
                        ),
                        onChangeEnd: (_) => _commitAvatarGlowColor(),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              L.pick(
                                en: 'Saved colors (up to 6)',
                                zhTW: '預設顏色（最多 6 色）',
                                zhCN: '预设颜色（最多 6 色）',
                              ),
                              style: helperStyle.copyWith(fontSize: 11),
                            ),
                          ),
                          TextButton.icon(
                            key: const ValueKey(
                              'save-user-avatar-color-preset',
                            ),
                            style: TextButton.styleFrom(
                              textStyle: const TextStyle(fontSize: 11.5),
                            ),
                            onPressed: _savingAvatarGlow
                                ? null
                                : _saveAvatarGlowPreset,
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: Text(
                              L.pick(en: 'Save', zhTW: '儲存', zhCN: '保存'),
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (var index = 0; index < 6; index++)
                            _avatarGlowPresetSwatch(config!, index),
                        ],
                      ),
                      const SizedBox(height: 8),
                      HoltSwitchListTile(
                        key: const ValueKey('user-avatar-model-color-switch'),
                        dense: true,
                        visualDensity: const VisualDensity(
                          horizontal: -2,
                          vertical: -3,
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          L.pick(
                            en: 'Allow the model to change color',
                            zhTW: '允許模型修改顏色',
                            zhCN: '允许模型修改颜色',
                          ),
                          style: switchTitleStyle,
                        ),
                        subtitle: Text(
                          L.pick(
                            en: 'Optional, not requested every turn',
                            zhTW: '模型可以不給色，也不會每輪要求',
                            zhCN: '模型可以不给色，也不会每轮要求',
                          ),
                          style: helperStyle,
                        ),
                        value: config!.allowModel,
                        onChanged: _savingAvatarGlow
                            ? null
                            : (value) => _saveAvatarGlowConfig(
                                config.copyWith(allowModel: value),
                              ),
                      ),
                    ],
                    // TA 與 user 的流光共用同一個呈現方式，所以不跟著 user 流光開關藏起來。
                    const SizedBox(height: 14),
                    Text(
                      L.pick(en: 'Glow color', zhTW: '流光呈現', zhCN: '流光呈现'),
                      style: helperStyle.copyWith(fontSize: 11),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<MoodGlowBlend>(
                      key: const ValueKey('user-avatar-glow-blend'),
                      style: SegmentedButton.styleFrom(
                        visualDensity: const VisualDensity(vertical: -2),
                        textStyle: const TextStyle(fontSize: 11.5),
                      ),
                      segments: [
                        ButtonSegment(
                          value: MoodGlowBlend.theme,
                          label: Text(
                            L.pick(
                              en: 'Blend with theme',
                              zhTW: '融入主題色',
                              zhCN: '融入主题色',
                            ),
                          ),
                        ),
                        ButtonSegment(
                          value: MoodGlowBlend.independent,
                          label: Text(
                            L.pick(en: 'Own color', zhTW: '依照色號', zhCN: '依照色号'),
                          ),
                        ),
                      ],
                      selected: <MoodGlowBlend>{_avatarGlowBlend},
                      onSelectionChanged: (values) =>
                          _setAvatarGlowBlend(values.first),
                    ),
                  ],
                ),
              ),
              crossFadeState: _avatarGlowExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              sizeCurve: Curves.easeOutCubic,
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatarGlowPresetSwatch(UserAvatarGlowConfig config, int index) {
    final hasColor = index < config.presets.length;
    final hex = hasColor ? config.presets[index] : null;
    return Semantics(
      button: true,
      label: hasColor
          ? L.pick(
              en: 'Saved glow color ${index + 1}, hold to remove',
              zhTW: '流光預設色 ${index + 1}，長按移除',
              zhCN: '流光预设色 ${index + 1}，长按移除',
            )
          : L.pick(
              en: 'Empty color slot ${index + 1}',
              zhTW: '空白色位 ${index + 1}',
              zhCN: '空白色位 ${index + 1}',
            ),
      child: GestureDetector(
        key: ValueKey('user-avatar-color-preset-$index'),
        onTap: hex == null
            ? _saveAvatarGlowPreset
            : () => _applyAvatarGlowPreset(hex),
        onLongPress: hex == null ? null : () => _removeAvatarGlowPreset(hex),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: hex == null
                ? YanciTheme.surfacePanel.withValues(alpha: .45)
                : UserAvatarGlowService.colorFromHex(hex),
            border: Border.all(
              color: YanciTheme.textSecondary.withValues(alpha: .22),
            ),
          ),
          child: hex == null
              ? Icon(
                  Icons.add_rounded,
                  size: 17,
                  color: YanciTheme.textSecondary.withValues(alpha: .45),
                )
              : null,
        ),
      ),
    );
  }
}

class _SolidHsvColorWheel extends StatelessWidget {
  const _SolidHsvColorWheel({
    super.key,
    required this.hsv,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;
  final VoidCallback onChangeEnd;

  void _update(Offset localPosition, double size) {
    final center = Offset(size / 2, size / 2);
    final delta = localPosition - center;
    final radius = size / 2;
    final saturation = (delta.distance / radius).clamp(0.0, 1.0);
    final angle =
        (math.atan2(delta.dy, delta.dx) + math.pi / 2) % (math.pi * 2);
    final hue = angle / (math.pi * 2) * 360;
    onChanged(hsv.withHue(hue).withSaturation(saturation));
  }

  @override
  Widget build(BuildContext context) {
    const size = 220.0;
    return Semantics(
      label: L.pick(en: 'Solid color wheel', zhTW: '實心色環', zhCN: '实心色环'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) => _update(details.localPosition, size),
        onPanEnd: (_) => onChangeEnd(),
        onTapUp: (details) {
          _update(details.localPosition, size);
          onChangeEnd();
        },
        child: CustomPaint(
          size: const Size.square(size),
          painter: _SolidHsvWheelPainter(hsv),
        ),
      ),
    );
  }
}

class _SolidHsvWheelPainter extends CustomPainter {
  const _SolidHsvWheelPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = size.shortestSide / 2;
    canvas.save();
    canvas.clipPath(Path()..addOval(rect));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const SweepGradient(
          startAngle: -math.pi / 2,
          endAngle: math.pi * 3 / 2,
          colors: [
            Colors.red,
            Colors.yellow,
            Colors.green,
            Colors.cyan,
            Colors.blue,
            Color(0xFFFF00FF),
            Colors.red,
          ],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          colors: [Colors.white, Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    if (hsv.value < 1) {
      canvas.drawRect(
        rect,
        Paint()..color = Colors.black.withValues(alpha: 1 - hsv.value),
      );
    }
    canvas.restore();
    final angle = hsv.hue / 360 * math.pi * 2 - math.pi / 2;
    final indicator =
        center +
        Offset(math.cos(angle), math.sin(angle)) * radius * hsv.saturation;
    canvas.drawCircle(indicator, 7, Paint()..color = Colors.white);
    canvas.drawCircle(
      indicator,
      7,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.black.withValues(alpha: .55),
    );
  }

  @override
  bool shouldRepaint(covariant _SolidHsvWheelPainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

class _AvatarGlowSlider extends StatelessWidget {
  const _AvatarGlowSlider({
    super.key,
    required this.label,
    required this.value,
    required this.start,
    required this.end,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final Color start;
  final Color end;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 72, child: Text(label, style: YanciTheme.bodySmall)),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                left: 20,
                right: 20,
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: LinearGradient(colors: [start, end]),
                  ),
                ),
              ),
              Slider(
                value: value,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
