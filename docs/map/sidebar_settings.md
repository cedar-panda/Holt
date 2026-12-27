# 側邊欄設定與手風琴

## 它是做什麼的（一兩句話）
側邊欄分五個大標題。項目少的直接在側邊欄展開，其他各開一頁。

## 現在的擺法（2026-12-24 第六版，和下文舊描述衝突時以這段為準）
分組只問一句：**這件事是關於什麼的。** 一個功能的開關、模型、細項在同一頁，不按「開關類／模型類」拆開。新增設定先找它屬於哪個子項；不要在側邊欄第一層加開關。

- 模型：聊天模型（直達 `/api_settings`，收藏模型在那頁）、用量
- 交流與記憶：說話方式、記憶、上下文策略（展開）、摘要（展開）
- RP：詳細設定（RP 模式＋世界書整理＋RP 摘要同一頁）
- TA 會做的事：互動（畫畫／日記／表情／搜尋／貝殼／用到手機的）、聲音、感知到你（展開）、寫給你的（展開）
- App 設定：預設開關、語言字體（字體、字體庫、大小從主題工坊搬來，`FontSettingsCard`）、引導、儲存空間（含法律）、通知（展開）

- 排法全在 `holt_control_sidebar.dart:_entries`，由 `_grid` 固定排兩欄、每行 44 高，單數最後一格留空。沒有副標、沒有「›」（作者定案：對不齊才亂）。
- 選單欄位：`lib/widgets/option_picker.dart:OptionPickerField`，點開是圓角卡片；選模型的都開 `searchable`，搜尋框固定在頂端、目前用的排最前面。設定頁不要再用原生 `DropdownButton` 挑模型。
- 展開後被擋住會自動捲到完整露出：`lib/widgets/reveal_when_grown.dart:RevealWhenGrown`（側邊欄直接展開與 `SidebarAccordionSection` 都包了），使用者自己滑就停。
- 模型那幾格的副標只在收起時預覽（`previewSubtitle`），展開後欄位自己會顯示。
- 自動延續在 iOS 不顯示也不執行：`MemorySettings.keepAliveAvailable`，要恢復改這一處，存過的開關值還在。
- 直接展開：`_SidebarEntry.inline`，內容攤在那一行下面，一次只開一個，側邊欄收起時一併收掉（設定可能在別頁被改，下次重讀）。開頁與展開共用同一個內容本體：`CostContextSectionBody`／`SettingsSectionBody`；頁面外殼是 `lib/widgets/settings_page_scaffold.dart:SettingsPageScaffold`。
- 頁面底下還有內容時浮一顆往下的箭頭（`FadedScrollBody.showMoreHint`），點了往下捲，到底消失。
- 頁內原則（作者定案 2026-12-24）：一頁沒幾項、底下還空著時，不要再點進下一層，內容直接攤在這頁。項目少的頁（摘要、向量召回、聲音）預設展開；整頁只有一塊的（上下文策略、RP 摘要）不畫標題列（`SidebarAccordionSection.title` 不給）。「互動」項目多，維持收合。
- 「記憶」頁最上面是 `lib/widgets/memory_mode_settings.dart:MemoryModeSettings`（原能力模組頁，已移除）：選角色（`showCharacterQuickPicker`，不改聊天中的角色）→ 藥丸選模式（`SegmentedPill`，可拖）→ 進階記憶直接顯示「新記憶免確認」，經典記憶才有「記憶細節」（注入預算、自動寫入、免確認）。模式存在角色身上（`is_spider_web_enabled`）；其餘是全域偏好，說明裡各自寫了共用。經典記憶關掉「自動寫入記憶」時不顯示「新記憶免確認」，因為沒有新記憶可確認。
- 開關大小與對齊只有一份：`HelpSwitchTile.switchScale`（對中縮放）。同一頁混用兩種比例或靠右縮放，右緣就會差幾點。
- 內容頁：`CostContextScreen(section: CostContextSection.*)`（檔名是舊的），擺放在 `_buildSection`；App 設定是 `SettingsScreen(section: SettingsSection.*)`。都不畫框，只用淡線。
- 分割線是主題色直細線（`Divider`，alpha 0.32），側邊欄大標題與頁內 `SectionTitle` 同款。原本垂下來的「一線牽」與風鈴 2026-12-24 拿掉（作者：線亂），不要加回。心跳線只留在首頁、身體頁等本來就在講心跳的地方。
- 「預設開關」是一張清單（`lib/widgets/feature_checklist.dart:FeatureChecklist`，「存成預設」視窗共用）。勾的就是各功能自己的開關，沒有總開關；欄位、儲存與預設都在 `ToolFeatureSettings`。內建「只留記憶」不存檔、不能刪；關掉任何預設都回到套用前的勾選。
- 清單的 `onChanged` 給的是「改哪一項」的函式，不是整份 state：同頁的搜尋、天氣由別的元件存，整份寫回會蓋掉它們。
- 三個元件各自一次只畫一格：`SidebarModelSettings(part:)`、`SidebarBehaviorSettings(section:)`、`SidebarFeatureSettings(section:)`。
- 換摘要模型後 `onChanged` 讓頁面把 `_modelRevision` 加一，摘要觸發換 key 重讀。收藏改動走 `_favoritesRevision`。
- 摘要的開關與觸發條數分屬兩種策略（key 不變），「觸發與偏好」只顯示目前策略的那一組；標準策略只顯示說明與自定義摘要偏好。
- 心情流光範圍在主題工坊「頭像與流光」；「流光呈現」TA 與 user 共用一個，不再跟著 user 流光開關藏起來。
- 已移除：`/functional_models`、`/cost_context`、`/settings` 路由、`FunctionalModelSettingsScreen`、API 頁底部兩條捷徑、側邊欄大分組展開狀態（`sidebar_group_expanded_v1` 不再讀寫，舊值留著無害）。
- 頁面用 `SingleChildScrollView` 不用 `ListView`：回收會丟掉展開狀態與填到一半的欄位。

