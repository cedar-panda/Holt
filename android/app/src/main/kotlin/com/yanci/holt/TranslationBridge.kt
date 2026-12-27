package com.yanci.holt

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 選字後的「翻譯」，對應 iOS 的 TranslationBridge.swift。Android 沒有共用的翻譯
 * 面板，把選到的字交給手機裡裝的翻譯 App；都沒有就回 false，由 Dart 提示。
 */
class TranslationBridge(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        private const val CHANNEL = "com.yanci.holt/translation"
        private const val GOOGLE_TRANSLATE = "com.google.android.apps.translate"
        private val TRANSLATOR_NAME_PARTS = listOf("translat", "fanyi")
    }

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "presentTranslation" ->
                    result.success(present(call.argument<String>("text").orEmpty()))
                else -> result.notImplemented()
            }
        }
    }

    private fun present(text: String): Boolean {
        if (text.isBlank()) return false
        // 選字翻譯會浮在 Holt 上面，優先；整頁跳過去的放後面。
        val candidates = mutableListOf<Intent>()
        translatorActivity()?.let {
            candidates += Intent(Intent.ACTION_PROCESS_TEXT)
                .setType("text/plain")
                .setComponent(it)
                .putExtra(Intent.EXTRA_PROCESS_TEXT, text)
                .putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            candidates += Intent(Intent.ACTION_TRANSLATE).putExtra(Intent.EXTRA_TEXT, text)
        }
        return candidates.any(::open)
    }

    private fun open(intent: Intent): Boolean =
        try {
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }

    private fun translatorActivity(): ComponentName? {
        val query = Intent(Intent.ACTION_PROCESS_TEXT).setType("text/plain")
        val activities = activity.packageManager
            .queryIntentActivities(query, 0)
            .map { it.activityInfo }
        val found = activities.firstOrNull { it.packageName == GOOGLE_TRANSLATE }
            ?: activities.firstOrNull { info ->
                TRANSLATOR_NAME_PARTS.any { info.packageName.contains(it, ignoreCase = true) }
            }
        return found?.let { ComponentName(it.packageName, it.name) }
    }
}
