# 備份與匯入

## 它是做什麼的（一兩句話）
將 Holt 的資料庫表、可攜偏好與引用媒體匯出，並支援 JSON、可攜 ZIP、加密包與外部聊天 JSON／Markdown 匯入。

## 資料存在哪（資料表 / SharedPreferences key）
- 完整匯出由 `BackupService.appTables` 明列 app-owned tables；包含角色、user persona、窗口、消息、記憶、摘要、RP 故事／世界書、時間線、情緒、貼圖、聲音等。
- 可攜包使用 `manifest.json`、`backup.json`、`database/yanci.db` 與 `media/`。
- 可匯出的 SharedPreferences 會排除敏感 key 與 device-local key；`api_key`、token、endpoint、`keepalive_*` 等不帶走。
- `age_eligibility_v1` 與 `legal_consent_version` 為裝置本機資格／條款同意結果，完整備份與 QR 接力皆不匯出，也不接受外部備份覆寫；未成年或拒絕條款的鎖定頁共用原有加密備份匯出流程。
- 首訪提示的 `hint_seen_<id>_v1` 是可攜偏好，不在 device-local 排除清單；換機還原後不會重播已讀提示。
- 一般外部匯入只轉成 Holt 的消息與窗口；Claude 匯出資料夾／ZIP 內的 Markdown 記憶會按 bullet 拆成永久 `memories`，不自動建立摘要、關係或 RP 狀態。
- Holt PWA 可攜備份不包含 `customEndpoint`；匯入時的 settingKeys 也不含此鍵，因此不會以外部檔案覆寫或清空裝置本地中轉站位址。PWA 可選字體只引用同源 `assets/fonts/`，不向 Google Fonts／jsDelivr 載入。
- QR 接力的可攜偏好包含 `sync_generation` 與 `sync_last_writer`；`sync_local_generation_seen` 只判斷本機有沒有尚未接力的變更，列入 device-local 排除清單，不進備份。

