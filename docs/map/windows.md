# 窗口與對話

## 它是做什麼的（一兩句話）
管理角色對話窗口、故事線與模式身分，並保存窗口的摘要游標、固定摘要、回覆版本、續接來源與 keep-alive 狀態。

## 資料存在哪（資料表 / SharedPreferences key）
- `conversations`：角色、`context_mode`、`continuity_id`、窗口摘要、游標、標題等。
- `messages`、`message_revisions`：正文、編輯與回覆版本；`messages.created_at` 是每條消息的本地時間來源。v89 起 assistant 消息另存生成當下的 `reply_provider`／`reply_model`，因此切換模型、窗口或重啟後仍可追溯；舊消息保持空值，不用目前設定倒推。
- keep-alive 的窗口／角色／模式／故事線／模型與租約等非正文 metadata 使用 SharedPreferences `keepalive_*`；消息與 static/profile/window/control Prompt 快照改存 App Support 的 `keepalive/active_window_payload.json`，以同目錄暫存檔 flush 後 rename 原子覆寫。舊版八個 `keepalive_cached_*` 明文 key 只讀一次作升級遷移，持久化與停止時一律清除。
- `ChatSessionIdentity` 將 conversation、character、mode、continuity、user persona、worldbook set 綁成快取身分。
- 思考強度與思考鏈顯示都跟角色模型快照同一套：`reasoning_effort_char_v1_<角色>`、`thinking_display_v1_<角色>` 記角色最後選的，同時寫回全域 `reasoning_effort_v1`、`thinking_display_v1`。讀取順序：角色 → 全域 → 舊的窗口覆寫／`thinking_chain_enabled`（開＝模型）。手寫 prompt：`handwritten_thinking_prompt_v1`（通用）＋`handwritten_thinking_prompt_v1_<角色>`。刪角色時一起清。
- 新窗口把當下解析出的 User persona ID 與快照寫入 `conversations`；角色未明確綁定 persona 時，使用「我的」目前選中的 persona，而不是隨機或沿用另一角色綁定。
- v88 起每條 user `messages` 另存 `user_persona_id`／`user_persona_snapshot`：已綁定角色固定使用其綁定 persona；未綁定角色可在同一窗口逐則切換「我的」身分，舊消息仍按發送當時的姓名與頭像顯示。若同一段歷史出現兩個以上 user persona，送模時才在各 user 消息前加 speaker 標記；單一 persona 的既有 prompt 形狀不變。
- 一個角色最多綁一個 user persona；一個 user persona 可綁多個角色。紅線只保存多綁定時 user 手動指定的角色；零個不顯示、一個自動連線、未手動指定時使用最新綁定。

