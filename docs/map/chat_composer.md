# 聊天輸入與等待狀態

## 它是做什麼的（一兩句話）
處理對話頁輸入、發送鍵外觀與回覆開始前的等待提示。發送鍵樣式只改 UI，不改消息提交或 420ms 飛出動畫。

## 資料存在哪（資料表 / SharedPreferences key）
- 未送出的純文字草稿按窗口保存於 SharedPreferences：`chat_composer_draft_v1:conversation:<窗口ID>`／`chat_composer_draft_v1:groupConversation:<群窗口ID>`。單聊與群聊同 ID 也互不覆蓋；空字串直接刪 key。草稿屬使用者內容，跟隨既有偏好備份；刪窗口時一併清除。
- 圖片消息仍把本地檔案位置保存在 `messages.image_path`／`image_paths_json`；跨輪使用的穩定視覺文字保存在 `image_descriptions_json`，`image_description_locked=1` 後不得再覆寫。
- `send_button_style`：`leaf`／`paw`／`shell`／`custom`，未知值讀取時回退 `leaf`。
- `send_button_custom_path`：App Documents 內 `send_button_images/` 的自訂 PNG 路徑。
- 等待秒數不入庫；`_TypingIndicator` 的 `Stopwatch`、`Timer` 與 `ValueNotifier` 只存在於當前 widget 生命週期。

