# 心情日曆、手帳與字體庫

## 它是做什麼的（一兩句話）
每天記下角色當天的心情色與一句心情字，月曆上蓋章；點開某天看當天的日記、收藏與手帳。手帳以角色當天的日記為正文，使用者在上面貼相片、蓋印章、回一句。手帳字體從字體庫選，不影響全 App。

## 資料存在哪（資料表 / SharedPreferences key）
- `mood_calendar_days_v1:<characterId>`：`{"2026-12-11": "e8a0bf"}`（舊）或 `{"2026-12-11": {"c": "e8a0bf", "t": "有點想你"}}`（有心情字）。兩種同時可讀。
- `mood_calendar_stamp_v1`：印章 id。
- `mood_journal_v1:<characterId>:<yyyy-mm-dd>`：`{photo, photo_at, stamp_at, note}`。2026-12-11 起 `stamp_at` 從「紙的左上角」量（以紙寬為單位），舊雛形存的位置會偏，重新擺一次即可。
- `mood_journal_font_family_v1`：手帳整本字體（字體庫 family，空字串＝跟 App）。
- 字體庫：每個字體 `custom_font_library_path:<family>`（檔案路徑）＋`custom_font_library_name:<family>`（顯示名）。key 名含 `path`，可攜備份會打包檔案並在還原時改寫路徑。全域字體仍是原本的 `custom_font_family`／`custom_font_display_name`／`custom_font_file_path`／`custom_font_active` 單一槽；舊版只在槽裡的字體第一次 `listFonts` 時自動收進庫。
- 字體檔：Application Support `fonts/`。

## 誰寫入（檔案：函式）
- 心情色＋字：`lib/services/mood_glow_service.dart:processReply` 解析 `<mood_color label="…">#RRGGBB</mood_color>`，呼叫 `MoodCalendarService.record(label:)`；同時留一行 `💗 心情色 #RRGGBB 字` 給聊天頁寫進該則 memoryLog（氣泡時間戳旁的色點讀它）。心情字不受冷卻與固定色限制（鎖的是顏色）；沒寫字時保留當天前一句；最長 `maxLabelRunes`（12）。
- 手動補蓋／換印泥：`lib/screens/mood_calendar_screen.dart:_pickDayInkColor`（不帶字，保留原有心情字）。
- 手帳：`lib/screens/mood_journal_screen.dart:_save`；字體：`_pickFont` → `MoodCalendarService.saveJournalFontFamily`。
- 字體庫：`lib/services/custom_font_service.dart:importFont`（只入庫）、`deleteFont`（刪檔；若是全域字體同時清槽）；全域套用仍走 `main.dart:changeCustomFont`。

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 心情流光說明（含 `label`）：`MoodGlowService.abilityPrompt`，在可快取 control 層。**2026-12-11 改過一次，所有窗口重建一次 cache。**
- 月曆：`MoodCalendarService.loadMonthRichData` → `moodLabels`、`savedQuotes`（當天全部收藏，新的在前）。日卡顯示心情字、收藏前兩條，多的「看全部」開面板。
- 節氣：交節那天的日期後面標節氣名（英文太長，格子裡只放葉子圖示），日卡標題旁有完整名稱。`SolarTerm.startingOn` 現算，不存資料，翻到哪個月都有。
- 角色切換底部面板：每個 `ListTile` 自帶透明 `Material`，避免外層主題背景遮住點按水波並觸發 Flutter 結構斷言。
- 手帳正文：`MoodJournalScreen.diary`（月曆傳入當天第一篇角色日記）；沒有日記就寫「這天沒有寫日記」，不讓模型補寫。當天收藏列在正文下方。
- 字體面板：`lib/widgets/font_library_sheet.dart:showFontLibrarySheet`，設置頁（全域）與手帳（`offerFollowApp: true`）共用。

## 檢索方式
無。

## 日常 / RP 差異
心情流光依 `MoodGlowScope` 決定哪些模式生效。日曆只列目前是日常模式的角色（全域 RP 開著時一個都沒有，頁首會寫明）。

## 相關開關
側邊欄「心情流光」範圍；主題工坊無關。

## 量大時的風險
- 收藏多的日子日卡只顯示兩條；面板列全部。
- 字體庫沒有數量上限，每個字體最大 50 MB。
- 手帳紙長度跟日記長度走，「給 TA 看」截整張紙，長日記圖會很高。

## 相關測試檔
- `test/mood_glow_service_test.dart`（心情字寫入、保留、舊格式）
- `test/custom_font_service_test.dart`（舊槽收進庫）
- `test/mood_calendar_screen_test.dart`

## ❓ 不確定的地方
- 手帳相片路徑與自訂印章路徑仍未進可攜備份（見 2026-11-14 發包單 A-2）。
- 長日記截圖在小記憶體裝置的表現未驗證。
