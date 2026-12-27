# 生物鐘

## 它是做什麼的（一兩句話）

替角色保存少量日常作息，按本地時間提供精確習慣與粗粒度時段背景；習慣不足時會持續低頻學習，也允許 user 查看、編輯、暫停或刪除。系統不再依聊天時間推測疲勞或健康狀況。

## 資料存在哪（資料表 / SharedPreferences key）

- `characters.bio_clock`：一個向後相容 JSON 字串，含最多 10 條習慣、來源／暫停狀態、next id、首次記錄時間、校準／注入時間、72 小時學習冷卻、粗時段狀態、明確睡眠時間、待去重與已送達構建提示 key。
- 舊版 `fatigue_log_<character_id>` 可能仍存在，但 v2 不再讀寫，也不再用它推測疲勞。
- SharedPreferences：`ability_bioclock_enabled`。

## 誰寫入（檔案：函式）

- `lib/services/bio_clock_service.dart`：`BioClockService.processReply` 解析 record／keep／update／delete 動作並剝離協議。
- `lib/services/bio_clock_service.dart`：`BioClockService.addHabit` 寫入習慣。模型自動新增與更新只經 `BioClockRoutineEvidence.isOwnRoutine` 擋兩種：別人的作息、一次性的事；不要求正文說出固定句式（2026-12-25 放寬，原本的閘門讓正常作息也記不進來）。JSON、原生工具、舊 XML 皆共用。關鍵詞照模型給的保留，重疊時保留兩條並加入 pending dedup。
- `lib/services/bio_clock_routine_evidence.dart`：內容以 user 名字／你／他／親友開頭，或含今天、明天等一次性詞就不收；正文提到同一件事時，看動作前最近的主詞是誰（「陪你／with you」的你是受詞，不算）；正文沒提到就相信角色。思考內容先由 `VisibleModelOutput.finalOnly` 排除；手動新增／編輯不檢查。
- `lib/services/bio_clock_service.dart`：`updateHabit`、`setHabitPaused`、`deleteHabit`、`setManualSleepTime` 提供可管理作息；明確睡眠時間永遠優先於模型學到的睡眠習慣。
- `lib/services/bio_clock_service.dart`：`BioClockService.resolveDedup`、`fallbackDedup` 處理重複習慣。
- `lib/screens/bio_clock_screen.dart`：由角色頁資源列「作息」進入（RP 角色不顯示，見 `widgets/character_resource_tabs.dart`；2026-12-14 起；側邊欄只留生物鐘開關），傳入該角色 ID，頂部一段話說明作息從哪來（2026-12-25 拿掉「學習狀態」與冷卻時間），並管理睡眠時間與作息清單。主題漸層延伸至透明標題列與狀態列，清單由安全區避開標題列；作息卡內的透明 Material 保留點按水波並避免 ListTile 結構斷言。
- `lib/screens/chat_screen_generation.dart`：`_ChatScreenState._sendMessageLocked`（文字／圖片共用同一路徑）只在日常模式處理生物鐘回覆。
- `lib/services/deferred_prompt.dart`：`DeferredPrompt.commit` 在請求成功後才提交提醒／校準／構建提示的 last-delivered 狀態。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）