## 誰寫入（檔案：函式）
- 輸入草稿：`lib/services/chat_composer_draft_store.dart:ChatComposerDraftBinding` 監聽既有 controller；只在文字改變時保存，移動游標不寫入。成功送出清空 controller 才刪草稿；發送被阻止或失敗時保留。
- 樣式與路徑：`lib/services/settings/theme_settings.dart:ThemeSettings.saveSendButtonStyle`、`saveSendButtonCustomPath`
- 主題工坊選擇：`lib/screens/theme_workshop_bubbles.dart:_selectSendButtonStyle`、`_pickCustomSendButton`
- 自訂 PNG 驗證／複製／刪除：`lib/services/image_service.dart:ImageService.validateSendButtonPng`、`copySendButtonToAppDir`、`deleteSendButtonFile`
- 消息發送：`lib/widgets/input_bar.dart:_handleSend`
- 圖片描述生成與原子寫入：`lib/services/image_description_service.dart:ImageDescriptionService.describeAndPersist`、`lib/memory/database_messages.dart:saveMessageImageDescriptionsIfUnlocked`

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 單聊 `lib/screens/chat_screen.dart`、群聊 `lib/screens/group_chat_screen.dart` 開窗時各自恢復該窗口草稿，游標落在末尾；若非同步讀取完成前 user 已開始輸入，不得用舊草稿覆蓋。帶草稿的新空窗口關閉後不刪，仍可從歷史窗口重開。草稿只回到本地輸入框，不進消息、Prompt 或 API。
- 啟動讀取：`lib/main.dart:main`
- 聊天頁傳入輸入框：`lib/screens/chat_screen.dart:_ChatScreenState.build`
- 發送鍵渲染：`lib/widgets/input_bar.dart:_buildSendImage`
- 楓葉（`leaf` 相容 key，現行 `send_maple_leaf.png` 使用 2026-10-26 提供的新白色透明線稿）／爪印／紙船／自訂發送鍵：全部使用同一套白色線稿染色規則；無輸入時沿用主題 accent，有文字或待發內容而亮起時按 accent 亮度選深／白色線條，維持與亮起圓底的對比。舊 `send_leaf.png` 與 `shell_coin.png` 資產仍保留；設定值仍沿用 `leaf`／`shell` 以相容舊資料。
- 等待提示：`lib/widgets/chat_bubble.dart:_TypingIndicatorState`
- 氣泡複製／書籤／朗讀的透明操作熱區：`lib/widgets/chat_bubble.dart:_buildToolbarTapTarget`。assistant 工具列在緩存閃電右側另有 28×44pt 三點入口；點開只讀本則消息保存的渠道與模型，技術資料保持按需顯示，不擠進正文。
- 聊天氣泡形狀：`lib/widgets/chat_bubble.dart:_usesSingleLinePill` 先以實際字級與可用寬度排版；真正只有一行的自然語言使用膠囊，換行或區塊內容使用主題工坊設定的大圓角。AI／User 共用同一個圓角設定來源。
- 連續氣泡：`lib/widgets/chat_bubble.dart:_bubbleBorderRadius` 只把同一說話者相接側收至多行主圓角的 70%；單行膠囊的相接角為 14pt，外側仍保持完整膠囊，不回到尖尾巴。
- 多氣泡回覆：`lib/utils/split_reply_parser.dart:splitReplyParagraphs` 先保留完整 Thinking 前綴，再依空行拆分；Thinking 永遠跟第一顆（2026-12-12 起拿掉 `attachThinkingToLast`，串流與定稿位置一致），搜尋紀錄 `webSearchTrace` 也掛第一顆；Memory／Mood 等尾巴跟最後一顆。只有完整回覆的 2～6 行短純文字才接受單換行後備，列表、引用、表格與程式碼不拆。流式預覽關閉短行後備、只認穩定空行，避免前六行暫拆、後續變長時又合成大氣泡；正式列表與長截圖仍使用完整回覆判定。
- 自適應多氣泡（`split_reply_adaptive_enabled`）：設定頁位於「多氣泡回覆」下方、與其互斥。規則由 `chat_screen_generation.dart` 放進可快取的 control 層（切換時緩存重建一次；通話有自己的 control 層不受影響），由 char 每則決定一顆或多顆；user 要求過格式就沿用。開啟時 `_splitReply` 仍為 true 以沿用同一套拆分顯示，但不再加入 request-only 的多氣泡格式段。
- 多氣泡群組：`lib/screens/chat_screen_message_list.dart:_buildMessageList` 只把同一資料庫回覆拆出的相鄰段落標為緊密群組；`lib/widgets/chat_bubble.dart:_bubbleBorderRadius` 將其貼合側收至約 5.5～7.5pt，並減弱上一顆底影。一般連發仍沿用較柔和的 70% 圓角。
- 多氣泡工具列：只有最後一顆顯示工具列，但複製、收藏與朗讀作用於 `VisibleModelOutput.finalOnly` 清理後的完整回覆；不會只處理最後一段，也不會帶出 Thinking／工具標籤。
- 氣泡明度與透明度：`lib/theme/app_theme.dart:applyBubbleBrightness`、`chatBackgroundAiBubbleColor`、`chatBackgroundUserBubbleColor`；主題覆蓋色與自訂背景配色都走同一套微調，主題工坊預覽與聊天室一致。
- 氣泡表面：`lib/theme/app_theme.dart:bubbleGlazeGradient`、`bubbleGlazeBorderColor`、`bubbleGlazeShadows` 在原實色與透明度上增加極輕頂光、底部陰影與單層柔影；不使用 `BackdropFilter`，既有特殊 AI 漸層優先保留。主題工坊兩種預覽與聊天室共用規則。
- 串流轉正式訊息：`lib/screens/chat_screen_message_list.dart:_buildMessageList` 讓串流中的 AI 氣泡只播放一次入場；同一回覆寫入資料庫後以 `animateEntry: false` 接替，不再把已顯示正文短暫降成透明。`lib/screens/chat_screen_stream.dart:_markFreshAssistantContext` 只標記剛完成的回覆，讓其 Thinking／Memory／Mood 以 220ms 高度＋透明度過渡顯示；歷史訊息直接顯示。
- 發送鍵在回覆生成中切換為停止鍵；`lib/screens/chat_screen_stream.dart:_stopActiveGeneration` 會先標記取消並立即收起可見生成狀態，再由既有 adapter／tool cancellation 中止背景工作，不等待供應商串流自行返回才恢復輸入框。
- 中轉站 Thinking 防線：`ModelStreamDecoder` 與最終落庫清洗共同識別 `<thought>`、大小寫／帶屬性標籤、`◁think▷`、`<|begin_of_thought|>` 與結構化 thought block。若串流缺少開標籤、只出現孤兒閉合標籤，已排入的思考前綴會立即從字元佇列與畫面回撤；正式正文仍繼續顯示。
- Context 標題列：`lib/widgets/chat_bubble.dart:_buildThinkingTree`、`_buildStandaloneContextRoot` 與 `lib/widgets/thinking_context_widgets.dart:ThinkingSheetLauncher.build` 收合高度不超過 40pt。平鋪模式的標題留在 40pt 頭像橫列內；一般氣泡模式則在氣泡上方平滑展開，避免串流結束時硬把正文向下頂。
- thinking／mood／memo 分家（2026-12-12，`ChatBubble` 的 `splitTails`＝非長截圖、非強制展開）：上方只剩 Thinking（含搜尋紀錄）；Mood 是時間戳旁的色點（`_buildMoodDot`，顏色讀 memoryLog 裡 `💗` 那行的色碼，沒有就用思考字色）；Memory 收進時間戳那排的圖示（`_buildMemoIcon`，有待確認帶紅點）。兩者點開都用同一個 `ThinkingDetailSheet`，只換標題（`title` 參數）。**長截圖（captureMode）與 `thinkingExpandedOverride` 照舊整棵樹排在上方**，所以那批 capture 測試不用改。`contextBelowBubble` 參數已刪。
- 懸浮思考膠囊：`lib/widgets/thinking_sticky_capsule.dart`。單聊／群聊頁在訊息區 Stack 頂端放 `ThinkingStickyCapsule`，外層 `ThinkingStickyScope`。每顆有思考的氣泡聽捲動（`_updateSticky`）：思考入口已捲過膠囊那條線、而氣泡底部還在線下 24 以上 → `claim`；否則 `release`。同時只有一個擁有者，點膠囊開那條的思考面板。通知在排版／拆樹中途時延到下一幀。多氣泡時同一條回覆的各顆用 `stickyReplyKey` 登記，「還在畫面裡」看整條的最後一顆（往下捲時第一顆先離開也照樣黏）。除了捲動，每次重建後也補量一次（`_scheduleStickyCheck`），所以生成結束、最新那條的思考不在畫面裡也會直接黏上。
- 氣泡模式頭像：上方掛 Thinking 入口時往下讓 `kThinkingLauncherHeight`（40），跟氣泡頂端對齊、不跟入口並排（長截圖照舊並排）。
- 定稿不再重播 Thinking 展開（`_contextReveal` 在一般顯示時直接回傳）：Thinking 串流時已在第一顆上方，定稿再從 0 展開會把第一顆氣泡往下頂。
- 等待計時：`ChatBubble.waitingSince` 由頁面傳入這輪開始等的時間（單聊 `_generationStartedAt`，在 `_setGenerating(true)` 記；群聊 `_streamingStartedAt`），氣泡捲出畫面被拆掉、捲回來重建也接著算，不歸零。Mood 色點在時間戳前面，貼著這排最左邊；AI 這排左邊距：氣泡模式 0（對齊氣泡左緣）、平鋪模式 4（對齊正文第一個字）。
- 等待回覆：`_TypingIndicator` 是心跳線（12-12 試過「正在輸入中……」，作者要改回心跳線）。`<think>` 開了但還沒字時不再畫「……」思考入口，直接顯示心跳線（群聊實機看到的三個點多半是這個）。
- 心情色寫進 memoryLog：`MoodGlowService.consumeLastMoodLine` 在 `chat_screen_generation.dart` 組 memLog 時取走，格式 `💗 心情色 #RRGGBB 心情字`；`parseThinkingContextLog` 把 `💗` 當情緒行。
- 悄悄話眉標是左右全圓的膠囊形，跟單行輸入框同款（`input_bar.dart:_pillRadius`）。
- 自訂聊天背景時，輸入框、悄悄話眉標、Thinking 膠囊與面板的底都是 `lib/widgets/gradient_background.dart:ChatBackdropBlur`：背景圖在該位置的預烘焙模糊切片＋一層底色，不用系統玻璃。面板在另一個路由，配色由 `chat_bubble.dart:_thinkingSheetBackdrop` 帶過去；語音條配色走 `VoiceStripColors`。iOS 系統鍵盤只能選深／淺，鍵帽字色無法指定。
- 加號工具盒：`lib/widgets/input_bar.dart:_buildActionPanel`。首頁由上到下：顏文字快捷列、常用（圖片／表情包／打電話／轉帳／心意）、RP 才有的劇情檔案；圖標一排三個；「心意」收紅包／刮刮卡／禮物商店／背包／悄悄話／簽署書，只剩一樣時直接放外面。每次重新打開都回首頁。每個工具動作維持透明表面，只顯示自適應文字與 accent 圖標，並保留 44pt 以上熱區與低透明水波／按壓回饋。自訂對話背景存在時，文字與圖標仍沿用輸入框的自適應配色。
- 顏文字：`lib/widgets/kaomoji_panel.dart`＋`lib/services/kaomoji_store.dart`，key `user_kaomoji_v1`（字串清單，跟隨偏好備份，單聊群聊共用）。點一下插到游標處、不收盒；展開頁右上新增、長按空白貼剪貼簿（一行一個，iOS 可能跳系統的貼上許可）、長按拎起可排序或拖進右上角垃圾桶（可復原）。展開頁裡比半排寬的自己佔一整排，超過一整排就縮小不截斷。左右滑的一排用 `scroll_edge_fade.dart:EdgeFade` 兩端漸隱（貼貼那排也用）。
- 表情包選擇器：`lib/widgets/sticker_picker_sheet.dart:showStickerPicker`，單聊與群聊共用。新增後逐張問描述，長按可改（寫 `stickers.line`／`scene`）；沒描述的不會寫進提示詞，角色只看得到編號，所以縮圖角落有鉛筆標記。單聊頂部放「自行收藏」開關。
- 群聊輸入框：`lib/screens/group_chat_screen.dart:build` 直接重用 `InputBar`（同尺寸、同玻璃、同發送／停止鍵）；＋工具盒只開圖片、表情包、轉帳與紅包。`InputBar.onTransferTap` 有值時轉帳改走呼叫端流程（群聊先選收款人），`onLuckyPacketTap` 有值時顯示「紅包」。群聊提示語走 `hintText` 的佔位顯示，不是悄悄話（`isCustomOrModelWhisper` 保持 false）。群聊表情包選了直接送出，不掛在輸入框上。
- 引用回覆（單聊）：`lib/screens/chat_screen_quote_stamp.dart`。右滑整則訊息（`lib/widgets/message_gestures.dart`，頭像一起走）或長按選單「回覆」→ `_pendingQuote` 掛在輸入框上方（`ReplyArrow`＋一行小字；箭頭是畫的，顏色跟旁邊的字）→ 送出時存 `messages.quote_json`（只存那顆氣泡當時的字，上限 120）。模型看到的是 `Message.promptVisibleText` 開頭的「（回覆你說的「…」）」，不需要額外提示詞。
- 時間：氣泡下方預設不顯示，雙擊切換（`_shownTimeIds`，不落庫）；相隔 5 分鐘以上才在中間橫著標（`_startsTimeBlock`）。user 隔天（按日期）回來的第一則上方改標完整日期＋星期＋時間（`_startsNewDay`／`_buildDayDivider`，樣式跟「摘要已記錄」共用 `_buildLineLabel`）。雙擊由 `Listener` 自己數，不用 `onDoubleTap`，免得播放鍵與連結的單擊慢 300ms。
- 貼貼（單聊）：`messages.stamps_json`，座標是氣泡本體內的比例。使用者長按角色氣泡→面板最上排（emoji＋顏文字庫）→拖到位置放手；文字上的長按歸選字，貼貼那排就放在選字工具列（`bubble_action_panel.dart:BubbleSelectionArea`，下排固定「複製｜全選｜翻譯」）上面。貼的當下**不請求回覆**：貼紙存成 `untold`（JSON 鍵 `n`），使用者送下一句話時 `_insertStampEvent` 從資料庫撈出來，寫成一則隱藏的使用者訊息 `[user_stamp:表情|那句]` 排在那句前面，再標成已說；離開窗口、重開 App 都不會漏，送出前撕掉的不算。面板底用 `BubbleActionPanel`：有自訂背景取背景圖切片，沒有用主題面板色。角色用 `[stamp:表情]`，貼在使用者最近一句；標記留在存檔正文裡（跟 `[gift:]` 同樣做法），顯示／複製／朗讀／預覽一律經 `MessageStamp.strip`。只有標記的回覆不畫氣泡。提示詞 `ToolPrompts.stamp` 跟表情包同一個開關，放 windowPart。
- 氣泡長按選單：`lib/widgets/chat_bubble.dart:_showContextMenu` 有 `onDelete` 時加入「刪除」，且 AI 氣泡也開放長按選單（目前只有群聊傳入）。單聊未傳 `onDelete`，行為不變。
- 兩者都是本地 UI，不注入任何 prompt，也不新增 API 請求。
- 當輪圖片由可看圖的聊天模型直接接收 base64；歷史輪次不重傳圖片，只注入已鎖定的 `Message.promptTextWithImageContext`。純文字模型會先取得圖片描述再發送；未知模型若在尚未輸出正文前以 400 拒絕圖片，改用描述重試一次。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
無。樣式按 SharedPreferences key 直接讀取；自訂圖按安全的 App-owned 本地路徑載入。

