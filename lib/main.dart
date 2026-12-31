import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show DartPluginRegistrant, PlatformDispatcher;

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:workmanager/workmanager.dart';
import 'services/x_post_service.dart';
import 'theme/app_theme.dart';
import 'theme/holt_page_transitions.dart';
import 'services/settings_manager.dart';
import 'services/locale_strings.dart';
import 'services/local_model_service.dart';
import 'services/holt_license_registry.dart';
import 'services/keep_alive_service.dart';
import 'services/character_timeline_service.dart';
import 'services/model_cost_policy.dart';
import 'services/custom_font_service.dart';
import 'services/background_preset_service.dart';
import 'services/avatar_image_path_service.dart';
import 'services/app_error_log_service.dart';
import 'services/reply_notification_service.dart';
import 'memory/emotion_coordinates.dart';
import 'screens/splash_screen.dart';
import 'screens/initial_setup_screen.dart';
import 'screens/age_eligibility_screen.dart';
import 'screens/home_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/api_settings_screen.dart';
import 'screens/character_card_screen.dart';
import 'screens/character_list_screen.dart';
import 'screens/memory_screen.dart';
import 'screens/sticker_library_screen.dart';
import 'screens/user_profile_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/voice_library_screen.dart';
import 'screens/theme_workshop_screen.dart';
import 'screens/local_model_screen.dart';
import 'screens/usage_dashboard_screen.dart';
import 'screens/game_screen.dart';
import 'screens/developer_diagnostics_screen.dart';
import 'screens/guide_chat_screen.dart';
import 'screens/error_diagnostics_screen.dart';
import 'screens/local_device_sync_screen.dart';
import 'services/local_device_sync_service.dart';
import 'widgets/yanci_sprite_overlay.dart';

/// 全局主題通知器（任何頁面都能觸發重建）
final themeNotifier = ValueNotifier<int>(0);

/// Personal release builds may opt into diagnostics explicitly. Public
/// distributable builds omit the define and therefore fail closed.
const bool developerDiagnosticsEnabled = bool.fromEnvironment(
  'HOLT_ENABLE_DEVELOPER_DIAGNOSTICS',
  defaultValue: kDebugMode,
);

/// WorkManager 後台任務入口。獨立 isolate，@pragma 保住不被 tree-shake。
/// 保活的後台補針邏輯全在 KeepAliveService.backgroundTick 裡，
/// 這裡只負責接住任務、吞掉異常（失敗就等下個週期，不讓系統重試疊加）。
@pragma('vm:entry-point')
void callbackDispatcher() {
  DartPluginRegistrant.ensureInitialized();
  if (!kDebugMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
  Workmanager().executeTask((task, inputData) async {
    try {
      await KeepAliveService.backgroundTick();
    } catch (e) {
      debugPrint('後台保活 tick 失敗: $e');
    }
    return true;
  });
}

void main() {
  if (!kDebugMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
  WidgetsFlutterBinding.ensureInitialized();
  HoltLicenseRegistry.register();

  // Establish a Flutter root before touching optional platform plugins. On
  // iOS, a stalled preference/file/download plugin used to keep the native
  // launch view on screen because runApp() lived after the entire bootstrap
  // chain. The splash can render immediately now; the same initialization
  // work resumes after the first frame and refreshes its own notifiers.
  runApp(const YanciApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_initializeAfterFirstFrame());
  });
}