## 資料存在哪（資料表 / SharedPreferences key）
- 各設定值由對應 service／SharedPreferences 保存，側邊欄本身不另建資料表。
- 自訂中轉站能力保存在 `oai_compat_capability_*` SharedPreferences keys；其中 `oai_compat_capability_vision` 表示該端點是否接受圖片輸入。
- AIHubMix 的 `aihubmix_api_key` 獨立存於安全儲存，聊天模型 `aihubmix_model` 與各來源生圖模型表分開保存；不與 Gemini 或自訂中轉站共用 Key。誤標為 AIHubMax 的舊 provider id、Key、聊天模型與生圖模型會唯讀遷移到 `aihubmix`，避免覆蓋後要求 user 重填。
- 回覆通知開關保存在 SharedPreferences `reply_notifications_enabled`，預設開啟；首次權限請求另記 `reply_notifications_permission_attempted`。
- 初次設定卡讀取 user 身分、角色、本機 API 配置與 `first_chat_reply_received_v1`；完成四個里程碑後自動消失。

## 誰寫入（檔案：函式）
- 群組狀態：`lib/widgets/sidebar/sidebar_accordion.dart:SidebarAccordionCoordinator.activate`
- 區塊展開／收起：`SidebarAccordionSection._expand`、`_collapse`
- 外部預設展開同步：`SidebarAccordionSection.didUpdateWidget`
- 設定載入／本地狀態：`lib/widgets/sidebar/sidebar_behavior_settings.dart:_SidebarBehaviorSettingsState._load` 依 `section` 只讀取該實例需要的設定；`all` 才全讀。
- 數字設定失焦提交：`_CommittedCountFieldState._handleFocusChange`、`_commit`
- 中轉站能力設定：`lib/screens/api_settings_screen.dart:_loadSettings`、`_saveSettings`，UI 在 `lib/widgets/api_compatible_provider_settings_card.dart:ApiCompatibleProviderSettingsCard.build`。
- 表情包辨識模型同時作為跨輪圖片描述的首選視覺模型；沒有可用設定時才依目前聊天來源與已配置的視覺來源降級，不會共用正在串流的聊天 adapter 狀態。
- AIHubMix：`lib/services/aihubmix_service.dart:AihubMixService` 固定使用 `https://aihubmix.com/v1`；API 頁可獨立輸入／測試 Key、取得該 Key 的 `/v1/models` 清單，模型收藏與工具模型保留 `aihubmix` 來源。
- Vertex AI：來源選單與共用 provider 標籤固定顯示 `Vertex AI`，不附加模型家族後綴；模型選單以 Service Account OAuth 從 Model Garden 的 `publishers/*/models?filter=can_predict(true)` 動態載入所有 managed prediction publisher，再排除 embedding、圖片、影片、語音等非聊天型號。模型 ID 保留 `publisher/model`：Claude 走 Anthropic `rawPredict`；`google/gemini-*` 走 Vertex 原生 `generateContent` 並復用 Holt 的 Gemini `cachedContents`／隱式 cache／usage；其他支援 Chat Completions 的 MaaS 模型才走 Vertex `endpoints/openapi`。不內建或預選型號，也不以 prediction 假請求測連線。Google Cloud 不提供專案 Marketplace entitlement 的可列舉 API，因此目錄項目仍需在實際送出時由專案權限與配額驗證；`ApiSettings.hasUsableProviderConfiguration('vertex_ai')` 會實際解析 Service Account JSON、RSA 私鑰、project id 並確認已選模型；Anthropic SSE 串流結束時會補處理未以空行收尾的最後一個事件，避免漏記最終 usage。
- 星標模型以 `provider + modelId` 作唯一身分；Gemini／xAI／OpenRouter／AIHubMix 即使提供完全相同的模型 ID，仍是可同時收藏、獨立排序與獨立選擇的不同項目。取得任一來源的模型清單只補舊版尚未來源化的收藏，不得改寫已存在的 provider-aware 星標；模型列表彈窗會固定捕捉開啟當下的來源，星標非同步完成前即使外層來源狀態改變，也仍寫入原來源 pair。
- 聲音模型與全域 Voice ID：`lib/widgets/sidebar/sidebar_model_settings.dart:_buildVoiceModel`、`_addTtsVoiceId`、`_removeTtsVoiceId`、`_editVoiceIdLabel`；角色專屬綁定另見 `voice_tts.md`。
- 功能模組組合：`lib/screens/cost_context_screen.dart:_saveFeaturePreset`、`_activateFeaturePreset`、`_deleteFeaturePreset`；持久化由 `ToolFeatureSettings.savePreset`／`activatePreset` 負責。
- 回覆通知：`lib/widgets/sidebar/sidebar_feature_settings.dart:_SidebarFeatureSettingsState._setReplyNotifications`；平台權限與通知行為由 `ReplyNotificationService` 負責。
- 初次設定卡：`lib/widgets/sidebar/holt_control_sidebar.dart:_loadSetupProgress`、`_continueSetup`；第一則普通角色回覆在 `lib/screens/chat_screen_generation.dart` 入庫後標記，舊聊天由 `DatabaseHelper.hasAnyAssistantMessage` 補遷移。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 側邊欄容器：`lib/widgets/sidebar/holt_control_sidebar.dart:_HoltControlSidebarState.build`
- 各設定頁讀取對應 service；手風琴狀態不注入 prompt。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
無。

