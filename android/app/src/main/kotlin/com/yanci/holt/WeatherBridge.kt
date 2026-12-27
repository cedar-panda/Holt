package com.yanci.holt

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONObject
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * 隱私天氣感知，對應 iOS 的 WeatherBridge.swift：只要大概位置，座標取到小數
 * 兩位去查 Open-Meteo，回給 Dart 的只有「天氣|溫度|體感|濕度|風速」，
 * 不帶地名與座標。
 */
class WeatherBridge(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val PERMISSION_REQUEST = 0x4857
        private const val CHANNEL = "com.yanci.holt/weather"
        private const val CACHED_LOCATION_MAX_AGE_MS = 30 * 60 * 1000L
        private const val LOCATION_TIMEOUT_MS = 5_000L
        private const val HTTP_TIMEOUT_MS = 8_000

        /** 沒拿到天氣時 Dart 每則訊息都會再問；隔一段再試，才不會每句話都卡著等定位。 */
        private const val RETRY_AFTER_FAILURE_MS = 10 * 60 * 1000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingResults = mutableListOf<MethodChannel.Result>()
    private var askedPermission = false
    private var failedAt: Long? = null

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "fetchSensoryWeather" -> fetch(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun hasPermission(): Boolean =
        ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED

    private fun fetch(result: MethodChannel.Result) {
        pendingResults.add(result)
        if (pendingResults.size > 1) return
        if (hasPermission()) {
            val lastFailure = failedAt
            if (lastFailure != null &&
                SystemClock.elapsedRealtime() - lastFailure < RETRY_AFTER_FAILURE_MS
            ) {
                finish(null)
            } else {
                locate()
            }
        } else if (askedPermission) {
            // 這次開 App 已經問過、被拒絕了，不要每句話都再跳一次。
            finish(null)
        } else {
            askedPermission = true
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION),
                PERMISSION_REQUEST,
            )
        }
    }

    fun onPermissionResult() {
        if (pendingResults.isEmpty()) return
        if (hasPermission()) locate() else finish(null)
    }

    private fun finish(payload: String?) {
        val callbacks = pendingResults.toList()
        pendingResults.clear()
        callbacks.forEach { it.success(payload) }
    }

    private fun fail() {
        failedAt = SystemClock.elapsedRealtime()
        finish(null)
    }

    @SuppressLint("MissingPermission")
    private fun locate() {
        val manager = activity.getSystemService(LocationManager::class.java)
        if (manager == null || !LocationManagerCompat.isLocationEnabled(manager)) {
            fail()
            return
        }
        val providers = manager.getProviders(true)
        val lastKnown = providers
            .mapNotNull { provider ->
                try {
                    manager.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    // 舊系統的 GPS 要精確定位權限，我們只有大概位置，跳過它。
                    null
                }
            }
            .maxByOrNull { it.time }
        if (lastKnown != null &&
            System.currentTimeMillis() - lastKnown.time < CACHED_LOCATION_MAX_AGE_MS
        ) {
            queryWeather(lastKnown)
            return
        }

        var settled = false
        // 定位回呼和逾時都在主執行緒，先到的算數。
        fun settle(location: Location?) {
            if (settled) return
            settled = true
            val usable = location ?: lastKnown
            if (usable == null) fail() else queryWeather(usable)
        }

        val provider = listOf("fused", LocationManager.NETWORK_PROVIDER)
            .firstOrNull { it in providers }
        if (provider == null) {
            settle(null)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val cancel = CancellationSignal()
                manager.getCurrentLocation(provider, cancel, activity.mainExecutor) {
                    settle(it)
                }
                mainHandler.postDelayed({
                    cancel.cancel()
                    settle(null)
                }, LOCATION_TIMEOUT_MS)
            } else {
                // 舊系統這幾個方法沒有預設實作，少寫一個會在回呼時崩潰。
                val listener = object : LocationListener {
                    override fun onLocationChanged(location: Location) = settle(location)

                    override fun onProviderEnabled(provider: String) = Unit

                    override fun onProviderDisabled(provider: String) = Unit

                    @Deprecated("Required by older Android versions.")
                    override fun onStatusChanged(
                        provider: String?,
                        status: Int,
                        extras: Bundle?,
                    ) = Unit
                }
                @Suppress("DEPRECATION")
                manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                mainHandler.postDelayed({
                    manager.removeUpdates(listener)
                    settle(null)
                }, LOCATION_TIMEOUT_MS)
            }
        } catch (_: SecurityException) {
            settle(null)
        }
    }

    private fun queryWeather(location: Location) {
        // 小數兩位約 1 公里；座標只用在這一次查詢，不往上層傳。
        val latitude = (location.latitude * 100).roundToLong() / 100.0
        val longitude = (location.longitude * 100).roundToLong() / 100.0
        Thread {
            val payload = try {
                requestOpenMeteo(latitude, longitude)
            } catch (_: Exception) {
                // 沒網路或服務失敗：這輪就不帶天氣，聊天照常。
                null
            }
            mainHandler.post {
                if (payload == null) {
                    fail()
                } else {
                    failedAt = null
                    finish(payload)
                }
            }
        }.start()
    }

    private fun requestOpenMeteo(latitude: Double, longitude: Double): String? {
        val url = URL(
            "https://api.open-meteo.com/v1/forecast?latitude=$latitude&longitude=$longitude" +
                "&current=temperature_2m,apparent_temperature,relative_humidity_2m," +
                "wind_speed_10m,weather_code",
        )
        val connection = url.openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = HTTP_TIMEOUT_MS
            connection.readTimeout = HTTP_TIMEOUT_MS
            if (connection.responseCode !in 200..299) return null
            val body = connection.inputStream.bufferedReader().use { it.readText() }
            val current = JSONObject(body).getJSONObject("current")
            val temperature = current.getDouble("temperature_2m")
            val apparent = current.optDouble("apparent_temperature", temperature)
            val humidity = current.optDouble("relative_humidity_2m", 50.0)
            val windKmh = current.optDouble("wind_speed_10m", 0.0)
            val condition = conditionFor(current.optInt("weather_code", 3))
            return "$condition|${temperature.roundToInt()}|${apparent.roundToInt()}|" +
                "${humidity.roundToInt()}|${windKmh.roundToInt()}"
        } finally {
            connection.disconnect()
        }
    }

    /** WMO 天氣代碼；分類與 iOS 的 wmoCondition 一致。 */
    private fun conditionFor(code: Int): String = when (code) {
        0, 1 -> "clear"
        2 -> "partly_cloudy"
        45, 48 -> "foggy"
        51, 53, 55, 56, 57, 61, 63, 80, 81 -> "rain"
        65, 66, 67, 82 -> "heavy_rain"
        71, 73, 75, 77, 85, 86 -> "snow"
        95, 96, 99 -> "thunderstorm"
        else -> "cloudy"
    }
}