## 誰寫入（檔案：函式）
- JSON／本地備份：`lib/services/backup_service.dart:BackupService.saveLocalBackup`、`_buildExportDataUnlocked`
- 可攜加密包：`BackupService.exportPortableBundle`、`EncryptedBackupBundle.encrypt`
- 媒體打包：`lib/services/portable_backup_bundle.dart:PortableBackupBundle.create`；接受目前 Documents 絕對路徑、iOS 舊容器 Documents 路徑，以及經 traversal 驗證的 Documents 相對路徑。
- 大型 JSON 以分段編碼寫入，不再先建立整份 UTF-8 位元組副本；ZIP 壓縮與解壓移至 isolate。匯入同時限制 entry 數量、單檔宣告／實際大小及累計實際解壓量，避免壓縮炸彈與主 isolate 記憶體尖峰。
- 主題背景：`PortableBackupBundle._stageReferencedMedia` 同時處理目前啟用的 `bg_image_*_path` 與六組 `background_preset_slot_*_v1` JSON 內的 home／chat 路徑；內容雜湊相同時只打包一份媒體。
- 自訂發送鍵：`send_button_custom_path` 指向的 App-owned PNG 依相同路徑媒體規則打包，還原時改寫成新容器內的安全路徑。
- 完整還原：`BackupService.importFromJson`、`importPortableBundle`、`importEncryptedPortableBundle`
- QR 接力：`LocalDeviceSyncService.startHost/receiveAny` 沿用同一份 AES-GCM 可攜包與一次性 HMAC 配對；`holt://sync?h=<ip,...>&p=<port>&c=<code>&v=1` 只接受私有 IPv4。`LocalDeviceSyncScreen._scanLink` 以 App 內相機讀取 QR，Android／iOS 只在使用者打開掃碼頁時請求相機權限；掃到的文字仍交由既有 `_acceptLink`／`parseSyncUri` 驗證。`main.dart` 的 `AppLinks().uriLinkStream` 仍支援系統相機 deep link。兩條路徑都只開啟來源確認頁，掃碼本身不下載、不覆蓋。HTTP 固定直連、不讀系統／VPN proxy，收到多個位址時依序嘗試。
- 系統相機掃碼冷啟動時，`main.dart:_openSyncLink` 先等 `SplashScreen.finished` 才推接力頁（開屏用 pushReplacement 退場，會換掉最上面那頁）；套用成功後清掉整疊頁面從首頁重載。接力頁開著時螢幕不自動鎖定（`keepScreenAwake`，iOS 在 `LanSyncBridge.swift`、Android 在 `MainActivity.kt`）。
- 覆蓋前的差異比對：單聊、群聊消息與記憶照舊；其他會消失的內容由 `sync_diff.dart:countLocalOnlyContent` 數（角色設定、人設、日記、便利貼、收藏、表情、時間線、RP 劇情、群聊資料、心情日曆／手帳、紀念日），要看哪張表、哪些欄位在 `syncContentTables`。只算上次接力（`sync_last_at`，device-local，匯入／還原後清掉）之後動過、對方又沒有同樣內容的；沒接力過就全部算。設定類偏好（主題、開關）不列。**加新的使用者內容表要補進 `syncContentTables`。**
- 配對碼被拒（`LocalSyncRejected`）不換路線重試；發送端錯滿 5 次會關閉並讓 QR 頁顯示失效。
- 接力完成以對方**套用**為準：接收端用同一條路線打 `GET /result?p=<HMAC(配對碼, nonce:applied|declined)>`，發送端收到 applied 才 `markSynchronized`（時間用打包那刻）。30 分鐘沒回報、或對方是舊版，就當作還沒接力。加密檔送達後立刻刪。
- 打包不佔畫面線程：加解密（PBKDF2＋AES 是純 Dart）在自己的 isolate；`backup.json` 每 50 列編一批、寫完才繼續。改回一次編整份會讓發送頁卡成空白。
- QR 圖形由 Dart 套件 `qr` 4.0.0 產生，App 內相機掃碼由 `mobile_scanner` 7.5.0 處理；兩者皆為 BSD-3-Clause，授權已列入 `THIRD_PARTY_NOTICES.md`，本地原文與可重現依賴快照分別在 `third_party/licenses/dart/`、`third_party/dependencies/`。
- 接收端由 `BackupService.prepareEncryptedSyncBundle` 先解密、驗證並保留待套用資料；`loadSyncComparisonData` 只讀本機消息的 id／窗口／user 標記／正文及記憶正文。`sync_diff.dart` 不看時間戳，按窗口消息前綴與末 20 則指紋分為相同、對方較新、本機較新、分岔及單邊獨有；本機有獨有內容時可取消、反向接力或二次確認覆蓋。
- 套用前 `BackupService.savePreSyncBackup` 以原子換檔保存單一 `pre_sync` SQLite＋偏好快照；失敗就不套用。`restorePreSyncBackup` 只接受 24 小時內快照。接力套用期間保留舊 imported-media 目錄，避免回滾後資料庫路徑指向已刪媒體。
- 成功傳送時握手以兩台 `sync_generation` 較大值加一，發送與接收端都寫入相同世代與發送端裝置名；發出第一則本機 user 消息後，`database_messages.dart` 讓 device-local seen 世代落後一代，頁面因此顯示有未送出的變更。這項偏好寫入失敗不會讓已落庫消息被誤報為發送失敗。
- 舊備份若沒有 `memories.is_pinned`，匯入正規化為 `0`；不會把既有永久記憶自動升格為每輪常駐。
- v101：新表 `group_window_summaries`（群聊窗口自動摘要，進 `appTables`；v101 前的備份給空表，匯入時檢查窗口與群對得上）；`group_chats.show_model_badge` 缺欄位時補 1。
- 外部聊天與 Claude 記憶：`lib/services/external_chat_import_service.dart:ExternalChatImportService.parseFile`、`importPreview`

## 誰讀取、怎麼注入（檔案：函式；注入 prompt 的哪一層）
- 還原後資料由各自 service／database 讀取，沒有單一「備份注入 prompt」層。
- 消息匯入後進 `conversations`／`messages`，之後依日常或 RP 的正常 prompt 組裝流程處理。
- Claude Markdown 記憶固定寫入角色的日常 `main` continuity，沿用目前記憶模式並參與既有 FTS／記憶召回；不直接塞入 Prompt。
- 可攜包解出媒體後，`PortableBackupBundle` 驗證路徑與引用，再由備份還原流程套用。

