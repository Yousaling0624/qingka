package com.yousa.qingka

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Exposes notification-listener state to Flutter.
 *
 * The listener may be bound while the Flutter engine is not running; in that
 * case events are simply dropped and the app reads the stored state on resume.
 */
object NotificationHealthBridge {
    private const val METHOD_CHANNEL = "qingka/notification_health"
    private const val EVENT_CHANNEL = "qingka/notification_health_events"

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    fun configure(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getState" -> result.success(state(appContext))
                "openSettings" -> result.success(openSettings(appContext))
                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    NotificationHealthStore.setEnabled(appContext, enabled)
                    result.success(null)
                }
                "refresh" -> {
                    if (isAccessGranted(appContext) &&
                        !HealthNotificationListenerService.captureNow()
                    ) {
                        requestListenerRebind(appContext)
                    }
                    result.success(null)
                }
                "clear" -> {
                    NotificationHealthStore.clear(appContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(
            engine.dartExecutor.binaryMessenger,
            EVENT_CHANNEL,
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink?,
                ) {
                    eventSink = events
                    events?.success(state(appContext))
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            },
        )
    }

    fun emitState(context: Context) {
        val sink = eventSink ?: return
        val payload = state(context.applicationContext)
        mainHandler.post { sink.success(payload) }
    }

    private fun state(context: Context): Map<String, Any> {
        val accessGranted = isAccessGranted(context)
        val enabled = NotificationHealthStore.isEnabled(context)
        val items = if (accessGranted && enabled) {
            NotificationHealthStore.latest(context)
        } else {
            emptyList()
        }
        return mapOf(
            "supported" to true,
            "accessGranted" to accessGranted,
            "items" to items.map { item ->
                mapOf(
                    "package" to item.packageName,
                    "title" to item.title,
                    "text" to item.text,
                    "postedAt" to item.postedAt,
                )
            },
        )
    }

    private fun isAccessGranted(context: Context): Boolean {
        val component = ComponentName(
            context,
            HealthNotificationListenerService::class.java,
        )
        try {
            val manager = context.getSystemService(
                Context.NOTIFICATION_SERVICE,
            ) as NotificationManager
            if (manager.isNotificationListenerAccessGranted(component)) {
                return true
            }
        } catch (_: Exception) {
            // Fall through to the secure setting check.
        }
        val enabled = try {
            Settings.Secure.getString(
                context.contentResolver,
                "enabled_notification_listeners",
            ).orEmpty()
        } catch (_: Exception) {
            ""
        }
        return enabled.contains(component.flattenToString()) ||
            enabled.contains(
                "${context.packageName}/${HealthNotificationListenerService::class.java.name}",
            )
    }

    private fun requestListenerRebind(context: Context) {
        val component = ComponentName(
            context,
            HealthNotificationListenerService::class.java,
        )
        try {
            NotificationListenerService.requestRebind(component)
        } catch (_: Exception) {
            // The event stream and resume-based refresh remain as fallbacks.
        }
    }

    private fun openSettings(context: Context): Boolean {
        val component = ComponentName(
            context,
            HealthNotificationListenerService::class.java,
        )
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            candidates += Intent(
                Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS,
            ).putExtra(
                // The framework reads this extra with getStringExtra() and
                // unflattens it; a ComponentName object is ignored.
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                component.flattenToString(),
            )
        }
        candidates += Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)

        // OEM Settings apps sometimes handle one action better than the other.
        // Prefer the candidate whose resolved activity clearly belongs to the
        // notification-access screen; if resolution is blocked by package
        // visibility, keep the detail-first order.
        for (intent in candidates.sortedByDescending { score(context, it) }) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // Try the next settings page.
            } catch (_: Exception) {
                // Some OEMs reject the intent; keep trying.
            }
        }
        // Do not fall back to the generic Settings home: it looks like success
        // but lands on the wrong page. The Dart side shows the manual path.
        return false
    }

    private fun score(context: Context, intent: Intent): Int {
        val info = try {
            context.packageManager.resolveActivity(intent, 0)
        } catch (_: Exception) {
            null
        } ?: return 0
        val name = info.activityInfo?.name?.lowercase(Locale.ROOT) ?: return 0
        var score = 0
        if (name.contains("notification")) score += 4
        if (name.contains("access") || name.contains("listener")) score += 4
        if (name.contains("detail")) score += 2
        if (name == "com.android.settings.settings" ||
            name.endsWith("settingshomepageactivity")
        ) {
            score -= 4
        }
        return score
    }
}
