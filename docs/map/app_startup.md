# App 啟動與首幀

## 它是做什麼的（一兩句話）
負責建立 Flutter 根節點、顯示開屏，再補載主題、語言、媒體路徑、下載器、保活與維護工作。首幀不依賴任何可選 platform plugin，避免 iOS plugin channel 卡住時停在原生白屏。

## 資料存在哪（資料表 / SharedPreferences key）
- 啟動流程本身不另存業務資料；報錯捕捉會在 App Support 建立 `diagnostics/pending_crashes.jsonl` 暫存未處理錯誤。
- 主題、語言、保活、小人等仍使用各自既有的 SharedPreferences key。
- Android／iOS 使用 `age_eligibility_v1` 保存本機成年資格（`adult`／`underage`；未設定即待確認），不保存實際年齡。首次設定及既有安裝皆需確認，結果不能在 App 內修改，亦不進可攜備份。
- `legal_consent_version` 保存同意（正版本值）或明確不同意（負版本值）；未設定或舊版本須重新確認。兩份文件共用 `UserSettings.currentLegalConsentVersion`（目前 1），獨立於不可修改的成年資格，只保存於本機，排除備份匯出與匯入。
- 首次設定進度使用 `initial_setup_step`（0～4）與 `initial_setup_mode`；後續畫面內弱提示使用 `weak_guidance_seen_*_v1`，總退出仍由 `weak_guidance_opt_out` 控制。
- 首次收到普通角色回覆後保存 `first_chat_reply_received_v1`；舊資料若已有非嚮導 AI 訊息，側邊欄會只讀遷移這個里程碑。
- 頭像修復仍更新 `characters.avatar_path`、`user_personas.avatar_path` 與使用者頭像偏好。

## 誰寫入（檔案：函式）
- `lib/main.dart`：`main`、`_initializeAfterFirstFrame`、`_startupStep`、`_prepareGlobalErrorCapture`
- `lib/services/app_error_log_service.dart`：`prepareCrashCapture`、`recordUnhandledSync`
- `lib/screens/splash_screen.dart`：`_startSequence`
- `lib/screens/splash_screen.dart:_firstRoute` 在初次語言選擇後／前往首頁前檢查 `UserSettings.canUseHolt`。`lib/screens/age_eligibility_screen.dart` 先顯示年齡資格，再顯示 `assets/legal/` 中的三語使用條款與免責聲明正文，滑到頁尾後可勾選兩項確認。拒絕條款可重新閱讀；未成年或拒絕條款皆可匯出本機加密備份，Android 開啟系統卸載確認，iOS 顯示刪除 App 指引。設定頁的法律與開源區可重讀同一份本機文件。
- 年齡欄使用 `CupertinoPicker` 與 `EdgeFade`，初始項為未選擇；停輪後才更新正式年齡欄位，捲動期間不得繼續。表單固定頂部避免未成年／成年條款區塊切換造成跳動。
- 成年且同意當前版本條款後才完成 `SplashScreen.finished`，恢復通知路由、保活、下載器及 QR 深連結；背景保活每次執行前重讀資格與條款，`ApiSettings.buildAdapter` 亦拒絕不符合條件者。
- `lib/screens/initial_setup_screen.dart:_continueFromMode` 以「日常陪伴／RP 故事／日常與 RP／極簡純聊」一次寫入模式與功能預設；每次選擇都會明確覆蓋該方案負責的開關，避免沿用上一次方案的殘留狀態。舊 `basic`／`advanced`／`custom` 值會映射到新選項。
- 各啟動服務只寫回自己原有的通知器或資料層。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- `lib/main.dart`：`YanciApp.build` 讀主題與語言通知器建立 UI。
- 本流程不注入模型 Prompt。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
無。

## 日常 / RP 差異
- 兩種模式共用同一個 App 啟動流程。
- 首次設定共五步：相處模式、user 身分、第一位 TA、模型連線、日夜主題。模型連線可跳過；API 配置探測失敗不會阻塞純本機流程。
- 「RP 故事」會開啟全域 RP、劇情時間線與世界書自動整理，關閉日常情緒／生物鐘／自我註記；「日常陪伴」關閉全域 RP 並開啟日常工具；「日常與 RP」同時準備兩組能力；「極簡純聊」關閉進階模組，只保留基礎對話。

## 相關開關
- 正式發行版號由 `pubspec.yaml` 提供給 Android 與 iOS。Android 正式簽名 Release APK 使用 ARM64，預設關閉開發者診斷與 cache debug echo。
- 主題、粒子、小人、keep-alive 等沿用各自開關。
- Debug VM 連線不是 App 內設定；無線 iOS Debug 依賴 Dart VM 服務發現或固定埠附著。

