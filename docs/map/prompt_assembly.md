# Prompt 組裝

## 它是做什麼的（一兩句話）
把固定人設、用戶資料、窗口快照、控制規則與本輪動態事實組成 `StructuredPrompt`，再交給各 API adapter 轉成該來源需要的請求格式。

## 資料存在哪（資料表 / SharedPreferences key）
- 組裝中的提示主要是記憶體物件，不是一張單獨的 prompt 表。
- 窗口固定摘要、自我註記、貝殼快照等部分來源於 `conversations`。
- 角色／user 人設來自角色與 user persona 資料。
- 相處模式的自定義預設清單存在 SharedPreferences `profile_guide_presets_v1`，由 `ProfileGuidePresetService` 管理；清單跨 user persona、日常與 RP 共用。套用時只是把預設文字寫入目前 user persona 的目前模式交流指南，日常／RP 的實際內容仍各自保存，預設不直接參與 Prompt 組裝。
- provider、模型與設定由 API 設定服務及 SharedPreferences／安全儲存讀取。
- 強度與思考鏈顯示由 `ApiSettings.getReasoningEffort/getThinkingDisplay(characterId:)` 讀取（角色快照優先）。強度永遠交給 adapter；adapter 的 `thinkingEnabled` 只代表「把原生思考帶回來」＝顯示選「模型」。手寫：`ThinkingModePolicy.handwrittenInstruction` 進 **control 層**（可快取）；關／模型共用「不要自己寫 <think>」放 request-only 動態層，互切不動緩存。
- 手寫心聲獨立使用三語 `<inner_voice>...</inner_voice>` 輸出範例，要求每輪在開頭寫完整心聲、後接正式回覆及操作標籤，並明示歷史可能使用不同標籤或沒有心聲。角色自訂內容仍追加在格式規則之後；顯示及存檔依舊正規化成 `<think>`。此 control 文字改版會讓手寫模式的既有前綴重建一次。
- 模型選單：思考鏈三選一與強度四檔分開，標題同一左緣、不加粗。關掉思考鏈不影響強度，強度照送（模型照想、只是不回傳）。

