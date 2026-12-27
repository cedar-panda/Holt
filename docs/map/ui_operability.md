# UI 操作可靠性

## 它是做什麼的（一兩句話）
統一高頻操作的點擊容錯、文字放大、多角色資料量與減少動態行為；只調整本地 UI，不改聊天或記憶資料。

## 資料存在哪（資料表 / SharedPreferences key）
- 操作熱區、語意、字體重排與動效狀態不入庫。
- 角色數量與角色資料沿用既有 characters 資料；頁面指示器只讀目前列表與 `_currentPage`。
- 偏好設定值仍由原 service／SharedPreferences 保存，詳見 `sidebar_settings.md`。
- 首訪提示用可攜偏好 `hint_seen_<id>_v1` 記錄；舊 `weak_guidance_seen_<id>_v1` 會在第一次讀取時遷移，換機還原後不重播。

## 誰寫入（檔案：函式）
- 設定頁本地狀態：`lib/screens/cost_context_screen.dart:_CostContextScreenState._loadSettings` 與各 `_toggle*` 方法。
- 側邊欄數字提交：`lib/widgets/sidebar/sidebar_behavior_settings.dart:_CommittedCountFieldState._commit`。
- 角色輪盤目前頁：`lib/screens/character_list_screen.dart:PageView.builder.onPageChanged`。
- 角色星標：`lib/widgets/character_quick_picker.dart:_toggleStar` 只更新持久星標；`lib/screens/home_screen.dart:_loadCharacters` 僅在重新載入首頁輪盤時把星標角色穩定排在前方，不重排「全部角色」卡片或當場跳頁。
- 角色備注：`lib/screens/character_list_screen.dart:_editCharacterRemark` 原地更新目前卡片，並由 `CharacterRemarkService.recordChange` 留下待下一次成功回覆消耗的一次性變更事件；角色頁大卡第一行保留本名、編輯 icon 緊鄰名字，第二行以可換行的 `（備注）` 顯示。`lib/utils/character_display_name.dart:characterCardDisplayName` 讓首頁緊湊輪盤使用同行的 `名字（備注）`。聊天 AppBar 仍只顯示備注，本名保留於角色資料與 Prompt 身分說明。
- 便箋顯示時間：`lib/screens/home_screen_sheets.dart:_formatNoteTimestamp` 將資料庫 ISO 時間轉為本地 `MM/dd HH:mm`，不再露出 `T`。
- 看圖頁（`message_image_grid.dart:ImageGalleryViewer`）：直式螢幕寬度貼邊、超過螢幕高的上下捲，橫式螢幕整張放進去；左右滑翻頁，放大時橫向手勢歸圖片、拖過邊緣才翻；點一下或往下拖關閉，點兩下放大。
- 頁面第一次讀資料用 `catchFirstLoad`＋`FirstLoadIndicator`（`lib/widgets/first_load_indicator.dart`），不要放光禿禿的 `CircularProgressIndicator`：資料庫打不開時會永遠轉圈。
- 進行中的提示（備份、還原）用 `showThemedPillNotice(busy: true)`，回傳的函式負責收掉；不要用主題色底配白字的 SnackBar。
- 聊天窗口有自訂背景時，提示不用主題色：有底的（膠囊提示、首訪提示、檔案更新、群事件、報錯卡）用 `ChatBackgroundPresetScope.adaptiveColors`（跟輸入框同一套底色與字色），直接壓在背景上的字用 `_inkPrimary／_inkSecondary／_inkAccent`。頁面 State 呼叫 `showThemedPillNotice` 要自己給 `colors: _noticeColors`（State 的 context 在背景範圍外面）；從聊天頁打開的面板照主題色。
- 首頁顯示的便利貼按角色存在記憶體（`home_screen.dart:_homeNotes`），開首頁時把每個角色的先讀好（`_warmHomeNotes`），換角色當下就有；角色寫下新問候由 `HomeNoteService.revision` 通知首頁重讀。讀到之前只佔位，不先閃預設問候。
- 首頁便利貼 BottomSheet 以 `HomeNotesSheetViewport` 跟隨 IME 底部 inset；面板可從 78% 拉到剩餘可用高度頂端，鍵盤開啟時仍可滑到最後一條。歷史便利貼可點選為首頁目前顯示內容，選擇按 character＋user persona 保存；送出按鈕為 44pt 並有三語 tooltip。
- 首訪提示：`lib/services/feature_hint_service.dart:FeatureHintService.markSeen/resetAll` 寫入或重設 `hint_seen_` 前綴；設定頁的「重新顯示所有提示」同時重新啟用既有的全域引導開關。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- `lib/screens/model_browser_screen.dart:ModelBrowserScreen` 是模型操作公開網頁時唯一可見的受控表面：頂部固定顯示目前 host、載入進度、關閉按鈕與「不處理密碼／送出」狀態；user 隨時可以關閉。頁面本體保留原生捲動與縮放，模型操作與 user 看到的是同一個 WebView。
- 氣泡工具熱區：`lib/widgets/chat_bubble.dart:_buildToolbarTapTarget`。
- 待發內容取消與滾底：`lib/widgets/input_bar.dart:build`、`lib/screens/chat_screen.dart:_ChatScreenState.build`。
- 多角色指示：`lib/screens/character_list_screen.dart:_buildPageIndicator`，最多繪製五顆局部圓點並附目前／總數。
- 大字體：`CharacterListScreen.build` 增加卡片高度；`CharacterSignaturePanel._buildPanel` 先量測再決定高度。
- 角色輪盤高度：`CharacterListScreen.build` 依可用螢幕高度取約 40%，並限制在 320～380pt，再疊加既有文字放大補償；iOS／Android 不再使用 310／400 兩套斷裂的固定高度。
- 彈窗與選單表面：初次命名、便箋、歷史編輯／刪除、圖片／文字選單、刮刮卡與轉帳面板共用 `YanciTheme.surfacePanel`／`glassBorder`，沒有新增即時 `BackdropFilter`。聊天氣泡的三點回覆資訊只顯示渠道與模型；面板由目前主題漸層與面板色混合，使用左右對稱留白，長模型名在剩餘寬度自動換行。
- 返回與誤觸保護：通話中系統返回會先確認結束，QR 接力傳送中會先確認停止，接收端掃碼只帶入來源並停在確認頁；下載、驗證、快照與套用期間不可退出，且用同一條語意化進度條持續顯示階段與可計算百分比，不再只剩灰色阻擋層。外部匯入執行中不可退出；角色／user 編輯頁的未保存內容會提示保存、捨棄或取消。便利貼滑刪與封存記憶永久刪除皆有確認。
- 觸控與大字體：記憶釘選、封存恢復／刪除、角色備注、通話設定詞彙、待發禮物取消及貝殼轉帳等高頻控制至少 44pt；首頁輪盤、角色頂部資訊、初始設定與主題色彩標籤依文字倍率增加空間，不以 `TextScaler.noScaling` 強壓文字。
- 首頁手動摘要 BottomSheet 直接指定 `YanciTheme.themedOverlaySurface` 與主題邊界；不向 `showModalBottomSheet` 傳入版本不支援的 `surfaceTintColor`，避免建置失敗。
- 次級表單：`lib/theme/app_theme.dart:YanciTheme.themedInputDecoration` 提供 14pt 圓角、主題填色、0.7px 邊界與 accent 聚焦線；便箋、歷史標題、RP 人物／關係／狀態與世界書編輯共用，僅使用主題色表面，不新增即時模糊。
- RP 資料閱讀：`RpStoryRelationshipScreen` 的人物、關係與狀態使用低對比 0.5px 卡片邊界；狀態類型、敘事層級與進度使用小型主題徽章，世界書既有卡片層級不重複加框。
- 模型入口：`lib/screens/chat_screen_app_bar.dart:_buildAppBar` 擴大中央模型入口熱區並提高次級文字辨識度。
- 窗口狀態面板：`lib/widgets/chat_window_status.dart:ChatWindowStatusSheet.build` 點「當前模型」會在原 BottomSheet 內以 220ms 尺寸／淡入過渡展開模型與「自動／低／中／高」強度；面板限制為螢幕 90% 高並可滾動，短螢幕不溢出。模型清單打開時定位目前選項，頂部模型名稱入口與既有自動隱藏規則不變。
- 這些 UI 狀態不注入 prompt。
- 人設卡頁以 dirty tracking + `PopScope` 攔截返回，提供儲存並離開／捨棄／取消；分享前先保存目前表單，編輯其他角色不偷換全域 active character。
- 世界書、人物與狀態列表預覽不攔截文字選取，整張卡可點；枚舉欄位使用具三語標籤的選擇器。鍵盤彈窗由自持 controller 的 state 管理，退場動畫完成後才 dispose。
- 圖片生成停止會取消本輪 token 並清除 `generating` 佔位，遲到圖片不再寫入訊息；請求失敗或超過 4 分鐘時也會清除佔位、結束動畫並顯示明確提示，不再停留在假的「生成中」狀態。生成卡的線條、節點、底面與光暈由當前主題 `accent` / `accentLight` 推導，切換主題後一起更新；記憶頁系統返回會攜帶摘要修改結果。
- Gemini 畫圖會將 `models/...`、`Nano Banana 2`、`Nano Banana 2 Lite` 與 `Nano Banana Pro` 正規化為官方模型 ID，並識別新的 `gemini-nano-banana-*` 命名。HTTP 額度／計費、權限、模型不存在、安全支援與「成功回應但無圖片」都保留實際類型，再由 `ApiErrorLocalizer` 轉成不暴露內部回應的三語提示；不會在失敗後偷偷換模型或自動發起可能另外計費的請求。
- AI 串流氣泡轉成正式訊息時不重播入場動畫；剛解析出的 Thinking 使用 220ms 的淡入與尺寸過渡，平鋪模式維持在 40pt 頭像列內，一般氣泡模式平滑展開。Memory／Mood 在氣泡底下的時間戳那排（圖示與色點），出現時不推動氣泡。歷史消息、截圖模式與「減少動態效果」不等待這段動畫。
- 「我的」雙頭像紅線仍沿用原六個錨點與手繪走勢，`lib/widgets/user_persona_avatar_pair.dart:_RedThreadPainter._threadPath` 只讓兩個交叉點的進出貝茲切線共線，消除死折角；動畫路徑與播放方向不變。
- 「我的」角色綁定底頁改為複選；綁定超過一個角色時才顯示愛心紅線選擇，手動指定會持久化。首頁切換角色不再反向改寫目前選中的 user persona，未綁定角色會立即沿用「我的」選擇。
- 主題工坊新增可收合的「頭像與 user 流光」：標題與內文字級對齊其他工坊卡片，內含頭像總開關、實心 HSV 色環、飽和度／亮度橫向微調、六格 persona 色票、主題融合／原色與模型改色開關。開啟流光會自動開啟頭像；系統減少動態時只保留靜態光暈與即時色彩更新，不播放循環動畫。
- 主題工坊主頁在色卡輪盤後依序顯示「自訂背景／對話與氣泡／粒子特效」三張主題化分組卡，卡距 14pt，0.8px 邊界取當前 accent 的 15% 透明度；粒子內容預設收起，標題仍顯示目前樣式。氣泡三色票同列，透明度、圓角與亮度直接展示；自訂發送鍵格式提示只在選中自訂樣式時出現。38pt 發送樣式方塊仍保留 44pt 觸控範圍，沒有新增 `BackdropFilter`。
- 首頁角色名稱右側以單顆膠囊同時表示 `RP` 與「在線」，不再將小字懸在卡片外；「我的」三個主入口保留透明表面，只增加低對比 InkWell 壓感，不把頁面變成滿版玻璃框。
- 日記詳情 BottomSheet 使用非全屏擴展的 `DraggableScrollableSheet`；上方視覺空白屬於可關閉遮罩，點擊即可返回日記列表，正文捲動與下拉關閉仍保留。
- 首次設定改為五步並在每頁固定顯示 `x / 5`：相處模式、user 身分、第一位 TA、模型連線、日夜主題。模式用 user 目標命名為日常陪伴／RP 故事／日常與 RP／稍後決定；連線頁可直接進 API 設定或跳過。相處模式頁只等待本機進度與角色狀態，不再被 Keychain／API 配置探測鎖住；補充設定即使仍在載入也不會回寫舊步驟。頁面頂部留白可在放大字體時收縮，避免進入模型連線頁後底部溢出。模式卡在 360×720／放大字體下維持整列可點，主題預覽的單行氣泡為膠囊，多行改用 22pt 大圓角。
- 共用底部導航仍保留主題底色、細邊與選中狀態，但不再繪製玻璃表面的頂部高光；下方陰影與可讀性不變。
- 嚮導入口不再以「已經有 API」為顯示條件，沒有 Key 時仍能先讀本機說明；首頁側邊欄另以四項進度卡陪 user 完成身分、角色、模型與第一則回覆。`FirstVisitHint` 統一承載 API 設定與新窗口的一次性提示，兩顆按鈕都會標記已讀；「問嚮導」以 route argument 傳入問題，`GuideChatScreen.initialQuestion` 只自動送出一次，無可用 API 時沿用本機手冊回答。所有提示共同尊重「無需引導」總退出，隱藏時不佔高度，減少動態時不播放切換動畫。
- 首次語言按鈕使用穩定寬度的膠囊，只有送出中的選項顯示進度，移除箭頭後文字不會左右跳；嚮導推薦問題提供至少 44pt 點擊高度，長文自動改用圓角矩形而非多行膠囊。
- 首頁中心角色卡在有自訂背景且輪盤靜止時顯示螢幕座標對齊的預烘焙模糊切片；滑動時切片淡出，不使用 `BackdropFilter`／`ImageFiltered` 即時模糊。
- 歷史面板標題縮為置中「歷史」，模式膠囊與關閉鈕分置左右；有首頁背景時使用預烘焙區域切片與主題覆色，不使用即時 `BackdropFilter`。
- 「我的」姓名與三個主入口改用正常字重；從「相處方式」往下的入口以 icon＋文字整組居中，不再用右側假空白只把文字推到中線。user 角色輪盤收展時仍裁切高度，完全展開後解除裁切，讓選中頭像光暈自然接到上方姓名而不出現水平硬邊。主題工坊與 RP 劇情／時間線分組容器保留邊界但移除填色，降低資訊量大時的框層堆疊。
- 「我的」user 角色輪盤的「查看全部」使用目前主題重點色；全部角色抽屜不再重複顯示標題，右上角新增 44pt 建立按鈕，關閉抽屜後複用既有的新增 user 角色流程。搜尋、選取與角色資料格式不變。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
無。