## 量大時的風險
- 頭像路徑修復會掃角色與 user persona；資料量很大時仍可能耗時，但已不再阻塞首幀。
- 啟動服務仍依序補載；單項 timeout 只保護後續步驟，不代表底層 Future 被取消。
- 2026-10-28 iPhone 無線 Debug 實測曾在 `theme` 步驟記錄 5 秒 timeout，隨後 `flutter run` 顯示 `Lost connection to device`；前者是可繼續的啟動警告，不能單靠它判定黑屏根因。同一工作區改為帶診斷入口的 Profile 後，可不依賴 Flutter debugger 啟動並顯示首頁。
- iOS 無線 Debug 的 Bonjour/mDNS 受 VPN、區網與 CoreDevice 隧道影響，可能長時間停留在原生啟動畫面；固定 VM 埠可避開隨機服務發現延遲。
- 純 Debug 使用 JIT；從後台強制結束後由桌面獨立重開，可能在可執行記憶頁配置時遭 iOS `SIGKILL`。需要可獨立重啟又保留 Holt 內建診斷入口時，優先使用 Release 並傳入 `HOLT_ENABLE_DEVELOPER_DIAGNOSTICS=true`；它不提供 VM／熱重載，但不依賴 Flutter tooling。Profile 在目前 iOS／Flutter 實測也可能要求由工具啟動，不再當作固定的獨立安裝方案。
- `flutter run` 顯示 `Lost connection to device` 後，即使裝置上仍留有 Runner 程序，畫面也可能停在黑屏；`flutter attach` 不一定能重新發現該 VM。開發時先終止殘留程序，再重新執行固定埠的 `flutter run` 建立 JIT／VM 連線；這不需要卸載或清除 App 資料。
- iOS 14+ 的 Debug 版若與 Flutter 工具失聯，從桌面獨立重開會顯示「debug mode Flutter apps can only be launched from Flutter tooling」的黑底系統提示。需要脫離電腦正常重開時，使用原地覆蓋的 Profile／Release 版；覆蓋前先備份完整 App 容器並驗證資料庫和媒體。
- 全域 handler 只能保存進入 Flutter／Dart 錯誤通道的未處理錯誤；原生 `SIGBUS`、Jetsam 與 iOS 系統 `.ips` 不在 App 沙盒可讀範圍，需另由 Mac／系統診斷取得。
- 首頁本地備份仍以一小時為週期；啟動與真正進入 paused／detached 時只在備份已到期才建立 SQLite 原子快照。iOS 短暫 `inactive`（控制中心、系統浮層等）只停動畫，不再強制 `VACUUM INTO` 整份資料庫。

## 相關測試檔
- `test/startup_and_motion_test.dart`
- `test/first_launch_language_test.dart`
- `test/initial_setup_test.dart`
- `test/avatar_image_path_service_test.dart`
- 操作手冊：`docs/ios_build_install_troubleshooting.md`

## ❓ 不確定的地方
- 不同 iOS／Xcode 版本下無線 Dart VM 服務發現延遲沒有穩定上限；這是開發連線條件，不代表 profile/release 啟動耗時。

## 首次設定與首頁微引導（2026-11-24）
- 第 1 步的「later」相容 key 現在顯示為「極簡純聊」，只保留基礎對話；同頁可直接進入備份還原。
- 第 2 步的名字與一句話簡介會同步寫入 `user_personas.default`；第 3 步提供關係快捷膠囊與嚮導捏人提示。
- 第 4 步可在頁內選 provider、保存 Key／自訂 Base URL、載入或手動選模型；模型選擇同步加入 provider-aware 收藏，預設可綁定記憶摘要模型。
- 共用 `_SetupLayout` 使用可捲動的自然內容高度與至少一個視窗高的容器，以剩餘空間分配標題、內容與底部操作；模式頁可縮減間距讓備份還原入口優先露出，連線頁保留 12pt 頂部間距。
- 第 5 步日間／夜間預覽以當前停留頁籤一次套用，不再彈出二次確認。

## 打開資料庫
- 平常只用內附 SQLite（FFI，WAL）。系統 SQLite 只在檔頭版本 1～65 時開一次，用來拆舊 FTS4；**不要讓它碰新庫**：Android 會把 WAL 改回 TRUNCATE，App 退出再進就永久 `database is locked`。

