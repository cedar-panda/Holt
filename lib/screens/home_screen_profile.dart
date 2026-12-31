part of 'home_screen.dart';

const bool _showDeveloperDiagnostics = bool.fromEnvironment(
  'HOLT_ENABLE_DEVELOPER_DIAGNOSTICS',
  defaultValue:
      !bool.fromEnvironment('dart.vm.product') &&
      !bool.fromEnvironment('dart.vm.profile'),
);

/// 「我的」主要入口的格子高度；收尾那個小入口用 [_profileSmallTileHeight]。
const double _profileTileHeight = 96.0;
const double _profileSmallTileHeight = 56.0;

/// Shared by the normal backup UI and the age-restricted data exit page.
Future<void> exportHoltBackup(
  BuildContext context, {
  required bool share,
  required AdaptiveSheetColors colors,
  BackgroundPreset? preset,
}) async {
  final password = await showHoltDialog<String>(
    context: context,
    builder: (_) => _BackupPasswordDialog(
      confirmPassword: true,
      colors: colors,
      preset: preset,
    ),
  );
  if (password == null || !context.mounted) return;
  String? artifactPath;
  final dismissBusy = showThemedPillNotice(
    context,
    L.get('backup_exporting'),
    busy: true,
    duration: const Duration(minutes: 30),
  );
  try {
    artifactPath = await BackupService.exportPortableBundle(password: password);
    dismissBusy();
    if (!context.mounted) return;
    final completed = share
        ? await _shareExportedBackup(artifactPath)
        : await _saveExportedBackup(artifactPath);
    if (!completed || !context.mounted) return;
    showThemedPillNotice(
      context,
      L.get(share ? 'backup_shared' : 'backup_saved'),
    );
  } catch (error) {
    dismissBusy();
    if (!context.mounted) return;
    showThemedPillNotice(
      context,
      L.fmt('backup_error', [error.toString()]),
      tone: ThemedNoticeTone.error,
    );
  } finally {
    if (artifactPath != null) {
      try {
        await BackupService.discardExportArtifact(artifactPath);
      } catch (error) {
        debugPrint('Export artifact cleanup failed (${error.runtimeType})');
      }
    }
  }
}

Future<bool> _saveExportedBackup(String path) async {
  final file = File(path);
  final fileName = p.basename(path);
  final isMobile = Platform.isAndroid || Platform.isIOS;
  if (Platform.isAndroid) {
    final uri = await DeviceFileSaver.saveAndroidFile(
      sourcePath: path,
      suggestedName: fileName,
      mimeType: 'application/octet-stream',
    );
    return uri != null;
  }
  final savedTo = await FilePicker.platform.saveFile(
    dialogTitle: L.pick(en: 'Save backup', zhTW: '保存備份檔'),
    fileName: fileName,
    bytes: isMobile ? await file.readAsBytes() : null,
  );
  if (savedTo == null) return false;
  if (!isMobile && p.normalize(savedTo) != p.normalize(path)) {
    await file.copy(savedTo);
  }
  return true;
}

Future<bool> _shareExportedBackup(String path) async {
  final fileName = p.basename(path);
  final result = await SharePlus.instance.share(
    ShareParams(
      files: <XFile>[XFile(path, mimeType: 'application/octet-stream')],
      fileNameOverrides: <String>[fileName],
      title: L.pick(en: 'Share Holt backup', zhTW: '分享 Holt 備份'),
      sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
    ),
  );
  return result.status != ShareResultStatus.dismissed;
}

