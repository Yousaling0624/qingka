package com.yousa.qingka

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// Health Connect 需要 FragmentActivity 才能申请权限。
class MainActivity : FlutterFragmentActivity() {
    private var healthPermissionBridge: HealthPermissionBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        healthPermissionBridge = HealthPermissionBridge(this).also {
            it.configure(flutterEngine)
        }
        NotificationHealthBridge.configure(flutterEngine, applicationContext)
        PlatformBridge.configure(flutterEngine)
        HomeWidgetBridge.configure(flutterEngine, applicationContext)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (healthPermissionBridge?.onRequestPermissionsResult(
                requestCode,
                grantResults,
            ) == true
        ) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