## 開屏畫面（2026-12-24）
- 主題工坊最下面「開屏」（`lib/widgets/splash_style_card.dart`，key `splash_style`，跟著偏好備份）：常駐平常（預設）／節氣／聖誕樹／跨年，另有開關「跟隨節日自動替換」（`splash_follows_festivals`，預設開，當天蓋過常駐畫面）；旁邊「預覽」直接播一遍；選「節氣」時下面列出二十四個，點哪個就照它交節當天的樣子播（`SplashScreen.previewTerm`），不改常駐的選擇。選「聖誕樹」天天有樹和帽子，「聖誕快樂」只在 12/24、12/25 出現。以後加新畫面：`SplashStyle` 加一項，有日子的接進 `_festivalScene`。預覽一律放選的那個，不看開關。
- 開關開著時，裝置日期 12/24、12/25 換成聖誕畫面；首次啟動選語言那次與「減少動態效果」不放。`lib/widgets/christmas_splash.dart`：`ChristmasTreePainter`（一根線繞成樹、燈跟著亮）、`SantaHatPainter`（帽子）；時序在 `splash_screen.dart:_startSequence`，比平常多約 1 秒。星星先亮，線往下畫（1.2 秒）逐顆點亮，畫完整棵一起亮一下，之後輕閃輕晃；各段時間都在 `splash_screen.dart:_scenePainter`／`_otterPainter`（秒數）。
- 退場：內容原地淡掉、底色不動，0.3 秒後第一頁用 `_FadeInPageRoute` 原地淡入（0.65 秒），不走平台的側滑；減少動態效果時直接換。
- 主題工坊的開屏卡：選了只是看，按「使用」才寫入 `splash_style`＋`splash_style_detail`（指定的節氣／農曆節日，空＝跟著當下節氣）。指定的那個跟預覽一樣帶名字或祝福；當天節日仍可蓋過。
- 農曆節日（`lib/services/lunar_festival.dart`＋`lib/widgets/solar_term_lunar.dart`）：除夕燈籠與福字（福字正貼，不倒，作者定案）、春節鞭炮紅包、元宵天燈湯圓。日期只有一張「大年初一」表，2027～2060，超過就不換。常駐「春節」平日放初一那個、沒有祝福。
- 代碼水獺（`lib/widgets/code_splash.dart`）：不走 logo 那一欄，整個螢幕自己畫；一萬多字先畫成一張圖，每幀只上色。輪廓圖一秒內讀不到就退回「平常」。
- 節日畫面整塊往下讓螢幕高度的 8%（`splash_screen.dart:_sceneDrop`），因為樹、雪、煙花都往水獺上方長；「平常」不動。
- 帽子位置照 `assets/images/holt_logo.png` 量的，換 logo 要一起調。平常日想看：`SplashScreen(today: DateTime(2026, 12, 25))`。
- 跨年（`lib/widgets/new_year_splash.dart`）：1/1 舊年份被一點光沿筆畫描亮，光竄上去炸成煙花，要換的那幾位亂碼（`#&*%@$`）翻成新的一年，一顆光落在水獺鼻尖；12/31 只描亮，最後一位閃兩下亂碼又忍回去，不炸、沒有祝福。年份看裝置日期，12 月看的是即將到來的那年，每年自動，換十年時一次翻兩位。
- 數字是 `lib/widgets/splash_glyphs.dart` 裡的輪廓＋筆順（取自 Dancing Script，OFL），沒有另外打包字型檔。
- 二十四節氣（`lib/widgets/solar_term_splash.dart`，畫面按季分在 `solar_term_spring／summer／autumn／winter.dart`，共用筆刷在 `solar_term_pen.dart`）：開關開著時交節當天整天換上；常駐「節氣」天天放正在過的那個，到下一個交節為止。節氣名在 Holt 底下，三語，只在交節當天出現。12/24、12/25、12/31、1/1 節日優先。
- 節氣日期是算的（`lib/services/solar_term.dart`：`SolarTerm.current`／`startingOn`，心情日曆與角色的時間提示共用，太陽視黃經，以東八區的日子為準），不用每年補表；攝動項不能省，交節在午夜前後的年份會差一天。
- 座標以 340×410 的背景為準，logo 左上角在 (80,190)；水獺身上的東西 `front: true`。爪子要蓋住的（圍巾、銀杏、蜻蜓）用 `_Pen.underPaws`，換 logo 要重量 `_paws`、`_eyes`、`_crown`。淺色主題的替代色在 `_onLight`。
- 驚蟄、小寒的眼睛是畫的（`SolarTermEyeHoles` 先把 logo 的眼睛挖掉）。小寒的霧 `MinorColdFogPainter` 蓋在整欄上面，那行「小寒」也由它畫。
- 選語言那頁（2026-12-25）：`lib/widgets/welcome_splash.dart:WelcomeOtter`，水獺吹捲捲笛，每吹一下自己被震得往後漂（logo 沿水面切兩半各晃各的），周圍冒彩色玻璃小泡泡（還沒選語言，所以不放招呼字）；伸直時 Holt 逐字出來，第一下捲回去後選項才浮現，之後每 5 秒吹一下直到選好。選項的位置從頭留著，水獺不會被頂動。減少動態時停在伸直。作者定案：不要彩帶；泡泡的線要細。位置照 logo 量的，換 logo 要重量。首次設定主題頁標題只寫「主題」，完成鍵填滿該主題的重點色。
- 常駐「喇叭」（2026-12-25，`SplashStyle.blower`）：同一隻 `WelcomeOtter`，只吹一下，捲回去後再看 0.7 秒泡泡就退場，全程約 3.5 秒；位置跟「平常」相同，沒有往下讓。