## 日常 / RP 差異
側邊欄外觀共用；各開關是否作用於日常／RP 由功能本身決定，見 `toggles.md`。

- iOS 的 API 頁仍可進入「本機模型／本機 API」，但本機模型頁只顯示平台支援的 Local API，不展示不可用的裝置內模型區塊。OpenRouter 的連線測試已接回實際服務；從嚮導返回 API 設定後會重新載入收藏模型。
- 功能模型項目的主標題為 14pt、副標 12pt，表單與選單 13pt；下拉與文字欄都有圓角底框。TTS Key 與搜尋中轉站 Key 可切換顯示／隱藏，摘要與畫圖展開內容不再多包一層水平縮排卡片。
- 畫圖來源可獨立選 AIHubMix；沿用 AIHubMix 專屬 Key，不跟隨主聊天來源切換。Gemini／Nano Banana 類走 `/v1/chat/completions` 非串流生圖並解析 `message.multi_mod_content[].inline_data`，其他圖片模型走 `/v1/images/generations`；URL 結果會帶同一 Bearer Key 立即下載到本地 `generated_images`，不把臨時連結當持久資料。
- API 頁的「高級 API 設定」彈層與入口已移除；其獨有控制已歸位：Keep-Alive 安靜時段在「花費 → 上下文策略 → 優先緩存」，每次搜尋頁數與每日供應商啟動上限在「體驗 → 網路搜尋」，搜尋專用中轉站端點／Key／模型在「其他功能模型設定 → 搜尋模型」。API 頁仍保留主來源、Key、聊天模型與原有 provider 設定。
- 搜尋專用中轉站未建立獨立資料時仍沿用主自訂中轉站；一旦在搜尋模型卡修改任一欄位，端點、Key 與模型會成組保存，避免只存模型後讓端點變成空值。