## 誰寫入（檔案：函式）
- 靜態與窗口區塊：`lib/screens/chat_screen_prompt_parts.dart:_buildCommonStaticParts`
- 首輪快照：`_firstRoundSnapshotParts`
- 本輪完整組裝：`lib/screens/chat_screen_generation.dart:_sendMessageLocked`
- 結構化容器：`lib/services/api_adapter.dart:StructuredPrompt`
- 固定 context contract：`SystemContextControl.compose`

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 模型提示詞的簡中分支以 `L.pick` 明確提供；大型靜態摘要模板使用 `L.simplifyPromptTemplate` 補足原字表未涵蓋的字，只轉 App 作者文字，原始姓名、對話、圖片描述及人設維持原樣。圖片歷史的 App 標籤及 RP 歸檔標題依介面三語輸出，語言切換後同一窗口相關前綴依既有規則重建。
- 語音條與通話依 TTS 模型支援能力共用 `ToolPrompts.voiceExpression`，分別放 live state 與通話 control 層。英文聲音標籤與口語語言分開約束；多氣泡自然發言規則只限定正式文字回覆。
- 歷史圖片消息由 `Message.toPromptHistoryEntry` 注入固定的視覺描述文字；只在當前 user 輪次保留真正的圖片資料。進入下一輪前最多等待 6 秒，然後鎖定描述或穩定佔位，確保既有 cache prefix 不會被遲到結果改寫。
- `staticPart`：系統固定規則、角色設定、固定工具規則；只有 RP 以「模型是角色、user 是目前 user persona」的身分鎖作為第一段，日常模式不套用 RP 的全局身分鎖。
- 角色有 User 備注時，`staticPart` 會同時寫明角色本名與顯示備注，明確規定備注只是 User 稱呼、不可取代原身分；聊天 UI 優先顯示備注。
- User 編輯角色備注後，`CharacterRemarkService` 另把「剛剛從舊稱呼改成新稱呼」放進下一次 `liveStatePart`，讓角色只在該回覆自然反應；事件在模型請求成功後才移除，失敗可重試。原本 static remark 的文字、位置與前綴順序不變。
- `profilePart`：user profile／persona；有內容時放入穩定前綴。
- `ProfileGuidePresetsCard` 可新增、編輯、刪除多則相處模式預設並來回切換；切換是替換目前 user persona／目前模式的交流指南，不疊加多則內容。既有窗口仍沿用建立時綁定的 persona/profile 快照，新窗口才使用更新後內容，因此不新增 Prompt 層或改變前綴排列。
- `windowPart`：開窗固定的摘要、自我註記、婚姻、貝殼、貼圖、習慣等窗口快照；RP 的 always 常駐世界書亦放在這個故事線綁定的穩定前綴，最多 3 條／500 字。
- 日常窗口開啟天氣感知時，`WeatherSenseService` 只把天氣類型、整數溫度／體感、濕度與分級風感放入 `windowPart`；不含地名或座標，並禁止模型由天氣猜測所在地。只有 user 自己在對話中主動告知的地名可照常使用。iOS 走 `WeatherBridge.swift`、Android 走 `WeatherBridge.kt`（大概位置＋Open-Meteo，拿不到時 10 分鐘內不重試、權限被拒後本次開啟不再問）。天氣快照只存於目前 `ChatScreen` 記憶體，不寫入消息或資料庫。
- `controlPart`：語言、輸出格式、功能開關與 context contract；穩定時可快取。
- `liveStatePart`：時間、記憶召回、動態摘要、RP 狀態／本輪命中的動態世界書／時間線、工具證據等本輪內容。
- 日常單聊的歷史裡，每則 user 訊息前面有發送時間 `[月/日 時:分]`（`Message.toPromptHistoryEntry(withSentTime:)`，判斷在 `_historyCarriesTime`），由訊息的 `created_at` 算，每輪字節相同；角色的不加，免得學著寫。保活快照走同一個判斷。RP、通話、群聊沒有。
- 日常模式的新 user 消息與上一條可見消息間隔達 5 分鐘時，`ConversationTimeContext.buildGapPrompt` 把簡短經過時長加入 `liveStatePart`；普通空新窗口沒有跨窗消息，只有 user 明確手動續接後才使用所選來源的最後一條。這段不改 user 正文、不寫回歷史、不進 cacheable prefix，重試同一條消息時也不重算。
- RP 的 Story Reference 受 1800 字單輪上限與共享連續性預算約束，保底順序為「劇情狀態 → 人物／關係 → 動態世界書 → 一般記憶 → RP 時間線」；前項未用完的額度才交給後項。
- RP 一般記憶與時間線會在固定窗口摘要、截斷前情摘要、續接摘要確定後才組裝；若候選正文已被這三層摘要完整包含或高度覆蓋，本輪直接略過，且不提交記憶 mention／trigger 副作用。
- RP 未開啟「RP 中使用日常工具」時，不注入現實世界當前時間或貼圖清單；開啟後貼圖清單仍限制為最多 24 項／1600 字元。
- `rp.timeline.correct`／`rp.state.correct` 的修正說明不再常駐 `staticPart`；只有本輪 user 明確要求修正 RP 時間線／狀態時才加入 request-only 動態說明，避免日常回合佔用前綴。
- `requestOnlyPart` 只由 live state 組成，不進 cacheable parts、歷史或資料庫。
- provider adapter 讀 `StructuredPrompt.cacheableParts` 與 request-only 內容，轉成各 API 請求。
- Grok adapter 以首個保留歷史訊息的 hash 作 cache lineage；普通增量保持 append-only，摘要／裁切令歷史根改變時明確重錨，最多保留四個完整舊 lineage，不在活躍 lineage 內按條數硬刪。
- 本機 Gemma 與 Llama 都先分層分配 system 與歷史預算：system 保頭部身分規則，歷史由最新往前保留，單條超長時保留靠近當輪的尾端。
- 自訂 OpenAI-compatible 中轉站可顯式設定 developer role、中段 system、cache_control 與 tools 能力；只有 HTTP 400 明確指出欄位不支援時才降級重試一次。
- AIHubMix 非 Claude 聊天沿用 OpenAI-compatible message transport；Claude 按官方 Anthropic `/v1/messages` 原生格式，以同一把 AIHubMix Key 送 `x-api-key`。static/profile/window/control 仍按原字節與順序放在頂層 system blocks，穩定尾 block 附 `cache_control`，request-only live state 保持未標記且不回寫歷史。因 AIHubMix 歷史前置規則會在請求到達 Anthropic 前誤攔 `<think>`，只有該網關的最終出站 payload 會把成對標籤穩定映射成 `<inner>...</inner>`；若模型在普通文字回傳這組替代標籤，AIHubMix transport 會在非串流或跨 chunk 串流入口還原成 Holt 內部的 `<think>...</think>`。其他 provider 與原生 `thinking_delta` 不變。AIHubMix 的 Opus 只送預設 5 分鐘 `{"type":"ephemeral"}`，不宣稱可關窗保活；其他 Claude／provider 維持原 policy。既有精確 safety 400／403 無 cache 單次重試只作歷史相容保底，不再視為 cache 導致攔截或切換上游的證據；若已達門檻但 creation／read 同為 0，仍標成「無法確認」。GPT 5.6+ 的 OpenAI-compatible `prompt_cache_key` 路線不變，Opus 4.6 門檻為 4096 tokens。
- 聊天 history 在數量／token 裁切與歷史圖片描述之前，先排除具有安全診斷的 source 消息及其 incomplete anchor；使用者仍可在畫面看見原氣泡。只有明確重試最後一則受阻消息時，該 source 暫時放回，其他更早的隔離回合仍維持排除。
- Gemini 4 Carbon（`gemini-4-carbon`）走 Google 管理的隱式 cache，最低 4096 tokens，不呼叫 `cachedContents` 顯式 cache API；思考只送 LOW／MEDIUM／HIGH，不送數字 budget 或 MINIMAL。高命中依賴完全穩定的前綴：`static/profile/window/control` 保持固定順序並置於開頭，時間、召回、生物鐘與工具證據仍只在尾端 request-only sidecar。App 只依 Google usage 的 cached token 計數確認真正命中，不把本地估算達標當成已命中。
- Vertex AI 選到 `google/gemini-*` 時改走原生 `generateContent`／`streamGenerateContent`，與 Gemini 直連共用同一套 StructuredPrompt、顯式 `cachedContents`、隱式 cache 與滾動歷史策略，只把認證改為 Service Account OAuth、資源名改為 Vertex project/location。命中只取 `usageMetadata.cachedContentTokenCount`；其他非 Anthropic／非 Gemini 的 Vertex MaaS 模型仍走 OpenAI-compatible endpoint。
- OpenRouter、Gemini、Thinking Machines 與 DeepInfra 共用自動／低／中／高語義；「自動」不傳強度欄位，顯式級別才由 adapter 轉成各來源的 effort、thinking level 或數值預算。這些設定不改 cacheable prompt bytes。
- `ToolFeatureSettings.loadForContext` 在組裝前解析功能模組組合；RP 有指定的自動組合時使用該快照，否則使用全域開關再套用既有 RP 日常工具隔離。
- 純圖片且沒有配文時，畫面／記錄仍可使用「發送圖片」佔位文字，但記憶、摘要、時間線、人物關係與世界書收到的召回 query 是空字串，不會用佔位文字製造假命中。
- 「雲朵日月」當前實際顯示的星座名稱只放 request-only dynamic parts；抽到空天空、星座開關關閉、粒子關閉或使用其他粒子樣式時不加入。這項環境資訊不改 `StructuredPrompt.cacheableParts`，模型可自行忽略。
- user 頭像流光允許模型改色時，只在 request-only dynamic parts 加入可選 `<user_avatar_color>#RRGGBB</user_avatar_color>` 協議；模型可以不給色且不需每輪輸出。色號與六色預設是 persona 視覺資料，不進固定前綴；回覆標籤會在顯示前剝除。
- 未綁定角色在同一窗口切換 user persona 時，本輪 `ChatSessionIdentity.userPersonaId` 一併切換，避免 A／B 身分共用 cache namespace；`StructuredPrompt` 五層順序及 cacheable/request-only 邊界不變。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
Prompt 組裝本身不做檢索；它接收記憶、摘要、RP 故事、世界書與工具服務已經選出的結果。各來源的檢索方式見對應地圖文件。

