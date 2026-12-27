# 貝殼經濟

## 它是做什麼的（一兩句話）
管理 user／角色貝殼餘額、商店商品、背包、贈送、轉帳、刮刮卡與結婚相關狀態，並把部分狀態以提示或卡片呈現給對話。

## 資料存在哪（資料表 / SharedPreferences key）
- `shop_items`：商品、價格、分類與圖片路徑。
- `backpack_items`：持有人、商品、數量、贈送者、星標與時間。
- `conversations`：窗口固定的角色／user 貝殼快照。
- user 錢包以 user persona ID 組成獨立 SharedPreferences account key；舊版共同錢包只會遷移給首次啟用的現有 persona 一次，其他新建 persona 第一次建立錢包時使用 1000 貝殼初始餘額。既有 persona 餘額不會因預設值調整而重算，角色錢包原本的 800 初始額也不變。刮刮卡、轉帳與待贈送預約主要使用消息關聯資料及 SharedPreferences journal／operation key。
- 結婚狀態與日期由 `MarriageService` 的 SharedPreferences key 保存。

## 誰寫入（檔案：函式）
- 商品／背包：`lib/services/shop_service.dart:ShopService.addShopItem`、`updateShopItem`、`deleteShopItem`、`buyItem`、`grantToBackpack`、`removeOne`
- 贈送預約：`reserveShopGift`、`reserveBackpackGift`、`deliverPendingGift`
- 轉帳：`lib/services/transfer_service.dart:TransferService.acceptTransfer`、`declineTransfer`
- 刮刮卡／錢包：`lib/services/scratch_service.dart:ScratchService.applyWalletOperation`、`claimScratch`、`earn`、`spend`
- 結婚：`lib/services/marriage_service.dart:MarriageService.sign`、`markCharProposed`、`scanMessage`
- 群聊轉帳／拼手氣紅包（2026-12-11）：`lib/screens/group_chat_screen.dart:_settleShells` 以一筆 `ScratchService.applyWalletOperation` 同時扣窗口綁定 persona 的 user 錢包、加各角色錢包，寫入 `group_messages` 的 `shell_transfer`／`lucky_packet` room event 後才 `completeWalletOperation`。沒有待領取狀態：發出即到帳。紅包份數由 `GroupChatEngine.splitLuckyPacket`（二倍均值法，每份 ≥1）拆、收款人隨機。角色從歷史的 `<room_event>` 得知結果，不另加 prompt。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 商店／背包提示：`ShopService.buildShopListPromptText`、`buildPackPrompt`、`buildPackDelta`，由生成流程按需加入本輪內容。
- 窗口快照：`DatabaseHelper.getConversationPinnedCoinSnapshot` 與寫入方法，進 `windowPart`。
- 結婚已婚狀態：`MarriageService.staticPrompt`，進穩定窗口／靜態內容；證書事件用動態 note。
- 刮刮卡、轉帳與商店回覆透過消息處理器和工具 action 產生可見卡片或事件。
- user 發給角色的轉帳卡只跟隨 user 消息；角色發給 user 的轉帳卡只跟隨角色消息。`lib/widgets/chat_bubble.dart:_ChatBubbleState.build` 會按 `direction` 與消息側二次校驗，避免同一筆 pending 轉帳在雙方各顯示一次。
- 角色回覆拆成多顆氣泡時，只有最後一顆以原始 `msg_<messageId>` 讀取、操作及刷新轉帳資料；分段用的 `msg_<messageId>_<segment>` 只維持氣泡識別，不作為轉帳儲存鍵。
- `TransferData.userPersonaId` 會凍結轉帳發生時的 user 身分；角色轉給 user 的卡片即使之後切換 persona 或重開窗口，收款仍入原 persona 錢包。商店扣款／退款、刮刮卡與首頁餘額亦使用同一 persona scope。
- user 送角色的商品沿用 `[gift:名稱]`；角色從商店送 user 時，`lib/screens/chat_screen_prompt_parts.dart:_consumeBuyResults` 寫入具名可見消息與 `[gift_received:名稱]` 顯示標記。`lib/screens/chat_screen_message_list.dart:_buildMessageList` 與長截圖路徑解析標記，`lib/widgets/gift_card.dart:GiftMiniCard.build` 依商品名查 `shop_items.image_path` 顯示同一張商品圖；角色名不再顯示為泛稱「TA」。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
主要是 owner／character ID、conversation ID、商品 ID、消息 ID 與 SharedPreferences key 查找；沒有 BM25 或向量檢索。

## 日常 / RP 差異
貝殼、商店、背包與婚姻是共享功能，但 RP 的消息與故事狀態會另外受 RP 窗口／故事線 scope 影響。RP 世界書不會由貝殼資料自動替代。

## 相關開關
- 貝殼／商店／背包功能開關。
- 婚姻、刮刮卡、轉帳與相關工具提示詞開關。
- keep-alive 會保存窗口快照，但不應把瞬時 keep-alive pref 當跨設備資料。

## 量大時的風險
- 背包同一 owner／item／givenBy 有唯一性，但商品與背包數量增加會使列表與提示變長。
- SharedPreferences journal 若長期保存過多 operation，恢復與清理成本上升。
- 每輪把完整背包／商店內容放進 prompt 會造成 token 浪費；目前服務提供摘要／delta 入口。

## 相關測試檔
- `test/chat_bubble_card_width_test.dart`
- `test/chat_bubble_thinking_test.dart`
- `test/user_persona_wallet_test.dart`

## ❓ 不確定的地方
- 具體錢包／刮刮卡 journal 的 SharedPreferences key 及清理週期應以 `scratch_service.dart` 內當前常數為準，這裡不列出易變的完整 key 清單。
- 部分可見卡片是由消息 UI 依標籤渲染，並非所有顯示都由服務直接注入 prompt。
- 角色→user 轉帳（2026-12-11 修）：發起時只以角色**目前餘額**為上限（`resolveOutgoingCharTransferAmount` 不再傳入待領取預留），不再因為有沒收下的轉帳而整筆被攔。收下時 `TransferService.acceptTransfer` 再以角色當下餘額為上限結算，先把調整後金額寫回轉帳資料再動錢包；角色餘額 0 時無法收下。角色發出、超過 `TransferService.pendingToUserTtl`（24 小時）沒處理的轉帳，在窗口載入時由 `expireIfStale` 走 `declineTransfer` 自動退回（卡片顯示為已退還，錢本來就沒離開角色）。

- 群聊轉帳／拼手氣紅包走 `GroupShellLedger`：待辦先存 prefs `group_shell_pending_v1:*`，閃退後開群聊窗口時補寫事件（2026-12-11）。
