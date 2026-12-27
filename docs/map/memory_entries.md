# 記憶條目

## 它是做什麼的（一兩句話）

保存可跨回合使用的耐久事實，並在每次生成前按角色、模式、故事線、觸發詞與相關性挑選少量內容注入。模型提出的新記憶、刪除與合併都先經重複檢查或待確認流程。

## 資料存在哪（資料表 / SharedPreferences key）

- `memories`：正文、分類、觸發詞、日常／RP、故事線、永久標記 `is_permanent`、常駐標記 `is_pinned`、狀態、來源窗口與情緒快照。
- `memories_fts`：由 `memories` 觸發器維護的 FTS5／FTS4 搜尋索引。
- `memory_embeddings`：以 `memory_id + provider + model` 為主鍵的衍生向量；內容 hash 變動時可判定失效。
- `archive`：封存時保存 `memories` 完整 JSON 快照；原條目改為 `status=deleted`。
- `pending_memory_actions`：新增、刪除、合併、連線等待確認提案。
- `memory_rejection_tombstones`：已拒絕的模型／摘要記憶，用於阻止改寫後再次出現。
- SharedPreferences：`memory_write_enabled`、`memory_mode`、`custom_memory_prompt`、`mem_budget_total`、`memory_send_limit_v1`、`memory_embedding_model_selection_v1`、`dream_curation_*`。

## 誰寫入（檔案：函式）

- `lib/services/memory_actions.dart`：`MemoryActions.processReply` 解析模型動作；每輪最多處理兩條新記憶。
- 正文開頭的記錄日期統一是 `[2026/12/23]`，讀寫都走 `lib/services/memory_date_prefix.dart:MemoryDatePrefix`。舊的 `[月/日]` 由 schema v103 與備份還原後的 `stampMemoryYears` 補年份（含小盒子快照，不動 `updated_at`）；完全沒日期的標 `[2026]`，只在裝置日期還是 2026 年時做，2027 起不碰。向量雜湊刻意不看年份，補了不會重算。外部匯入去重比對時不看日期前綴。
- `lib/services/memory_guard_service.dart`：`MemoryGuardService.guardNewMemory` 是新記憶的單一交易式入口，先查拒絕墓碑、待確認提案與既有重複。
- `lib/services/memory_trigger_policy.dart`：所有寫入入口共用 `MemoryTriggerPolicy.normalize`；中文／日韓單字與不足 3 字的拉丁詞若能從記憶正文取得相鄰語境就補全，否則丟棄，確保落庫觸發詞符合 `RecallTextMatcher` 的召回門檻。
- `lib/memory/summarizer.dart`：`Summarizer.summarize` 可從一段對話提取最多兩條並送入同一 guard。
- `lib/screens/memory_screen_dialogs.dart`：`_MemoryDialogMethods._showAddMemoryDialog` 寫入手動記憶。
- `lib/services/memory_guard_service.dart`：`MemoryGuardService.execute` 執行使用者確認後的新增／刪除／合併／連線提案。
- `lib/widgets/memory_review_tab.dart:_confirmAndClearAll` 可一次清空目前角色／故事線的全部「待確認」提案；`lib/screens/memory_screen_links.dart:_confirmAndClearSuggestedRelations` 可一次拒絕全部未確認「關係建議」。兩者都必須二次輸入本地化確認詞（繁中為「刪除」），不會刪除既有記憶或已確認連線。
- `lib/memory/database_memories.dart`：`_MemoryStore.insertMemory`、`archiveMemory`、`restoreFromArchive`、`permanentlyDelete` 實際修改 SQLite。
- `lib/memory/database_memories.dart`：`updateMemoryContentAndTriggers` 讓正文與觸發詞一次更新；直接新增、封存恢復與備份還原後都會重新正規化觸發詞。schema v92 會掃描既有條目，安全補全可由正文佐證的短詞，無法補全就移除。
- `lib/memory/database_memories.dart`：`setMemoryPinned` 單獨切換每輪常駐；不改永久保存／封存保護。
- `lib/services/dream_curation_service.dart`：`DreamCurationService.maybeTrigger` 按 scope 累積門檻，交給整理服務產生關聯／重複提案。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）

