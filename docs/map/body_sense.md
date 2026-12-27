# 身體感知（Apple Watch / HealthKit）

只讀使用者手錶寫進「健康」App 的數據，交給日常模式的角色。iOS 限定；不在背景讀、不上傳、不進備份。

## 資料流

```
HealthKit ──(holt/health channel)── ios/Runner/HealthBridge.swift
   │ snapshot: 心率(最新+24h曲線+每小時最低最高)、靜息心率、HRV、最近一次睡眠(階段)＋前一晚入睡時間、
   │           今日步數／活動大卡／運動分鐘／每筆運動、血氧、呼吸速率（各帶量到的時間）
   │ healthDataChanged: App 活著時觀察新心率樣本，到達手機後讓 Dart 的 60 秒快照立即失效
   ▼
lib/services/body_sense_service.dart  BodySenseService
   ├─ abilityPrompt()   → 靜態 toolSections（chat_screen_prompt_parts / static_token_estimator）
   ├─ turnPrompt()      → 動態「身體」段（chat_screen_generation / call_screen），DeferredPrompt 成功才 commit
   └─ readForModel()    → body.read 續寫一次（chat_screen_body_read.dart），寫讀取紀錄
   ▼
UI：我的 › 名字下方的身體狀態小字（`home_screen_profile.dart:_buildBodyStatus`，靜態、點進去看細節）、BodySenseScreen、首頁心電線速度、記憶與角色功能 › 身體感知
```

## 觸發（被動那句）

窗口第一輪、同角色距上次 ≥ 4h、出現新的一段睡眠、或 20 分鐘內量到的心率 ≥ 靜息 × 1.3（且距上次 ≥ 1h）。
通話只帶被動那句，不跑 body.read。RP 與群聊一律不帶。

## 儲存

SharedPreferences，全部 `body_sense_` 開頭：
`body_sense_enabled`、`body_sense_items`、`body_sense_read_log`（最近 20 筆）、`body_sense_state_<characterId>`。
BackupService 把這族當設備本地排除：授權綁手機，讀取紀錄含健康數據。

## 首頁心電線

手錶 20 分鐘內的心率 → `_ecgController.duration = 5.625 × 60s / bpm`（_EcgPainter 一次掃描約 5.6 拍）；
否則回到預設 4 秒。首頁心跳數字此時顯示使用者自己的心率，舊了就回到角色的。

## 項目

`heart`、`sleep`、`activity`（步數＋活動能量＋運動分鐘＋HKWorkout）、`vitals`（血氧＋呼吸速率，v2026-12-15 新增）。
舊使用者存的項目清單沒有 `vitals`，要在身體頁設定打開；`activity` 多出的類型靠打開身體頁時 `refreshAuthorizationOnce` 補問一次（系統只為沒問過的彈窗）。

## 給角色的內容

被動那句：各階段加總（深睡／核心／REM／清醒）、比前一晚早／晚睡（入睡鐘點相差 ≥10 分鐘才寫，中午前入睡算前一天深夜）、今天活動、最多 3 筆運動、血氧與呼吸（超過當天的寫日期）。
`body.read`（`detailed: true`）：再加睡眠時間軸（相鄰同階段併成一段）與全部運動。

## 即時心率與同輪續寫

- HealthKit 的 `HKObserverQuery` 只表示 Watch 樣本已同步到手機；Holt 不宣稱能消除 Watch → iPhone 本身的延遲。事件到達後會清掉 Dart 快照並透過既有 `revision` listener 刷新首頁與身體頁。
- `body.read` 仍以 `snapshot(force: true)` 取得當下最新資料。續寫請求保持歷史結尾為最新 user，手錶結果只放 `ephemeralEvidencePart`；不把 action-only assistant 回覆當成各家行為不同的 prefill，也不改 cacheable prompt。
- HealthKit 讀取失敗、續寫網路／上游失敗與空續寫都會寫入隱私過濾後的本機診斷並顯示提示；AIHubMix cacheless safety retry 的既有提示同樣覆蓋這個第二請求。
- 「碰了一下脈搏」提示保留自動時限；聊天頁以 generation 持有唯一的關閉回呼，續寫收到首字、失敗、停止、generation 失效、結束或窗口 dispose 都走同一個清理入口。舊 generation 只能關自己的提示，不會清掉新一輪或後來的 cache／錯誤提示。

## 頁面

心率圖改成健康 App 樣式：每小時一條圓頭範圍條（主題色）、0/6/12/18 刻度、三條參考線、最新一筆亮點（`_HeartRangePainter`）。睡眠改四條泳道（清醒／REM／核心／深睡各一色，`_SleepStagesPainter`）＋各階段時長圖例。

## 不確定 / 未驗證

- 2026-12-15 新增的 HKStatisticsCollectionQueryDescriptor（每小時心率）、`.workout` 查詢、血氧／呼吸、睡眠切段都是憑文件寫的，未真機驗證。
- 2026-12-19 新增的前景 `HKObserverQuery` 已通過 Dart channel 回歸與 iOS 編譯，但仍需用 Watch 手動量一次，確認實際 Watch → iPhone 延遲與畫面刷新。

- HealthBridge.swift 憑文件寫（HKSampleQueryDescriptor / HKStatisticsQueryDescriptor，iOS 15.4+），未真機驗證。
- HealthKit 不告訴 App 讀取權限是否被拒；被拒的項目只是查不到，UI 顯示「—」。
- 睡眠：同時有手錶與手機來源時只取手錶，避免重複計時；只有手機來源時照用。