Future<void> _initializeAfterFirstFrame() async {
  await _startupStep('crash diagnostics', _prepareGlobalErrorCapture);

  // Android 後台保活調度（iOS 不註冊，靠回前台補針）
  await _startupStep('background scheduler', () async {
    if (!kIsWeb && Platform.isAndroid) {
      await Workmanager().initialize(callbackDispatcher);
      // 前台保活服務的主/服務 isolate 通信端口（flutter_foreground_task）
      FlutterForegroundTask.initCommunicationPort();
    }
  });

  // 讀取主題偏好
  await _startupStep('theme', () async {
    final presetId = await ThemeSettings.getThemePreset();
    YanciTheme.setPreset(presetId);
    await ThemeSettings.restoreThemeBubbleColors(presetId);
    themeNotifier.value++;

    // 讀取自定義微調
    YanciTheme.bubbleOpacity = await ThemeSettings.getBubbleOpacity();
    YanciTheme.bubbleBrightness = await ThemeSettings.getBubbleBrightness();
    YanciTheme.bubbleRadius = await ThemeSettings.getBubbleRadius();
    YanciTheme.starEnabled = await ThemeSettings.getStarEnabled();
    YanciTheme.characterPageBackground =
        await ThemeSettings.getCharacterPageBackground();
    YanciTheme.starDensity = await ThemeSettings.getStarDensity();
    YanciTheme.particleEffectOverride = await ThemeSettings.getParticleEffect();
    YanciTheme.particleEmojis = await ThemeSettings.getParticleEmojis();
    YanciTheme.cloudStyle = await ThemeSettings.getCloudStyle();
    YanciTheme.skyConstellationsEnabled =
        await ThemeSettings.getSkyConstellationsEnabled();
    YanciTheme.aquariumColorful = await ThemeSettings.getAquariumColorful();
    YanciTheme.aiBubbleFlat = await ThemeSettings.getAiBubbleFlat();
    YanciTheme.sendButtonStyle = await ThemeSettings.getSendButtonStyle();
    YanciTheme.sendButtonCustomPath =
        await ThemeSettings.getSendButtonCustomPath();
    YanciTheme.homeBackgroundImagePath =
        await ThemeSettings.getBackgroundImagePath('home');
    YanciTheme.homeBackgroundImageScale =
        await ThemeSettings.getBackgroundImageScale('home');
    YanciTheme.homeBackgroundImageOffsetX =
        await ThemeSettings.getBackgroundImageOffsetX('home');
    YanciTheme.homeBackgroundImageOffsetY =
        await ThemeSettings.getBackgroundImageOffsetY('home');
    YanciTheme.homeBackgroundImageBlur =
        await ThemeSettings.getBackgroundImageBlur('home');
    YanciTheme.chatBackgroundImagePath =
        await ThemeSettings.getBackgroundImagePath('chat');
    YanciTheme.chatBackgroundImageScale =
        await ThemeSettings.getBackgroundImageScale('chat');
    YanciTheme.chatBackgroundImageOffsetX =
        await ThemeSettings.getBackgroundImageOffsetX('chat');
    YanciTheme.chatBackgroundImageOffsetY =
        await ThemeSettings.getBackgroundImageOffsetY('chat');
    YanciTheme.chatBackgroundImageBlur =
        await ThemeSettings.getBackgroundImageBlur('chat');
    final chatAiBubbleColor =
        await ThemeSettings.getChatBackgroundAiBubbleColor();
    final chatUserBubbleColor =
        await ThemeSettings.getChatBackgroundUserBubbleColor();
    final chatBubbleTextColor =
        await ThemeSettings.getChatBackgroundBubbleTextColor();
    final chatThinkingTextColor =
        await ThemeSettings.getChatBackgroundThinkingTextColor();
    final chatBubbleOpacity =
        await ThemeSettings.getChatBackgroundBubbleOpacity();
    YanciTheme.chatBackgroundAiBubbleOverride = chatAiBubbleColor == null
        ? null
        : Color(chatAiBubbleColor);
    YanciTheme.chatBackgroundUserBubbleOverride = chatUserBubbleColor == null
        ? null
        : Color(chatUserBubbleColor);
    YanciTheme.chatBackgroundBubbleTextOverride = chatBubbleTextColor == null
        ? null
        : Color(chatBubbleTextColor);
    YanciTheme.chatBackgroundThinkingTextOverride =
        chatThinkingTextColor == null ? null : Color(chatThinkingTextColor);
    YanciTheme.chatBackgroundBubbleOpacityOverride = chatBubbleOpacity;
    await BackgroundPresetService.loadActiveIntoTheme();

    // 讀取字體偏好
    final customFont = await CustomFontService.restoreActiveFont();
    final fontCn = customFont?.family ?? await ThemeSettings.getFontChinese();
    final fontEn = customFont == null
        ? await ThemeSettings.getFontEnglish()
        : 'LXGW WenKai TC';
    final fontScale = await ThemeSettings.getFontSizeScale();
    YanciTheme.setFont(fontCn, fontEn);
    YanciTheme.setFontScale(fontScale);
    // 大型自訂字體若跨過 startup timeout，載入完成後仍要刷新已運行的 App。
    themeNotifier.value++;
  });

  await _startupStep(
    'system overlay',
    () => _applySystemOverlay(YanciTheme.isDark),
  );

  // 讀取界面語言
  await _startupStep('locale', L.load);

  // iOS 更新後資料容器 UUID 可能改變；檔案仍在時重接舊頭像路徑。
  await _startupStep(
    'avatar paths',
    AvatarImagePathService.repairStoredPaths,
    timeout: const Duration(seconds: 15),
  );

  // No model-related startup work or notification/deep-link navigation before
  // the installation has confirmed adult eligibility.
  await SplashScreen.finished;
  if (!await UserSettings.canUseHolt()) return;
  await _startupStep(
    'reply notifications',
    ReplyNotificationService.initialize,
  );

  await _startupStep(
    'local model downloads',
    LocalModelService.initializeBackgroundDownloads,
  );

  // 恢復保活（如果有）
  await _startupStep('keep alive', KeepAliveService.instance.restore);

  await _startupStep(
    'model cost policy',
    ModelCostPolicy.validateCurrentSelection,
  );

  // 全局像素小人開關
  await _startupStep('sprite overlay', SpriteOverlaySettings.load);

  // 時間線啟動維護：過期事件清理 + 健康自動回正（fire-and-forget）
  unawaited(
    UserSettings.getActiveCharacterId()
        .then(
          (id) => Future.wait([
            CharacterTimelineService.startupMaintenance(id),
            EmotionCoordinates.startupMaintenance(id),
          ]),
        )
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('Startup step "timeline maintenance" failed: $error');
          return <void>[];
        }),
  );
}

