# 群聊

## 它是做什麼的（一兩句話）
2～5 位 AI 角色加使用者的多模型群聊。群分日常／RP，RP 群聊有共用世界書；群記憶記下「關於誰／誰記得」，角色回到單聊時只想得起自己記得的群裡的事。

## 資料存在哪（資料表 / SharedPreferences key）
- `group_chats`：群名、主題、每輪主動人數、共用快取、`chat_mode`（新窗口用的日常／RP，v100）、`show_model_badge`（名字旁顯示模型型號，v101，預設 1）。
- `group_chat_members`：成員模型、群暱稱、1v1 記憶三段、健談度、歷史送法、`use_group_worldbook`（RP 時改讀群世界書，v100）。
- `group_conversations`：開窗快照（群名、成員設定）、`is_starred`、`chat_mode`、`worldbook_owner_id`（RP 窗口共用哪本：成員角色 ID、`group:<群ID>` 或空），v100。
- `group_messages`：發言與群事件；`speaker_name` 是發言當下的名字，也拿來找成員用過的群暱稱。
- `group_memories`：群記憶；`about_ids`、`remembered_by` 存 `,a,b,`（v100；舊資料升級時補成「寫下的人記得」）。
- `group_member_departures`：成員退群標在「成員・群」這層，一人一群一列；加回群時刪掉（v100）。
- `group_window_summaries`：群聊窗口自動摘要（v101）。每列蓋住一段連續訊息 `from_message_id～to_message_id`（group_messages.id）、`message_count`、`content`；刪窗口／刪群一起刪，進備份。
- 群世界書借用 `rp_worldbook_entries`／`_sync_state`／`_review_items`，擁有者 `character_id = group:<群ID>`、`continuity_id = main`；刪群時一起刪。
- SharedPreferences `group_memory_isolated_conversations_v1`：開了「隔離群消息」的單聊窗口 ID。
- v102：`group_chats.summary_interval`（群摘要每幾條寫一段，0＝跟側邊欄）、`user_nickname`、`allow_char_user_nick`；`group_conversations.anchor_message_id`（「從這裡接續」錨點）、`continued_from`（接續的來源窗口）；`group_messages.cache_hit`、`event_payload`（撤回的原文 JSON，模型看不到）。都進備份，舊備份補預設值。

## 誰寫入（檔案：函式）
- 建群／改群：`lib/widgets/group_chat_editor_sheet.dart` → `DatabaseGroupChatsExtension.createGroupChat`／`updateGroupChat`（移出成員寫退群紀錄、加回刪除）。
- 開窗口：`lib/screens/group_chat_launcher.dart:startGroupChatWindow` → `GroupChatEngine.createConversation`。RP 群先選世界書（只有群世界書可選就直接用）；空窗口回來就刪。
- 群聊頁改模式：`group_chat_screen.dart:_openGroupSettings` 發現模式變了 → `startGroupChatWindow(replace: true)`，舊窗口保留。
- 群摘要（v102 起四條路，同一張表）：
  - 定期：`GroupChatEngine` 一輪接完 → `group_chat_screen.dart:_maybeWriteIntervalSummary` → `GroupWindowSummaryService.maybeWriteByInterval`。條數 `intervalFor`：群自己設了用群的，否則跟側邊欄（成員裡有人走緩存用緩存那個數）。只往後寫（從最後一段的 toMessageId 之後）。
  - 手動：群摘要面板「手動摘要」→ 群聊頁選訊息 → `summarizeSelected`（範圍取頭尾）。
  - 從這裡接續：`_continueHere` 先插 `continue_here` 事件當錨點、`summarizeAllBefore` 摘完錨點前的，成功才寫 `anchor_message_id`；之後 `streamMemberReply` 只送錨點後的歷史。
  - 接續其他窗口開新窗：`startGroupChatWindow(continueFrom:)` → `continued_from`；`_handoffBlock` 把來源窗口最後 2 段摘要＋最後 4 句放成 `<group_handoff>`，排在歷史最前面。
  - 補寫已摘要的判斷用 `_coveredUpTo`（從頭連續蓋住到哪），手動摘要只蓋中間一段時，前面那段截歷史時照樣補。
- 截歷史補寫：`lib/services/group_window_summary_service.dart:GroupWindowSummaryService.leadingBlockFor`，由 `GroupChatEngine.streamMemberReply` 在截歷史後呼叫。被截掉、還沒摘要的訊息按 40 條一段（`chunkSize`＝緩存截斷步長，兩邊段落對齊）交給摘要模型（`ContextCompressor.callSummaryModel`，原本是私有的 `_callModel`），整群一份；同窗口排隊寫，第一位寫完後面的人直接讀。一輪最多補 3 段（開關晚開積太多時只補最近的）。失敗就停，下次截歷史再補。逐字稿：`GroupChatEngine.summaryTranscript`（中立第三人稱提示詞在服務裡）。
  - 開關跟單聊共用：這位成員走緩存讀「專用摘要」，走上下文讀「上下文專用摘要」。關掉只是不寫新的，已寫的照樣注入。
  - RP 窗口寫完接 `RpWorldbookService.maybeProcessAfterSummary(group:<群ID>, main)`：擁有者是 `group:` 時改讀這張表（只算 RP 窗口的摘要），游標照舊記在 `rp_worldbook_sync_state`。成員世界書不碰。