## 日常 / RP 差異
無；兩種模式共用同一個輸入框外觀與等待提示。

## 相關開關
- 主題工坊「發送鍵」四種樣式。
- 主題工坊「氣泡圓角／明度／透明度」直接影響實際聊天氣泡；單行膠囊只改幾何外形，不覆寫使用者保存的多行圓角值。
- AI 平鋪模式會暫停一般／自適應多氣泡，但不覆寫三個已保存的氣泡偏好；切回「氣泡」後原本的多氣泡、自適應與自然發言設定會自動恢復。串流、正式消息、重試與長截圖都讀同一個有效策略，平鋪不會先顯示多顆再於完成時合併。多氣泡控制提示詞使用三語正向即時通訊描述，不加入否定式格式提醒。
- AI 平鋪模式使用左窄右寬的閱讀版心：左側至少 20pt、約螢幕 5.5%，右側至少 40pt、約螢幕 11.5%；內側另保留 4pt，不影響氣泡模式。
- 自訂圖必須是 1:1、白色線條、透明底 PNG；匯入時會檢查檔案格式、尺寸、透明像素與可見像素是否以近白線稿為主。檔案遺失或讀取失敗時回退預設楓葉。
- 等待前 5 秒只顯示三點；第 5 秒起在右側顯示秒數，第一個正文字符出現後整體消失。
- 系統「減少動態效果」開啟時，等待三點、TTS 連接軌道與播放音條保留狀態提示但停止循環位移。
- 系統「減少動態效果」或截圖模式下，氣泡入場與 Context 顯示不等待動畫，直接呈現完整內容。
- 氣泡工具圖標使用 `lib/widgets/chat_bubble.dart:_toolbarGlyphScale` 跟隨系統文字縮放，視覺倍率為基準圖形的 0.8：預設複製約 13.2px（基準 16.5，完整方塊在左上、後方方塊往右下錯開）、書籤／朗讀約 16.8px、緩存閃電約 12.8px，較上一版 1.2 倍視覺尺寸縮小三分之一。複製／書籤／朗讀的橫向槽寬維持 38，緩存與回覆資訊槽寬 28；縱向仍保留 44pt、語意標籤與整槽點擊。掛起禮物／結婚證與待發表情、轉帳、刮刮卡仍提供較大的取消熱區。