- `lib/memory/retriever.dart`：`Retriever.buildMemoryPrompt` 讀永久與活躍記憶、排序並套用條數／token 預算。
- `lib/services/rp_memory_service.dart`：`RpMemoryService.buildPrompt` 固定使用 RP scope 與經典記憶引擎；可接收本輪已注入摘要作為排重依據。
- `lib/screens/chat_screen_generation.dart`：`_ChatScreenState._sendMessageLocked` 把非空記憶區塊放入 `dynamicParts`。
- `lib/screens/chat_screen_generation.dart`：`_ChatScreenState._sendMessageLocked` 圖片訊息與文字同一路徑、同一套動態注入。
- `lib/screens/call_screen.dart`：`_CallScreenState._generateTurn` 依目前的 `memory_mode` 選擇 `story`／`romance` 分桶，不再把通話固定讀成 `romance`。
- Prompt 層：`liveStatePart`，只屬本次 request，不進聊天紀錄，也不進可快取前綴。
- `lib/services/window_memory_digest.dart:WindowMemoryDigest.buildPrompt` 讀本窗口（`source_conversation_id`）已寫入的活躍記憶與未決的新增提案，各取最新 24 條，以觸發詞（無觸發詞時取正文前 12 字）組成「已記憶」區塊放進 `liveStatePart`，合計上限 360 字元。日常、RP、蛛網共用；條件是工具提示詞開啟且（自主寫入開啟或蛛網開啟）。通話路徑未接。
- `lib/screens/chat_screen_prompt_parts.dart`：`_ChatScreenState._buildCommonStaticParts` 把記憶動作能力說明放入 `staticPart`；只有功能／設定改變才影響前綴。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）

- 觸發詞：`RecallTextMatcher.bestKeywordMatch` 對本輪 user 正文比對。
- 字面（每輪日常注入）：`lib/services/memory_lexical_scorer.dart:MemoryLexicalScorer.rank` 對 `allActive` 即時算 BM25，純 Dart、iOS／Android／Web 一致。詞元＝兩側都是實義字的相鄰兩字＋記憶端稀有單字（≤3% 記憶含有）；查詢端疊字還原單字（「崽崽」→「崽」）；觸發詞詞頻 ×2；剝除 `[xxx:…]` 系統標記；數字至少 3 位或帶 `/`。門檻 `0.85 × ln(1+記憶數)`（少於 12 條不設門檻）。
- 字面／全文（夢境整理等其他呼叫者）：`_MemorySearch.search` 使用 FTS5 trigram BM25；裝置不支援 FTS5 時退到 FTS4 自算 BM25，再不足時用文字 fallback。trigram 看不見兩字中文詞，所以每輪注入不再走這條。
- 向量混合：`MemoryVectorRecallService.searchHybrid`（可用 `lexicalOverride` 傳入呼叫端的字詞結果）；字詞路為空且向量最高相似度 < 0.5 時整批拒絕（MemX 低信心規則，尚未以 gemini-embedding 實測校準）。未設定向量模型或呼叫失敗時只保留字面結果。日常注入每輪最多 3 條（`Retriever._maxSearchRecall`），觸發詞直接命中不受此限。
- 排序：日常依觸發詞、全文結果與永久記憶；沒有命中的一般活躍／永久記憶不再填滿剩餘位置，只有 `is_pinned` 可無條件保底最多 3 條。RP 將同故事線候選交給劇情相關性排序；只有最多 2 條 pinned 記憶可無命中進入，其餘候選必須對本輪文字有實際相關分。
- RP 中文召回會移除常見代詞、虛詞與高頻口語詞；單一 2 字滑動片段不能獨自通過門檻，必須是既存觸發詞／完整 query 精確命中、命中至少一個 3 字以上詞，或有兩個以上有效短詞共現。日常召回沿用原規則。
- RP 候選在正式注入前會與固定窗口摘要、截斷前情摘要、續接摘要比較；完整包含或高度重疊的內容直接略過。此檢查發生在 DeferredPrompt 提交前，因此被略過的記憶不會增加 mention count 或寫入 triggered ID。
- 維護意圖：user 明確要求整理記憶時，改為在發送上限內注入較完整的帶短號清單。