## 日常 / RP 差異
- 聊天工具、模型入口與輸入框操作共用。
- 角色輪盤共用；日常與 RP 下方資源內容不同，但頁面指示與卡片高度規則相同。

## 相關開關
- App 字體倍率與系統文字倍率共同影響可變高度。
- 系統「減少動態效果」會停止等待三點、軌道載入、TTS／接聽脈衝循環、通話設定膠囊與側邊欄手風琴位移；狀態本身仍可辨識。通話、故事封存、角色卡、商店／背包與蜘蛛圖面板不再使用即時 `BackdropFilter`。
- 角色頭像、時間線、自我註記等功能開關不改變本文件的操作規則。

## 量大時的風險
- 角色很多時頁面指示保持固定寬度；完整選擇與新增 user 角色交給「全部角色」搜尋抽屜。
- 角色超過十個且尚未星標時只提示一次；星標集合用 SharedPreferences 字串列表保存，首頁採穩定排序，不改角色資料本身。
- 44pt 氣泡工具熱區會增加短消息的最小工具列寬度，但不放大圖標。
- 字體極大時角色卡最多額外增加 72pt；仍需真機檢查最窄螢幕與最長三語文本。

## 相關測試檔
- `test/ui_operability_test.dart`
- `test/input_bar_test.dart`
- `test/chat_bubble_card_width_test.dart`
- `test/chat_bubble_thinking_test.dart`
- `test/chat_bubble_reply_info_test.dart`
- `test/yanci_bottom_nav_bar_test.dart`
- `test/chat_model_picker_test.dart`
- `test/tts_play_button_test.dart`
- `test/rp_worldbook_service_test.dart`
- `test/chat_window_status_test.dart`
- `test/theme_workshop_bubble_customization_test.dart`
- `test/ambient_particles_test.dart`
- `test/initial_setup_test.dart`
- `test/feature_hint_service_test.dart`
- `test/first_visit_hint_test.dart`
- `test/first_launch_language_test.dart`
- `test/gradient_background_transition_test.dart`
- `test/character_display_name_test.dart`
- `test/character_diary_service_test.dart`
- `test/home_notes_sheet_viewport_test.dart`

