package com.yousa.qingka

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import java.util.Locale

/**
 * Captures notifications from allow-listed health apps (Huawei Health, etc.).
 *
 * The service only persists notification text; parsing happens in Dart so the
 * wording rules stay testable. No notification content is logged.
 */
class HealthNotificationListenerService : NotificationListenerService() {
    override fun onListenerConnected() {
        super.onListenerConnected()
        connectedService = this
        captureActiveNotifications()
        NotificationHealthBridge.emitState(this)
    }

    override fun onListenerDisconnected() {
        if (connectedService === this) connectedService = null
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        if (connectedService === this) connectedService = null
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val notification = sbn ?: return
        handle(notification)
    }

    private fun captureActiveNotifications(): Boolean {
        return try {
            activeNotifications?.forEach { handle(it) }
            true
        } catch (e: Exception) {
            Log.w(TAG, "Unable to read active notifications", e)
            false
        }
    }

    private fun handle(sbn: StatusBarNotification) {
        if (!NotificationHealthStore.isEnabled(this)) return
        if (sbn.packageName !in NotificationHealthStore.allowedPackages) return
        val extras = sbn.notification?.extras ?: return
        val title = listOf(
            extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
            extras.getCharSequence(Notification.EXTRA_TITLE_BIG)?.toString(),
        ).filterNotNull()
            .filter { it.isNotBlank() }
            .distinct()
            .joinToString(" ")
        val text = buildText(extras)
        if (title.isBlank() && text.isBlank()) return
        if (!looksLikeHealth(title, text)) return

        NotificationHealthStore.record(
            this,
            NotificationHealthStore.Item(
                packageName = sbn.packageName,
                title = title,
                text = text,
                postedAt = sbn.postTime,
            ),
        )
        NotificationHealthBridge.emitState(this)
    }

    private fun buildText(extras: android.os.Bundle): String {
        val parts = mutableListOf<String>()
        val keys = listOf(
            Notification.EXTRA_TEXT,
            Notification.EXTRA_BIG_TEXT,
            Notification.EXTRA_SUB_TEXT,
            Notification.EXTRA_INFO_TEXT,
            Notification.EXTRA_SUMMARY_TEXT,
        )
        for (key in keys) {
            extras.getCharSequence(key)?.toString()
                ?.takeIf { it.isNotBlank() }
                ?.let(parts::add)
        }
        extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            ?.filterNotNull()
            ?.joinToString("\n") { it.toString() }
            ?.takeIf { it.isNotBlank() }
            ?.let(parts::add)
        return parts.distinct().joinToString("\n")
    }

    private fun looksLikeHealth(title: String, text: String): Boolean {
        val content = "$title $text".lowercase(Locale.ROOT)
        return keywords.any(content::contains)
    }

    companion object {
        private const val TAG = "QingKaNotification"
        @Volatile
        private var connectedService: HealthNotificationListenerService? = null

        fun captureNow(): Boolean {
            val service = connectedService ?: return false
            return service.captureActiveNotifications()
        }

        private val keywords = listOf(
            "步",
            "热量",
            "千卡",
            "大卡",
            "kcal",
            "卡路里",
            "活动",
            "消耗",
            "运动",
            "steps",
            "calories",
            "active energy",
        )
    }
}