## 日常 / RP 差異

- 日常 scope 為 `character_id + daily + main`；可選經典記憶或蛛網記憶。
- 日常「進階記憶」在本輪沒有任何記憶被觸發時，從清晰度 < 0.85 的「記憶深處」取最多 2 個 triggers 提示模型（情緒重量越高越容易排前，按日輪替）；只有後續 `memory.force_recall` 命中並成功送達，才注入完整正文並刷新清晰度。
- RP scope 為 `character_id + rp + continuity_id`，固定走經典記憶；單輪發送條數最多再限制為 8。
- RP 候選不使用蛛網清晰度／情緒共振排序；日常蛛網模式會使用清晰度與情緒距離。
- RP 的一般記憶另有 600 token 單輪硬上限，避免與摘要、人物關係、狀態、世界書和時間線共同注入時擠掉較近的劇情資料。
- RP 記憶區塊使用單行精簡說明頭；資料內容與審核流程不變，減少固定教學文字反覆佔用額度。
- RP 生成時，劇情狀態、人物／關係、動態世界書、記憶、RP 時間線會依序進 `fitPrioritizedRpReferencePartsToCharacterBudget`，共享剩餘連續性預算；記憶排序第四，不再與高優先的當前場景平均分配。
- 做夢整理按角色、context mode、故事線與 memory mode 分開計數；RP 整理只接受 `duplicate_candidate`，不建立蛛網關聯。

## 相關開關

- 模型自主寫入：`memory_write_enabled`；關閉時協議標籤仍會被剝離，但不落庫。
- 新記憶免確認：`memory_auto_accept_model_v1`（預設開；入口在側邊欄「記憶」；經典記憶關掉自動寫入時不顯示）。直接寫入的條目在 `memory_log` 留下 `✚ 寫入 #id …`（`MemoryActions.insertedLogLine`），氣泡 Memory 分支把它畫成可點的「已記憶」行，點開 `widgets/saved_memory_sheet.dart` 讀 `DatabaseHelper.getActiveMemory`，可同時手動修改正文與逗號分隔的觸發詞，保存走 `updateMemoryContentAndTriggers`，刪除走 `deleteMemory`（進積灰小盒子）。記憶頁列表點擊條目也開同一張編輯面板。開啟後 `MemoryGuardService.guardNewMemory(autoAccept: true)` 只放行重複判定為全新的模型記憶直接寫入；拒絕墓碑與未決提案的比對不變，疑似重複、刪除、合併、連線仍進待確認。摘要來源（`source == 'summary'`）不受此開關影響。
- 每輪發送條數：`memory_send_limit_v1`；日常可設 1～500，RP 另有 8 條硬上限。
- 注入 token 預算：`mem_budget_total`（全新安裝預設 500，舊值不動；範圍 300～4000）；蛛網另用 `spider_web_budget_total`；RP 會在使用者設定之上再套用 600 token 上限。
- 向量召回：`memory_embedding_model_selection_v1`；空模型即停用向量層。
- 永久保存與常駐注入分離：`is_permanent` 只控制保留／封存保護，`is_pinned` 才允許未命中時注入；記憶列表以鎖與圖釘分別顯示。
- 做夢整理：`dream_curation_enabled`、`dream_curation_threshold` 與各 scope 的 last-count key。

## 顯示層邊界

