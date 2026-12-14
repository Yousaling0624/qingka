package com.yousa.qingka

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// Health Connect 需要 FragmentActivity 才能申请权限。
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NotificationHealthBridge.configure(flutterEngine, applicationContext)
        PlatformBridge.configure(flutterEngine)
        HomeWidgetBridge.configure(flutterEngine, applicationContext)
    }
}