## 日常 / RP 差異
- RP 使用最前方的角色／user 身分鎖；日常不加入這個 RP 全局鎖，也不加入故事線、人物關係、RP 狀態、RP 世界書與 RP 時間線。日常與 RP 的輸入框悄悄話則都會在 request-only 動態指令中帶入目前角色名與 user persona 名，只約束該句為 char → user，不改整輪對話風格。
- RP 會在 live state 加入對應故事線的劇情參考；現實時間、貼圖等日常內容受「RP 中使用日常工具」控制。
- 交節當天（二十四節氣）在當前時間後面多一句「今天是…」，其他日子沒有；閘門跟現實時間相同，群聊 RP 不放。
- 日常模式下，user 隔了 2 個日期以上才來找這個角色時，`buildAbsencePrompt` 在那一輪告訴角色隔了幾天、上次是哪天，並取代 5 分鐘間隔那句；重試同一則結果相同，下一輪就沒有。看的是 user 最後一次說話（`getLastUserContactBefore`：不分窗口與模式，同群也算），角色自己主動發的不算。通話與群聊沒有這句。
- 5 分鐘對話間隔提示只在日常模式生效；RP 不會因此額外注入現實時間間隔。
- 兩種模式共用 `StructuredPrompt` 五層結構，但內容來源不同。