## 量大時的風險
- 自訂圖只有一份當前檔案，替換或改回內建樣式會刪除舊 App-owned 檔案，不會隨使用時間累積。
- 等待計時每秒只更新一次；不進逐幀動畫路徑。被列表回收後重建會從 0 重新計時，這是已知且接受的顯示限制。

## 相關測試檔
- `test/chat_composer_draft_store_test.dart`
- `test/input_bar_test.dart`
- `test/theme_workshop_bubble_customization_test.dart`
- `test/user_persona_widgets_test.dart`
- `test/portable_backup_bundle_test.dart`
- `test/chat_bubble_thinking_test.dart`
- `test/chat_bubble_reply_info_test.dart`
- `test/split_reply_parser_test.dart`
- `test/reply_style_split_policy_test.dart`
- `test/tts_play_button_test.dart`
- `test/ui_operability_test.dart`

## ❓ 不確定的地方
- 不同真機主題下楓葉／紙船線稿在 32px 的清晰度、自訂線稿閾值，以及等待秒數的實際視覺節奏仍需實機驗收。

## 捲動邊界（2026-12-19）

- 單聊與群聊的垂直消息列表共用 `stableVerticalScrollPhysics`：以 `ClampingScrollPhysics` 穩定停在頂／底邊界，並保留內容不足一頁時仍可下拉。這只調整手勢物理，不改自動跟隨新訊息與列表資料。
- iOS 真機仍需驗收「在最底部用力下拉後放手」不再被彈回上一段；自動跟隨與使用者主動離開底部的既有門檻不變。

