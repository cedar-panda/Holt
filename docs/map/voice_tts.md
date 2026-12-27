# 聲音模型、角色 Voice ID、播放與語音通話

## 它是做什麼的（一兩句話）
管理 OpenAI／ElevenLabs／Fish Audio 的 TTS 來源、模型與全域預設聲音，並允許每個角色以 `tts_voice_id` 覆蓋全域聲音；聊天朗讀與語音通話共用同一套解析順序。

## 資料存在哪（資料表 / SharedPreferences key）
- 角色綁定：`characters.tts_voice_ids_json`（schema v86，按供應商各存一個）；舊 `characters.tts_voice_id` 保留並鏡像當前來源的值，新欄位空時由 `CharacterVoiceBindings.bindingsOf` 依格式歸屬。
- 全域來源／聲音：`tts_provider`、`tts_voice`、`tts_elevenlabs_voice_id`、`tts_elevenlabs_voice_id_list`、`tts_elevenlabs_voice_id_labels_v1`、`tts_elevenlabs_model`。
- STT 語言：`stt_locale`；有效值為 `zh_HK`、`zh_TW`、`zh_CN`、`en_US`。
- 通話背景沿用 `BackgroundPreset.callBackgroundScope`，值為 `none`／`home`／`chat`。
- API Key：`tts_openai_key`、`tts_elevenlabs_key`、`tts_fish_audio_key`，由 `SecureStore` 保存。
- Fish Audio：`tts_fish_audio_voice_id`（reference_id）、`tts_fish_audio_model`（`s2-pro`／`s1`）、`tts_fish_audio_voice_id_list`（與 ElevenLabs 清單分開；別名表共用）。

## 誰寫入（檔案：函式）
- 全域聲音模型與 Voice ID：`lib/widgets/sidebar/sidebar_model_settings.dart:_buildVoiceModel`、`_addTtsVoiceId`、`_removeTtsVoiceId`。
- Voice ID 清理、增刪、別名與預設選擇：`lib/services/settings/tts_settings.dart:normalizeVoiceIdOptions`、`addAndSelectVoiceId`、`saveVoiceIdLabel`、`removeVoiceId`。
- 角色專屬綁定：`lib/screens/character_card_screen.dart:_buildVoiceIdField`、`_addCharacterVoiceId`、`_saveCharacter`。
- 舊版完整語音設定頁仍由 `lib/screens/voice_call_screen.dart` 寫入相同設定 key。