## 相關開關
- 用量頁金額分「實際」與「估算」。實際＝渠道在回覆裡帶的美元金額（OpenRouter、xAI；相容渠道讀 `usage.cost`／`estimated_cost`，DeepInfra 走這條）。其餘渠道只有 token，由 `lib/services/model_price_book.dart` 的單價表估算：偏好 `model_prices_v1`，牌價從 AiHubMix／OpenRouter 公開清單抓（進用量頁時，最多一天一次），使用者點模型自己填的優先、不會被覆蓋；不內建任何價錢。估算在讀取時算（`DatabaseHelper.getUnpricedUsage`），不寫回 `usage_logs`，所以改單價會連過去的一起重算。沒有 token 的請求（語音合成）只算次數，列在「算不出金額」。
- 用量頁第三格顯示「預估命中率」：只取 `usage_logs` 中文字聊天與通話的服務商回傳 token，按 `cache read ÷ (uncached input + cache read + cache write)` 計算；adapter 先依各渠道 usage schema 把已內含於 prompt 的快取 token 扣出，Claude 類另列快取桶則不重扣。搜尋、摘要等功能請求不混入分母；沒有可計算資料時顯示 `—`，不以本地字數或理論門檻冒充實際命中。
- 頂部初次設定卡依序提示 user 身分、第一位 TA、連接模型與第一則回覆；點擊會前往第一個未完成項目，前三項完成後會收起側邊欄，讓 user 直接開始聊天。
- 「其他功能模型設定 → 聲音模型」可選來源／模型／預設聲音；ElevenLabs 可直接新增、命名、選擇與移除 Voice ID，列表固定保留 ID 供辨識。
- 「功能模組」右上角加號可把目前的畫圖、貝殼、日記、工具提示、首頁問候與郵件開關保存為具名組合；同一時間最多一組被標記為 RP 自動套用。
- 「回覆通知」預設開啟；關閉後不發 iOS／Android 本機完成通知，再次開啟會向系統重新請求通知權限。
- 側邊欄左上角的嚮導入口保留 48px 點擊區，沒有底色與邊框（作者定案 2026-12-24）；圖示與提示文字用側邊欄主題色，跟右邊的貝殼、背包同色。入口 Column 固定靠左，透明的首次引導文字不再把圖示推向右側；圖示中心與「聊天／花費／體驗」標題文字的左軸對齊。RP 設定頁的世界書開關標題是「世界書自動整理」。
- 關閉工具 Prompt 時，畫圖、Shell、角色日記／信件及自由日記等依賴項會同步禁用並說明原因；啟用 char 心情流光會自動開啟聊天頭像，避免設定存在但畫面無承載位置。
- 無關聯群組展開時會收起上一組；同組是否互斥由 `exclusiveWithinGroup` 決定。
- 側邊欄文字顏色分成固定語意層級：深淺主題都由 `SidebarVisualTokens` 對主題染色的霧面底做對比校正，保留主題色調，分組 accent 至少 4.6:1、副文字至少 4.8:1、主要文字至少 7.5:1。設定說明不再額外疊 62%／72% 透明度令文字看似停用；箭頭、邊界與輔助 icon 仍可使用較弱對比。面板底色也由同一 token 提供，避免背景與文字校正基準漂移。
- 分組 accent 的 4.6:1 是深淺主題共用的硬門檻；`sidebar_text_hierarchy_test.dart` 逐一覆蓋全部內建主題，不能為保留粉彩而只對淺色主題放寬。
- 標題列不再使用左側狀態光點；展開箭頭放在標題與問號之間，與右側 Switch 分離，避免狹窄區域誤觸。世界書仍可用 chevron 獨立收展。
- `SidebarAccordionSection.didUpdateWidget` 恢復持久設定的初始展開狀態時不啟動協調器；只有 user 手動展開才會收起不相關區塊，避免非同步載入時互擠。
- 「上下文策略」本身是預設收合的單行手風琴，副標顯示目前的「標準／優先緩存／限制內容量」。展開後先顯示三選一；選中緩存或限制時直接接續對應細項，不再出現第二層帶 Switch 的重複標題列。`ModelCostPolicy` 仍保存互斥狀態；優先緩存繼續沿用既有 stable prefix，不改 Prompt 組裝、前綴順序或 cacheable 邊界。
- `SidebarAccordionSection` 的一級標題總左距為 18px，預設展開子項總左距 26px、總右距 18px；抽屜面板模糊半徑為 28，右側有 0.6px 微描邊。
- 數字欄位只在編輯結束時保存；收起手風琴、滑動關閉側邊欄或鍵盤 Done 造成的失焦都會提交，避免 `18` 被非同步拆成 `1`／`18` 競態。

