# speech_to_text 7.4.0（Holt 修補版）

來源：<https://github.com/csdcorp/speech_to_text> 提交 `d47f3a6`（7.4.0），BSD-3-Clause，見 `LICENSE`。只留建置需要的檔案，拿掉 example 與測試。Dart 與 Android 代碼未改。

只改 `darwin/.../SpeechToTextPlugin.swift`，原因是通話收音時整個 App 會閃退：

1. 原版的 listen／stop／cancel 各自開 `Task {}` 在背景跑，辨識器的回呼在主線程，兩邊沒有鎖，會同時拆同一個 `AVAudioEngine`。改成全部排在同一條 serial queue（`workQueue`，回呼用 `recognizer.queue`）。
2. 上一段的「辨識結束」回呼可能在下一段開始後才到，把新的那段拆掉。改成只有目前這段的回呼能收尾。
3. `inputNode`、`prepare()`、`start()` 在音訊路由切換時會丟 Objective-C 例外，Swift 的 `catch` 接不到。改包在 `catchExceptionAsError` 裡，失敗走原本的錯誤流程。

上游 7.6.0-beta.4 仍有第 1、2 點。哪天上游修了，刪掉 `pubspec.yaml` 的 `dependency_overrides` 與這個資料夾即可。