- Fish Audio：`TtsSynthesizer._fishAudio` → `POST https://api.fish.audio/v1/tts`，`model` header、JSON `reference_id`／`format: mp3`；空 reference_id 用官方預設聲音。通話併發 2。側邊欄聲音模型區提供 Fish Audio key 欄位，`voice_call_screen.dart` 也可填 key／測試連線。（未真機驗證）
- TTS 合成統一入口：`lib/services/tts_synthesizer.dart:TtsSynthesizer.resolve`（角色卡 `tts_voice_id` 優先 → 全域預設）與 `synthesize`（OpenAI／ElevenLabs 請求、30s 逾時、設定錯誤拋 `CallTtsConfigurationException`）。聊天朗讀 `TtsService._synthesizeAndPlay` 與通話 `SentenceTtsPipeline._generate` 共用；新增供應商（例如 MiniMax）只需在 `TtsProviders`／`TtsVoiceConfig`／`synthesize` 加分支並補設定 UI。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 聊天朗讀：`lib/widgets/chat_bubble.dart:_speakText` 把 `characterId` 傳給 `TtsService.speak`。
- TTS 解析：`lib/services/tts_synthesizer.dart:TtsSynthesizer.resolve`；先讀角色 `tts_voice_id`，空值才回退當前供應商的全域預設。只取當前供應商的綁定，切換來源不會把別家的 ID 送出。
- 語音通話：`lib/screens/call_screen.dart` 建立帶 `characterId` 的 `SentenceTtsPipeline`；`lib/services/call_audio_pipeline.dart:start` 使用相同角色優先規則。
- 通話與文字聊天銜接：同一個窗口（conversation），通話每輪寫入同一張 messages 表。點擊通話後 `chat_screen_actions.dart:_openCall` 立即 push `CallScreen`，與文字聊天同款的 `_buildCommonStaticParts` 在轉場後並行準備；第一次真正發出模型請求前才等它完成，因此 static／profile／window 內容與前綴順序不變。`_openingCall` 防止快速連點開出重複頁。歷史由 `_callInitialHistory` 從當前窗口錨點 `_contextKeepFrom` 起（第一則 user 開始），通話內最多保留 500 條。通話用 `PromptCacheChannel.call`、control 層換成通話規則（含語言指示），文字聊天用 `text` 頻道；兩條 cache 共用同一條 append-only 歷史。掛斷後聊天頁 `_loadMessages` 重讀，通話內容與 `[call_event:…]` 隱藏事件接在原歷史後面，不會開新窗口或重拍靜態。
- 通話提示詞：`lib/services/call_prompt_composer.dart:CallPromptComposer.compose` 以目前介面語言組裝正向口語通話規則，並明確鎖定「目前角色直接對目前 user persona 說話」；供應商不支援音訊標籤時不注入標籤說明，角色明確決定結束通話時才使用 `<hangup/>`。
- 通話時長：`lib/screens/call_screen.dart:_generateTurn` 把現有 `_elapsed` 交給 `CallPromptComposer.compose`；每次真正發出模型請求時，把當下準確到秒的經過時長（例如 `00:47`）放入 `liveStatePart`。不會為了更新秒數額外呼叫 API，不改用戶通話正文或 cacheable prefix，且提醒模型只感知節奏、無需刻意報時。
- 空回覆保護：`lib/screens/call_screen.dart:_generateTurn` 若供應商只回 Thinking／工具標籤而沒有可朗讀正文，會用 `CallPromptComposer.emptyReplyRecoveryInstruction` 在 `liveStatePart` 追加一次 request-only 補句要求；只重試一次、不改 stable cache 前綴、不把空 assistant 回合寫入歷史，第二次仍空則在通話頁明示重試。
- 通話漸進朗讀：`lib/services/call_audio_pipeline.dart:SentenceTtsPipeline._trySplit` 依實際可朗讀文字採 4／12／26 字漸進門檻（第一句另可在湊滿 6 字的第一個逗號先切），第一句較快出聲、後續句保留自然節奏；工具／音訊標籤不計入門檻。ElevenLabs 支援的模型會把上一段 request id 傳入下一段以改善銜接；供應商拒絕 stitching 時，本輪立即清除鏈並回退獨立合成，不阻斷後續句播放。
- 通話呈現：`lib/screens/call_screen.dart:_buildInCallMiddle` 常駐一行字幕；出聲後由 `SentenceTtsPipeline.onSentencePlaying` 驅動，`play()` 排入裝置輸出後先保留 100ms 的喇叭起音緩衝，再按子句切短行並依音頻長度逐行淡出淡入（只延後字幕通知，不改播放速度或音檔長度；開播前／TTS 失敗退回生成進度最新一句），點擊後開完整逐字稿；麥克風音量與角色播放振幅分離。左上角顯示將要切換到的「自動聆聽／按鍵說話」，右上角顯示「簡中／繁中／EN／粵語」語言選單；兩者無底色無邊框、淡字低存在感，選單用主題面板樣式。`lib/widgets/call_visual.dart:CallCenterVisual` 以既有 ticker 呈現響鈴、思考呼吸與振幅柔光，閒置／思考 30fps、實際音訊或響鈴 60fps，Reduced Motion 取消擺動與呼吸。
- 通話收音：`lib/screens/call_screen.dart:_startListening`、`_handleSoundLevel`、`_onSpeechResult` 只以 STT 辨識出的非空文字確認人聲；環境音量不會單獨觸發送出，長時間沒有辨識文字會退出本輪並提示重試。
- 藍牙麥克風：iOS 的 `speech_to_text` 原生層以 `playAndRecord + allowBluetooth` 管理輸入路由；Android 12+ 由 `lib/services/call_audio_route_service.dart:CallAudioRouteService.ensureBluetoothPermission` 在 STT 初始化前補申請 `BLUETOOTH_CONNECT`，避開套件在「麥克風早已允許」時漏申請 Nearby Devices 的缺口。只有系統目前存在 SCO／BLE headset 輸入時才彈權限，不讓單用手機麥克風的人多看一次提示。Android 按鍵說話走本機 ASR 時，`activateBluetoothMicrophone` 暫時選擇該 communication input，結束收音或離開通話即 `releaseBluetoothMicrophone` 還原系統路由。
- iOS 語音辨識用的是 `third_party/speech_to_text`（7.4.0 修補版，`dependency_overrides`）：開始／停止／回呼排同一條隊列，避免同時拆兩次麥克風而閃退。升級套件前先看該資料夾的 `HOLT_PATCH.md`。
- 通話音訊生命週期：iOS 的 `com.yanci.holt/call_audio_route` 是 app-level `FlutterMethodChannel`，由 `AppDelegate.didInitializeImplicitFlutterEngine` 使用 `applicationRegistrar.messenger()` 註冊；不能用不存在的 plugin registrar 名稱查找。通話結束先取消 SoLoud 播放／釋放目前 source，再重置 AVAudioSession；SoLoud 播放監視器在 native engine 不可用、快速掛斷或切換路由時會自行終止，不再把 late callback 打到已清理的 notifier。
- 通話背景：`lib/screens/call_screen.dart:_loadVisualSettings` 依目前角色綁定／啟用的背景 preset 讀取 `callBackgroundScope`；主題工坊在雙預覽下方以獨立的「語音通話使用當前背景」圓形勾選列寫入首頁或對話框 scope，不再把無文字勾選疊在圖片右上角。字幕後方使用預烘焙羽化區域，不新增逐幀背景模糊。
- 通話粒子：`lib/screens/call_screen.dart:build` 使用與主題相同的粒子樣式、密度與預設粒子基數，通話視為 busy 而以低頻檔刷新；`AmbientParticleField` 的路由可見性守衛會停止被通話頁蓋住的首頁／角色／聊天粒子，避免雙重動畫。
- TTS 模型能力決定是否在通話 control 層及語音條 live state 注入 `ToolPrompts.voiceExpression`；使用目前 user persona 的名稱，聲音標籤用英文，口語跟隨 user 語言需求或目前選用語言。Voice ID 與 API Key 不注入 prompt。