- `lib/widgets/memory_screen_header.dart`：`MemoryScreenHeader.build` 的標題列以 52px 作為最低高度，而非固定高度；App 字級或系統文字縮放較大時會隨內容向下延展，避免「記憶」大標題下方出現 RenderFlex 溢出。
- `lib/screens/memory_screen.dart`：封存成功後先以共用 `DissolveOut` 播放消散，再重讀資料；搜尋結果與普通列表走同一個 item builder，`_loadMemories` 有搜尋字時會連搜尋結果一起重讀，消散完的才不會又冒出來。部分封存失敗時不播放，直接以資料庫結果刷新。

## 量大時的風險

- `Retriever.buildMemoryPrompt` 每輪會先讀該 scope 的全部活躍與永久記憶，再在 Dart 端比觸發詞／排序；單一 scope 達數萬條時，讀取、物件建立與逐條比對會先增長。
- `MemoryGuardService.guardNewMemory` 會讀同 scope 全部活躍記憶做重複判定；墓碑查詢上限 1000，但活躍記憶沒有同類上限。
- 向量衍生表按記憶 × provider/model 增長；切換多個向量模型會為同一記憶保留多個索引版本。
- `MemoryVectorRecallService._searchVector` 讀取候選記憶時只取該範圍最新 1000 條；但 `loadStoredRows` 沒有 `LIMIT`，仍會把該範圍、該 provider/model 的全部記憶向量載入 Dart。向量歷史持續增長時，查詢、JSON 解碼與記憶體用量不會受 1000 條候選上限完整保護。
- 手動／做夢整理有批次與 token 預算；不會一次把整庫送給模型，但批次數會隨記憶量增加。

## 相關測試檔

- `test/memory_actions_duplicate_guard_test.dart`
- `test/memory_guard_service_test.dart`
- `test/memory_vector_recall_service_test.dart`
- `test/dream_curation_scope_test.dart`
- `test/context_mode_migration_test.dart`
- `test/context_mode_feature_test.dart`
- `test/memory_review_visibility_test.dart`
- `test/memory_guard_service_test.dart`
- `test/database_schema_v33_test.dart`
- `test/manual_memory_curation_apply_test.dart`
- `test/memory_screen_header_test.dart`
- `test/backup_format_test.dart`
- `test/memory_trigger_policy_test.dart`
- `test/saved_memory_sheet_test.dart`

## ❓ 不確定的地方

- `Summarizer.summarize` 與 `Summarizer.consolidate` 仍存在，但以 `rg` 未找到 production 呼叫點；目前無法只靠靜態入口確認它們是否仍由外部或舊路徑使用。
- `is_permanent` 可由摘要提取／合併繼承並在封存 UI 受額外保護；是否另提供手動永久入口仍需按當前 UI 驗收。

## 同窗口模型改寫防重（2026-12-19）

- 模型回覆或摘要自動記憶在寫入前，會先對同一 `sourceConversationId` 的活躍記憶做窄範圍改寫防重：觸發詞需被既有記憶完整涵蓋、分類相同或相鄰、內容無衝突，且具有最低文字重疊，才跳過新寫入。
- 這道保護不跨窗口、不作用於使用者手動記憶，也不吞掉衝突或新增事實；既有的兩條重複記憶不會自動刪除或合併。

- 通話路徑（2026-11-14 起）：`call_screen.dart:_generateTurn` 也走 `MemoryActions.processReply`／`RpMemoryService.processReply` 並注入「已記憶」，條件與聊天相同；日誌與提案掛在通話回覆那則訊息上。記憶頁列表點一條開 `saved_memory_sheet.dart` 編輯。
## 容量（2026-12-26 量測）

用現有的 BM25、觸發詞比對與重複判定，餵合成的 80～120 字中文記憶，在 Mac 上以 AOT 跑，未在 iPhone 實測。同一角色每送一句：1000 條約 60ms、2000 條約 115ms、5000 條約 290ms、10000 條約 580ms；開向量召回再多約 40／80／200ms（768 維，10000 未量）。寫一條新記憶的重複判定：1000 條約 65ms、5000 條約 320ms。都跑在 UI 執行緒，所以先出現的是送出時頓一下，不是閃退。注入量有條數與 token 上限，不隨總數增加；例外是「整理記憶」只受條數上限管。
