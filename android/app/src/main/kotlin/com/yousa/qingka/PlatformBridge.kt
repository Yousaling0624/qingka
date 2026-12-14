package com.yousa.qingka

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
                else -> result.notImplemented()
            }
        }
    }
}