## 量大時的風險
- 區塊很多時主要成本是 widget 建構；收起內容仍可能在反向動畫結束前短暫保持掛載。
- 外部更新 `initiallyExpanded` 必須在目前 build frame 結束後再通知協調器，否則 Debug 會拋出 `markNeedsBuild called during build`。
- 開啟側邊欄時 `HoltSidebarShell` 會關閉背景的 `TickerMode`；關閉後恢復，減少動畫背景與全高毛玻璃同時合成的成本。

## 相關測試檔
- `test/sidebar_accordion_test.dart`
- `test/sidebar_feature_settings_test.dart`
- `test/sidebar_behavior_settings_test.dart`
- `test/sidebar_text_hierarchy_test.dart`
- `test/ui_operability_test.dart`

## ❓ 不確定的地方
- 真機快速連續展開多個包含鍵盤欄位的區塊仍需手勢驗收。

## 捲動穩定性（2026-12-19）


## 首頁與嚮導首次微引導（2026-11-24）
- `HoltControlSidebar` 只在抽屜實際可見或桌面釘選時把 `guideShowIntro` 傳給 `GuideEntry`；關閉的 `Offstage` 側邊欄不會提前消耗 8 秒嚮導動畫或標記已看過。
- 首頁 `home_overview` 明確區分底部「對話」與日常便利貼，聊天室 `first_reply_actions` 提示長按重抽／編輯與 Memory 標籤；兩者均受 `FeatureHintService` 與「無需引導」控制。
- 網路搜尋的「每次搜尋網頁數」「每日供應商啟動上限」（2026-12-11）由拉條改為方框輸入（`sidebar_behavior_settings.dart:_compactNumberSetting`），離開輸入框或按完成才保存，超出範圍自動夾回 `WebSearchSettings` 的上下限。側邊欄所有數字輸入（`CommittedCountField`）一併加上細方框，一眼看得出可以點。
- 嚮導入口圖示（`lib/widgets/guide_entry.dart`）：人形＋右上問號整組左移 3.5pt（`_glyphOpticalShiftX`），視覺重心回到點擊範圍中央；點擊熱區與動畫位置不變。
- 自訂背景（2026-12-25）：`HoltSidebarShell.colors` 有值時，面板仍用原本的 `BackdropFilter` 模糊底下固定不動的首頁背景，只把 84～86% 主題色換成 58% 背景底色；`HoltControlSidebar.palette` 給字色。直接攤開的設定與設定頁共用元件：外面包 `PageInk(palette)`，元件用 `SidebarInk.of(context)`／`PageInk.of(context)` 取色，設定頁裡沒有這層就照主題（2026-12-26 起不再墊卡片）。新元件不要直接寫 `SidebarVisualTokens.*`。桌面釘住時照主題。