- 群記憶：角色 `<group_memo>` 與手動新增都走 `insertGroupMemory`。同一件事已記過就把這次的人併進「誰記得」，關於誰取聯集，比對故意從嚴。「關於誰」由 `GroupMemoryService.aboutIdsFor` 比名字得出（本名、備註、目前與歷次群暱稱；單字名只在是群暱稱時才認）。記憶卡 `lib/widgets/group_memory_card.dart` 可直接改內容與兩排頭像 → `updateGroupMemory`。

- 撤回：角色 `<group_unsend>開頭幾個字</group_unsend>` → `_unsendOwnBubble` 在自己最近 30 條裡對到那顆（按 `splitReplyParagraphs` 的段），追加 `unsend` 事件（payload 存原文）。原訊息不改（快取不重建），畫面按事件把那顆換成提示；user 點開可恢復 → 事件改 `unsend_restored`，再追加一條「恢復了 X 撤回的訊息：『…』」讓角色知道。
- user 群暱稱：群設定填；角色 `<group_user_nick>`（`allow_char_user_nick` 關掉就不認，說明也只在開著時放進本輪）。
- 輸出清理 `sanitizeMemberOutput`：群動作標籤、單聊那套 `ProtocolTags`（`VisibleModelOutput.protocolStripped`，以前漏掉會變空氣泡）、不在成員自己表情清單裡的 `[sticker:ID]`（`StickerService.dropStickersOutside`，提示詞也列了 user 的表情，模型會誤發）。共用 `splitReplyParagraphs` 會把整段只有 `&nbsp;`／數字型 non-breaking space 的舊內容當空白，不畫獨立氣泡；原訊息正文不改。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 群摘要注入：放在這位成員投影歷史的最前面（`<group_summary>`，跟第一則 user 合併），只帶蓋到已截掉部分的段（`from_message_id` < 第一條可見訊息）。緩存模式下只在截歷史那一輪換上，跟截斷本來就要重建的快取同一次；共用快取通道時大家拿到的字節一樣。
- 群聊成員 prompt：`GroupChatEngine.buildMemberStructuredPrompt`。RP 窗口在 windowPart 多一行 RP 說明（日常窗口沒有這行，舊窗口字節不變）。
- RP 世界書：`lib/services/group_worldbook.dart:GroupWorldbook.recallFor`，放 liveStatePart（request-only），標明「目前使用的世界書：X」。成員選了群世界書就讀群的；窗口那本的主人離開群照用，標「來自已離開的 X」。成員自己的世界書在群裡只讀不寫。
- 群內群記憶：`GroupMemoryService.buildGroupRecallSection`（liveStatePart，全群共用）。另外 liveStatePart 有「本窗口已記下：…」（這個窗口寫過的群記憶，每條 24 字），角色才不會重記也不會以為別人會記。
- 群記憶規則（v102 改過靜態區，快取重建一次）：獨立一條「你也是幫這個群記事的人」，列出值得記的事、別等別人記。以前它跟改群名放在「氣氛合適才用、不必每輪都用」底下，模型幾乎不寫。
- 單聊群記憶：`chat_screen_generation.dart` → `GroupMemoryService.buildSoloSecondaryGroupRecallPrompt`，放動態區。窗口狀態面板（右上角）的「隔離群消息」開著就不翻。
  - 什麼時候翻：話裡有群的線索（「群裡」、群名），或說到跟這位角色同群過的人（目前在的、已退出的都算）。沒同群過的人不翻。
  - 只給這位角色自己記得的（`remembered_by`）。先找跟所有被提到的人都有關的；找不到退一步，並寫明「只有你和 D 的，沒有 B」。
  - 一個群一段：`【群名｜你、B 和 D 都在】相關記憶`／`【群名｜D 已退出】相關記憶`。都在的群排前面；說了「上次」就按時間。

