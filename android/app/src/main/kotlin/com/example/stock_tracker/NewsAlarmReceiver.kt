package com.example.stock_tracker

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

class NewsAlarmReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "NewsAlarmReceiver"
        const val ACTION_CHECK_NEWS = "com.example.stock_tracker.CHECK_NEWS"
        const val ACTION_RESTART_MONITOR = "com.example.stock_tracker.RESTART_MONITOR"
        private const val NOTIFICATION_CHANNEL_ID = "progress_plus_stock_alerts_channel"
        private const val PREFS_NAME = "progress_plus_bg_news_prefs"
        private const val KEY_SEEN_URLS = "seen_news_urls"
        private const val KEY_ALERTS_ENABLED = "alerts_enabled"
        private const val KEY_ALL_NEWS_ENABLED = "all_news_enabled"
        private const val KEY_WATCHLIST_TERMS = "watchlist_terms"
        private const val KEY_TERM_SYMBOL_MAP = "term_symbol_map"
        private const val RSS_URL_GOOGLE = "https://news.google.com/rss/headlines/section/topic/BUSINESS?hl=en-IN&gl=IN&ceid=IN:en"
        private const val RSS_URL_ET = "https://economictimes.indiatimes.com/markets/rssfeeds/1977021501.cms"
        private const val INTERVAL_MILLIS = 10 * 60 * 1000L // 10 minutes even during Doze

        fun schedulePeriodicCheck(context: Context) {
            try {
                val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
                val intent = Intent(context, NewsAlarmReceiver::class.java).apply {
                    action = ACTION_CHECK_NEWS
                }
                val flags = PendingIntent.getBroadcast(
                    context,
                    777,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
                )

                val triggerAt = System.currentTimeMillis() + INTERVAL_MILLIS
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, flags)
                } else {
                    alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAt, flags)
                }
                Log.d(TAG, "Scheduled Doze-safe background news alarm in 10 min")
            } catch (e: Exception) {
                Log.e(TAG, "Failed to schedule alarm: ${e.message}")
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: ""
        Log.d(TAG, "NewsAlarmReceiver triggered: $action")

        // Re-arm Doze-safe alarm for next 10 min & ensure Technical Alert Monitor runs if active
        schedulePeriodicCheck(context)
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == "android.intent.action.QUICKBOOT_POWERON" ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == ACTION_RESTART_MONITOR ||
            action == ACTION_CHECK_NEWS
        ) {
            TechnicalAlertMonitorService.startIfNeeded(context)
        }

        if (action == ACTION_RESTART_MONITOR) return

        // Use goAsync() + short WakeLock so Android never kills HTTP RSS fetch mid-flight when closed
        val pendingResult = goAsync()
        thread(start = true, isDaemon = true, name = "BgNewsFetcher") {
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            val wl = try {
                pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ProgressPlus:BgNewsWake")?.apply {
                    setReferenceCounted(false)
                    acquire(20_000L)
                }
            } catch (_: Exception) { null }
            try {
                fetchAndNotifyLatestNews(context)
            } catch (e: Exception) {
                Log.e(TAG, "Error in background news fetch: ${e.message}")
            } finally {
                try { if (wl?.isHeld == true) wl.release() } catch (_: Exception) {}
                try { pendingResult.finish() } catch (_: Exception) {}
            }
        }
    }

    private fun findMatchedSymbol(
        item: RssItem,
        watchlistTerms: Set<String>,
        termSymbolMap: JSONObject
    ): String? {
        if (watchlistTerms.isEmpty()) return null
        val combined = "${item.title} ${item.description}".uppercase()
        for (term in watchlistTerms) {
            val clean = term.trim().uppercase()
            if (clean.isEmpty()) continue
            val hit = if (clean.contains(" ") || clean.length >= 5) {
                combined.contains(clean)
            } else {
                Regex("(^|[^A-Z0-9])${Regex.escape(clean)}([^A-Z0-9]|$)").containsMatchIn(combined)
            }
            if (hit) {
                return termSymbolMap.optString(clean, clean).ifBlank { clean }
            }
        }
        return null
    }

    private fun fetchRssList(urlStr: String): List<RssItem> {
        return try {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                connectTimeout = 8000
                readTimeout = 8000
                setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36")
                requestMethod = "GET"
            }
            if (conn.responseCode != HttpURLConnection.HTTP_OK) {
                conn.disconnect()
                return emptyList()
            }
            val parsed = parseRssItems(conn.inputStream)
            conn.disconnect()
            parsed
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun fetchAndNotifyLatestNews(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val alertsEnabled = prefs.getBoolean(KEY_ALERTS_ENABLED, true)
        val allNewsEnabled = prefs.getBoolean(KEY_ALL_NEWS_ENABLED, false)
        val watchlistTerms = prefs.getStringSet(KEY_WATCHLIST_TERMS, emptySet()) ?: emptySet()
        val termSymbolMap = try {
            JSONObject(prefs.getString(KEY_TERM_SYMBOL_MAP, "{}") ?: "{}")
        } catch (_: Exception) { JSONObject() }

        if (!alertsEnabled || (!allNewsEnabled && watchlistTerms.isEmpty())) {
            return
        }

        val articles = (fetchRssList(RSS_URL_GOOGLE) + fetchRssList(RSS_URL_ET))
            .distinctBy { it.title.lowercase().trim() }
        if (articles.isEmpty()) return

        val seenUrls = (prefs.getStringSet(KEY_SEEN_URLS, emptySet()) ?: emptySet()).toMutableSet()

        var notifyCount = 0
        for (item in articles) {
            if (notifyCount >= 2) break
            if (seenUrls.contains(item.link)) continue

            val matchedSym = findMatchedSymbol(item, watchlistTerms, termSymbolMap)
            if (matchedSym == null && !allNewsEnabled) continue

            seenUrls.add(item.link)
            postBackgroundNotification(context, item, matchedSym)
            notifyCount++
        }

        val trimmed = if (seenUrls.size > 250) seenUrls.toList().takeLast(250).toSet() else seenUrls
        prefs.edit().putStringSet(KEY_SEEN_URLS, trimmed).apply()
    }

    private fun parseRssItems(inputStream: InputStream): List<RssItem> {
        val items = mutableListOf<RssItem>()
        try {
            val factory = XmlPullParserFactory.newInstance()
            factory.isNamespaceAware = false
            val parser = factory.newPullParser()
            parser.setInput(inputStream, "UTF-8")

            var eventType = parser.eventType
            var inItem = false
            var currentTitle = ""
            var currentLink = ""
            var currentDesc = ""
            var currentPubDate = ""

            while (eventType != XmlPullParser.END_DOCUMENT) {
                val tagName = parser.name
                when (eventType) {
                    XmlPullParser.START_TAG -> {
                        if (tagName.equals("item", ignoreCase = true)) {
                            inItem = true
                            currentTitle = ""
                            currentLink = ""
                            currentDesc = ""
                            currentPubDate = ""
                        } else if (inItem) {
                            when {
                                tagName.equals("title", ignoreCase = true) -> currentTitle = parser.nextText()
                                tagName.equals("link", ignoreCase = true) -> currentLink = parser.nextText()
                                tagName.equals("description", ignoreCase = true) -> currentDesc = parser.nextText()
                                tagName.equals("pubDate", ignoreCase = true) -> currentPubDate = parser.nextText()
                            }
                        }
                    }
                    XmlPullParser.END_TAG -> {
                        if (tagName.equals("item", ignoreCase = true)) {
                            inItem = false
                            if (currentTitle.isNotBlank() && currentLink.isNotBlank()) {
                                items.add(
                                    RssItem(
                                        title = stripHtml(currentTitle).trim(),
                                        link = currentLink.trim(),
                                        description = stripHtml(currentDesc).trim(),
                                        pubDate = currentPubDate.trim()
                                    )
                                )
                            }
                        }
                    }
                }
                eventType = parser.next()
            }
        } catch (e: Exception) {
            Log.e(TAG, "RSS parse error: ${e.message}")
        } finally {
            try {
                inputStream.close()
            } catch (_: Exception) {}
        }
        return items
    }

    private fun postBackgroundNotification(
        context: Context,
        item: RssItem,
        matchedSymbol: String? = null
    ) {
        val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val audioAttributes = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .build()

            val channel = NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                "Stock News & Portfolio Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "High priority market and stock notifications with alert tone"
                enableLights(true)
                enableVibration(true)
                setSound(soundUri, audioAttributes)
            }
            notificationManager.createNotificationChannel(channel)
        }

        val notificationId = (System.currentTimeMillis() % 100000).toInt()
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)

        // Browser intent for reading the full article
        val openNewsIntent = Intent(Intent.ACTION_VIEW, Uri.parse(item.link)).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val readNewsPendingIntent = PendingIntent.getActivity(
            context,
            notificationId + 1,
            openNewsIntent,
            piFlags
        )

        val cleanSymbol = matchedSymbol?.trim()?.uppercase()
        val primaryPendingIntent = if (!cleanSymbol.isNullOrEmpty()) {
            val (exch, sym) = if (cleanSymbol.contains(":")) {
                val parts = cleanSymbol.split(":", limit = 2)
                parts[0] to parts[1]
            } else if (
                cleanSymbol.endsWith("USDT") ||
                cleanSymbol.endsWith("-USD") ||
                cleanSymbol in setOf("BTC", "ETH", "SOL", "BNB", "XRP", "DOGE", "ADA", "AVAX", "LINK", "SUI")
            ) {
                "CRYPTO" to cleanSymbol
            } else {
                "NSE" to cleanSymbol
            }

            val chartIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_OPEN_CHART_SYMBOL, sym)
                putExtra(MainActivity.EXTRA_OPEN_CHART_EXCHANGE, exch)
                putExtra(MainActivity.EXTRA_OPEN_CHART_TIMEFRAME, "m5")
            }
            PendingIntent.getActivity(context, notificationId, chartIntent, piFlags)
        } else {
            readNewsPendingIntent
        }

        val smallIcon = context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName)
        val iconRes = if (smallIcon != 0) smallIcon else android.R.drawable.ic_dialog_info

        // Build expandable details view (BigTextStyle): expands with native arrow click
        val detailedText = if (item.description.isNotBlank() && item.description != item.title) {
            "${item.title}\n\n${item.description}"
        } else {
            item.title
        }

        val prefix = if (!cleanSymbol.isNullOrEmpty()) "[$cleanSymbol] " else ""
        val bigTextStyle = NotificationCompat.BigTextStyle()
            .setBigContentTitle("${prefix}Market News: ${item.title}")
            .bigText(detailedText)
            .setSummaryText(
                if (!cleanSymbol.isNullOrEmpty()) "Tap to open $cleanSymbol Pro Chart" else "Market News Update"
            )

        val builder = NotificationCompat.Builder(context, NOTIFICATION_CHANNEL_ID)
            .setSmallIcon(iconRes)
            .setContentTitle("$prefix${item.title}")
            .setContentText(
                if (item.description.isNotBlank()) item.description
                else if (!cleanSymbol.isNullOrEmpty()) "Tap to open $cleanSymbol Pro Chart."
                else "Tap to read full market news update."
            )
            .setStyle(bigTextStyle)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setSound(soundUri)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(primaryPendingIntent)
            .addAction(android.R.drawable.ic_menu_view, "Read Full News", readNewsPendingIntent)

        notificationManager.notify(notificationId, builder.build())
        Log.d(TAG, "Posted background news notification: $prefix${item.title}")
    }

    private fun stripHtml(html: String): String {
        return html.replace(Regex("<[^>]*>"), "")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&nbsp;", " ")
    }

    data class RssItem(
        val title: String,
        val link: String,
        val description: String,
        val pubDate: String
    )
}