- 語音條的預載、點播、收藏共用 `TtsService._prepareVoiceStrip`，依合成設定保留 ElevenLabs v3/v4 的聲音標籤，其他模型剝除，保證合成與快取文字一致。
- 語音條（`lib/widgets/voice_strip_bubble.dart`）：音檔在 `voice_strip_cache/<stripKey>_<文字 md5>.mp3`，舊檔名（沒有雜湊）第一次用到時改名認領。還在合成（`TtsService.generatingStrips`）或回覆還沒存檔（key 開頭是 `streaming`）時播放鍵轉圈、點了不播。
- 播放權：`TtsService._ticket` 每次播放／停止都換新，合成回來時票舊了就只存檔不播；播放器動作走 `_playerQueue` 排隊。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
無；依明確 `characterId` 查詢角色資料列。

## 日常 / RP 差異
播放解析本身不區分日常／RP；只要訊息或通話帶有同一角色 ID，就使用該角色綁定的聲音。模式只影響語音通話入口是否可用，不改角色聲音優先級。

## 相關開關
- 「其他功能模型設定 → 聲音模型」：選 TTS 來源、模型、全域聲音，並管理 ElevenLabs Voice ID。
- 「角色人設卡 → 更多屬性 → TTS 聲音」：選擇或新增角色專屬 Voice ID；留空時跟隨全域預設。別名只改善顯示，不改實際 Voice ID。
- 「主題工坊 → 自訂背景」：先選目前要編輯的首頁／對話框背景，再以預覽下方獨立勾選列決定語音通話是否使用它。