Future<void> _prepareGlobalErrorCapture() async {
  await AppErrorLogService.prepareCrashCapture();
  final previousFlutterHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    AppErrorLogService.recordUnhandledSync(
      error: details.exception,
      stackTrace: details.stack ?? StackTrace.current,
      trigger: 'FlutterError.onError',
      source: 'flutter',
    );
    if (previousFlutterHandler != null) {
      previousFlutterHandler(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  final previousPlatformHandler = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    AppErrorLogService.recordUnhandledSync(
      error: error,
      stackTrace: stackTrace,
      trigger: 'PlatformDispatcher.onError',
      source: 'dart',
    );
    return previousPlatformHandler?.call(error, stackTrace) ?? false;
  };
}

Future<void> _startupStep(
  String name,
  FutureOr<void> Function() action, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  try {
    await Future<void>.sync(action).timeout(timeout);
  } on TimeoutException {
    debugPrint('Startup step "$name" timed out after ${timeout.inSeconds}s');
  } catch (error, stackTrace) {
    debugPrint('Startup step "$name" failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}

@visibleForTesting
Future<void> startupStepForTesting(
  String name,
  FutureOr<void> Function() action, {
  required Duration timeout,
}) {
  return _startupStep(name, action, timeout: timeout);
}

void _applySystemOverlay(bool isDark) {
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: isDark
          ? Brightness.light
          : Brightness.dark,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}

/// 切換主題（兼容舊代碼，新代碼用主題工坊）
Future<void> toggleTheme() async {
  final newIsDark = !YanciTheme.isDark;
  YanciTheme.setDark(newIsDark);
  await ThemeSettings.restoreThemeBubbleColors(YanciTheme.presetId);
  await ThemeSettings.saveThemePreset(YanciTheme.presetId);
  themeNotifier.value++;
  _applySystemOverlay(newIsDark);
}

/// 切換字體（任何地方都能呼叫）
Future<void> changeFont(String cn) async {
  final primary = YanciTheme.fontPairings.containsKey(cn) ? cn : 'Lora';
  final en = YanciTheme.fontPairings[primary] ?? 'LXGW WenKai TC';
  await CustomFontService.deactivate();
  YanciTheme.setFont(primary, en);
  await ThemeSettings.saveFontChinese(primary);
  await ThemeSettings.saveFontEnglish(en);
  themeNotifier.value++;
}

/// 套用已驗證並載入的自訂字體；缺字時回退內置落霞文楷。
Future<void> changeCustomFont(CustomFontInfo info) async {
  await CustomFontService.activate(info);
  YanciTheme.setFont(info.family, 'LXGW WenKai TC');
  themeNotifier.value++;
}

void previewFontScale(double scale) {
  final next = scale.clamp(0.8, 1.5).toDouble();
  if ((YanciTheme.fontScale - next).abs() < 0.001) return;
  YanciTheme.setFontScale(next);
  themeNotifier.value++;
}

/// 切換字體大小（任何地方都能呼叫）
Future<void> changeFontScale(double scale) async {
  previewFontScale(scale);
  await ThemeSettings.saveFontSizeScale(YanciTheme.fontScale);
}

class YanciApp extends StatefulWidget {
  const YanciApp({super.key});

  @override
  State<YanciApp> createState() => _YanciAppState();
}

class _YanciAppState extends State<YanciApp> with WidgetsBindingObserver {
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // X OAuth2 回調 deep link（web 無此需求）
    if (!kIsWeb) {
      _linkSub = AppLinks().uriLinkStream.listen((uri) async {
        if (uri.scheme == 'holt' && uri.host == 'x-callback') {
          if (await UserSettings.canUseHolt()) {
            XPostService.handleCallback(uri);
          }
        } else if (uri.scheme == 'holt' && uri.host == 'sync') {
          try {
            LocalDeviceSyncService.parseSyncUri(uri);
          } on FormatException {
            return;
          }
          unawaited(_openSyncLink(uri));
        }
      }, onError: (_) {});
    }
  }

  Future<void> _openSyncLink(Uri uri) async {
    await SplashScreen.finished;
    if (!await UserSettings.canUseHolt()) return;
    final replaced = await rootNavigatorKey.currentState?.push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => LocalDeviceSyncScreen(initialLink: uri),
      ),
    );
    if (replaced != true) return;
    // 整份資料換過了，底下的頁面都還是舊的，從首頁重新載入。
    if (await UserSettings.shouldShowInitialSetup()) {
      await UserSettings.completeInitialSetup(skipAllGuidance: true);
    }
    rootNavigatorKey.currentState?.pushNamedAndRemoveUntil(
      '/home',
      (_) => false,
    );
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Dart Timer 在後台被凍結，保活的 tick 不會走。
    // 回前台時補針：距上次請求 50-58 分鐘 → 續 TTL；超了 → 不白燒。
    if (state == AppLifecycleState.resumed) {
      KeepAliveService.instance.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([themeNotifier, L.localeNotifier]),
      builder: (_, _) => MaterialApp(
        title: 'Holt',
        debugShowCheckedModeBanner: false,
        navigatorKey: rootNavigatorKey,
        navigatorObservers: [ReplyNotificationService.navigatorObserver],
        locale: switch (L.locale) {
          'zh_CN' => const Locale('zh', 'CN'),
          'zh_TW' => const Locale('zh', 'TW'),
          _ => const Locale('en', 'US'),
        },
        supportedLocales: const [
          Locale('zh', 'TW'),
          Locale('zh', 'CN'),
          Locale('en', 'US'),
        ],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // 像素小人住在最頂層：換什麼路由都在，狀態不丟
        builder: (context, child) {
          // Do not disable the entire widget tree: several business actions
          // complete only after their controller finishes. Decorative widgets
          // read MediaQuery.disableAnimations individually.
          return YanciSpriteLayer(child: child ?? const SizedBox.shrink());
        },
        theme: YanciTheme.themeData,
        initialRoute: '/',
        routes: {
          '/': (context) => const SplashScreen(),
          '/age_eligibility': (context) => const AgeEligibilityScreen(),
          '/initial_setup': (context) => const InitialSetupScreen(),
          '/home': (context) => const HomeScreen(),
          '/api_settings': (context) => const ApiSettingsScreen(),
          '/character_list': (context) => const CharacterListScreen(),
          '/user_profile': (context) => const UserProfileScreen(),
          '/profile': (context) => const ProfileScreen(),
          '/theme_workshop': (context) => const ThemeWorkshopScreen(),
          '/local_models': (context) => const LocalModelScreen(),
          '/usage': (context) => const UsageDashboardScreen(),
          '/game': (context) => const GameScreen(),
          '/guide': (context) {
            final argument = ModalRoute.settingsOf(context)?.arguments;
            return GuideChatScreen(
              initialQuestion: argument is String ? argument : null,
            );
          },
          '/error_diagnostics': (context) => const ErrorDiagnosticsScreen(),
          if (developerDiagnosticsEnabled)
            '/developer_diagnostics': (context) =>
                const DeveloperDiagnosticsScreen(),
        },
        onGenerateRoute: (settings) {
          if (settings.name == '/memory') {
            final args = settings.arguments;
            String charId;
            var initialTab = 0;
            int? sourceMessageId;
            if (args is Map) {
              charId = args['characterId'] as String? ?? 'default';
              initialTab = args['initialTab'] as int? ?? 0;
              sourceMessageId = args['sourceMessageId'] as int?;
            } else {
              charId = args as String? ?? 'default';
            }
            return MaterialPageRoute(
              builder: (_) => MemoryScreen(
                characterId: charId,
                initialTab: initialTab,
                initialSourceMessageId: sourceMessageId,
              ),
            );
          }
          if (settings.name == '/sticker') {
            final charId = settings.arguments as String? ?? 'default';
            return MaterialPageRoute(
              builder: (_) => StickerLibraryScreen(characterId: charId),
            );
          }
          if (settings.name == '/voice_library') {
            // voice_library 用 didChangeDependencies 讀 arguments
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const VoiceLibraryScreen(),
            );
          }
          if (settings.name == '/chat') {
            final args = settings.arguments;
            String convId;
            var manualSummarySelection = false;
            String? backdropCharacterId;
            if (args is Map) {
              convId = args['conversationId'] as String? ?? '';
              manualSummarySelection = args['manualSummarySelection'] == true;
              backdropCharacterId = args['backdropCharacterId'] as String?;
            } else {
              convId = args as String;
            }
            return PreparedPageRoute(
              builder: (context) => ChatScreen(
                conversationId: convId,
                startManualSummarySelection: manualSummarySelection,
                backdropCharacterId: backdropCharacterId,
              ),
            );
          }
          if (settings.name == '/character') {
            final charId = settings.arguments as String?;
            return MaterialPageRoute(
              builder: (context) => CharacterCardScreen(characterId: charId),
            );
          }
          return null;
        },
      ),
    );
  }
}
