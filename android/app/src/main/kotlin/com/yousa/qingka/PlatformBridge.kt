package com.yousa.qingka

import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

/** Small device queries needed by Flutter plugins that lack a platform API. */
object PlatformBridge {
    private const val METHOD_CHANNEL = "qingka/platform"

    fun configure(engine: FlutterEngine) {
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // Used to initialize the timezone database for local reminders.
                "localTimezone" -> result.success(TimeZone.getDefault().id)
                // Used to pick the matching official NPU runtime for one-tap
                // adaptation on the local model screen.
                "deviceInfo" -> result.success(deviceInfo())
                else -> result.notImplemented()
            }
        }
    }

    private fun deviceInfo(): Map<String, Any?> {
        val sdkInt = Build.VERSION.SDK_INT
        val socManufacturer =
            if (sdkInt >= Build.VERSION_CODES.S) Build.SOC_MANUFACTURER else null
        val socModel = if (sdkInt >= Build.VERSION_CODES.S) Build.SOC_MODEL else null
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "socManufacturer" to (socManufacturer ?: systemProperty("ro.soc.manufacturer")),
            "socModel" to (socModel ?: systemProperty("ro.soc.model")),
            "boardPlatform" to (systemProperty("ro.board.platform") ?: Build.BOARD),
            "board" to Build.BOARD,
            "hardware" to Build.HARDWARE,
            "sdkInt" to sdkInt,
            "buildId" to Build.ID,
        )
    }

    private fun systemProperty(key: String): String? {
        return try {
            val process = ProcessBuilder("getprop", key).redirectErrorStream(true).start()
            val value = process.inputStream.bufferedReader().use { it.readText() }.trim()
            process.waitFor()
            value.ifEmpty { null }
        } catch (error: Exception) {
            null
        }
    }
}
