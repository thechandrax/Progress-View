package com.example.stock_tracker

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.thread

/**
 * Persistent foreground background service that evaluates Angel One SmartAPI
 * 1m / 3m / 5m / 15m / 1h / 1D RSI, EMA, Multi-Timeframe Combo, and Stock Group Scanner alerts
 * while the app is closed.
 */
class TechnicalAlertMonitorService : Service() {

    companion object {
        private const val TAG = "TechAlertMonitor"
        const val PREFS_NAME = "progress_plus_tech_alerts_prefs"
        const val KEY_ENABLED = "monitor_enabled"
        const val KEY_MARKET_HOURS_ONLY = "market_hours_only"
        const val KEY_ALERTS_JSON = "alerts_json"
        const val KEY_PENDING_LOGS_JSON = "pending_logs_json"
        const val KEY_ANGEL_API_KEY = "angel_api_key"
        const val KEY_ANGEL_CLIENT_ID = "angel_client_id"
        const val KEY_ANGEL_PASSWORD = "angel_password"
        const val KEY_ANGEL_TOTP = "angel_totp_secret"
        const val KEY_ANGEL_ENABLED = "angel_enabled"

        private const val MONITOR_CHANNEL_ID = "progress_plus_tech_monitor_channel"
        private const val ALERT_CHANNEL_ID = "progress_plus_stock_alerts_channel"
        private const val MONITOR_NOTIFICATION_ID = 9001

        fun hasActiveAlerts(context: Context): Boolean {
            return try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                if (!prefs.getBoolean(KEY_ENABLED, false)) return false
                val raw = prefs.getString(KEY_ALERTS_JSON, "[]") ?: "[]"
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    if (arr.getJSONObject(i).optBoolean("enabled", false)) {
                        return true
                    }
                }
                false
            } catch (_: Exception) {
                false
            }
        }

        fun startIfNeeded(context: Context) {
            try {
                if (!hasActiveAlerts(context)) {
                    stopMonitor(context)
                    return
                }
                val intent = Intent(context, TechnicalAlertMonitorService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start TechnicalAlertMonitorService: ${e.message}")
            }
        }

        fun stopMonitor(context: Context) {
            try {
                context.stopService(Intent(context, TechnicalAlertMonitorService::class.java))
            } catch (_: Exception) {}
        }
    }

    private val running = AtomicBoolean(false)
    private var workerThread: Thread? = null
    private var cachedJwtToken: String? = null
    private var tokenExpiresAtMs: Long = 0L
    private val slowCandleCache = mutableMapOf<String, Pair<Long, List<Bar>>>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForegroundNotification("Live SmartAPI MTF & Group scanner active")
        if (running.compareAndSet(false, true)) {
            workerThread = thread(start = true, isDaemon = true, name = "TechAlertLoop") {
                runMonitorLoop()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running.set(false)
        workerThread?.interrupt()
        workerThread = null
        if (hasActiveAlerts(applicationContext)) {
            scheduleRestartAlarm()
        }
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (hasActiveAlerts(applicationContext)) {
            scheduleRestartAlarm()
        }
    }

    private fun scheduleRestartAlarm() {
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val i = Intent(applicationContext, NewsAlarmReceiver::class.java).apply {
                action = NewsAlarmReceiver.ACTION_RESTART_MONITOR
            }
            val pi = PendingIntent.getBroadcast(
                applicationContext,
                9009,
                i,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            val triggerAt = SystemClock.elapsedRealtime() + 2000L
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
            } else {
                am.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
            }
        } catch (_: Exception) {}
    }

    private fun startForegroundNotification(statusText: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                MONITOR_CHANNEL_ID,
                "Live 1m Technical Alert Monitor",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps Angel One SmartAPI MTF RSI, EMA, Price, and Group Scanner alerts running while closed"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }

        val mainIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            9001,
            mainIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        )

        val statIcon = applicationContext.resources.getIdentifier("ic_stat_pv", "drawable", packageName)
        val smallIcon = if (statIcon != 0) statIcon else applicationContext.resources.getIdentifier("ic_launcher", "mipmap", packageName)
        val iconRes = if (smallIcon != 0) smallIcon else android.R.drawable.ic_popup_reminder

        val notification = NotificationCompat.Builder(this, MONITOR_CHANNEL_ID)
            .setSmallIcon(iconRes)
            .setColor(0xFF16A34A.toInt())
            .setContentTitle("Progress View • SmartAPI Alert Scanner")
            .setContentText(statusText)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(MONITOR_NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(MONITOR_NOTIFICATION_ID, notification)
        }
    }

    private fun updateMonitorNotification(statusText: String) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val statIcon = applicationContext.resources.getIdentifier("ic_stat_pv", "drawable", packageName)
            val smallIcon = if (statIcon != 0) statIcon else applicationContext.resources.getIdentifier("ic_launcher", "mipmap", packageName)
            val iconRes = if (smallIcon != 0) smallIcon else android.R.drawable.ic_popup_reminder
            val mainIntent = Intent(this, MainActivity::class.java)
            val pi = PendingIntent.getActivity(
                this,
                9001,
                mainIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            val notification = NotificationCompat.Builder(this, MONITOR_CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(0xFF16A34A.toInt())
                .setContentTitle("Progress View • SmartAPI Alert Scanner")
                .setContentText(statusText)
                .setOngoing(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setContentIntent(pi)
                .build()
            nm.notify(MONITOR_NOTIFICATION_ID, notification)
        } catch (_: Exception) {}
    }

    private fun isInsideNseHours(): Boolean {
        val ist = Calendar.getInstance(TimeZone.getTimeZone("Asia/Kolkata"))
        val day = ist.get(Calendar.DAY_OF_WEEK)
        if (day == Calendar.SATURDAY || day == Calendar.SUNDAY) return false
        val minutes = ist.get(Calendar.HOUR_OF_DAY) * 60 + ist.get(Calendar.MINUTE)
        return minutes in (9 * 60 + 14)..(15 * 60 + 32)
    }

    private fun isInsideUsHours(): Boolean {
        val ist = Calendar.getInstance(TimeZone.getTimeZone("Asia/Kolkata"))
        val day = ist.get(Calendar.DAY_OF_WEEK)
        val minutes = ist.get(Calendar.HOUR_OF_DAY) * 60 + ist.get(Calendar.MINUTE)
        // US pre/regular/after-hours: ~14:30 IST to 02:35 IST next day (Mon–Sat early morning)
        if (minutes in (14 * 60 + 30)..(23 * 60 + 59)) {
            return day in listOf(
                Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY,
                Calendar.THURSDAY, Calendar.FRIDAY
            )
        }
        if (minutes <= (2 * 60 + 35)) {
            return day in listOf(
                Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY,
                Calendar.FRIDAY, Calendar.SATURDAY
            )
        }
        return false
    }

    private fun isCryptoRule(rule: JSONObject): Boolean {
        val ex = rule.optString("exchange", "NSE").uppercase()
        val sym = rule.optString("symbol", "").uppercase()
        val knownBases = setOf("BTC", "ETH", "SOL", "BNB", "XRP", "DOGE", "ADA", "AVAX", "LINK", "SUI")
        return ex == "CRYPTO" || sym.endsWith("USDT") || sym.endsWith("BUSD") || sym.endsWith("-USD") || knownBases.contains(sym)
    }

    private fun isRuleMarketOpen(rule: JSONObject, marketHoursOnly: Boolean): Boolean {
        if (isCryptoRule(rule)) return true // 24x7 crypto never sleeps
        if (!marketHoursOnly) return true
        val ex = rule.optString("exchange", "NSE").uppercase()
        return if (ex == "US") isInsideUsHours() else isInsideNseHours()
    }

    private fun runMonitorLoop() {
        while (running.get()) {
            try {
                val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val enabled = prefs.getBoolean(KEY_ENABLED, false)
                val marketHoursOnly = prefs.getBoolean(KEY_MARKET_HOURS_ONLY, true)
                val rawAlerts = prefs.getString(KEY_ALERTS_JSON, "[]") ?: "[]"
                val rules = JSONArray(rawAlerts)

                var activeCount = 0
                var readyNowCount = 0
                for (i in 0 until rules.length()) {
                    val r = rules.getJSONObject(i)
                    if (r.optBoolean("enabled", false)) {
                        activeCount++
                        if (isRuleMarketOpen(r, marketHoursOnly)) {
                            readyNowCount++
                        }
                    }
                }

                if (!enabled || activeCount == 0) {
                    running.set(false)
                    stopSelf()
                    break
                }

                if (readyNowCount == 0) {
                    updateMonitorNotification("Standby • Resumes next market session ($activeCount alerts)")
                    Thread.sleep(180_000L)
                    continue
                }

                updateMonitorNotification("Scanning $readyNowCount live alert(s) • SmartAPI/Crypto/US")
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                val wl = try {
                    pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ProgressPlus:TechAlertWake")?.apply {
                        setReferenceCounted(false)
                        acquire(120_000L)
                    }
                } catch (_: Exception) { null }
                try {
                    evaluateRulesCycle(prefs, rules, marketHoursOnly)
                } finally {
                    try { if (wl?.isHeld == true) wl.release() } catch (_: Exception) {}
                }

                Thread.sleep(60_000L)
            } catch (_: InterruptedException) {
                break
            } catch (e: Exception) {
                Log.e(TAG, "Monitor loop error: ${e.message}")
                try {
                    Thread.sleep(60_000L)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }
    }

    private fun tfToLabel(tfName: String): String = when (tfName) {
        "m1" -> "1m"
        "m3" -> "3m"
        "m5" -> "5m"
        "m15" -> "15m"
        "h1" -> "1h"
        "d1" -> "1D"
        else -> "1m"
    }

    private fun tfToAngelInterval(tfName: String): String = when (tfName) {
        "m1" -> "ONE_MINUTE"
        "m3" -> "THREE_MINUTE"
        "m5" -> "FIVE_MINUTE"
        "m15" -> "FIFTEEN_MINUTE"
        "h1" -> "ONE_HOUR"
        "d1" -> "ONE_DAY"
        else -> "ONE_MINUTE"
    }

    private fun tfToMinutes(tfName: String): Int = when (tfName) {
        "m1" -> 1
        "m3" -> 3
        "m5" -> 5
        "m15" -> 15
        "h1" -> 60
        "d1" -> 1440
        else -> 1
    }

    private fun requiredTimeframes(rule: JSONObject): Set<String> {
        val type = rule.optString("type", "rsi")
        val baseTf = rule.optString("timeframe", "m1")
        if (type == "price") return setOf(baseTf)
        if (type != "combo") return setOf(baseTf)
        val tfs = linkedSetOf<String>()
        if (rule.optBoolean("use_rsi_cond", false)) tfs.add(rule.optString("rsi_tf", baseTf))
        if (rule.optBoolean("use_rsi2_cond", false)) tfs.add(rule.optString("rsi2_tf", "d1"))
        if (rule.optBoolean("use_ema_cond", false)) tfs.add(rule.optString("ema_tf", baseTf))
        if (rule.optBoolean("use_price_down", false)) tfs.add("d1")
        if (tfs.isEmpty() && rule.optBoolean("use_price_cond", false)) tfs.add(baseTf)
        return tfs
    }

    private fun evaluateRulesCycle(prefs: android.content.SharedPreferences, rules: JSONArray, marketHoursOnly: Boolean) {
        val angelEnabled = prefs.getBoolean(KEY_ANGEL_ENABLED, true)
        val apiKey = prefs.getString(KEY_ANGEL_API_KEY, "") ?: ""
        val clientId = prefs.getString(KEY_ANGEL_CLIENT_ID, "") ?: ""
        val password = prefs.getString(KEY_ANGEL_PASSWORD, "") ?: ""
        val totpSecret = prefs.getString(KEY_ANGEL_TOTP, "") ?: ""

        var hasOpenIndianRules = false
        for (i in 0 until rules.length()) {
            val r = rules.getJSONObject(i)
            val ex = r.optString("exchange", "NSE").uppercase()
            if (r.optBoolean("enabled", false) && ex != "CRYPTO" && ex != "US" && isRuleMarketOpen(r, marketHoursOnly)) {
                hasOpenIndianRules = true
                break
            }
        }

        var jwt: String? = null
        if (hasOpenIndianRules && angelEnabled && apiKey.isNotEmpty() && clientId.isNotEmpty() && password.isNotEmpty() && totpSecret.isNotEmpty()) {
            jwt = ensureAngelLogin(apiKey, clientId, password, totpSecret)
        }

        val cycleCache = mutableMapOf<String, List<Bar>>()
        val updatedRules = JSONArray()
        val newLogs = mutableListOf<JSONObject>()
        var apiCallsMade = 0

        fun fetchBars(symbol: String, exchange: String, token: String, tfName: String): List<Bar> {
            val interval = tfToAngelInterval(tfName)
            val cacheKey = "${symbol}_${exchange}_$interval"
            cycleCache[cacheKey]?.let { return it }

            val isSlow = tfName == "d1" || tfName == "h1"
            if (isSlow) {
                val cachedSlow = slowCandleCache[cacheKey]
                val ttlMs = if (tfName == "d1") 15 * 60_000L else 5 * 60_000L
                if (cachedSlow != null && System.currentTimeMillis() - cachedSlow.first < ttlMs) {
                    cycleCache[cacheKey] = cachedSlow.second
                    return cachedSlow.second
                }
            }

            if (apiCallsMade > 0) Thread.sleep(360L)
            apiCallsMade++

            val exUp = exchange.uppercase()
            val isCrypto = exUp == "CRYPTO" || symbol.endsWith("USDT") || symbol.endsWith("-USD")
            val isUs = exUp == "US"

            var fetched: List<Bar>
            if (isCrypto) {
                fetched = fetchBinanceCandles(symbol, tfName)
                if (fetched.size < 2) {
                    fetched = fetchYahooCandles(symbol, "CRYPTO", tfName)
                }
            } else if (isUs) {
                fetched = fetchYahooCandles(symbol, "US", tfName)
            } else {
                fetched = if (jwt != null && token.isNotEmpty()) {
                    fetchAngelCandles(apiKey, jwt, exchange, token, interval)
                } else {
                    emptyList()
                }
                if (fetched.size < 2) {
                    fetched = fetchYahooCandles(symbol, exchange, tfName)
                }
            }

            cycleCache[cacheKey] = fetched
            if (isSlow && fetched.isNotEmpty()) {
                slowCandleCache[cacheKey] = Pair(System.currentTimeMillis(), fetched)
            }
            return fetched
        }

        for (i in 0 until rules.length()) {
            val rule = JSONObject(rules.getJSONObject(i).toString())
            if (!rule.optBoolean("enabled", false) || !isRuleMarketOpen(rule, marketHoursOnly)) {
                updatedRules.put(rule)
                continue
            }

            val groupSymsArr = rule.optJSONArray("group_symbols")
            val isGroup = groupSymsArr != null && groupSymsArr.length() > 0
            val reqTfs = requiredTimeframes(rule)
            val slowTfs = reqTfs.filter { it == "d1" || it == "h1" }
            val fastTfs = reqTfs.filter { it != "d1" && it != "h1" }

            if (!isGroup) {
                val symbol = rule.optString("symbol", "").uppercase()
                val exchange = rule.optString("exchange", "NSE")
                val token = rule.optString("angel_token", "")
                val barsByTf = mutableMapOf<String, List<Bar>>()
                for (tf in reqTfs) {
                    barsByTf[tf] = fetchBars(symbol, exchange, token, tf)
                }

                val prevVal = if (rule.has("last_evaluated_value") && !rule.isNull("last_evaluated_value")) {
                    rule.optDouble("last_evaluated_value")
                } else null
                val eval = evaluateTarget(
                    symbol = symbol,
                    rule = rule,
                    barsByTf = barsByTf,
                    prevBarIso = rule.optString("last_evaluated_bar_iso", ""),
                    prevVal = prevVal,
                    prevArmedLocked = rule.optBoolean("is_armed_locked", false),
                    isGroup = false
                )

                rule.put("is_armed_locked", eval.nextArmedLocked)
                if (eval.displayValue != null) {
                    rule.put("last_evaluated_value", eval.displayValue)
                }
                if (eval.matched && eval.logObj != null) {
                    if (rule.optString("frequency", "once") == "once") {
                        rule.put("enabled", false)
                    }
                    rule.put("last_triggered_at", eval.nowIso)
                    rule.put("last_evaluated_bar_iso", eval.barIso)
                    newLogs.add(eval.logObj)
                    postAlertNotification(
                        title = eval.logObj.optString("title"),
                        body = eval.logObj.optString("message"),
                        source = "Angel One SmartAPI • Background",
                        symbol = symbol,
                        exchange = exchange,
                        timeframe = rule.optString("timeframe", "m1")
                    )
                }
                updatedRules.put(rule)
            } else {
                val groupTokens = rule.optJSONObject("group_tokens") ?: JSONObject()
                val groupBars = rule.optJSONObject("group_last_bar_iso") ?: JSONObject()
                val groupVals = rule.optJSONObject("group_last_values") ?: JSONObject()
                val groupArmed = rule.optJSONObject("group_armed_flags") ?: JSONObject()
                val freq = rule.optString("frequency", "once")

                val groupExch = rule.optString("exchange", "NSE").uppercase()
                for (gIdx in 0 until groupSymsArr!!.length()) {
                    val sym = groupSymsArr.optString(gIdx, "").trim().uppercase()
                    if (sym.isEmpty()) continue
                    if (freq == "once" && groupBars.optString(sym, "") == "ONCE_DONE") {
                        continue
                    }
                    val isLockedNow = freq == "crossAndReset" && groupArmed.optBoolean(sym, false)
                    val exch = if (groupExch == "CRYPTO" || groupExch == "US") {
                        groupExch
                    } else if (sym == "SENSEX") {
                        "BSE"
                    } else {
                        "NSE"
                    }
                    val tok = if (exch == "NSE") groupTokens.optString(sym, "") else ""
                    val barsByTf = mutableMapOf<String, List<Bar>>()

                    for (tf in slowTfs) {
                        barsByTf[tf] = fetchBars(sym, exch, tok, tf)
                    }

                    if (!isLockedNow && slowTfs.isNotEmpty() && fastTfs.isNotEmpty() && !passesSlowPreFilter(rule, barsByTf)) {
                        continue
                    }

                    for (tf in fastTfs) {
                        barsByTf[tf] = fetchBars(sym, exch, tok, tf)
                    }

                    val prevV = if (groupVals.has(sym) && !groupVals.isNull(sym)) groupVals.optDouble(sym) else null
                    val eval = evaluateTarget(
                        symbol = sym,
                        rule = rule,
                        barsByTf = barsByTf,
                        prevBarIso = groupBars.optString(sym, ""),
                        prevVal = prevV,
                        prevArmedLocked = groupArmed.optBoolean(sym, false),
                        isGroup = true
                    )

                    groupArmed.put(sym, eval.nextArmedLocked)
                    if (eval.displayValue != null) {
                        groupVals.put(sym, eval.displayValue)
                        rule.put("last_evaluated_value", eval.displayValue)
                    }
                    if (eval.matched && eval.logObj != null) {
                        groupBars.put(sym, if (freq == "once") "ONCE_DONE" else eval.barIso)
                        rule.put("last_triggered_at", eval.nowIso)
                        newLogs.add(eval.logObj)
                        postAlertNotification(
                            title = eval.logObj.optString("title"),
                            body = eval.logObj.optString("message"),
                            source = "Group Scanner • Background",
                            symbol = sym,
                            exchange = exch,
                            timeframe = rule.optString("timeframe", "m1")
                        )
                    }
                }

                rule.put("group_last_bar_iso", groupBars)
                rule.put("group_last_values", groupVals)
                rule.put("group_armed_flags", groupArmed)
                updatedRules.put(rule)
            }
        }

        val editor = prefs.edit().putString(KEY_ALERTS_JSON, updatedRules.toString())
        if (newLogs.isNotEmpty()) {
            val existingRaw = prefs.getString(KEY_PENDING_LOGS_JSON, "[]") ?: "[]"
            val existingArr = try { JSONArray(existingRaw) } catch (_: Exception) { JSONArray() }
            for (logObj in newLogs) {
                existingArr.put(logObj)
            }
            editor.putString(KEY_PENDING_LOGS_JSON, existingArr.toString())
        }
        editor.apply()
    }

    private data class Bar(val isoTime: String, val close: Double)

    private data class TargetEvalResult(
        val matched: Boolean,
        val displayValue: Double? = null,
        val barIso: String = "",
        val nowIso: String = "",
        val nextArmedLocked: Boolean = false,
        val logObj: JSONObject? = null
    )

    private fun confirmedBars(confirmCandleClose: Boolean, bars: List<Bar>): List<Bar> {
        return if (confirmCandleClose && bars.size >= 3) {
            bars.subList(0, bars.size - 1)
        } else {
            bars
        }
    }

    private fun hasOutlier(bars: List<Bar>, tfName: String): Boolean {
        if (bars.size < 2 || tfName == "d1") return false
        val prev = bars[bars.size - 2].close
        val curr = bars.last().close
        if (prev <= 0.0 || curr <= 0.0) return true
        return kotlin.math.abs(curr - prev) / prev > 0.25
    }

    private fun passesSlowPreFilter(rule: JSONObject, slowBarsByTf: Map<String, List<Bar>>): Boolean {
        if (rule.optString("type", "rsi") != "combo") return true
        val confirmClose = rule.optBoolean("confirm_candle_close", true)
        val baseTf = rule.optString("timeframe", "m1")

        fun checkRsiSlow(tfName: String, period: Int, cond: String, target: Double, targetMax: Double?): Boolean {
            val raw = slowBarsByTf[tfName] ?: return true
            if (raw.isEmpty()) return false
            val evalBars = confirmedBars(confirmClose, raw)
            if (evalBars.size < period + 8) return false
            val rsi = computeWilderRsi(evalBars.map { it.close }, period) ?: return false
            return checkCondition(cond, rsi.first, rsi.second, target, null, targetMax)
        }

        if (rule.optBoolean("use_rsi_cond", false)) {
            val tf = rule.optString("rsi_tf", baseTf)
            if (tf == "d1" || tf == "h1") {
                val maxVal = if (rule.has("rsi_target_max") && !rule.isNull("rsi_target_max")) rule.optDouble("rsi_target_max") else null
                if (!checkRsiSlow(tf, rule.optInt("rsi_period", 14), rule.optString("rsi_cond", "lessThan"), rule.optDouble("rsi_target", 30.0), maxVal)) {
                    return false
                }
            }
        }
        if (rule.optBoolean("use_rsi2_cond", false)) {
            val tf = rule.optString("rsi2_tf", "d1")
            if (tf == "d1" || tf == "h1") {
                val max2Val = if (rule.has("rsi2_target_max") && !rule.isNull("rsi2_target_max")) rule.optDouble("rsi2_target_max") else null
                if (!checkRsiSlow(tf, rule.optInt("rsi2_period", 14), rule.optString("rsi2_cond", "greaterThan"), rule.optDouble("rsi2_target", 60.0), max2Val)) {
                    return false
                }
            }
        }
        if (rule.optBoolean("use_price_down", false)) {
            val d1Bars = slowBarsByTf["d1"]
            if (d1Bars != null && d1Bars.size >= 2) {
                val prevClose = d1Bars[d1Bars.size - 2].close
                val currClose = d1Bars.last().close
                if (prevClose > 0.0) {
                    val pctDown = ((prevClose - currClose) / prevClose) * 100.0
                    val minPct = rule.optDouble("min_price_down_pct", 0.0)
                    if (minPct > 0.0 && pctDown < minPct) return false
                    if (minPct <= 0.0 && currClose >= prevClose) return false
                }
            }
        }
        if (rule.optBoolean("use_ema_cond", false)) {
            val tf = rule.optString("ema_tf", baseTf)
            if (tf == "d1" || tf == "h1") {
                val raw = slowBarsByTf[tf] ?: return true
                if (raw.isEmpty()) return false
                val evalBars = confirmedBars(confirmClose, raw)
                val closes = evalBars.map { it.close }
                val emaFast = rule.optInt("ema_period", 20)
                val emaSlow = rule.optInt("ema_slow_period", 50)
                val isCross = rule.optBoolean("ema_is_cross", false)
                val eCond = rule.optString("ema_cond", "greaterThan")
                val reqP = if (isCross) maxOf(emaFast, emaSlow) else emaFast
                if (closes.size < reqP + 5 || closes.size < 2) return false
                val ok = if (isCross) {
                    val fast = computeEma(closes, emaFast) ?: return false
                    val slow = computeEma(closes, emaSlow) ?: return false
                    checkCondition(eCond, fast.first, fast.second, slow.first, slow.second)
                } else {
                    val ema = computeEma(closes, emaFast) ?: return false
                    checkCondition(eCond, closes.last(), closes[closes.size - 2], ema.first, ema.second)
                }
                if (!ok) return false
            }
        }
        return true
    }

    private fun evaluateTarget(
        symbol: String,
        rule: JSONObject,
        barsByTf: Map<String, List<Bar>>,
        prevBarIso: String,
        prevVal: Double?,
        prevArmedLocked: Boolean,
        isGroup: Boolean
    ): TargetEvalResult {
        val type = rule.optString("type", "rsi")
        val condition = rule.optString("condition", "crossingDown")
        val frequency = rule.optString("frequency", "once")
        val baseTf = rule.optString("timeframe", "m1")
        val targetSetting = rule.optDouble("target_value", 0.0)
        val rsiTargetMax = if (rule.has("rsi_target_max") && !rule.isNull("rsi_target_max")) rule.optDouble("rsi_target_max") else null
        val rsiResetBelow = if (rule.has("rsi_reset_below") && !rule.isNull("rsi_reset_below")) rule.optDouble("rsi_reset_below") else null
        val rsiPeriod = rule.optInt("rsi_period", 14)
        val emaPeriod = rule.optInt("ema_period", 20)
        val emaSlowPeriod = rule.optInt("ema_slow_period", 50)
        val confirmCandleClose = rule.optBoolean("confirm_candle_close", true)

        val groupName = rule.optString("group_name", "")
        val prefix = if (isGroup && groupName.isNotEmpty()) "[$groupName] " else ""

        fun getSafeBars(tf: String): List<Bar>? {
            val raw = barsByTf[tf] ?: return null
            if (raw.size < 2) return null
            val evalBars = if (type == "price") raw else confirmedBars(confirmCandleClose, raw)
            if (hasOutlier(evalBars, tf)) return null
            return evalBars
        }

        fun condLabel(cond: String): String = when (cond) {
            "crossingUp" -> "Crossing Up"
            "crossingDown" -> "Crossing Down"
            "greaterThan" -> "Above"
            "between" -> "Between"
            else -> "Below"
        }

        fun tvCondOp(cond: String): String = when (cond) {
            "lessThan", "crossingDown" -> "<"
            "greaterThan", "crossingUp" -> ">"
            "between" -> "in"
            else -> "<"
        }

        fun tvNum(valD: Double): String {
            val a = kotlin.math.abs(valD)
            return when {
                a >= 100.0 -> String.format(Locale.US, "%.1f", valD)
                a >= 1.0 -> String.format(Locale.US, "%.2f", valD)
                else -> String.format(Locale.US, "%.4f", valD)
            }
        }

        fun ema921(bars: List<Bar>?): Pair<Boolean, Double>? {
            if (bars == null || bars.size < 26) return null
            val closes = bars.map { it.close }
            val e9 = computeEma(closes, 9) ?: return null
            val e21 = computeEma(closes, 21) ?: return null
            return Pair(e9.first >= e21.first, e9.first)
        }

        fun tvSuffix(
            ltp: Double?,
            prevClose: Double?,
            ema3m: Pair<Boolean, Double>?,
            dRsi: Double?,
            emaD1: Pair<Boolean, Double>?
        ): String {
            val sb = StringBuilder()
            if (ltp != null && ltp > 0.0) {
                sb.append(" at ${tvNum(ltp)}")
            }
            if (ema3m != null) {
                val op3 = if (ema3m.first) ">" else "<"
                sb.append(" EMA 3M $op3 ${tvNum(ema3m.second)}")
            }
            if (ltp != null && ltp > 0.0 && prevClose != null && prevClose > 0.0) {
                val pct = ((ltp - prevClose) / prevClose) * 100.0
                if (pct >= 0.05) {
                    sb.append(" Up: ${String.format(Locale.US, "%.1f", pct)}%")
                } else if (pct <= -0.05) {
                    sb.append(" Dn: ${String.format(Locale.US, "%.1f", kotlin.math.abs(pct))}%")
                }
            }
            if (dRsi != null) {
                sb.append(" & D-RSI: ${String.format(Locale.US, "%.2f", dRsi)}")
            }
            if (emaD1 != null) {
                val opd = if (emaD1.first) ">" else "<"
                sb.append(" & D-EMA $opd ${tvNum(emaD1.second)}")
            }
            return sb.toString()
        }

        val alertTitle = "Alert on $symbol"
        val primaryBars = barsByTf[baseTf]
        val m3BarsAll = barsByTf["m3"]
        val d1BarsAll = barsByTf["d1"]
        val resolvedLtp = primaryBars?.lastOrNull()?.close
        val resolvedPrevClose = if (d1BarsAll != null && d1BarsAll.size >= 2) d1BarsAll[d1BarsAll.size - 2].close else null
        val dailyRsiVal = if (d1BarsAll != null && d1BarsAll.size >= 22) computeWilderRsi(d1BarsAll.map { it.close }, 14)?.first else null
        val ema3mVal = ema921(m3BarsAll)
        val emaD1Val = ema921(d1BarsAll)
        val suffix = tvSuffix(resolvedLtp, resolvedPrevClose, ema3mVal, dailyRsiVal, emaD1Val)

        fun stillOnTriggeredSide(
            cond: String,
            curr: Double,
            target: Double,
            targetMax: Double? = null,
            explicitReset: Double? = null
        ): Boolean {
            if (cond == "between") {
                val hi = targetMax ?: target
                return curr in target..hi
            }
            if (cond == "crossingUp" || cond == "greaterThan") {
                val rst = explicitReset ?: target
                return curr >= rst
            }
            val rst = if (explicitReset != null && explicitReset > target) explicitReset else target
            return curr <= rst
        }

        var currentVal: Double? = null
        var stillLockedSide = false
        var barIso = ""
        var activeTfLabel = tfToLabel(baseTf)
        var matched = false
        var title = "$prefix$symbol Alert"
        var msg = ""

        val ruleExch = rule.optString("exchange", "NSE").uppercase()
        val isUsd = ruleExch == "CRYPTO" || ruleExch == "US" || symbol.endsWith("USDT") || symbol.endsWith("-USD")
        val curr = if (isUsd) "$" else "₹"

        when (type) {
            "price" -> {
                val raw = barsByTf[baseTf] ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                if (raw.size < 2) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val allCloses = raw.map { it.close }
                val currP = allCloses.last()
                val prevP = prevVal ?: allCloses[allCloses.size - 2]
                currentVal = currP
                stillLockedSide = stillOnTriggeredSide(condition, currP, targetSetting)
                barIso = raw.last().isoTime
                matched = checkCondition(condition, currP, prevP, targetSetting, null, null)
                title = alertTitle
                msg = "Price ${tfToLabel(baseTf).uppercase()} ${tvCondOp(condition)} ${tvNum(targetSetting)}$suffix"
            }
            "rsi" -> {
                val evalBars = getSafeBars(baseTf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val closes = evalBars.map { it.close }
                if (closes.size < rsiPeriod + 8) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val res = computeWilderRsi(closes, rsiPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                currentVal = res.first
                stillLockedSide = stillOnTriggeredSide(condition, res.first, targetSetting, rsiTargetMax)
                barIso = evalBars.last().isoTime
                matched = checkCondition(condition, res.first, res.second, targetSetting, null, rsiTargetMax)
                title = alertTitle
                msg = "RSI ${tfToLabel(baseTf).uppercase()} ${tvCondOp(condition)} ${String.format(Locale.US, "%.1f", res.first)}$suffix"
            }
            "emaPrice" -> {
                val evalBars = getSafeBars(baseTf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val closes = evalBars.map { it.close }
                if (closes.size < emaPeriod + 5 || closes.size < 2) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val ema = computeEma(closes, emaPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val currC = closes.last()
                val prevC = closes[closes.size - 2]
                currentVal = currC
                stillLockedSide = stillOnTriggeredSide(condition, currC, ema.first)
                barIso = evalBars.last().isoTime
                matched = checkCondition(condition, currC, prevC, ema.first, ema.second, null)
                title = alertTitle
                msg = "Price ${tfToLabel(baseTf).uppercase()} ${tvCondOp(condition)} EMA($emaPeriod)$suffix"
            }
            "emaCross" -> {
                val evalBars = getSafeBars(baseTf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val closes = evalBars.map { it.close }
                val maxP = maxOf(emaPeriod, emaSlowPeriod)
                if (closes.size < maxP + 5) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val fast = computeEma(closes, emaPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                val slow = computeEma(closes, emaSlowPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                currentVal = fast.first
                stillLockedSide = stillOnTriggeredSide(condition, fast.first, slow.first)
                barIso = evalBars.last().isoTime
                matched = checkCondition(condition, fast.first, fast.second, slow.first, slow.second, null)
                title = alertTitle
                msg = "EMA($emaPeriod) ${tfToLabel(baseTf).uppercase()} ${tvCondOp(condition)} EMA($emaSlowPeriod)$suffix"
            }
            "combo" -> {
                val usePrice = rule.optBoolean("use_price_cond", false)
                val useRsi = rule.optBoolean("use_rsi_cond", false)
                val useRsi2 = rule.optBoolean("use_rsi2_cond", false)
                val useEma = rule.optBoolean("use_ema_cond", false)
                val usePriceDown = rule.optBoolean("use_price_down", false)

                val checks = mutableListOf<Boolean>()
                val sideStates = mutableListOf<Boolean>()
                val parts = mutableListOf<String>()
                val tfEntries = mutableListOf<Triple<Int, String, String>>()
                var latestPrice = 0.0
                var fastRsiVal: Double? = null
                var fastRsiCond = "greaterThan"
                var fastRsiTarget = 45.0
                var fastRsiMax: Double? = null

                if (usePrice) {
                    val raw = barsByTf[baseTf] ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    if (raw.size < 2) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val pCond = rule.optString("price_cond", "lessThan")
                    val pTarget = rule.optDouble("price_target", 0.0)
                    val currP = raw.last().close
                    latestPrice = currP
                    val prevP = prevVal ?: raw[raw.size - 2].close
                    checks.add(checkCondition(pCond, currP, prevP, pTarget, null, null))
                    sideStates.add(stillOnTriggeredSide(pCond, currP, pTarget))
                    if (currentVal == null) currentVal = currP
                    parts.add("LTP $curr${String.format(Locale.US, "%.2f", currP)}")
                }

                if (useRsi) {
                    val rTf = rule.optString("rsi_tf", baseTf)
                    val evalBars = getSafeBars(rTf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val closes = evalBars.map { it.close }
                    if (closes.size < rsiPeriod + 8) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val rCond = rule.optString("rsi_cond", "lessThan")
                    val rTarget = rule.optDouble("rsi_target", 30.0)
                    val rTargetMax = if (rule.has("rsi_target_max") && !rule.isNull("rsi_target_max")) rule.optDouble("rsi_target_max") else null
                    val rsi = computeWilderRsi(closes, rsiPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    if (latestPrice <= 0.0) {
                        latestPrice = barsByTf[rTf]?.lastOrNull()?.close ?: closes.last()
                    }
                    checks.add(checkCondition(rCond, rsi.first, rsi.second, rTarget, null, rTargetMax))
                    fastRsiVal = rsi.first
                    fastRsiCond = rCond
                    fastRsiTarget = rTarget
                    fastRsiMax = rTargetMax
                    if (currentVal == null) currentVal = rsi.first
                    parts.add("RSI($rsiPeriod)[${tfToLabel(rTf)}] ${String.format(Locale.US, "%.1f", rsi.first)}")
                    tfEntries.add(Triple(tfToMinutes(rTf), evalBars.last().isoTime, tfToLabel(rTf)))
                }

                if (useRsi2) {
                    val r2Tf = rule.optString("rsi2_tf", "d1")
                    val r2Period = rule.optInt("rsi2_period", 14)
                    val evalBars = getSafeBars(r2Tf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val closes = evalBars.map { it.close }
                    if (closes.size < r2Period + 8) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val r2Cond = rule.optString("rsi2_cond", "greaterThan")
                    val r2Target = rule.optDouble("rsi2_target", 60.0)
                    val r2TargetMax = if (rule.has("rsi2_target_max") && !rule.isNull("rsi2_target_max")) rule.optDouble("rsi2_target_max") else null
                    val rsi2 = computeWilderRsi(closes, r2Period) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    checks.add(checkCondition(r2Cond, rsi2.first, rsi2.second, r2Target, null, r2TargetMax))
                    sideStates.add(stillOnTriggeredSide(r2Cond, rsi2.first, r2Target, r2TargetMax))
                    if (currentVal == null) currentVal = rsi2.first
                    parts.add("RSI($r2Period)[${tfToLabel(r2Tf)}] ${String.format(Locale.US, "%.1f", rsi2.first)}")
                    tfEntries.add(Triple(tfToMinutes(r2Tf), evalBars.last().isoTime, tfToLabel(r2Tf)))
                }

                if (useEma) {
                    val eTf = rule.optString("ema_tf", baseTf)
                    val evalBars = getSafeBars(eTf) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    val closes = evalBars.map { it.close }
                    val eCond = rule.optString("ema_cond", "greaterThan")
                    val eCross = rule.optBoolean("ema_is_cross", false)
                    val reqP = if (eCross) maxOf(emaPeriod, emaSlowPeriod) else emaPeriod
                    if (closes.size < reqP + 5 || closes.size < 2) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    if (eCross) {
                        val fast = computeEma(closes, emaPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                        val slow = computeEma(closes, emaSlowPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                        checks.add(checkCondition(eCond, fast.first, fast.second, slow.first, slow.second, null))
                        sideStates.add(stillOnTriggeredSide(eCond, fast.first, slow.first))
                        if (currentVal == null) currentVal = fast.first
                        parts.add("EMA$emaPeriod/EMA$emaSlowPeriod[${tfToLabel(eTf)}]")
                    } else {
                        val ema = computeEma(closes, emaPeriod) ?: return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                        val currC = closes.last()
                        val prevC = closes[closes.size - 2]
                        checks.add(checkCondition(eCond, currC, prevC, ema.first, ema.second, null))
                        sideStates.add(stillOnTriggeredSide(eCond, currC, ema.first))
                        if (currentVal == null) currentVal = currC
                        parts.add("EMA($emaPeriod)[${tfToLabel(eTf)}] $curr${String.format(Locale.US, "%.1f", ema.first)}")
                    }
                    tfEntries.add(Triple(tfToMinutes(eTf), evalBars.last().isoTime, tfToLabel(eTf)))
                }

                if (usePriceDown) {
                    val d1Bars = barsByTf["d1"]
                    if (d1Bars == null || d1Bars.size < 2) {
                        return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    }
                    val prevDailyClose = d1Bars[d1Bars.size - 2].close
                    val currPrice = if (latestPrice > 0.0) {
                        latestPrice
                    } else {
                        val fTf = if (tfEntries.isNotEmpty()) {
                            tfEntries.sortedBy { it.first }.first().third
                        } else ""
                        val fastPrice = when (fTf) {
                            "1m" -> barsByTf["m1"]?.lastOrNull()?.close
                            "3m" -> barsByTf["m3"]?.lastOrNull()?.close
                            "5m" -> barsByTf["m5"]?.lastOrNull()?.close
                            "15m" -> barsByTf["m15"]?.lastOrNull()?.close
                            else -> null
                        }
                        fastPrice ?: d1Bars.last().close
                    }
                    if (prevDailyClose <= 0.0) {
                        return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                    }
                    val pctDown = ((prevDailyClose - currPrice) / prevDailyClose) * 100.0
                    val minDown = rule.optDouble("min_price_down_pct", 0.0)
                    val isDownOk = if (minDown > 0.0) pctDown >= minDown else currPrice < prevDailyClose
                    checks.add(isDownOk)
                    parts.add("at $curr${String.format(Locale.US, "%.2f", currPrice)} Dn: ${String.format(Locale.US, "%.2f", pctDown)}%")
                }

                if (checks.isEmpty()) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)
                if (tfEntries.isNotEmpty()) {
                    tfEntries.sortBy { it.first }
                    barIso = tfEntries.first().second
                    activeTfLabel = tfEntries.map { it.third }.distinct().joinToString("+")
                }
                matched = checks.all { it }
                stillLockedSide = if (fastRsiVal != null) {
                    val expRst = if (fastRsiCond == "crossingUp" || fastRsiCond == "greaterThan") rsiResetBelow else null
                    stillOnTriggeredSide(fastRsiCond, fastRsiVal, fastRsiTarget, fastRsiMax, expRst)
                } else {
                    sideStates.isNotEmpty() && sideStates.all { it }
                }
                title = alertTitle
                val comboLead = if (fastRsiVal != null) {
                    val rTfLabel = tfToLabel(rule.optString("rsi_tf", baseTf)).uppercase()
                    "RSI $rTfLabel ${tvCondOp(fastRsiCond)} ${String.format(Locale.US, "%.1f", fastRsiVal)}"
                } else {
                    parts.firstOrNull() ?: "MTF Combo"
                }
                val comboSuffix = tvSuffix(
                    if (latestPrice > 0.0) latestPrice else resolvedLtp,
                    resolvedPrevClose,
                    ema3mVal,
                    dailyRsiVal,
                    emaD1Val
                )
                msg = "$comboLead$comboSuffix"
            }
        }

        if (currentVal == null) return TargetEvalResult(false, nextArmedLocked = prevArmedLocked)

        var nextArmedLocked = prevArmedLocked
        var blockedByFreq = frequency == "perCandle" && prevBarIso == barIso

        if (frequency == "crossAndReset") {
            if (prevArmedLocked) {
                blockedByFreq = true
                if (!stillLockedSide) {
                    nextArmedLocked = false
                }
            } else if (matched) {
                nextArmedLocked = true
            }
        }

        if (!matched || blockedByFreq) {
            return TargetEvalResult(false, displayValue = currentVal, barIso = barIso, nextArmedLocked = nextArmedLocked)
        }

        val nowIso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("Asia/Kolkata")
        }.format(java.util.Date())

        val logObj = JSONObject().apply {
            put("id", "${rule.optString("id")}_${symbol}_${System.currentTimeMillis()}")
            put("alert_id", rule.optString("id"))
            put("symbol", symbol)
            put("title", title)
            put("message", msg)
            put("timeframe", activeTfLabel)
            put("triggered_value", currentVal)
            put("triggered_at", nowIso)
            put("source", if (isGroup) "Group Scan • Background" else "Background Monitor")
        }

        return TargetEvalResult(
            matched = true,
            displayValue = currentVal,
            barIso = barIso,
            nowIso = nowIso,
            nextArmedLocked = nextArmedLocked,
            logObj = logObj
        )
    }

    private fun checkCondition(
        condition: String,
        current: Double,
        previous: Double?,
        target: Double,
        targetPrev: Double?,
        targetMax: Double? = null
    ): Boolean {
        return when (condition) {
            "greaterThan" -> current >= target
            "lessThan" -> current <= target
            "between" -> {
                val upper = targetMax ?: target
                val lo = minOf(target, upper)
                val hi = maxOf(target, upper)
                current in lo..hi
            }
            "crossingUp" -> previous != null && previous <= (targetPrev ?: target) && current > target
            "crossingDown" -> previous != null && previous >= (targetPrev ?: target) && current < target
            else -> false
        }
    }

    private fun computeWilderRsi(closes: List<Double>, period: Int): Pair<Double, Double?>? {
        if (closes.size <= period || period <= 0) return null
        var gainSum = 0.0
        var lossSum = 0.0
        for (i in 1..period) {
            val ch = closes[i] - closes[i - 1]
            if (ch >= 0) gainSum += ch else lossSum += -ch
        }
        var avgGain = gainSum / period
        var avgLoss = lossSum / period

        fun toRsi(g: Double, l: Double): Double {
            if (g == 0.0 && l == 0.0) return 50.0
            if (l == 0.0) return 100.0
            if (g == 0.0) return 0.0
            val rs = g / l
            return 100.0 - (100.0 / (1.0 + rs))
        }

        var curr = toRsi(avgGain, avgLoss)
        var prev: Double? = null
        for (i in (period + 1) until closes.size) {
            prev = curr
            val ch = closes[i] - closes[i - 1]
            val gain = if (ch > 0) ch else 0.0
            val loss = if (ch < 0) -ch else 0.0
            avgGain = ((avgGain * (period - 1)) + gain) / period
            avgLoss = ((avgLoss * (period - 1)) + loss) / period
            curr = toRsi(avgGain, avgLoss)
        }
        return Pair(curr, prev)
    }

    private fun computeEma(closes: List<Double>, period: Int): Pair<Double, Double?>? {
        if (closes.size < period || period <= 0) return null
        var sum = 0.0
        for (i in 0 until period) sum += closes[i]
        var ema = sum / period
        var prev: Double? = null
        val k = 2.0 / (period + 1)
        for (i in period until closes.size) {
            prev = ema
            ema = (closes[i] - ema) * k + ema
        }
        return Pair(ema, prev)
    }

    private fun generateTotp(secret: String): String {
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        val clean = secret.replace("=", "").replace(" ", "").uppercase()
        var buffer = 0
        var bitsLeft = 0
        val keyList = ArrayList<Byte>()
        for (ch in clean) {
            val v = alphabet.indexOf(ch)
            if (v == -1) continue
            buffer = (buffer shl 5) or v
            bitsLeft += 5
            if (bitsLeft >= 8) {
                bitsLeft -= 8
                keyList.add(((buffer shr bitsLeft) and 0xFF).toByte())
            }
        }
        val keyBytes = keyList.toByteArray()
        val timeStep = (System.currentTimeMillis() / 1000L) / 30L
        val timeBytes = ByteArray(8)
        var temp = timeStep
        for (i in 7 downTo 0) {
            timeBytes[i] = (temp and 0xFF).toByte()
            temp = temp ushr 8
        }
        val mac = Mac.getInstance("HmacSHA1")
        mac.init(SecretKeySpec(keyBytes, "HmacSHA1"))
        val hash = mac.doFinal(timeBytes)
        val offset = hash[hash.size - 1].toInt() and 0x0F
        val code = ((hash[offset].toInt() and 0x7F) shl 24) or
            ((hash[offset + 1].toInt() and 0xFF) shl 16) or
            ((hash[offset + 2].toInt() and 0xFF) shl 8) or
            (hash[offset + 3].toInt() and 0xFF)
        return String.format(Locale.US, "%06d", code % 1000000)
    }

    private fun ensureAngelLogin(apiKey: String, clientId: String, password: String, totpSecret: String): String? {
        if (cachedJwtToken != null && System.currentTimeMillis() < tokenExpiresAtMs) {
            return cachedJwtToken
        }
        return try {
            val url = URL("https://apiconnect.angelone.in/rest/auth/angelbroking/user/v1/loginByPassword")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 8000
                readTimeout = 8000
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("X-UserType", "USER")
                setRequestProperty("X-SourceID", "WEB")
                setRequestProperty("X-PrivateKey", apiKey)
                setRequestProperty("User-Agent", "SmartConnect/1.0.0")
                setRequestProperty("X-ClientLocalIP", "192.168.1.1")
                setRequestProperty("X-ClientPublicIP", "106.193.147.98")
                setRequestProperty("X-MACAddress", "fe80::216e:6507:4b9c:904")
            }
            val payload = JSONObject().apply {
                put("clientcode", clientId)
                put("password", password)
                put("totp", generateTotp(totpSecret))
            }.toString()
            OutputStreamWriter(conn.outputStream).use { it.write(payload) }

            if (conn.responseCode == 200) {
                val res = conn.inputStream.bufferedReader().readText()
                val body = JSONObject(res)
                if (body.optBoolean("status", false)) {
                    val data = body.optJSONObject("data")
                    val jwt = data?.optString("jwtToken", "")
                    if (!jwt.isNullOrEmpty()) {
                        cachedJwtToken = jwt
                        tokenExpiresAtMs = System.currentTimeMillis() + 10 * 3600_000L
                        return jwt
                    }
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun fetchAngelCandles(
        apiKey: String,
        jwt: String,
        exchange: String,
        symbolToken: String,
        interval: String
    ): List<Bar> {
        return try {
            val tz = TimeZone.getTimeZone("Asia/Kolkata")
            val istCal = Calendar.getInstance(tz)
            val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = tz }
            val toDate = fmt.format(istCal.time)
            val lookbackDays = when (interval) {
                "ONE_MINUTE" -> if (istCal.get(Calendar.DAY_OF_WEEK) in listOf(Calendar.MONDAY, Calendar.SUNDAY)) -4 else -2
                "THREE_MINUTE" -> if (istCal.get(Calendar.DAY_OF_WEEK) in listOf(Calendar.MONDAY, Calendar.SUNDAY)) -5 else -4
                "FIVE_MINUTE" -> -6
                "FIFTEEN_MINUTE" -> -15
                "ONE_HOUR" -> -60
                else -> -365
            }
            istCal.add(Calendar.DAY_OF_YEAR, lookbackDays)
            val fromDate = fmt.format(istCal.time)

            val url = URL("https://apiconnect.angelone.in/rest/secure/angelbroking/historical/v1/getCandleData")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 8000
                readTimeout = 8000
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("X-UserType", "USER")
                setRequestProperty("X-SourceID", "WEB")
                setRequestProperty("X-PrivateKey", apiKey)
                setRequestProperty("Authorization", "Bearer $jwt")
                setRequestProperty("User-Agent", "SmartConnect/1.0.0")
                setRequestProperty("X-ClientLocalIP", "192.168.1.1")
                setRequestProperty("X-ClientPublicIP", "106.193.147.98")
                setRequestProperty("X-MACAddress", "fe80::216e:6507:4b9c:904")
            }
            val payload = JSONObject().apply {
                put("exchange", exchange)
                put("symboltoken", symbolToken)
                put("interval", interval)
                put("fromdate", fromDate)
                put("todate", toDate)
            }.toString()
            OutputStreamWriter(conn.outputStream).use { it.write(payload) }

            if (conn.responseCode != 200) {
                if (conn.responseCode == 401 || conn.responseCode == 403) cachedJwtToken = null
                return emptyList()
            }
            val res = conn.inputStream.bufferedReader().readText()
            val body = JSONObject(res)
            if (!body.optBoolean("status", false)) return emptyList()
            val arr = body.optJSONArray("data") ?: return emptyList()
            val bars = ArrayList<Bar>(arr.length())
            for (i in 0 until arr.length()) {
                val row = arr.getJSONArray(i)
                if (row.length() >= 5) {
                    val ts = row.optString(0)
                    val close = row.optDouble(4, 0.0)
                    if (close > 0) bars.add(Bar(ts, close))
                }
            }
            bars
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun fetchBinanceCandles(symbol: String, tfName: String): List<Bar> {
        var pair = symbol.trim().uppercase()
        if (pair.endsWith("-USD")) pair = "${pair.substring(0, pair.length - 4)}USDT"
        if (!pair.endsWith("USDT") && !pair.endsWith("BUSD")) pair = "${pair}USDT"
        val bInt = when (tfName) {
            "m1" -> "1m"
            "m3" -> "3m"
            "m5" -> "5m"
            "m15" -> "15m"
            "h1" -> "1h"
            else -> "1d"
        }
        for (host in listOf("data-api.binance.vision", "api.binance.com")) {
            try {
                val url = URL("https://$host/api/v3/klines?symbol=$pair&interval=$bInt&limit=200")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    connectTimeout = 8000
                    readTimeout = 8000
                    setRequestProperty("User-Agent", "Mozilla/5.0")
                }
                if (conn.responseCode != 200) continue
                val arr = JSONArray(conn.inputStream.bufferedReader().readText())
                val bars = ArrayList<Bar>(arr.length())
                for (i in 0 until arr.length()) {
                    val row = arr.getJSONArray(i)
                    if (row.length() >= 5) {
                        val openMs = row.optLong(0, 0L)
                        val close = row.optString(4).toDoubleOrNull() ?: 0.0
                        if (openMs > 0L && close > 0.0) {
                            bars.add(Bar((openMs / 1000L).toString(), close))
                        }
                    }
                }
                if (bars.isNotEmpty()) return bars
            } catch (_: Exception) {}
        }
        return emptyList()
    }

    private fun fetchYahooCandles(symbol: String, exchange: String, tfName: String): List<Bar> {
        return try {
            val formatted = when {
                exchange.uppercase() == "US" -> symbol.trim().uppercase()
                exchange.uppercase() == "CRYPTO" || symbol.endsWith("USDT") -> {
                    val clean = symbol.trim().uppercase()
                    if (clean.endsWith("USDT")) "${clean.substring(0, clean.length - 4)}-USD" else clean
                }
                symbol.startsWith("^") || symbol.contains(".") -> symbol
                else -> "$symbol${if (exchange == "BSE") ".BO" else ".NS"}"
            }
            val (yInt, yRange) = when (tfName) {
                "m1" -> Pair("1m", "2d")
                "m3" -> Pair("1m", "5d")
                "m5" -> Pair("5m", "5d")
                "m15" -> Pair("15m", "1mo")
                "h1" -> Pair("1h", "3mo")
                else -> Pair("1d", "1y")
            }
            val url = URL("https://query1.finance.yahoo.com/v8/finance/chart/$formatted?interval=$yInt&range=$yRange")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 8000
                readTimeout = 8000
                setRequestProperty("User-Agent", "Mozilla/5.0")
            }
            if (conn.responseCode != 200) return emptyList()
            val body = JSONObject(conn.inputStream.bufferedReader().readText())
            val result = body.optJSONObject("chart")?.optJSONArray("result")?.optJSONObject(0) ?: return emptyList()
            val timestamps = result.optJSONArray("timestamp") ?: return emptyList()
            val closes = result.optJSONObject("indicators")?.optJSONArray("quote")?.optJSONObject(0)?.optJSONArray("close")
                ?: return emptyList()

            val bars = ArrayList<Bar>()
            for (i in 0 until timestamps.length()) {
                if (i >= closes.length() || closes.isNull(i)) continue
                val c = closes.optDouble(i, 0.0)
                if (c > 0) {
                    bars.add(Bar(timestamps.optLong(i).toString(), c))
                }
            }
            if (tfName == "m3" && bars.isNotEmpty()) {
                return aggregateBarsTo3m(bars)
            }
            bars
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun aggregateBarsTo3m(raw: List<Bar>): List<Bar> {
        val out = ArrayList<Bar>()
        var currBucket = -1L
        var lastClose = 0.0
        for (b in raw) {
            val sec = b.isoTime.toLongOrNull() ?: continue
            val bucket = sec / 180L
            if (currBucket != -1L && bucket != currBucket && lastClose > 0.0) {
                out.add(Bar((currBucket * 180L).toString(), lastClose))
            }
            currBucket = bucket
            lastClose = b.close
        }
        if (currBucket != -1L && lastClose > 0.0) {
            out.add(Bar((currBucket * 180L).toString(), lastClose))
        }
        return out
    }

    private fun postAlertNotification(
        title: String,
        body: String,
        source: String,
        symbol: String = "",
        exchange: String = "NSE",
        timeframe: String = "m1"
    ) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .build()
                val ch = NotificationChannel(
                    ALERT_CHANNEL_ID,
                    "Stock News & Portfolio Alerts",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    enableLights(true)
                    enableVibration(true)
                    setSound(soundUri, attrs)
                }
                nm.createNotificationChannel(ch)
            }

            val mainIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                if (symbol.isNotBlank()) {
                    putExtra(MainActivity.EXTRA_OPEN_CHART_SYMBOL, symbol.trim().uppercase())
                    putExtra(MainActivity.EXTRA_OPEN_CHART_EXCHANGE, exchange.trim().uppercase())
                    putExtra(MainActivity.EXTRA_OPEN_CHART_TIMEFRAME, timeframe.trim())
                }
            }
            val reqCode = (System.currentTimeMillis() % 100000).toInt()
            val pi = PendingIntent.getActivity(
                this,
                reqCode,
                mainIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            val statIcon = applicationContext.resources.getIdentifier("ic_stat_pv", "drawable", packageName)
            val smallIcon = if (statIcon != 0) statIcon else applicationContext.resources.getIdentifier("ic_launcher", "mipmap", packageName)
            val iconRes = if (smallIcon != 0) smallIcon else android.R.drawable.ic_dialog_info

            val alertGroupKey = "progress_view_alerts_group"
            val notification = NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(0xFF16A34A.toInt())
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body).setSummaryText("Progress View"))
                .setGroup(alertGroupKey)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setSound(soundUri)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setAutoCancel(true)
                .setContentIntent(pi)
                .build()

            nm.notify((System.currentTimeMillis() % 90000).toInt() + 100, notification)

            val summary = NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(0xFF16A34A.toInt())
                .setContentTitle("Progress View")
                .setContentText(body)
                .setStyle(NotificationCompat.InboxStyle().setSummaryText("Progress View"))
                .setGroup(alertGroupKey)
                .setGroupSummary(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setAutoCancel(true)
                .build()
            nm.notify(91000, summary)
        } catch (_: Exception) {}
    }
}
