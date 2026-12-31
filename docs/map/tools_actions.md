# 工具與動作協議

## 它是做什麼的（一兩句話）
把模型想執行的功能動作統一成 Holt action，再交給本地工具執行器、記憶處理器或功能服務。可接受原生 tool call、JSON，並保留 XML 相容通道。

## 資料存在哪（資料表 / SharedPreferences key）
- 協議本身主要是請求／回覆記憶體物件：`ToolCall`、`HoltAction`、`ToolResult`。
- 實際結果寫入各功能自己的資料表，例如 `memories`、`pending_memory_actions`、`emotion_points`、`character_diaries`、`chat_diagnostics`。
- 功能開關由 `lib/services/tool_feature_settings.dart` 及其設定儲存處管理。

## 誰寫入（檔案：函式）
- 模型動作解碼：`lib/services/model_action_protocol.dart:ModelActionProtocol.decodeToolCalls`、`decodeJson`
- 舊格式正規化：`ModelActionProtocol.normalizeForLegacyProcessors`
- 執行與權限：`lib/services/tool_runner.dart:ToolRunner.run`
- 各功能 processor：`lib/services/memory_actions.dart:MemoryActions` 及日記、情緒、生物鐘、商店、婚姻、郵件等服務。
- 執行結果由各功能服務寫回自己的資料表或 SharedPreferences。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 靜態工具說明：`lib/services/tool_prompts.dart:ToolPrompts`，由 `chat_screen_prompt_parts.dart:_buildCommonStaticParts` 分組加入 static prompt。
- 自由日記：`記憶與角色功能 → 自由日記`（`free_diary_enabled_v1`）開啟後，`ToolPrompts.freeDiary` 把既有 `diary.write` 能力常駐 static 工具區；`CharacterDiaryService.buildNightPrompt` 同時停用舊的晚間 28% 隨機邀請。兩種模式共用同一個每日一篇、日常 scope、私有動作剝離與 SQLite 寫入入口；功能模組的「日記」或「工具系統提示詞」關閉時仍不提供能力。
- 輸入框悄悄話：`ToolPrompts.whisper` 在穩定工具說明中定義 `whisper.set`；`lib/services/whisper_service.dart:WhisperService.runtimeInstruction` 在每輪 request-only 動態區帶入目前角色名與 user persona 名，限定內容只能是角色以自己的口吻對 user 說的短話。這個限制只作用於輸入框提示，不把日常模式變成 RP 身分鎖。
- 日常模式的模型主動來電以 `call.start` JSON action 為優先格式；`ToolPrompts.voiceCall` 同時提供 `<call>開場白</call>` 相容格式給無法穩定輸出結構化 JSON 的模型。兩者都由 `ModelActionProtocol.normalizeForLegacyProcessors` 匯入既有來電執行路徑，串流顯示由 `ModelStreamDecoder` 隱藏。
- RP 時間線／劇情狀態修正說明由 `lib/services/memory_actions.dart:MemoryActions.rpCorrectionRuntimeInstruction` 產生；只在 `isRpCorrectionIntent` 判定本輪確實為修正意圖時進 request-only 動態區，不常駐 static prompt。
- 動作結果與本輪證據由 `chat_screen_generation.dart:_sendMessageLocked` 組入 live state 或回覆處理流程。
- `chat.search` 的 SQLite 結果由 `chat_screen_generation.dart:_sendMessageLocked` 組成 request-only 二段檢索內容；`ConversationTimeContext.formatAbsoluteTimestamp` 把每條 `created_at` 格式化為完整年／月／日、星期與時：分，不再只給日期。
- 最新 user 訊息包含通過既有來源網址安全檢查的公開 HTTPS 網址時，即使沒有另寫「上網查」，`WebSearchIntentParser.firstSafePublicHttpsUrl` 也會把第一個網址交給既有受控瀏覽器：顯示 host 供 user 確認後直接開頁、讀取文字，再把 request-only evidence 交給聊天模型；不再把整句網址訊息送去 Gemini／Exa 等 grounded search。一般沒有網址的明確搜尋要求仍走 `explicitUserQuery` 與原本的多 provider 搜尋預檢。兩者都受網路搜尋開關與 ToolRunner 網路權限約束；localhost、私網、帶 user info、非 443 port 與 HTTP 不會自動觸發。網址原文仍作為 user history，頁面證據不寫聊天、備份或 cacheable prefix，也不修改 static 工具 Prompt。
- 網路搜尋開啟時，`ToolPrompts.webBrowser` 提供單一 `browser.act` 動作；`BrowserToolBridge` 經 `ToolRunner` 執行，首次 `open` 顯示 host 並由 user 確認。`BrowserAutomationService` 維持一個暫時工作階段，`ModelBrowserScreen` 以可見的 incognito WebView 執行 inspect／tap／type／scroll／back／screenshot／finish。每個 user 回合最多五步；一般步驟只回傳 3500 字內的可見文字與 40 個編號元素，只有模型明確要求才附 68% JPEG 畫面。頁面文字與截圖只放 request-only evidence／暫時多模態訊息，不寫聊天、備份或 cacheable prefix。密碼／檔案／送出、下載、彈窗、跨域、HTTP、非 443、私網與 localhost 全部阻止。
- `ToolPrompts.webSearch` 三語指引要求依最新真實 user 意圖判斷，只有明確要求公開查詢或準確回答需要即時／缺漏外部事實才搜尋；談論搜尋模型、搜尋設定或工具本身應直接回答或先釐清。啟用搜尋後目前一般查詢可自動執行。`webBrowser` 只在確有開頁／特定頁面互動需求時使用。此為靜態工具 Prompt 調整，`WebSearchIntentParser.explicitUserQuery` 預檢、模型 action 解析及既有網路權限邏輯維持原狀。
- `BrowserToolBridge.createDefinition` 啟用 `ToolRunner` 的 `timeoutStartsAfterPermission`，等待 user 確認不消耗執行時間，仍可取消；各其他工具沿用原計時。`BrowserAutomationService` 給首次開頁 60 秒（同一安全 host 的 WebView `onLoadStop` 完成），初次讀取及後續操作各 15 秒；外層 80 秒為執行保護。載入、操作逾時以 `browser.load_timeout`／`browser.operation_timeout` 回傳三語提示，主頁載入錯誤則立即回報。取消、逾時或手動關閉會使工作階段的等待與操作結果失效、移除對應瀏覽器路由並解除活動紀錄；晚到的頁面不得執行舊讀取，已啟動的 JavaScript 回傳也不再進後續模型請求。
- 公開網路搜尋成功證據由 `WebSearchFollowUp.evidenceFor` 放入 request-only evidence；`WebSearchFollowUp.ensureGroundedReply` 會檢查最終正文，若較弱主模型只留下短確認句、沒有任何可辨識的搜索事實，則以已驗證且清理過的搜索供應端答案補足正文（最多 2200 字），避免「搜索成功但角色沒回答內容」。已有實質答案時不重複追加。部分失敗只向主模型提供「部分未取得可靠證據」的語義狀態。若全部來源失敗，`WebSearchFollowUp.hasNoVerifiedEvidence` 會跳過主模型故障講解，直接使用本地三語提示；服務商、API key、路由、限流與 HTTP 錯誤只保留在 Thinking／診斷，不進角色正文，也不會拿舊聊天中的錯誤冒充本輪結果。
- Gemini 官方 API 若把完整 Holt action（含 `image.draw`）放進 thought part、沒有另寫正文，`ModelActionProtocol.hasExecutableAction` 會把它視為有效工具回覆；`GeminiService` 不再把這類回覆當 thought-only 失敗重試。上層仍先把 action 搬出 `<think>`，再走既有畫圖消息、生成中動畫與圖片掛載流程；無效或未知 JSON 仍 fail-closed。
- AIHubMix 生圖依模型分流但都只提交一次、不自動重試：Gemini／Nano Banana 類以 `/v1/chat/completions`、`modalities=[image,text]`、`stream=false` 請求，優先解析 AIHubMix 實際回傳的 `message.multi_mod_content[].inline_data`，並兼容 `images`／`image_url`；其他圖片模型沿用 `/v1/images/generations`。Base64 立即落地，HTTPS URL 以同一 Bearer Key 下載，避免成功生成後因受保護短鏈而看不到圖片。
- 郵件草稿由 `lib/services/email_draft_launcher.dart:EmailDraftLauncher.buildUri` 交接給外部郵件 App；點擊時先列出目前可開啟的「系統郵件／Gmail」，標記並保存上次選擇，但每次仍由 user 決定。系統郵件走 `mailto:`，Gmail 走 `googlegmail:///co`；兩者的收件人、主旨與正文都採百分號編碼，空格固定為 `%20`，避免 Gmail 把表單編碼的 `+` 顯示成正文。
- `ToolRunner` 從 `ToolRegistry` 讀取定義、權限與執行器；受保護操作先經 permission policy。
- 動作標籤與隱藏結構化內容在回覆呈現前由協議／處理器分離，正文只保留可見文字。
- 隱藏標籤清單只有一份：`lib/services/protocol_tags.dart:ProtocolTags`（block／standalone）。串流解碼、`VisibleModelOutput`、氣泡、`_stripInternalToolCalls`、聯網搜尋收尾都讀它；裸輸出的 `{\"actions\":[…]}` JSON 動作包絡也由串流解碼器按括號深度暫存並從正文隱藏，未閉合時 fail closed。新增標籤只要：①加進 ProtocolTags ②寫處理器。文字與圖片只有一條發送路徑（`_sendMessageLocked`），不用兩邊各改一次。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
協議層不做記憶檢索。模型可以透過 `memory.force_recall`、聊天搜尋／網路搜尋等 action 請求其他服務處理；`memory.force_recall` 的下一輪執行由 `Retriever.buildMemoryPrompt` 同時比對正文與 triggers，成功送達才消耗請求並喚醒清晰度。

