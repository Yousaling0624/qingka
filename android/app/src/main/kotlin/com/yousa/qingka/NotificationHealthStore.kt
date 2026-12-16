package com.yousa.qingka

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Local-only storage for notifications posted by health apps.
 *
 * Only allow-listed packages are recorded, and only title/text/post time are
 * kept. The text is truncated, stays in app-private SharedPreferences, and is
 * cleared when the day changes or the user clears local data.
 */
object NotificationHealthStore {
    private const val PREFS_NAME = "qingka_notification_health"
    private const val KEY_DAY = "day"
    private const val KEY_ITEMS = "items"
    private const val KEY_ENABLED = "enabled"
    private const val MAX_ITEMS = 6
    private const val MAX_TITLE = 120
    private const val MAX_TEXT = 600

    /** Keep in sync with `notificationHealthSourceLabels` in Dart. */
    val allowedPackages = setOf(
        "com.huawei.health",
        "com.hihonor.health",
        "com.mi.health",
        "com.heytap.health",
        "com.heytap.health.international",
        "com.oneplus.health.international",
        "com.sec.android.app.shealth",
        "com.garmin.android.apps.connectmobile",
        "com.huami.watch.hmwatchmanager",
        "com.zepp.watch",
        "com.fitbit.FitbitMobile",
        "com.gotokeep.keep",
    )

    data class Item(
        val packageName: String,
        val title: String,
        val text: String,
        val postedAt: Long,
    )

    fun record(context: Context, item: Item) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val today = dayKey(System.currentTimeMillis())
        val items = load(prefs, today).toMutableList()
        items.removeAll {
            it.packageName == item.packageName &&
                it.title == item.title &&
                it.text == item.text
        }
        items.add(
            0,
            item.copy(
                title = item.title.take(MAX_TITLE),
                text = item.text.take(MAX_TEXT),
            ),
        )
        save(prefs, today, items.sortedByDescending { it.postedAt }.take(MAX_ITEMS))
    }

    fun latest(context: Context): List<Item> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val today = dayKey(System.currentTimeMillis())
        val items = load(prefs, today)
        if (items.isEmpty()) {
            // Day cleanup only; the enabled flag must survive an empty day.
            prefs.edit().remove(KEY_DAY).remove(KEY_ITEMS).apply()
        }
        return items.sortedByDescending { it.postedAt }
    }

    fun isEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, true)

    fun setEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
        if (!enabled) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .remove(KEY_DAY)
                .remove(KEY_ITEMS)
                .apply()
        }
    }

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_DAY)
            .remove(KEY_ITEMS)
            .remove(KEY_ENABLED)
            .apply()
    }

    fun dayKey(millis: Long): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(millis))

    private fun load(
        prefs: android.content.SharedPreferences,
        today: String,
    ): List<Item> {
        if (prefs.getString(KEY_DAY, null) != today) return emptyList()
        val raw = prefs.getString(KEY_ITEMS, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val packageName = obj.optString("package")
                    if (packageName !in allowedPackages) continue
                    add(
                        Item(
                            packageName = packageName,
                            title = obj.optString("title"),
                            text = obj.optString("text"),
                            postedAt = obj.optLong("postedAt"),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun save(
        prefs: android.content.SharedPreferences,
        day: String,
        items: List<Item>,
    ) {
        val array = JSONArray()
        for (item in items) {
            array.put(
                JSONObject()
                    .put("package", item.packageName)
                    .put("title", item.title)
                    .put("text", item.text)
                    .put("postedAt", item.postedAt),
            )
        }
        prefs.edit()
            .putString(KEY_DAY, day)
            .putString(KEY_ITEMS, array.toString())
            .apply()
    }
}