extension _HomeProfileMethods on _HomeScreenState {
  /// 身體狀態：掛在名字下方的一行小字，細節點進去看。沒開啟時只留一句邀請。
  Widget _buildBodyStatus(Color? imageSecondaryForeground) {
    final s = _bodySnapshot;
    final heartRate = s?.heartRate;
    final sleepMinutes = s?.sleepMinutes;
    final parts = <String>[
      if (heartRate != null) '♥ ${heartRate.round()}',
      if (sleepMinutes != null)
        L.pick(
          en: 'slept ${BodySenseService.durationLabel(sleepMinutes)}',
          zhTW: '睡了 ${BodySenseService.durationLabel(sleepMinutes)}',
        ),
    ];
    final label = s == null
        ? L.pick(en: 'Let them feel you', zhTW: '讓他感覺到你', zhCN: '让他感觉到你')
        : parts.isEmpty
        ? L.pick(
            en: '— No body status yet —',
            zhTW: '— 身體狀態還沒更新 —',
            zhCN: '— 身体状态还没更新 —',
          )
        : parts.join(' · ');
    return Center(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('profile-body-status'),
          borderRadius: BorderRadius.circular(22),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const BodySenseScreen()),
            );
            if (mounted) await _refreshBody();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                style: YanciTheme.bodySmall.copyWith(
                  fontSize: 12.5,
                  color: imageSecondaryForeground ?? YanciTheme.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openSelectedPersonaFile() {
    final personaId = _selectedUserPersona?.id;
    unawaited(() async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UserProfileScreen(personaId: personaId),
        ),
      );
      if (!mounted) return;
      await _loadPersonaShelf();
      await _loadLatestNote();
    }());
  }

  void _createUserPersona() {
    showThemedPillNotice(
      context,
      L.pick(
        en: 'This will add a new identity',
        zhTW: '這將新增你的身分',
        zhCN: '这将新增你的身份',
      ),
    );
    unawaited(() async {
      final persona = await UserPersonaService.createPersona();
      await UserPersonaService.selectPersona(persona.id);
      if (!mounted) return;
      _setUserPersonaCreateSlot(false);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UserProfileScreen(personaId: persona.id),
        ),
      );
      if (!mounted) return;
      await _loadPersonaShelf();
      await _loadLatestNote();
    }());
  }

  void _openAnniversaryPanel() {
    final persona = _selectedUserPersona;
    if (persona == null || _userPersonaCreateSlotSelected) return;
    unawaited(() async {
      final (:colors, :preset) = await _profileSheetBackdrop();
      if (!mounted) return;
      final changed = await showAnniversaryPanel(
        context,
        colors: colors,
        preset: preset,
        userPersonaId: persona.id,
        characterId: _anniversaryCharacterId ?? _activeCharacterId,
      );
      if (!mounted || !changed) return;
      await _loadPersonaShelf();
    }());
  }

  /// 「我的」頁的大標題按鍵：按下微縮、水波，全部在獨立圖層裡跑，
  /// 不會帶著整頁（頭像、紀念日、模糊光暈）每幀重畫。
  Widget _buildGridTile({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
    Widget? customIcon,
    double? height,
    bool isSecondary = false,
    Color? iconColor,
    bool glowIcon = false,
    bool hideText = false,
    bool vertical = false,
    Color? imagePrimaryForeground,
    Color? imageSecondaryForeground,
  }) {
    return PressableScale(
      child: RepaintBoundary(
        child: _buildGridTileContent(
          title: title,
          icon: icon,
          onTap: onTap,
          customIcon: customIcon,
          height: height,
          isSecondary: isSecondary,
          iconColor: iconColor,
          glowIcon: glowIcon,
          hideText: hideText,
          vertical: vertical,
          imagePrimaryForeground: imagePrimaryForeground,
          imageSecondaryForeground: imageSecondaryForeground,
        ),
      ),
    );
  }

  Widget _buildGridTileContent({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
    Widget? customIcon,
    double? height,
    bool isSecondary = false,
    Color? iconColor,
    bool glowIcon = false,
    bool hideText = false,
    bool vertical = false,
    Color? imagePrimaryForeground,
    Color? imageSecondaryForeground,
  }) {
    final effectiveAccent =
        iconColor ??
        imageSecondaryForeground ??
        (isSecondary
            ? YanciTheme.accent.withValues(alpha: 0.45)
            : YanciTheme.accent);

    final iconSize = hideText ? 32.0 : (isSecondary ? 28.0 : 34.0);
    final fontSize = isSecondary ? 13.5 : 16.0;
    final fontWeight = FontWeight.w400;
    final textColor = isSecondary
        ? imageSecondaryForeground ?? YanciTheme.textSecondary
        : imagePrimaryForeground ?? YanciTheme.textPrimary;

    final baseIcon =
        customIcon ?? Icon(icon, color: effectiveAccent, size: iconSize);

    final iconWidget = glowIcon && customIcon == null
        ? Stack(
            alignment: Alignment.center,
            children: [
              // 真實的光暈擴散層（非生硬的文字陰影）
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: Icon(
                  icon,
                  color: effectiveAccent.withValues(alpha: 0.65),
                  size: iconSize,
                ),
              ),
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Icon(
                  icon,
                  color: effectiveAccent.withValues(alpha: 0.35),
                  size: iconSize,
                ),
              ),
              baseIcon,
            ],
          )
        : baseIcon;
    // 光暈是兩層模糊，很貴：單獨一層，按鍵水波重畫時不跟著重算。
    final iconLayer = glowIcon
        ? RepaintBoundary(child: iconWidget)
        : iconWidget;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(YanciTheme.radiusSm),
        splashColor: effectiveAccent.withValues(alpha: 0.08),
        highlightColor: effectiveAccent.withValues(alpha: 0.04),
        child: SizedBox(
          width: double.infinity,
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            // 大格圖示在上、字在下；小入口橫排。靠位置分開，不加框。
            child: Flex(
              direction: vertical ? Axis.vertical : Axis.horizontal,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!isSecondary)
                  iconLayer
                else if (hideText)
                  iconLayer
                else ...[
                  iconLayer,
                  const SizedBox(width: 10),
                ],
                if (!hideText) ...[
                  if (!isSecondary)
                    SizedBox(
                      width: vertical ? 0 : 12,
                      height: vertical ? 10 : 0,
                    ),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: isSecondary ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: fontSize,
                        fontWeight: fontWeight,
                        color: textColor,
                        fontFamily: YanciTheme.fontFamily,
                        height: isSecondary ? 1.2 : null,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSoftProfileDivider({
    bool dots = false,
    Color? imageSecondaryForeground,
  }) {
    final lineColor =
        imageSecondaryForeground?.withValues(alpha: 0.30) ??
        YanciTheme.textSecondary.withValues(alpha: 0.16);
    final accent = imageSecondaryForeground ?? YanciTheme.accent;
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [Colors.transparent, lineColor]),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: dots
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 3,
                      height: 3,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.34),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.52),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      width: 3,
                      height: 3,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.34),
                      ),
                    ),
                  ],
                )
              : Icon(
                  Icons.auto_awesome,
                  size: 10,
                  color: accent.withValues(alpha: 0.36),
                ),
        ),
        Expanded(
          child: Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [lineColor, Colors.transparent]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProfilePage() {
    final lineAnniversaries = _anniversariesAt(AnniversaryPlacement.avatarLine);
    final belowAnniversaries = _anniversariesAt(
      AnniversaryPlacement.belowAvatars,
    );
    final imagePrimaryForeground = _homeForegroundPalette?.primary;
    final imageSecondaryForeground = _homeForegroundPalette?.secondary;
    return SafeArea(
      bottom: false,
      // 上滑時內容在頂部漸隱，不在狀態列下緣被硬切；捲回最頂時不淡出。
      child: ScrollEdgeFade(
        controller: _profileScrollController,
        topExtent: _HomeScreenState._profileTopFadeExtent,
        blurSigma: 0,
        child: SingleChildScrollView(
          controller: _profileScrollController,
          padding: const EdgeInsets.only(
            left: 24,
            right: 24,
            top: 0,
            bottom: 24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Header (右上角與左上角工具按鈕)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 紀念日與日/夜模式入口對調：日/夜模式常駐，
                      // 即使窗口有背景圖片也不隱藏；背景綁定只影響窗口內容。
                      IconButton(
                        key: const ValueKey('open-anniversary-panel'),
                        tooltip: L.pick(
                          en: 'Anniversaries',
                          zhTW: '紀念日',
                          zhCN: '纪念日',
                        ),
                        onPressed:
                            _selectedUserPersona == null ||
                                _userPersonaCreateSlotSelected
                            ? null
                            : _openAnniversaryPanel,
                        // 心情日曆用日曆圖示；紀念日是「一起走過的日子」，換成慶祝。
                        icon: const Icon(Icons.celebration_outlined, size: 22),
                        style: IconButton.styleFrom(
                          foregroundColor:
                              imageSecondaryForeground ?? YanciTheme.accent,
                        ),
                      ),
                      IconButton(
                        tooltip: YanciTheme.isDark
                            ? L.pick(
                                en: 'Light Mode',
                                zhTW: '日間模式',
                                zhCN: '日间模式',
                              )
                            : L.pick(
                                en: 'Dark Mode',
                                zhTW: '夜間模式',
                                zhCN: '夜间模式',
                              ),
                        onPressed: _toggleProfileThemeMode,
                        icon: Icon(
                          YanciTheme.isDark
                              ? Icons.light_mode_rounded
                              : Icons.dark_mode_rounded,
                          size: 22,
                        ),
                        style: IconButton.styleFrom(
                          foregroundColor:
                              imageSecondaryForeground ?? YanciTheme.accent,
                        ),
                      ),
                    ],
                  ),
                  // 右上角：備份（設定已搬進側邊欄「體驗 › 語言與 App」）
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: L.get('me_backup_title'),
                        onPressed: () {
                          _showBackupSheet();
                        },
                        icon: const Icon(Icons.save_outlined, size: 22),
                        style: IconButton.styleFrom(
                          foregroundColor:
                              imageSecondaryForeground ?? YanciTheme.accent,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 28),

              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selectedUserPersona != null) ...[
                    Center(
                      child: _userPersonaCreateSlotSelected
                          ? UserPersonaCreateAvatar(
                              key: const ValueKey('persona-create-avatar'),
                              size: 84,
                              onTap: _createUserPersona,
                            )
                          : UserPersonaAvatarPair(
                              key: ValueKey(
                                'home-persona-pair-${_selectedUserPersona!.id}',
                              ),
                              persona: _selectedUserPersona!,
                              companion: _selectedPersonaCompanion,
                              showAddWhenUnbound: false,
                              connectionLabel: lineAnniversaries.isEmpty
                                  ? null
                                  : AnniversaryDayCounterGroup(
                                      entries: lineAnniversaries,
                                      compact: true,
                                      splitAroundLine: true,
                                    ),
                              size: 84,
                              onUserAvatarTap: () => _openSelectedPersonaFile(),
                              onBindingTap: () => _openSelectedPersonaFile(),
                            ),
                    ),
                    if (!_userPersonaCreateSlotSelected &&
                        belowAnniversaries.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      if (belowAnniversaries.length == 1)
                        AnniversaryDayCounter(entry: belowAnniversaries.first)
                      else
                        AnniversaryDayCounterGroup(entries: belowAnniversaries),
                    ],
                    // Keep the name and book-turn controls visually below the
                    // avatar composition instead of crowding its lower edge.
                    const SizedBox(height: 24),
                    UserPersonaSwitcher(
                      personas: _userPersonas,
                      selectedId: _selectedUserPersona!.id,
                      onSelected: (persona) =>
                          unawaited(_selectUserPersona(persona)),
                      onOpenProfile: _openSelectedPersonaFile,
                      onCreate: _createUserPersona,
                      createSlotSelected: _userPersonaCreateSlotSelected,
                      onCreateSlotChanged: _setUserPersonaCreateSlot,
                      hideName:
                          !_userPersonaCreateSlotSelected &&
                          _anniversaryDisplaySettings.hideUserName,
                      imagePrimaryForeground: imagePrimaryForeground,
                      imageSecondaryForeground: imageSecondaryForeground,
                    ),
                  ] else
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 126),
                      child: FirstLoadIndicator(
                        error: _personaShelfError,
                        onRetry: () => unawaited(_loadPersonaShelf()),
                        showSpinner: false,
                        color: imageSecondaryForeground,
                      ),
                    ),
                  if (BodySenseService.isSupported) ...[
                    // 名字本身可點，拉開一段免得按錯。
                    const SizedBox(height: 20),
                    _buildBodyStatus(imageSecondaryForeground),
                  ],
                ],
              ),
              const SizedBox(height: 20),

              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 裝飾分割線
                  _buildSoftProfileDivider(
                    imageSecondaryForeground: imageSecondaryForeground,
                  ),
                  const SizedBox(height: 16),

                  FractionallySizedBox(
                    widthFactor: 0.5,
                    child: _buildGridTile(
                      title: L.pick(en: 'Theme Studio', zhTW: '主題工坊'),
                      icon: Icons.palette_outlined,
                      iconColor:
                          imageSecondaryForeground ??
                          HSLColor.fromColor(YanciTheme.accent)
                              .withSaturation(
                                (HSLColor.fromColor(
                                  YanciTheme.accent,
                                ).saturation).clamp(0.5, 1.0),
                              )
                              .withLightness(0.62)
                              .toColor(),
                      glowIcon: true,
                      height: _profileTileHeight,
                      vertical: true,
                      imagePrimaryForeground: imagePrimaryForeground,
                      imageSecondaryForeground: imageSecondaryForeground,
                      onTap: () async {
                        await Navigator.of(
                          context,
                        ).pushNamed('/theme_workshop');
                        if (!mounted) return;
                        await _refreshProfileTheme();
                      },
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _buildGridTile(
                          title: L.pick(
                            en: 'Mood Calendar',
                            zhTW: '心情日曆',
                            zhCN: '心情日历',
                          ),
                          icon: Icons.calendar_month_outlined,
                          height: _profileTileHeight,
                          vertical: true,
                          imagePrimaryForeground: imagePrimaryForeground,
                          imageSecondaryForeground: imageSecondaryForeground,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const MoodCalendarScreen(),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 40,
                        color:
                            (imageSecondaryForeground ??
                                    YanciTheme.textSecondary)
                                .withValues(alpha: 0.24),
                      ),
                      Expanded(
                        child: _buildGridTile(
                          title: L.pick(
                            en: 'Profile',
                            zhTW: '相處方式',
                            zhCN: '相处方式',
                          ),
                          icon: Icons.handshake_outlined,
                          height: _profileTileHeight,
                          vertical: true,
                          imagePrimaryForeground: imagePrimaryForeground,
                          imageSecondaryForeground: imageSecondaryForeground,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ProfileScreen(
                                personaId: _selectedUserPersona?.id,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  _buildGridTile(
                    title: L.pick(
                      en: 'My Stickers',
                      zhTW: '我的表情',
                      zhCN: '我的表情',
                    ),
                    icon: Icons.emoji_emotions_outlined,
                    height: _profileSmallTileHeight,
                    isSecondary: true,
                    imagePrimaryForeground: imagePrimaryForeground,
                    imageSecondaryForeground: imageSecondaryForeground,
                    onTap: () {
                      final personaId = _selectedUserPersona?.id;
                      if (personaId == null || personaId.trim().isEmpty) {
                        return;
                      }
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => StickerLibraryScreen(
                            characterId: StickerService.userBucketForPersona(
                              personaId,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (_showDeveloperDiagnostics) ...[
                    const SizedBox(height: 28),
                    GestureDetector(
                      onTap: () => Navigator.of(
                        context,
                      ).pushNamed('/developer_diagnostics'),
                      behavior: HitTestBehavior.opaque,
                      child: SizedBox(
                        height: 60,
                        child: Center(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.bug_report_outlined,
                                color:
                                    imageSecondaryForeground ??
                                    YanciTheme.accent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'DeBug',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      imagePrimaryForeground ??
                                      YanciTheme.textPrimary,
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 48), // Bottom padding
            ],
          ),
        ),
      ),
    );
  }

  /// 備份、還原進行中的提示：做完要自己呼叫回傳的函式收掉，時限只是保底。
  VoidCallback _showBackupBusy(String message) => showThemedPillNotice(
    context,
    message,
    busy: true,
    duration: const Duration(minutes: 30),
  );

  /// 從 HoltBackup（或上一份 HoltBackup.prev）還原：選哪一份 → 確認覆蓋 → 還原。
  Future<void> _handleRestoreLocalBackup() async {
    final times = await BackupService.localBackupTimes();
    if (!mounted) return;
    if (times.current == null && times.previous == null) {
      showThemedPillNotice(
        context,
        L.pick(en: 'No auto backup yet', zhTW: '還沒有自動備份', zhCN: '还没有自动备份'),
      );
      return;
    }
    final (:colors, :preset) = await _profileSheetBackdrop();
    if (!mounted) return;
    final usePrevious = await showHoltDialog<bool>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        colors: colors,
        preset: preset,
        title: L.pick(
          en: 'Restore from auto backup',
          zhTW: '從自動備份還原',
          zhCN: '从自动备份还原',
        ),
        // 兩份備份各佔一行：帶日期的字放不進並排的按鈕。
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              L.pick(
                en: 'This replaces all current chats, characters and settings. Images and voices on this device are kept.',
                zhTW: '會用備份整個覆蓋目前的對話、角色與設定。本機的圖片和語音檔不受影響。',
                zhCN: '会用备份整个覆盖当前的对话、角色与设置。本机的图片和语音文件不受影响。',
              ),
              style: YanciTheme.bodySmall.copyWith(
                color: colors.palette?.secondary,
              ),
            ),
            if (times.current != null) ...[
              const SizedBox(height: 14),
              AdaptiveDialogAction(
                color: colors.danger,
                strong: true,
                label: L.pick(
                  en: 'Latest (${_formatBackupTime(times.current)})',
                  zhTW: '最新（${_formatBackupTime(times.current)}）',
                  zhCN: '最新（${_formatBackupTime(times.current)}）',
                ),
                onTap: () => Navigator.pop(ctx, false),
              ),
            ],
            if (times.previous != null) ...[
              const SizedBox(height: 10),
              AdaptiveDialogAction(
                color: colors.danger,
                label: L.pick(
                  en: 'Previous (${_formatBackupTime(times.previous)})',
                  zhTW: '上一份（${_formatBackupTime(times.previous)}）',
                  zhCN: '上一份（${_formatBackupTime(times.previous)}）',
                ),
                onTap: () => Navigator.pop(ctx, true),
              ),
            ],
          ],
        ),
        actions: [
          AdaptiveDialogAction(
            color: colors.primary,
            label: L.get('cancel'),
            onTap: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
    if (usePrevious == null || !mounted) return;
    final dismissBusy = _showBackupBusy(L.get('backup_importing'));
    try {
      final result = await BackupService.restoreLocalBackup(
        previous: usePrevious,
      );
      await _reloadHomeAfterRestore();
      dismissBusy();
      if (!mounted) return;
      showThemedPillNotice(context, L.fmt('backup_import_done', [result]));
    } catch (e) {
      dismissBusy();
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.fmt('backup_error', [e.toString()]),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Future<void> _handleImportBackup() async {
    if (!mounted) return;

    // 使用系統文件選擇器（跨平台：Android / iOS / macOS 均可用）
    // FileType.any：custom+['json'] 在 Android SAF 下常因 MIME 誤判
    // （json 被標 octet-stream）導致備份檔灰色不可選——「搜不到」的真兇。
    // 檔案合法性由 importFromJson 的 type/version 驗證兜底。
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: false,
      withReadStream: false,
    );

    if (result == null || result.files.isEmpty) return;
    final filePath = result.files.single.path;
    if (filePath == null || filePath.isEmpty) return;

    // 確認導入
    if (!mounted) return;
    final (:colors, :preset) = await _profileSheetBackdrop();
    if (!mounted) return;
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: colors,
      preset: preset,
      title: L.pick(en: '⚠️ Confirm import', zhTW: '⚠️ 確認導入', zhCN: '⚠️ 确认导入'),
      message: L.pick(
        en: 'Importing will overwrite existing data. Continue?',
        zhTW: '導入將覆蓋現有數據，確定要繼續嗎？',
        zhCN: '导入将覆盖现有数据，确定要继续吗？',
      ),
      cancelLabel: L.get('cancel'),
      confirmLabel: L.pick(en: 'Import', zhTW: '確認導入', zhCN: '确认导入'),
      destructive: true,
    );

    if (!confirmed || !mounted) return;

    final selectedFile = File(filePath);
    if (!await selectedFile.exists()) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.pick(en: 'Backup file not found.', zhTW: '找不到備份檔。'),
        tone: ThemedNoticeTone.error,
      );
      return;
    }
    final isEncrypted = await BackupService.isEncryptedBackup(filePath);
    String? password;
    if (isEncrypted) {
      password = await _promptBackupPassword(confirmPassword: false);
      if (password == null || !mounted) return;
    }
    if (!mounted) return;

    final dismissBusy = _showBackupBusy(L.get('backup_importing'));

    try {
      final header = await selectedFile.openRead(0, 4).first;
      final isZip =
          header.length >= 2 && header[0] == 0x50 && header[1] == 0x4B;
      final result = isEncrypted
          ? await BackupService.importEncryptedPortableBundle(
              path: filePath,
              password: password!,
            )
          : isZip
          ? await BackupService.importPortableBundle(filePath)
          : await BackupService.importFromJson(
              jsonDecode(await selectedFile.readAsString())
                  as Map<String, dynamic>,
            );
      await _reloadHomeAfterRestore();
      dismissBusy();
      if (!mounted) return;
      showThemedPillNotice(context, L.fmt('backup_import_done', [result]));
    } catch (e) {
      dismissBusy();
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.fmt('backup_error', [e.toString()]),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  Future<void> _handleExternalChatImport() async {
    if (!mounted) return;
    final result = await FilePicker.platform.pickFiles(
      // Android providers often expose JSON as application/octet-stream.
      // Let the parser validate the file instead of greying it out.
      type: FileType.any,
      withData: false,
      withReadStream: false,
    );
    if (result == null || result.files.isEmpty || !mounted) return;
    final path = result.files.single.path;
    if (path == null || path.trim().isEmpty) {
      showThemedPillNotice(
        context,
        L.pick(
          en: 'This file is not available to the app.',
          zhTW: 'App 無法存取這個檔案。',
          zhCN: 'App 无法访问这个文件。',
        ),
      );
      return;
    }
    final imported = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ExternalChatImportScreen(filePath: path),
      ),
    );
    if (imported == true && mounted) await _reloadHomeAfterRestore();
  }

  Future<void> _handleExportBackup(_BackupExportMode mode) async {
    if (!mounted || _backupExportRunning) return;
    _backupExportRunning = true;
    try {
      final (:colors, :preset) = await _profileSheetBackdrop();
      if (!mounted) return;
      await exportHoltBackup(
        context,
        share: mode == _BackupExportMode.share,
        colors: colors,
        preset: preset,
      );
    } finally {
      _backupExportRunning = false;
    }
  }

  Future<String?> _promptBackupPassword({required bool confirmPassword}) async {
    final (:colors, :preset) = await _profileSheetBackdrop();
    if (!mounted) return null;
    return showHoltDialog<String>(
      context: context,
      builder: (_) => _BackupPasswordDialog(
        confirmPassword: confirmPassword,
        colors: colors,
        preset: preset,
      ),
    );
  }

  Future<void> _confirmDeleteLegacyExports(LegacyExportStats stats) async {
    if (!mounted || stats.isEmpty) return;
    final (:colors, :preset) = await _profileSheetBackdrop();
    if (!mounted) return;
    final confirmed = await showAdaptiveConfirm(
      context: context,
      colors: colors,
      preset: preset,
      title: L.get('backup_cleanup_confirm_title'),
      message: L.fmt('backup_cleanup_confirm_body', [
        stats.fileCount,
        _formatByteSize(stats.totalBytes),
      ]),
      cancelLabel: L.get('cancel'),
      confirmLabel: L.get('confirm_delete'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      final removed = await BackupService.deleteLegacyExports();
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.fmt('backup_cleanup_done', [
          removed.fileCount,
          _formatByteSize(removed.totalBytes),
        ]),
      );
    } catch (error) {
      if (!mounted) return;
      showThemedPillNotice(
        context,
        L.fmt('backup_error', [error.toString()]),
        tone: ThemedNoticeTone.error,
      );
    }
  }

  String _formatByteSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kib = bytes / 1024;
    if (kib < 1024) return '${kib.toStringAsFixed(1)} KiB';
    final mib = kib / 1024;
    if (mib < 1024) return '${mib.toStringAsFixed(1)} MiB';
    return '${(mib / 1024).toStringAsFixed(2)} GiB';
  }

  /// 「我的」頁彈出的窗口：有首頁背景就跟著它，沒有就照主題。
  Future<({AdaptiveSheetColors colors, BackgroundPreset? preset})>
  _profileSheetBackdrop() async {
    final backdrop = await homeSheetBackdrop(_boundBackgroundPreset);
    return (
      colors: backdrop?.colors ?? AdaptiveSheetColors(null),
      preset: backdrop?.preset,
    );
  }

  Future<void> _showBackupSheet() async {
    await _refreshLastBackupTime();
    if (!mounted) return;
    final legacyStats = await BackupService.getLegacyExportStats();
    if (!mounted) return;
    final (:colors, :preset) = await _profileSheetBackdrop();
    if (!mounted) return;
    final danger = colors.palette == null ? Colors.red.shade400 : colors.danger;
    var showAutoBackupInfo = false;
    final action = await showModalBottomSheet<_BackupSheetAction>(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.9,
          ),
          child: AdaptiveSheetFrame(
            colors: colors,
            preset: preset,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.center,
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.secondary.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Icon(Icons.save_outlined, size: 20, color: colors.accent),
                      const SizedBox(width: 10),
                      Text(
                        L.get('me_backup_title'),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: colors.primary,
                          fontFamily: YanciTheme.fontFamily,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => setSheetState(
                          () => showAutoBackupInfo = !showAutoBackupInfo,
                        ),
                        tooltip: L.get('me_backup_auto_title'),
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(
                          Icons.error_outline_rounded,
                          size: 22,
                          color: colors.accent,
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          Navigator.pop(sheetContext, _BackupSheetAction.share);
                        },
                        tooltip: L.get('me_share_backup'),
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(
                          Icons.share_outlined,
                          size: 20,
                          color: colors.accent,
                        ),
                      ),
                      if (!legacyStats.isEmpty) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: () {
                            Navigator.pop(
                              sheetContext,
                              _BackupSheetAction.cleanup,
                            );
                          },
                          tooltip:
                              '${L.get('me_cleanup_exports')} · '
                              '${L.fmt('me_cleanup_exports_sub', [legacyStats.fileCount, _formatByteSize(legacyStats.totalBytes)])}',
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.cleaning_services_outlined,
                            size: 20,
                            color: danger,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(sheetContext)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: showAutoBackupInfo
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                            child: Text(
                              '${L.get('me_backup_auto_title')}\n'
                              '${L.get('me_backup_auto_sub')}\n'
                              '${L.fmt('me_backup_last', [_formatBackupTime(_lastLocalBackupAt)])}',
                              textAlign: TextAlign.end,
                              style: YanciTheme.bodySmall.copyWith(
                                color: colors.secondary,
                                fontSize: 12,
                                height: 1.6,
                              ),
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                  Center(
                    child: TextButton(
                      onPressed: () =>
                          Navigator.pop(sheetContext, _BackupSheetAction.sync),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.accent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                      ),
                      child: Text(
                        L.pick(
                          en: 'One-time Wi-Fi device sync',
                          zhTW: 'Wi-Fi單次設備同步',
                          zhCN: 'Wi-Fi单次设备同步',
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  _buildBackupSheetAction(
                    colors: colors,
                    icon: Icons.save_outlined,
                    title: L.get('me_export_json'),
                    subtitle: L.get('me_export_json_sub'),
                    onTap: () {
                      Navigator.pop(sheetContext, _BackupSheetAction.save);
                    },
                  ),
                  const SizedBox(height: 8),
                  _buildBackupSheetAction(
                    colors: colors,
                    icon: Icons.chat_bubble_outline_rounded,
                    title: L.pick(
                      en: 'Import external chats',
                      zhTW: '匯入外部對話',
                      zhCN: '导入外部对话',
                    ),
                    subtitle: L.pick(
                      en: 'Add ChatGPT, Claude, Gemini, Grok, JSON or Markdown windows',
                      zhTW: '追加 ChatGPT、Claude、Gemini、Grok、JSON 或 Markdown 窗口',
                      zhCN: '追加 ChatGPT、Claude、Gemini、Grok、JSON 或 Markdown 窗口',
                    ),
                    onTap: () {
                      Navigator.pop(
                        sheetContext,
                        _BackupSheetAction.importExternal,
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  _buildBackupSheetAction(
                    colors: colors,
                    icon: Icons.file_download_outlined,
                    title: L.get('me_import_json'),
                    subtitle: L.get('me_import_json_sub'),
                    warning: true,
                    onTap: () {
                      Navigator.pop(sheetContext, _BackupSheetAction.import);
                    },
                  ),
                  const SizedBox(height: 8),
                  _buildBackupSheetAction(
                    colors: colors,
                    icon: Icons.settings_backup_restore_rounded,
                    title: L.pick(
                      en: 'Restore from auto backup',
                      zhTW: '從自動備份還原',
                      zhCN: '从自动备份还原',
                    ),
                    subtitle:
                        '${L.fmt('me_backup_last', [_formatBackupTime(_lastLocalBackupAt)])}'
                        '${L.pick(en: ' · previous copy also kept', zhTW: '・另保留上一份', zhCN: '・另保留上一份')}',
                    warning: true,
                    onTap: () {
                      Navigator.pop(
                        sheetContext,
                        _BackupSheetAction.restoreLocal,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 先等待底部窗口完整退出，再建立下一個 dialog/文件選擇器。
    // 若在 pop 動畫期間立即 push，Flutter 會在 InheritedElement 尚未
    // 完成 deactivate 時看到仍有 dependents，觸發 framework assertion。
    if (!mounted || action == null) return;
    switch (action) {
      case _BackupSheetAction.sync:
        final restored = await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => const LocalDeviceSyncScreen(),
          ),
        );
        if (restored == true && mounted) {
          await _reloadHomeAfterRestore();
          if (mounted) {
            showThemedPillNotice(
              context,
              L.pick(
                en: 'Device sync complete',
                zhTW: '設備同步完成',
                zhCN: '设备同步完成',
              ),
            );
          }
        }
      case _BackupSheetAction.save:
        await _handleExportBackup(_BackupExportMode.save);
      case _BackupSheetAction.share:
        await _handleExportBackup(_BackupExportMode.share);
      case _BackupSheetAction.importExternal:
        await _handleExternalChatImport();
      case _BackupSheetAction.import:
        await _handleImportBackup();
      case _BackupSheetAction.restoreLocal:
        await _handleRestoreLocalBackup();
      case _BackupSheetAction.cleanup:
        await _confirmDeleteLegacyExports(legacyStats);
    }
  }

  String _formatBackupTime(DateTime? value) {
    if (value == null) return L.get('me_backup_never');
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
  }

  Widget _buildBackupSheetAction({
    required AdaptiveSheetColors colors,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool warning = false,
  }) {
    final onImage = colors.palette != null;
    final tint = !warning
        ? colors.accent
        : onImage
        ? colors.danger
        : Colors.red.shade400;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: onImage
                ? colors.primary.withValues(alpha: 0.06)
                : YanciTheme.isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.white.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
            border: onImage
                ? null
                : Border.all(
                    color: warning
                        ? tint.withValues(alpha: 0.18)
                        : (YanciTheme.isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06)),
                    width: 0.5,
                  ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: tint),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                        fontFamily: YanciTheme.fontFamily,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.secondary.withValues(
                          alpha: onImage ? 1 : 0.7,
                        ),
                        fontFamily: YanciTheme.fontFamily,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.secondary.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showShopBottomSheet(BuildContext context) async {
    if (!(await ToolFeatureSettings.load()).shopEnabled || !context.mounted) {
      return;
    }
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) =>
          ShopBottomSheet(userPersonaId: _selectedUserPersona?.id ?? 'default'),
    );
  }

  Future<void> _showBackpackBottomSheet(
    BuildContext context,
    String ownerId,
  ) async {
    if (!(await ToolFeatureSettings.load()).shopEnabled || !context.mounted) {
      return;
    }
    showModalBottomSheet(
      sheetAnimationStyle: holtSheetMotion,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => BackpackBottomSheet(
        ownerId: ownerId,
        userPersonaId: _selectedUserPersona?.id ?? 'default',
      ),
    );
  }
}

class _BackupPasswordDialog extends StatefulWidget {
  final bool confirmPassword;
  final AdaptiveSheetColors colors;
  final BackgroundPreset? preset;

  const _BackupPasswordDialog({
    required this.confirmPassword,
    required this.colors,
    required this.preset,
  });

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmationController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmationController.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(
        () => _errorText = L.pick(
          en: 'Enter the backup password.',
          zhTW: '請輸入備份密碼。',
        ),
      );
      return;
    }
    if (widget.confirmPassword && password.length < 8) {
      setState(
        () => _errorText = L.pick(
          en: 'Use at least 8 characters.',
          zhTW: '請至少使用 8 個字元。',
        ),
      );
      return;
    }
    if (widget.confirmPassword && password != _confirmationController.text) {
      setState(
        () => _errorText = L.pick(
          en: 'The passwords do not match.',
          zhTW: '兩次輸入的密碼不一致。',
        ),
      );
      return;
    }
    Navigator.pop(context, password);
  }

  @override
  Widget build(BuildContext context) {
    final confirmPassword = widget.confirmPassword;
    final colors = widget.colors;
    final inputStyle = colors.on(YanciTheme.bodyText);
    return AdaptiveDialog(
      colors: colors,
      preset: widget.preset,
      title: L.pick(
        en: confirmPassword ? 'Encrypt backup' : 'Unlock backup',
        zhTW: confirmPassword ? '加密備份' : '解鎖備份',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            L.pick(
              en: confirmPassword
                  ? 'This password is required to restore the backup. Holt cannot recover it for you.'
                  : 'Enter the password used when this backup was created.',
              zhTW: confirmPassword
                  ? '還原備份時必須輸入此密碼；Holt 無法替你找回。'
                  : '請輸入建立這份備份時使用的密碼。',
            ),
            style: TextStyle(
              color: colors.secondary,
              fontFamily: YanciTheme.fontFamily,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _passwordController,
            autofocus: true,
            obscureText: true,
            style: inputStyle,
            cursorColor: colors.palette?.primary,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: confirmPassword
                ? TextInputAction.next
                : TextInputAction.done,
            onSubmitted: confirmPassword ? null : (_) => _submit(),
            decoration: colors
                .field(
                  labelText: L.pick(en: 'Password', zhTW: '備份密碼'),
                )
                .copyWith(
                  errorText: _errorText,
                  errorStyle: TextStyle(color: colors.danger),
                ),
          ),
          if (confirmPassword) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _confirmationController,
              obscureText: true,
              style: inputStyle,
              cursorColor: colors.palette?.primary,
              enableSuggestions: false,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: colors.field(
                labelText: L.pick(en: 'Confirm password', zhTW: '再次輸入密碼'),
              ),
            ),
          ],
        ],
      ),
      actions: [
        AdaptiveDialogAction(
          color: colors.primary,
          label: L.get('cancel'),
          onTap: () => Navigator.pop(context),
        ),
        AdaptiveDialogAction(
          color: colors.accent,
          strong: true,
          label: L.pick(
            en: confirmPassword ? 'Encrypt' : 'Unlock',
            zhTW: confirmPassword ? '加密匯出' : '解鎖',
          ),
          onTap: _submit,
        ),
      ],
    );
  }
}