## 誰寫入（檔案：函式）
- 建立／更新窗口：`lib/memory/database_conversations.dart:DatabaseHelper.createConversation`、`updateConversation`
- 故事線：`createRpStoryline`、`setDefaultRpStoryline`、`setRpStorylineArchived`
- 摘要窗口欄位：`ensureConversationWindowSummaryId`、`rotateConversationWindowSummaryId`、`setConversationPinnedSummaryIfAbsent`
- 編輯與回覆版本：`lib/memory/database_reply_variants.dart` 的編輯／版本操作。
- 回覆來源快照：`lib/screens/chat_screen_generation.dart` 在完整文字回覆落庫時寫入；前景串流停止或中斷時，`chat_screen_failure_retry.dart:_persistIncompleteReply` 也把當輪 provider／model 寫進 `statusIncomplete` 消息；`lib/screens/call_screen.dart` 寫入通話回覆；`lib/services/ios_reply_background_task.dart` 將渠道／模型一併放入中斷恢復 checkpoint。
- keep-alive：`lib/services/keep_alive_service.dart:KeepAliveService.rememberActiveWindow`、`start`

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 窗口與歷史：`DatabaseHelper.getConversation` 只載入本窗口；普通新窗口的跨窗 bridge 預設為空，不會自動帶入最近窗口正文。
- 日常新訊息的時間感知：`lib/screens/chat_screen_generation.dart:_sendMessageLocked` 讀取同窗口最後一條可見消息；只有 user 明確手動續接時，才會再把已選定來源的最後一條銜接消息納入間隔計算。間隔至少 5 分鐘才把簡短時長放入 request-only `liveStatePart`。
- 開聊天的路由一律用 `lib/theme/holt_page_transitions.dart:PreparedPageRoute`，不要用 `MaterialPageRoute`：頁面載好後 `revealPreparedPage` 才進場，最多等 450ms。
- 開窗不卡：重內容等 `lib/theme/holt_page_transitions.dart:pageEntranceSettled` 再 setState；模糊圖由 `gradient_background.dart:prepareChatBackgroundImages` 開窗前烤好。新頁面第一次排版很重時照用。
- 聊天背景先備好再開窗：`lib/widgets/chat_backdrop.dart:ChatBackdrop`（單聊／群聊共用）。首頁停在某角色就預載，開窗前最多等 300ms；聊天頁 `initState` 直接套用，不再先閃主題底色。新增開聊天的入口要先 `warm…` 並帶 `backdropCharacterId`。
- 續接面板：`lib/widgets/continuation_sheet.dart`（2026-12-25 從聊天頁抽出）。有自訂聊天背景時底是同一張圖的重模糊＋底色，字色由底色算；選窗口、選誰先說都是藥丸。最近兩條原文由聊天頁的 `_buildContinuationBubble` 畫成一般聊天氣泡（思考可展開、無工具列）。面板底與字色在 `widgets/adaptive_sheet.dart`，RP 故事線選單共用。
- 手動續接來源：`lib/screens/chat_screen_rp_continuation.dart:_applyRpContinuationSource` 只在 user 從「繼續這段對話／篇章」選定來源後，將該來源摘要與舊窗口尾部加入本窗口；user-first 續接會把來源／錨點持久化，重開 App 時 `_restoreRpContinuationBridge` 只恢復這個已選來源，不猜最新窗口。
- 固定窗口摘要／自我註記／貝殼快照：`chat_screen_prompt_parts.dart:_buildCommonStaticParts`，進 `windowPart`。
- keep-alive 恢復快照：`KeepAliveService.restore`、背景補針與 `claimVisibleWindow` 以 conversation ID＋cache namespace 驗證 App Support payload。快照另帶 `prompt_revision`，舊快照與歷史偏好中的舊提示詞不再恢復，聊天窗口身分照常保留；第一次正常發訊息重建快照。
- 回覆版本：`lib/screens/chat_screen_reply_variants.dart` 與 `database_reply_variants.dart` 綁定 user message revision；切換 `< 1/2 >` 時正文、附件、狀態與 `reply_provider`／`reply_model` 一起由該版本 snapshot 還原，氣泡資訊卡因此顯示該版本生成時的渠道與模型。
- 模型與思考強度：`lib/widgets/chat_window_status.dart:ChatWindowStatusSheet.build` 在窗口狀態面板原地展開模型清單、獨立思考鏈開關與四檔強度；`lib/screens/chat_screen_actions.dart:_setWindowThinkingDisplay` 與 `_setWindowReasoningEffort` 寫入角色快照；選「手寫」出現 prompt 入口（`handwritten_thinking_prompt_sheet.dart`），不改頂部模型名稱既有自動收合。
- 繼續在這聊（僅日常）：窗口狀態面板 `chat_window_status.dart` 的「繼續在這聊」→ `chat_screen_compression.dart:_confirmAndContinueHere`（確認框「會打斷之前的緩存喔～」，「再等等／知道了」兩顆同為低調色）→ `_continueHere`。確認後 `_continueHereRunning` 會在整段工作期間顯示 `ContinueHereLoadingOverlay`：保留可辨識的聊天背景、以不可關閉的 barrier 阻止重複操作，並持續顯示「正在整理前情」到成功或失敗的 `finally` 收起。流程先把未摘要的訊息逐批壓縮（壓縮本身會旋轉 window_summary_id，讓這些摘要之後可被召回／釘住），再插入隱藏標記 `Message.windowContinueMarker` 並設為 `ctx_anchor:<conversation>` 錨點；`DatabaseHelper.clearConversationStaticPins` 清掉 `pinned_static_summary`／`pinned_static_self_notes`，記憶體內各窗口快照歸零，下一次請求像新窗口一樣重新釘住最新摘要。`CacheSession.beginFreshGeneration` 只清除同一 immutable identity 上一階段的本地 cache-hit／成本估算狀態，不新增 cache epoch、不改 `StructuredPrompt` 五層順序或 cacheable/request-only 邊界；下一句仍走標準新窗口首句路徑，以重拍後的快照與新歷史根建立 provider cache。銜接由 `getTurnsBeforeMessage` 取標記前最後兩個完整回合（取代上一個窗口的銜接，重開 App 也一致）。標記 `promptVisibleText` 為空、不進文字／通話歷史與摘要，畫面顯示為「從這裡接續」分隔線；舊訊息留在錨點前的純顯示段。
- 每個角色的模型快照：`ApiSettings.getCharacterModelSnapshot`／`saveCharacterModelSnapshot`（SharedPreferences `chat_model_snapshot_v1_<characterId>`）。`chat_screen_actions.dart:_applyCharacterModelSnapshot` 在聊天載入時把該角色最後選的模型寫回全域（通話、摘要跟著走）；沒有快照或來源不可用時頂部顯示「選擇模型」，`_onSendMessage` 會先跳出模型選單、不送出，選好才接著送。
- 模型選擇器：`lib/widgets/chat_model_picker.dart:_scrollToSelectedModel` 展開後定位到目前 provider／model，不固定回到清單頂部。

