package com.yousa.qingka

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.app.PendingIntent
import android.widget.RemoteViews
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.time.LocalDate

/** Receives today's calorie snapshot from Flutter and caches it for widgets. */
object HomeWidgetBridge {
    private const val METHOD_CHANNEL = "qingka/home_widget"

    fun configure(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val payload = call.arguments as? Map<*, *>
                    if (payload == null) {
                        result.error("BAD_ARGS", "widget payload missing", null)
                    } else {
                        QingKaHomeWidgetStore.write(appContext, payload)
                        QingKaHomeWidgetProvider.updateAll(appContext)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}

object QingKaHomeWidgetStore {
    const val PREFS = "qingka_home_widget"
    const val KEY_HAS_DATA = "hasData"
    const val KEY_CAPTION = "caption"
    const val KEY_REMAINING = "remaining"
    const val KEY_OVER = "over"
    const val KEY_INTAKE = "intake"
    const val KEY_BUDGET = "budget"
    const val KEY_MACROS = "macros"
    const val KEY_DAY = "day"
    const val KEY_UPDATED = "updatedLabel"

    fun write(context: Context, payload: Map<*, *>) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean(KEY_HAS_DATA, true)
            .putString(KEY_CAPTION, payload["caption"] as? String ?: "")
            .putString(KEY_REMAINING, payload["remaining"] as? String ?: "")
            .putBoolean(KEY_OVER, payload["over"] == true)
            .putString(KEY_INTAKE, payload["intake"] as? String ?: "")
            .putString(KEY_BUDGET, payload["budget"] as? String ?: "")
            .putString(KEY_MACROS, payload["macros"] as? String ?: "")
            .putString(KEY_DAY, payload["day"] as? String ?: "")
            .putString(KEY_UPDATED, payload["updatedLabel"] as? String ?: "")
            .apply()
    }
}

/** Home-screen widget showing today's remaining calories and macros. */
class QingKaHomeWidgetProvider : android.appwidget.AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, QingKaHomeWidgetProvider::class.java),
            )
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            widgetId: Int,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_qingka)
            val prefs = context.getSharedPreferences(
                QingKaHomeWidgetStore.PREFS,
                Context.MODE_PRIVATE,
            )
            val hasData = prefs.getBoolean(QingKaHomeWidgetStore.KEY_HAS_DATA, false)
            val storedDay = prefs.getString(QingKaHomeWidgetStore.KEY_DAY, null)
            val today = LocalDate.now().toString()
            val isToday = storedDay == today

            if (!hasData) {
                views.setTextViewText(
                    R.id.widget_caption,
                    context.getString(R.string.widget_caption_empty),
                )
                views.setTextViewText(R.id.widget_updated, "")
                views.setTextViewText(
                    R.id.widget_value,
                    context.getString(R.string.widget_open_hint),
                )
                views.setTextViewText(R.id.widget_unit, "")
                views.setTextViewText(
                    R.id.widget_detail,
                    context.getString(R.string.widget_empty_detail),
                )
                views.setTextViewText(R.id.widget_macros, "")
            } else if (!isToday) {
                views.setTextViewText(
                    R.id.widget_caption,
                    context.getString(R.string.widget_caption_empty),
                )
                views.setTextViewText(R.id.widget_updated, "")
                views.setTextViewText(
                    R.id.widget_value,
                    context.getString(R.string.widget_refresh_value),
                )
                views.setTextViewText(R.id.widget_unit, "")
                views.setTextViewText(
                    R.id.widget_detail,
                    context.getString(R.string.widget_stale_detail),
                )
                views.setTextViewText(R.id.widget_macros, "")
            } else {
                val over = prefs.getBoolean(QingKaHomeWidgetStore.KEY_OVER, false)
                views.setTextViewText(
                    R.id.widget_caption,
                    prefs.getString(
                        QingKaHomeWidgetStore.KEY_CAPTION,
                        context.getString(R.string.widget_default_caption),
                    ),
                )
                val updated = prefs.getString(QingKaHomeWidgetStore.KEY_UPDATED, "") ?: ""
                views.setTextViewText(
                    R.id.widget_updated,
                    if (updated.isEmpty()) "" else context.getString(R.string.widget_updated, updated),
                )
                views.setTextViewText(
                    R.id.widget_value,
                    prefs.getString(QingKaHomeWidgetStore.KEY_REMAINING, "0"),
                )
                views.setTextViewText(R.id.widget_unit, "kcal")
                views.setTextColor(
                    R.id.widget_value,
                    context.getColor(if (over) R.color.widget_warning else R.color.widget_text),
                )
                views.setTextViewText(
                    R.id.widget_detail,
                    context.getString(
                        R.string.widget_intake_budget,
                        prefs.getString(QingKaHomeWidgetStore.KEY_INTAKE, "0"),
                        prefs.getString(QingKaHomeWidgetStore.KEY_BUDGET, "0"),
                    ),
                )
                views.setTextViewText(
                    R.id.widget_macros,
                    prefs.getString(QingKaHomeWidgetStore.KEY_MACROS, ""),
                )
            }

            val launch = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pending = PendingIntent.getActivity(
                context,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            manager.updateAppWidget(widgetId, views)
        }
    }
}
