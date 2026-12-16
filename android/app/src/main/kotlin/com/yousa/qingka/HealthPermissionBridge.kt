package com.yousa.qingka

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Requests Android's ACTIVITY_RECOGNITION runtime permission, which Health
 * Connect requires before an app can read step records.
 */
class HealthPermissionBridge(private val activity: Activity) {
    private var pendingResult: MethodChannel.Result? = null

    fun configure(engine: FlutterEngine) {
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasActivityRecognition" ->
                    result.success(hasActivityRecognition())
                "requestActivityRecognition" ->
                    requestActivityRecognition(result)
                else -> result.notImplemented()
            }
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val result = pendingResult ?: return true
        pendingResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        result.success(granted)
        return true
    }

    private fun hasActivityRecognition(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        return activity.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestActivityRecognition(result: MethodChannel.Result) {
        if (hasActivityRecognition()) {
            result.success(true)
            return
        }
        if (pendingResult != null) {
            result.success(false)
            return
        }
        pendingResult = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.ACTIVITY_RECOGNITION),
                REQUEST_CODE,
            )
        } catch (e: Exception) {
            pendingResult = null
            result.error("request_failed", e.message, null)
        }
    }

    companion object {
        private const val CHANNEL = "qingka/health_permissions"
        private const val REQUEST_CODE = 4171
    }
}