## 日常 / RP 差異
- 工具框架兩種模式共用。
- 可用功能、注入規則與資料 scope 由模式與功能開關決定；RP 額外使用故事、時間線、世界書相關動作。
- `ToolRunner` 的 permission requirement 可按模式覆寫。

## 相關開關
- `tool_feature_settings.dart` 的功能模組開關。
- 記憶、情緒、生物鐘、日記、畫圖、搜尋、郵件、社交、婚姻、貝殼等功能開關。
- API provider 是否支援原生 tool call／結構化輸出。
- 自訂 OpenAI-compatible 中轉站可在 API 設定展開「中轉站能力設定」，明示 developer role、中段 system、cache_control 與 tools。tools 此處表示運輸能力，實際是否送工具仍由功能與 adapter 路徑決定。

## 量大時的風險
- 多數工具 prompt 在 static 區；改動會使穩定前綴改變並可能影響 cache。RP 修正協議是按需加入的 request-only 例外，不改變後續一般回合的快取前綴。
- 動作過多或無效 JSON 會增加解析與重試成本；協議目前對無效 JSON 採失敗關閉。
- 本地 mutation、網路與外部副作用若權限政策放行，失控動作可能造成資料變更。

## 相關測試檔
- `test/model_action_protocol_test.dart`
- `test/tool_runner_test.dart`
- `test/memory_actions_test.dart`
- `test/tool_feature_settings_test.dart`
- `test/openai_compatible_capability_test.dart`
- `test/prompt_locale_test.dart`
- `test/model_stream_decoder_test.dart`
- `test/whisper_service_test.dart`
- `test/chat_search_follow_up_test.dart`
- `test/conversation_time_context_test.dart`
- `test/email_draft_test.dart`
- `test/character_diary_service_test.dart`
- `test/free_diary_settings_test.dart`
- `test/aihubmix_service_test.dart`
- `test/services/image_generation_client_test.dart`
- `test/web_search_follow_up_test.dart`
- `test/web_search_intent_test.dart`
- `test/web_search_service_test.dart`
- `test/web_search_thinking_node_test.dart`
- `test/browser_automation_service_test.dart`

## ❓ 不確定的地方
- 某個 provider 是否真正支援原生 tool call，不能只由模型名稱推斷，應以 adapter 能力與實際回覆判定。
- 各功能 processor 的完整 action 清單會隨功能增加；這裡記錄協議層與主要入口，不代替工具 prompt 原文。
- 模型沒照格式寫的動作（2026-12-26）：`ModelActionProtocol._repairActions` 先補回標準區塊再執行，涵蓋「動作名當標籤」`<diary.write>{…}</diary.write>`、漏哨兵的 `{"actions":[…]}`、JSON 字串裡直接換行。新增動作若用新的前綴（`xxx.`），要加進 `ProtocolTags.actionNamespaces`。落單的收尾標籤由 `VisibleModelOutput` 剝掉。
- `search.chat` 範圍由窗口決定（日常／當前 RP 故事線），模型填的 scope 只解析、不採用；見 `DatabaseHelper.searchMessages`。