## ❓ 不確定的地方
- VoiceOver／TalkBack 的實際焦點順序、窄螢幕最大文字、任意自訂背景對比與左緣側邊欄手勢仍需真機驗收。

- 共用外觀層（2026-11-14）：轉場 `theme/holt_page_transitions.dart`（2026-12-25 起 iOS 也用：新頁從最後點按處長出、返回縮回；iOS 右滑返回仍走系統左右跟手。頁面一律用 `MaterialPageRoute`）、開關／滑桿外觀在 `YanciTheme.themeData` 的 `switchTheme`／`sliderTheme`、長頁頂部漸隱 `widgets/faded_scroll_body.dart`、區塊標題 `widgets/section_title.dart`、玻璃 `widgets/glass_surface.dart`、紙感 `widgets/paper_grain.dart`、時段底色 `widgets/gradient_background.dart:timeOfDayTint`。時段底色在 06:00～18:00 完全透明、保持主題原色，18:00 後才漸入夜間冷色，06:00 前則漸退夜色。要改全 app 的樣子先找這幾處，不要逐頁寫。
- 群聊頁（2026-12-11）：`lib/screens/group_chat_screen.dart` 版面對齊單聊——頂欄浮在訊息上、訊息視窗延伸到輸入框後方並用 `ScrollEdgeFade` 上下淡出；背景用 `YanciBackgroundScope.chat`，氣泡與輸入框跟隨聊天背景配色。點空白收鍵盤、拖動收鍵盤、iOS 回彈；只在貼底時跟隨串流與鍵盤升起。「▶ 繼續接話／@角色」改為輸入框上方獨立懸掛的玻璃膠囊（視覺 34pt、熱區 44pt），群聊頂欄圖示與排列不變。同人連發併組、拆分段落、平鋪暫停多氣泡與單聊一致；AI 頭像在群聊固定顯示（辨認說話者），user 頭像跟隨單聊開關。長按任一氣泡為「複製／刪除」。記憶面板改用 `HomeNotesSheetViewport` 可上拉全高、整片可捲，刪除群記憶需確認。
- 群聊首頁與命名細修（2026-12-11）：群聊首頁上方不再拿最近訊息／主題當問候，與單人首頁共用同一份時段預設問候；首頁群卡與群聊頂欄暫時只顯示群名＋人數，不在群名下重複列成員。群名稱與群內名字輸入關閉 iOS 拼字檢查、建議與自動修正，避免專有名字出現黃色雙底線；群主題仍保留自然語言輸入輔助。
- 首頁單人／群聊切換（2026-12-11）：`lib/screens/home_screen_groups.dart:_buildHomeTrackSwitcher` 移除藥丸外框與選中底色，只以重點色＋字重表示選中；有首頁背景時改用背景自適應前景色。每顆熱區 44pt，`ValueKey('home-track-*')` 不變。
- 群聊互相 @ 與設定面板（2026-12-11）：`GroupChatEngine.mentionedMembers` 認 `@名字`／`＠名字`（必接）與至少兩字的純名字提及（按成員健談度擲）；使用者訊息與角色回覆都會解析。角色回覆點到的人由 `group_chat_screen.dart:_queueFollowUps` 插到隊列最前面，每輪最多 `maxChainedRepliesPerTurn`（4）棒。群設定的成員改為可展開卡片：第一行模型與群內名字並排，下面依序是 1v1 記憶、健談度（安靜／普通／話多，只影響群聊）、歷史送法（自動／緩存／上下文）；未加入的角色以頭像膠囊列在下方。
- 按壓回彈一律用 `lib/widgets/pressable_scale.dart:PressableScale`，不要另寫；裡面還有別的按鈕的大卡不要包。首頁換角色的淡化在 `home_screen.dart:_fadeOnSwitch`。
- 歷史抽屜（2026-12-25）：有自訂背景時底是那張圖（模糊 34）＋58% 底色，字色由 `AdaptiveSheetColors` 算；首頁用首頁那張（`adaptive_sheet.dart:homeSheetBackdrop`），群聊裡用那個群的聊天背景，角色頁群聊卡打開的跟首頁同一張（角色頁背景關掉時照主題）。
- 「角色」頁使用當前背景（2026-12-25，預設開）：`YanciTheme.characterPageBackground`（key `character_page_background`，主題工坊→背景→首頁）。由上到下：頁面內容／整頁無邊框卡片（`home_screen.dart:_characterPageCard`，含狀態列與導航欄底下）／粒子特效／模糊 10（`_BackgroundVeil._minBlur`，首頁自己調更糊就跟首頁；進出只動透明度）／首頁原圖。卡片是背景主色 30%，看得到圖；人設卡與群聊卡照主題、不動；卡片以外的字與 icon 走 `page_ink.dart:PageInk.of(context)`，沒開背景時回到主題色。新增會出現在角色頁的元件要用它，不要直接寫 `YanciTheme.textPrimary`。關掉時沿用舊的 86% 主題罩。
- 「我的」頁的備份窗口（含密碼、還原、清理框）與紀念日窗口（含編輯、刪除、選位置）跟首頁背景走（2026-12-26）：`_profileSheetBackdrop()` 給 `colors`／`preset`。`AdaptiveSheetFrame`、`AdaptiveDialog` 裡面自帶 `PageInk`，開關與問號自動換色；要自己捲動的內容用 `AdaptiveDialog.body`。
- 彈窗一律 `showHoltDialog`，底部面板帶 `sheetAnimationStyle: holtSheetMotion`（或用 `showAdaptiveSheet`），都在 `theme/holt_page_transitions.dart`。頁面右上角選單用 `holtMenuItem`，外框在 `popupMenuTheme`。