## 介面
- 氣泡模式（非平鋪）：每顆氣泡都帶頭像＋名字（user 那邊是群暱稱），氣泡間多 6pt；整條訊息只有最後一顆有「時間 ⚡ ⋯」，複製／收藏／朗讀收進 ⋯（`ChatBubble.toolbarInMenu`）。平鋪模式照舊。
- 列表裡「群摘要已記錄」「群記憶已記下：…」細線（掛在摘要 toMessageId／寫下記憶那條回覆後面），點一下快捷改，清空＝刪。
- 群摘要面板：每幾條自動摘要（−／＋，改了就是群自己的，↺ 回到跟隨）、手動摘要、長截圖、從這裡接續、接續某個窗口開新窗；點摘要正文可改。
- 首頁群聊軌道：群卡標日常／RP，心跳開新窗口，心跳下面「繼續對話」接這個群最近聊的窗口；右上角歷史按鈕開共用的歷史抽屜（見 windows.md）。
- 角色頁頂部「角色／群聊」切換 → `lib/widgets/group_card_panel.dart`：群聊卡、群設定、群世界書（RP）、群記憶、歷史窗口。
- 角色記憶頁操作列「群聊記憶」→ `lib/screens/group_memory_circle_screen.dart`：中心是這個角色，周圍是有共同群記憶的人（線越粗越多），點人 → 群（只有一個就跳過）→ 記憶卡；點中心 → 沒牽扯特定成員的記憶。
- 「全部角色」快速選單標題旁補了新增角色。
- 群摘要面板：`lib/widgets/group_summary_sheet.dart:showGroupSummarySheet`。群聊卡入口看整個群（新寫的在前，標窗口名），群聊頁頂欄記憶圖示選單（群記憶／群摘要／RP 才有世界書）只看這個窗口。收起時兩行，點加號展開全文；自動摘要關著時提醒「截掉的歷史不會被接住」。
- 群設定成員卡（`group_chat_editor_sheet.dart:_buildMemberCard`）：收起時一行「目前模型 · 1v1 · 健談度」；展開後名字那行是群暱稱（灰字本名另起一行）＋鉛筆原地改（`TapRegion` 點別處收），下面是模型小藥丸，點開在原地列清單。1v1 記憶／健談度／歷史（自動／緩存／限制）／RP 世界書都用 `SegmentedPill`（`context_mode_pill.dart`，iOS 玻璃、Android 內凹，跟 `ContextModePill` 共用底座與滑塊樣式），每項有 (?) 說明。移除成員要二次確認；刪整個群挪到設定最底下一行紅字。
- 成員模型沒指定時：`GroupChatEngine.resolveMemberRoute` 先用這位角色 1v1 的模型（`ApiSettings.getCharacterModelSnapshot`，來源要能用），沒有才用全域預設；設定卡上直接寫出來（「預設：xxx」）。
- 平鋪模式（`YanciTheme.aiBubbleFlat`）：名字＋型號不再另起一行，放進頭像那一行（`ChatBubble.avatarSideLabel`）。群設定「顯示模型型號」關掉就不帶型號（`_badgeFor`）。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
- 單聊群記憶：名字觸發＋群線索詞，再按字詞重疊、重要度、（說了「上次」時）新舊排序。
- 世界書：沿用 RP 世界書的常駐＋觸發詞召回。

## 日常 / RP 差異
- 模式跟著窗口走；群改模式只影響之後開的窗口。
- 只有 RP 窗口讀世界書、多一行 RP 說明。

## 量大時的風險
- 單聊每輪翻群記憶時會讀全部群、退群紀錄與名字歷史（`SELECT DISTINCT` group_messages），群訊息很多時這一步會變慢。
- `remembered_by LIKE '%,id,%'` 沒有索引。

## 相關測試檔
- `test/group_chat_and_transfer_remark_test.dart`（群記憶合併、單聊召回分段、退群標記）
- `test/history_drawer_test.dart`
- `test/group_chat_and_transfer_remark_test.dart` 末段 `Group window summaries`（逐字稿、截歷史後注入、開關關著不寫、刪窗口清摘要）

## ❓ 不確定的地方
- 群摘要只在截歷史時寫；窗口沒聊到 160 條（緩存）／41 條（上下文）就不會有摘要，群世界書也就不會自動整理。
- 群聊 RP 補劇情系統（人物、關係、狀態、時間線、續章）還沒接：RP 劇情服務的證據檢查綁 `messages`／`context_summaries` 與 `Message` 型別，要等群摘要真機驗過再接（計劃單第五段第 2 項）。
- 「同一件事」只認完全相同或長句互相包含；意思一樣、字不一樣的兩條還是會各存一條。
- 開窗與一鍵到底（2026-12-25）：`_scrollToBottom(immediate, force)` 會補跳最多 8 幀到真正的底。`@` 前面不必有空格；接話列的 @成員在輸入框有字時寫進游標位置。
- user 發言的時間（2026-12-26）：`projectMessagesForMember(withSentTime:)` 在 `<user_turn>` 加 `at`，格式與單聊共用 `ConversationTimeContext.sentTimeLabel`；說明那行在 live state。RP 不帶，成員發言不帶。
- 群聊設定（`group_chat_editor_sheet.dart`）跟自訂背景走（2026-12-26）：從群聊窗口打開用群背景，從首頁／角色頁打開用首頁背景，呼叫端給 `colors`＋`preset`。從群聊窗口打開時還聽 `BackgroundPresetService.revision`，在裡面換群背景會當場跟著變。裡面取色用 `_colors`／`_small`／`_border`，不要直接寫 `YanciTheme.*` 字色。