## 檢索方式（字面 / BM25 / 向量 / 名字觸發 / 無）
- 備份匯出：按表與關聯資料讀取，沒有語義檢索。
- 外部聊天解析：依 JSON 結構、角色欄位、時間戳與 Markdown 格式解析；Claude 優先讀可見 `content[].text`、忽略 thinking／tool block。對話去重用穩定 conversation ID 與既有消息比較，記憶以 category＋content 去重。
- 還原後記憶索引會重建 FTS5；向量資料若在 app tables 內則隨表還原，實際召回仍由記憶服務決定。

## 日常 / RP 差異
- 備份本身同時帶走日常與 RP 資料；兩者由表中的 mode／storyline／continuity 欄位區分。
- 外部聊天匯入畫面可選角色、模式與 RP 故事線；若選 RP，服務會驗證故事線存在。

## 相關開關
- 備份／匯入入口。
- 加密備份密碼。
- 首頁自動本地備份固定受一小時期限約束；啟動與 App 進入背景不會繞過期限，短暫 inactive 不觸發資料庫快照。
- 外部聊天匯入的模式、角色、故事線選擇。
- 媒體與聲音功能只影響可攜包是否能解析對應引用，不改資料表清單。

## 量大時的風險
- 完整匯出會按所有 app-owned table 讀取，資料量大時耗時、佔用暫存空間與電量。
- 大型資料仍需要足夠暫存磁碟；分段 JSON 與 isolate 只降低記憶體尖峰，不會繞過單檔、總量或 entry 數量上限。
- 還原驗證只擋會寫壞資料庫或錯綁身分的問題；來源機本來就會有的殘留（已刪窗口的日記來源、已刪人物的劇情狀態、填成人名的編號、壞向量）要略過或照搬，不能整份拒收。
- 接力收完才失敗時檔案留在這一頁，同一組配對碼可直接重試，離開頁面就刪並回報未套用。
- `backup.json`（全部聊天文字）上限 512 MB，匯出與還原用同一個數字；`manifest.json` 64 MB。
- 可攜媒體有單檔、總量上限；大量圖片／聲音可能無法打包。
- 背景路徑若離開 App Documents、包含 traversal，或檔案已遺失，備份會明確失敗而不會靜默丟掉該背景。
- 自訂發送鍵路徑若越界或檔案遺失，同樣會讓可攜備份明確失敗；聊天渲染端則會安全回退葉子。
- 完整覆蓋還原會清空並重寫 app tables；雖有格式、關聯與 transaction 驗證，仍應先保留外部備份。
- QR 接力仍是整包覆蓋而非合併；大型包需要同時容納加密傳輸檔、解密暫存、媒體驗證與同步前快照。24 小時回滾有效期間暫不清理舊 imported-media，會多佔磁碟空間。
- FTS5 重建與大量消息匯入會造成短時 CPU／磁碟負載。
- 外部單檔上限 512 MB；Claude Markdown 記憶另限 512 檔／16 MB。分支對話因匯出檔沒有 active-leaf 標記，只能保留匯出順序並提示 user。

## 相關測試檔
- `test/backup_service_test.dart`
- `test/portable_backup_bundle_test.dart`
- `test/encrypted_backup_bundle_test.dart`
- `test/external_chat_import_service_test.dart`
- `test/backup_format_test.dart`
- `test/local_device_sync_service_test.dart`
- `test/local_device_sync_screen_test.dart`
- `test/sync_diff_test.dart`

## ❓ 不確定的地方
- 系統檔案選擇器與分享流程的暫存檔清理由平台層決定，這裡只記 service 的驗證與資料流。
- 除 Claude Markdown 記憶外，其他平台的原始記憶／世界書欄位不會自動等價映射。

- 群聊訊息圖片（`group_messages.image_paths_json`）隨可攜備份打包並在還原時改寫路徑（2026-12-11）。