## 相關開關
- 日常／RP 模式。
- 記憶、摘要、世界書、時間線、情緒、生物鐘、自我註記、工具功能開關。
- cache、上下文限制、keep-alive 與模型 provider 能力。
- `ModelCostPolicy.resolveEffectiveStrategy` 是請求端單一裁決：兩者同時為真時，支援 cache 的模型以 cache 為準；不支援 cache 才使用上下文限制。App 啟動與備份還原後另做一次持久設定正規化，底層 setter 不互相觸發。

## 量大時的風險
- `liveStatePart` 過大會增加每輪輸入 token 與注意力分散；摘要／召回服務負責先限額。
- 固定前綴內容變動會使 provider cache 失效；工具 prompt、控制規則和窗口快照要保持順序穩定。
- always 世界書放入穩定窗口前綴後可參與 Prompt Cache；user 編輯常駐世界書時，下一輪重建一次此前綴屬於預期行為。
- 多個功能同輪同時注入時，缺少總預算會造成動態 prompt 堆疊。

## 相關測試檔
- `test/thinking_mode_policy_test.dart`（手寫心聲控制層及三輪相容中轉歷史測試）
- `test/prompt_cache_channels_test.dart`
- `test/chat_prompt_parts_test.dart`
- `test/rp_identity_lock_prompt_test.dart`
- `test/grok_cache_service_test.dart`
- `test/local_model_prompt_budget_test.dart`
- `test/openai_compatible_capability_test.dart`
- `test/model_cost_policy_test.dart`
- `test/context_summary_recycling_test.dart`
- `test/context_mode_feature_test.dart`
- `test/conversation_time_context_test.dart`
- `test/whisper_service_test.dart`
- `test/user_avatar_glow_service_test.dart`
- `test/context_cache_identity_test.dart`
- `test/character_remark_service_test.dart`
- `test/aihubmix_service_test.dart`
- `test/aihubmix_live_cache_test.dart`（僅在環境提供限額 Key 時執行付費的建立→命中驗收）
- `test/gemini_history_cache_test.dart`
- `test/token_estimator_cache_threshold_test.dart`

## ❓ 不確定的地方
- 各 provider 對 system、developer、user 部分的最終排列由 adapter 決定；本圖只記 `StructuredPrompt` 的分層契約。
- 實際 cache 命中率與價格必須以 provider 回傳 usage 為準，單看本地組裝不能證明命中。