- 歷史抽屜（2026-12-12）：首頁右上角歷史按鈕 → `lib/widgets/history_drawer.dart:showHistoryDrawer`，從右邊滑入、左邊露出 `historyDrawerStripWidth` 一條點了就關，不接邊緣滑動。單人（`home_screen_sheets.dart:_showConversationList`）與群聊（`home_screen_groups.dart:_showGroupConversationList`）共用；列平常只有標題、相對時間（`historyRelativeTime`）與最後一句預覽，往左滑或長按才出改名／星標／刪除。預覽一次查完：單人 `DatabaseHelper.getLastMessageTexts(characterId)`、群聊 `getLastGroupMessages(groupId)`，再經 `historyPreviewText` 剝協議標籤並把所有可見段落壓成一行，不得在第一個換行截斷。搜尋用世代號只採最新結果；刪除保活中的窗口先 `KeepAliveService.stop()`。單人以保活窗口為「目前窗口」強調；群聊沒有保活，不標。背景模糊 `_HomeHistoryBakedSurface` 直接用固定左緣位置算，不量版面。
- 群聊窗口星標：v100 `group_conversations.is_starred`，`setGroupConversationStarred` 不動 `updated_at`；列表 `is_starred DESC, updated_at DESC`。備份匯入缺欄位補 0。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
- 窗口列表：角色、故事線、模式與更新時間等資料庫條件。
- 歷史消息：conversation ID 與消息 ID／順序。
- 續章／跨窗續接：只由 user 選定來源窗口／摘要，不是向量召回；普通新窗口不做隱式跨窗檢索。
- keep-alive：窗口身分與租約比對。
- 首頁便利貼／模型問候以 `character_id + user_persona_id` 讀寫；舊版沒有 persona 欄位的便利貼保留相容回退，不會阻止新資料按身分隔離。

## 日常 / RP 差異
- 日常窗口綁 `context_mode=daily`。
- RP 窗口綁 `context_mode=rp`，另有 `continuity_id`／故事線與世界書範圍。
- RP 續章可選時間線／來源摘要；日常沒有 RP 故事投影。
- 只有日常窗口使用 5 分鐘對話間隔提示；RP 模式維持原本的時間注入邊界。

## 相關開關
- 日常／RP 模式。
- keep-alive。
- 上下文限制、緩存命中與摘要設定。
- 回覆重生成／編輯流程。
- 思考強度：自動／低／中／高；「自動」省略 provider 強度欄位，讓來源／模型沿用自身預設。它是請求設定，不是 Prompt 文字，不會改 `StructuredPrompt` 各層內容與排列。

## 量大時的風險
- `conversations` 與 `messages` 長大後，窗口列表、歷史載入與續接候選都會變慢。
- reply variants 與 revision 長期保留會增加查詢及儲存量。
- keep-alive 持有完整快照時，會增加本地檔案序列化與背景任務成本；原子檔案可避免跨 isolate 讀到半截 JSON，但儲存空間不可用時不會回退至 SharedPreferences 明文。
- 快取 namespace 若身分欄位不一致，可能失效或錯用前綴；目前由 `ChatSessionIdentity` 防止跨窗口混用。
- 舊設定／備份若意外同時打開 cache 與上下文限制，`ModelCostPolicy` 依目前 provider／model 能力決定唯一有效模式；啟動與還原後同步正規化持久值，請求期仍保留唯讀 fail-closed 裁決。

## 相關測試檔
- `test/database_conversations_test.dart`
- `test/reply_variants_test.dart`
- `test/message_reply_metadata_test.dart`
- `test/chat_session_identity_test.dart`
- `test/keep_alive_service_test.dart`
- `test/chat_model_picker_test.dart`
- `test/chat_window_status_test.dart`
- `test/api_settings_selection_test.dart`
- `test/conversation_time_context_test.dart`
- `test/user_persona_service_test.dart`
- `test/home_note_persona_test.dart`
- `test/context_cache_identity_test.dart`
- `test/previous_window_bridge_test.dart`
- `test/continue_here_test.dart`

## ❓ 不確定的地方
- iOS 背景 keep-alive 的實際系統喚醒頻率不是由這些 Dart 服務單獨決定；目前代碼可確認 iOS 不註冊 Android WorkManager 背景任務，恢復時再處理。
- 續章畫面可顯示的摘要數量與 UI 文案不等於底層來源查詢上限，需以畫面與 service 共同核對。