- `lib/services/bio_clock_service.dart`：`BioClockService.habitListPrompt` 讀完整習慣清單。
- `lib/screens/chat_screen_prompt_parts.dart`：`_ChatScreenState._buildCommonStaticParts` 將清單快照放進 `windowPart`，能力規則放進 `staticPart`。
- 本人作息規則（`_routineEvidenceRule`）同時加入能力、低頻學習與校準提示；2026-12-25 改字後，開啟生物鐘的日常窗口快取重建一次。
- `lib/services/bio_clock_service.dart`：`BioClockService.turnPrompt` 依序嘗試精確習慣、去重、校準、低頻學習、粗粒度時段。習慣不足三條時不會在第七天永久停止，而是每 72 小時最多一次學習機會。
- `_timelineClue`（2026-12-25）：時間線開著且近 7 天有兩件以上事件時，學習提示與校準提示尾端附上最多 15 件，讓角色從反覆出現的事推測自己的作息。鐘點取來源訊息時間，非當天提到的只寫日期。只走動態區，不影響快取。
- `lib/services/bio_clock_service.dart`：`BioClockService.habitDeltaPrompt` 只注入本窗口快照後新增的習慣。
- `lib/services/bio_clock_service.dart`：`BioClockService.dayPhasePrompt` 最多每 30 分鐘重評估一次，只有本地日期／時段狀態真正變化才產生提示；`fatiguePrompt` 保留相容入口但固定為空。
- `lib/screens/chat_screen_generation.dart`：`_ChatScreenState._sendMessageLocked`（文字／圖片共用同一路徑）將 turn prompt 與 delta 放進既有 `liveStatePart`。固定能力仍在 `staticPart`、開窗習慣快照仍在 `windowPart`，沒有移動 Prompt 前綴或 cacheable／request-only 邊界。
- `lib/screens/call_screen.dart`：`_CallScreenState._generateTurn` 在日常通話 prompt 中加入生物鐘能力與本輪提示。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）

- 無全文／BM25／向量檢索。
- 時段提醒按本地分鐘與習慣時間的環形距離比對，窗口為前後 2 小時；選最接近的一條。
- 全域自然提示冷卻 3 小時；單一習慣冷卻 16 小時，白名單習慣最短 6 小時。
- 粗時段分為清晨、上午、中午、午後、傍晚到夜間、深夜；最多每 30 分鐘重評估，只有狀態改變才注入。
- 暫停的習慣不會出現在模型可用清單、增量或觸發候選中，但保留在管理頁；明確睡眠時間會覆蓋所有模型推斷的睡眠習慣。

## 日常 / RP 差異

- 對話生成只在 `ContextMode.daily` 啟用生物鐘；`ToolFeatureState.forContext` 將 RP 的 `bioclockEnabled` 設為 false，通話入口也只接受日常窗口。
- 生物鐘資料按角色保存，不按故事線分 scope。
- RP 即使保留角色原有 `bio_clock` JSON，也不注入、不處理 clock 動作。粗時段與明確睡眠時間同樣只用於日常。
- 通話頁以角色 id 使用同一份日常生物鐘。

## 相關開關

- `ability_bioclock_enabled`：生物鐘總開關。
- 「預設開關」清單的「生物鐘」就是這個 key；對話生成另外以日常模式作硬條件。
- 沒有疲勞推測；明確睡眠時間在生活節律管理頁內獨立設定。

## 量大時的風險

- 每角色習慣硬上限 10，`bio_clock` JSON 與每輪排序不會隨聊天量無限增長。
- 角色數達數萬時，資料分散在 `characters.bio_clock`；單角色讀取是主鍵查詢，但全量角色備份／遷移會攜帶所有 JSON。
- 每輪可能多次載入同一角色 `bio_clock` 以組 turn 與 delta；單筆小，但大量並發窗口會放大 SQLite 讀取次數。粗時段以 30 分鐘評估門檻減少重複工作。

## 相關測試檔

- `test/bio_clock_action_log_test.dart`
- `test/bio_clock_routine_evidence_test.dart`（別人的作息與一次性事件要擋，其餘放行）
- `test/bio_clock_screen_test.dart`（頂部背景、安全區與角色資料隔離）
- `test/turn_context_commit_test.dart`
- `test/database_schema_v33_test.dart`
- `test/prompt_locale_test.dart`
- `test/widget_test.dart`

## ❓ 不確定的地方

- `BioClockService.fallbackDedup` 的註解寫「app 啟動時調用」，但以 `rg` 只找到函式宣告，未找到 production 呼叫點。
- 正文沒提到主詞時本機無法判斷是誰的作息，只能信模型；記錯的靠作息頁刪除。
- 已開窗口的習慣清單採固定快照；動態增量只補新 ID，原條目的編輯、暫停與刪除需重新建立窗口快照才會反映在完整清單。實際時段提醒會讀最新資料。