## 選字光標（2026-12-24）

- `lib/widgets/selection_handles.dart:steadySelectionControls`：光標外圈也接住手指，不漏給底下的右滑引用／側邊欄／捲動，按住就跟手。所有 `SelectableText`、`SelectionArea` 與聊天輸入框都帶這個參數；新增可選字的地方也要帶。其他頁的一般輸入欄沒帶。
- 選字底色（2026-12-25）：`lib/widgets/even_selection_highlight.dart:SelectionInk` 自己畫，整行同高；系統預設照各段字型高度畫，混韓文／標點會高低不齊。有自訂背景用背景字色，沒有用重點色，光標同色。氣泡與語音條轉文字都走 `BubbleSelectionArea`。
- 選字「翻譯」：`lib/services/system_translation_service.dart`；iOS 系統面板，Android 交給已安裝的翻譯 App（`TranslationBridge.kt`），沒裝就提示。
- 一鍵到底與群聊接話列的膠囊：`lib/widgets/chat_floating_pill.dart`，單聊群聊共用。
- 名字右邊的臨時小開關（2026-12-25）：`_buildCostModeRecommendationSwitch`，換模型後才出現，打開就生效並收掉，五分鐘沒理會自動消失。有緩存但沒開＝開緩存命中；沒有緩存＝開上下文限制。建議由 `ModelCostPolicy` 給。
- 貼貼兩排（2026-12-26）：`message_stamps.dart:StampPickRow` 第一排六個 emoji（`stamp_emojis_v1`），第二排顏文字庫（`user_kaomoji_v1`），右端加號開 `stamp_faces_sheet.dart`。沒有自訂背景時選單字色由 `BubbleActionPanel.textColor` 取主題重點色並保證對比。
- 悄悄話存兩處：日常在 `characters.whisper_*`，RP 每條故事線在偏好 `whisper_rp_v1:<角色>:<故事線>`；`WhisperService` 的 `rpStoryline` 為 null 表示日常。