## 量大時的風險
- Voice ID 清單目前是 SharedPreferences 字串列表；一般數量下成本很低，但若累積數百筆，設定頁的 Dropdown／Chip 會變得難操作。
- 移除全域清單項目不會清除既有角色綁定，避免角色突然失聲；重新打開該角色時仍會顯示其舊 ID。
- 通話背景使用與其他頁面相同的主題粒子密度，但忙碌時降頻；通話成為目前路由後，其他被蓋住頁面的粒子時鐘停止。靜態頭像模糊層包在 `RepaintBoundary`，沒有新增逐幀 `BackdropFilter`。

## 相關測試檔
- `test/tts_settings_voice_id_test.dart`
- `test/call_prompt_composer_test.dart`
- `test/voice_strip_audio_tags_test.dart`（模擬實際 TTS 請求，驗證 v3/v4 保留標籤、v2 剝除，以及預載與收藏共用音檔）
- `test/call_audio_pipeline_threshold_test.dart`
- `test/call_audio_route_service_test.dart`

## ❓ 不確定的地方
- 各語音供應商是否仍接受某個已保存 Voice ID，只能由實際 API 回應確認；本地不會預先連線驗證 ID 存在。
- iOS 已在 `Info.plist` 加 `UIBackgroundModes: audio`，通話音訊工作階段啟用時 App 不會被立即掛起；尚未真機驗證背景中 Apple Speech 收音與串流請求。
- 通話錯誤（啟動失敗、模型請求失敗、TTS 設定錯誤、信號差掛斷前的 TTS 錯誤）由 `call_screen.dart:_persistCallFailure` 寫入同一窗口的 `chat_diagnostics` 與本地報錯日誌，掛斷後在文字聊天看得到完整錯誤。
- Android 仍沒有宣稱通話可在 App 退到背景後持續收音。Android 需要獨立的 microphone foreground-service type／權限與通話專用生命週期租約；現有 dataSync guard 不能安全替代，需另案實作並做真機驗收。
- Android 藍牙權限、HFP/SCO 與 BLE headset 路由仍需在不同廠牌真機驗證；單元測試與 APK 編譯只能證明通道、權限宣告與回退路徑成立，不能證明特定耳機韌體實際送入語音。
- 群聊也能發語音條（2026-12-25）：`group_chat_engine.dart` 依這位成員的聲音設定把 `ToolPrompts.voiceBubble` 放本輪 live state；其他成員與摘要看到的是「（語音：…）」，不留原標籤。
- 語音條的聲音標籤（2026-12-25）：留在原文給 v3/v4 合成，畫面一律用 `VoiceStripParser.visibleSpokenText`／`readable`（轉文字、複製、收藏文字、歷史預覽）。`chat_bubble.dart` 只剝語音條外面的標籤；以前整則先剝，短標籤根本沒送到合成。修正前的舊音檔在 `_voiceStripAudio` 認領，不重新合成。
- 通話切句（2026-12-26）：`SentenceTtsPipeline.nextCut` 只數可唸的字，不在 `[…]` 中間切；標籤跟著後面那句一起送。字幕用 `TtsService.spokenCaption`。
- 掛斷（2026-12-26）：`<hangup/>` 不再立刻結束，`_generateTurn` 等音檔播完、`_commitPendingAssistantTurn` 存好才 `_endCall`。任何掛斷都先走 `_saveLastWordsThenPop`，把已生成的字存進聊天再退場。
- 聲音庫（2026-12-26）：`voice_library_screen.dart` 用 `services/saved_voice_clip.dart:SavedVoiceClip` 讀收藏；資料庫只有前 20 字，全文依 `message_id` 回 `messages`／`group_messages` 找。長度用 `utils/mp3_duration.dart`。路由參數是字串＝從角色頁來（收起），是 Map 且 `expanded: true`＝從側邊欄來（展開）。
- 找回語音（2026-12-26）：`services/voice_recovery_service.dart` 進聲音庫時把 `voices/` 裡沒登記的檔補回 `saved_voices`，只新增。比檔名、不比整條路徑；一分鐘內剛寫的檔先不碰，免得和正在存的那筆重複。
