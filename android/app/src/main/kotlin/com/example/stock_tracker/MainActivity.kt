package com.example.stock_tracker

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.util.zip.CRC32

class MainActivity : FlutterActivity() {
    companion object {
        const val EXTRA_OPEN_CHART_SYMBOL = "open_chart_symbol"
        const val EXTRA_OPEN_CHART_EXCHANGE = "open_chart_exchange"
        const val EXTRA_OPEN_CHART_TIMEFRAME = "open_chart_timeframe"
    }

    private val CHANNEL = "com.example.stock_tracker/system_notifications"
    private val NOTIFICATION_CHANNEL_ID = "progress_plus_stock_alerts_channel"
    private val REQ_CODE_STARTUP_PERMS = 100
    private val REQ_CODE_STORAGE_PERM = 102
    private val REQ_CODE_SAF_PICK_BACKUP = 103

    private var methodChannel: MethodChannel? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingChartNav: Map<String, String>? = null

    private fun extractChartIntent(intent: Intent?, pushToFlutter: Boolean) {
        val sym = intent?.getStringExtra(EXTRA_OPEN_CHART_SYMBOL)?.trim()?.uppercase()
        if (!sym.isNullOrEmpty()) {
            val exch = intent.getStringExtra(EXTRA_OPEN_CHART_EXCHANGE)?.trim()?.uppercase() ?: "NSE"
            val tf = intent.getStringExtra(EXTRA_OPEN_CHART_TIMEFRAME)?.trim() ?: "m1"
            val map = mapOf("symbol" to sym, "exchange" to exch, "timeframe" to tf)
            pendingChartNav = map
            intent.removeExtra(EXTRA_OPEN_CHART_SYMBOL)
            if (pushToFlutter && methodChannel != null) {
                runOnUiThread {
                    try {
                        methodChannel?.invokeMethod("openStockChart", map)
                        pendingChartNav = null
                    } catch (_: Exception) {}
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractChartIntent(intent, pushToFlutter = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ensureAlertNotificationChannel()
        extractChartIntent(intent, pushToFlutter = false)

        // Request both notification and storage permissions in a single batch so Android never drops the second prompt
        requestStartupPermissions()

        // Initialize persistent background monitoring services when app is opened
        try {
            NewsAlarmReceiver.schedulePeriodicCheck(this)
            TechnicalAlertMonitorService.startIfNeeded(this)
        } catch (_: Exception) {}

        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "showNotification" -> {
                    val title = call.argument<String>("title") ?: "Market Alert"
                    val body = call.argument<String>("body") ?: "Important news for your portfolio"
                    val newsDescription = call.argument<String>("description")
                    val url = call.argument<String>("url")
                    val source = call.argument<String>("source")
                    val symbol = call.argument<String>("symbol")
                    val exchange = call.argument<String>("exchange") ?: "NSE"
                    val timeframe = call.argument<String>("timeframe") ?: "m1"
                    val id = (System.currentTimeMillis() % 100000).toInt()

                    showSystemNotification(title, body, newsDescription, url, source, id, symbol, exchange, timeframe)
                    result.success(true)
                }
                "consumePendingChartNavigation" -> {
                    val data = pendingChartNav
                    pendingChartNav = null
                    result.success(data)
                }
                "readBackupFile" -> {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        try {
                            val file = File(path)
                            if (file.exists() && file.canRead()) {
                                val bytes = file.readBytes()
                                if (path.endsWith(".png", ignoreCase = true)) {
                                    result.success(decodeJsonFromPng(bytes))
                                } else {
                                    result.success(String(bytes, Charsets.UTF_8))
                                }
                                return@setMethodCallHandler
                            }
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                "saveBackupExternal" -> {
                    result.success(null)
                }
                "readAllExternalBackups" -> {
                    result.success(emptyList<Map<String, String>>())
                }
                "purgeLegacyExternalBackups" -> {
                    Thread {
                        purgeLegacyExternalBackupFiles()
                        runOnUiThread { result.success(true) }
                    }.start()
                }
                "pickBackupFileSaf" -> {
                    pendingSafResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("application/json", "text/plain", "image/png", "application/octet-stream")
                            )
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val downloadsUri = Uri.parse("content://com.android.externalstorage.documents/document/primary:Download")
                                putExtra(DocumentsContract.EXTRA_INITIAL_URI, downloadsUri)
                            }
                        }
                        startActivityForResult(intent, REQ_CODE_SAF_PICK_BACKUP)
                    } catch (e: Exception) {
                        pendingSafResult = null
                        result.success(null)
                    }
                }
                "checkStoragePermission" -> {
                    result.success(hasStorageAccess())
                }
                "requestStoragePermission" -> {
                    if (hasStorageAccess()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        pendingPermResult = result
                        val perms = requiredStoragePermissions()
                        requestPermissions(perms, REQ_CODE_STORAGE_PERM)
                    } else {
                        result.success(true)
                    }
                }
                "syncNewsWatchlist" -> {
                    try {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        val allNews = call.argument<Boolean>("allNews") ?: false
                        val symbols = call.argument<List<String>>("symbols") ?: emptyList()
                        val termSymbolMapRaw = call.argument<Map<String, Any?>>("termSymbolMap")
                        val prefs = getSharedPreferences("progress_plus_bg_news_prefs", Context.MODE_PRIVATE)
                        val termSet = symbols.map { it.trim().uppercase() }.filter { it.isNotEmpty() }.toSet()
                        val jsonMap = org.json.JSONObject()
                        termSymbolMapRaw?.forEach { (k, v) ->
                            if (v != null) jsonMap.put(k.trim().uppercase(), v.toString().trim().uppercase())
                        }
                        prefs.edit()
                            .putBoolean("alerts_enabled", enabled)
                            .putBoolean("all_news_enabled", allNews)
                            .putStringSet("watchlist_terms", termSet)
                            .putString("term_symbol_map", jsonMap.toString())
                            .apply()
                        NewsAlarmReceiver.schedulePeriodicCheck(this)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "syncTechnicalAlerts" -> {
                    try {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        val marketHoursOnly = call.argument<Boolean>("marketHoursOnly") ?: true
                        val alertsJson = call.argument<String>("alertsJson") ?: "[]"
                        val angelMap = call.argument<Map<String, Any?>>("angelConfig")

                        val prefs = getSharedPreferences(TechnicalAlertMonitorService.PREFS_NAME, Context.MODE_PRIVATE)
                        val editor = prefs.edit()
                            .putBoolean(TechnicalAlertMonitorService.KEY_ENABLED, enabled)
                            .putBoolean(TechnicalAlertMonitorService.KEY_MARKET_HOURS_ONLY, marketHoursOnly)
                            .putString(TechnicalAlertMonitorService.KEY_ALERTS_JSON, alertsJson)

                        if (angelMap != null) {
                            editor.putString(TechnicalAlertMonitorService.KEY_ANGEL_API_KEY, angelMap["apiKey"]?.toString() ?: "")
                            editor.putString(TechnicalAlertMonitorService.KEY_ANGEL_CLIENT_ID, angelMap["clientId"]?.toString() ?: "")
                            editor.putString(TechnicalAlertMonitorService.KEY_ANGEL_PASSWORD, angelMap["password"]?.toString() ?: "")
                            editor.putString(TechnicalAlertMonitorService.KEY_ANGEL_TOTP, angelMap["totpSecret"]?.toString() ?: "")
                            editor.putBoolean(TechnicalAlertMonitorService.KEY_ANGEL_ENABLED, angelMap["isEnabled"] as? Boolean ?: true)
                        }
                        editor.apply()
                        TechnicalAlertMonitorService.startIfNeeded(this)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "consumeNativeAlertUpdates" -> {
                    try {
                        val prefs = getSharedPreferences(TechnicalAlertMonitorService.PREFS_NAME, Context.MODE_PRIVATE)
                        val logsJson = prefs.getString(TechnicalAlertMonitorService.KEY_PENDING_LOGS_JSON, "[]") ?: "[]"
                        val alertsJson = prefs.getString(TechnicalAlertMonitorService.KEY_ALERTS_JSON, "[]") ?: "[]"
                        prefs.edit().remove(TechnicalAlertMonitorService.KEY_PENDING_LOGS_JSON).apply()
                        result.success(mapOf("logsJson" to logsJson, "alertsJson" to alertsJson))
                    } catch (_: Exception) {
                        result.success(null)
                    }
                }
                "isBatteryOptimizationIgnored" -> {
                    val ignored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                        pm?.isIgnoringBatteryOptimizations(packageName) ?: true
                    } else {
                        true
                    }
                    result.success(ignored)
                }
                "requestIgnoreBatteryOptimizations" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            startActivity(intent)
                        } catch (_: Exception) {}
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requiredStoragePermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(
                android.Manifest.permission.READ_MEDIA_IMAGES,
                android.Manifest.permission.READ_MEDIA_VIDEO,
                android.Manifest.permission.READ_MEDIA_AUDIO
            )
        } else {
            arrayOf(
                android.Manifest.permission.READ_EXTERNAL_STORAGE,
                android.Manifest.permission.WRITE_EXTERNAL_STORAGE
            )
        }
    }

    private fun hasStorageAccess(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 33) {
                checkSelfPermission(android.Manifest.permission.READ_MEDIA_IMAGES) == android.content.pm.PackageManager.PERMISSION_GRANTED
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) == android.content.pm.PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun requestStartupPermissions() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), REQ_CODE_STARTUP_PERMS)
        }
    }

    private fun purgeLegacyExternalBackupFiles() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                contentResolver.delete(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
                    arrayOf("progress_plus_vault%")
                )
            } catch (_: Exception) {}
            try {
                contentResolver.delete(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
                    arrayOf("%progress_plus%")
                )
            } catch (_: Exception) {}
        }
        val legacyTargets = listOf(
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Progress Plus"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Progress Plus_progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS), "Progress Plus"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS), "progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Progress Plus"),
            getExternalFilesDir(null)?.let { File(it, "progress_plus.json") },
            getExternalFilesDir(null)?.let { File(it, "Progress Plus") }
        )
        for (target in legacyTargets) {
            try {
                if (target != null && target.exists()) {
                    target.deleteRecursively()
                }
            } catch (_: Exception) {}
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = hasStorageAccess()
        if (requestCode == REQ_CODE_STORAGE_PERM) {
            pendingPermResult?.success(granted)
            pendingPermResult = null
        }
        if (requestCode == REQ_CODE_STARTUP_PERMS || requestCode == REQ_CODE_STORAGE_PERM) {
            try {
                methodChannel?.invokeMethod("onPermissionsUpdated", granted)
            } catch (_: Exception) {}
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_CODE_SAF_PICK_BACKUP) {
            val cb = pendingSafResult
            pendingSafResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: Exception) {}
                try {
                    val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    if (bytes != null) {
                        val decoded = if (isPng(bytes)) decodeJsonFromPng(bytes) else String(bytes, Charsets.UTF_8)
                        cb?.success(decoded)
                        return
                    }
                } catch (_: Exception) {}
            }
            cb?.success(null)
        }
    }

    private fun saveExternalBackupFiles(jsonStr: String): String? {
        var primaryDesc: String? = null
        val jsonBytes = jsonStr.toByteArray(Charsets.UTF_8)
        val pngBytes = encodeJsonIntoPng(jsonStr)

        // 1. Save JSON backup to Downloads/Progress Plus/progress_plus.json (always update ONE single file, no (1), (2)... copies)
        try {
            val dlDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Progress Plus")
            // Clean up any numbered duplicate files like "progress_plus (1).json" on disk if direct file access is permitted
            var directWrote = false
            try {
                if (!dlDir.exists()) dlDir.mkdirs()
                val dupPattern = Regex("""^progress_plus\s*\(\d+\)\.json$""", RegexOption.IGNORE_CASE)
                dlDir.listFiles()?.forEach { f ->
                    if (f.isFile && dupPattern.matches(f.name)) {
                        try { f.delete() } catch (_: Exception) {}
                    }
                }
                val dlFile = File(dlDir, "progress_plus.json")
                dlFile.writeBytes(jsonBytes)
                directWrote = true
                primaryDesc = "Downloads/Progress Plus/progress_plus.json"
            } catch (_: Exception) {
                directWrote = false
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = contentResolver
                val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
                val matchingEntries = mutableListOf<Pair<Uri, String>>()
                resolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME),
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?",
                    arrayOf("progress_plus%.json", "%Progress Plus%"),
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
                )?.use { cursor ->
                    val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                    val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(idCol)
                        val name = cursor.getString(nameCol) ?: ""
                        matchingEntries.add(Pair(ContentUris.withAppendedId(collection, id), name))
                    }
                }

                // Put exact "progress_plus.json" first if present so it's preferred over numbered entries
                val orderedEntries = matchingEntries.sortedBy { if (it.second.equals("progress_plus.json", ignoreCase = true)) 0 else 1 }

                if (directWrote) {
                    // Direct file write already updated progress_plus.json; delete any stale MediaStore duplicate entries owned by this app
                    for ((uri, name) in orderedEntries) {
                        if (!name.equals("progress_plus.json", ignoreCase = true)) {
                            try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                        }
                    }
                } else {
                    var keptUri: Uri? = null
                    var wrote = false
                    for ((uri, _) in orderedEntries) {
                        try {
                            resolver.openOutputStream(uri, "wt")?.use { out ->
                                out.write(jsonBytes)
                                out.flush()
                                wrote = true
                            }
                            if (wrote) {
                                keptUri = uri
                                break
                            }
                        } catch (_: Exception) {
                            wrote = false
                        }
                    }

                    // Delete all OTHER owned duplicate entries so only ONE file remains and keeps getting updated in place
                    if (keptUri != null) {
                        for ((uri, _) in orderedEntries) {
                            if (uri != keptUri) {
                                try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                            }
                        }
                    }

                    if (!wrote) {
                        val values = ContentValues().apply {
                            put(MediaStore.MediaColumns.DISPLAY_NAME, "progress_plus.json")
                            put(MediaStore.MediaColumns.MIME_TYPE, "application/json")
                            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Progress Plus")
                        }
                        val newUri = resolver.insert(collection, values)
                        if (newUri != null) {
                            resolver.openOutputStream(newUri, "w")?.use { out ->
                                out.write(jsonBytes)
                                out.flush()
                                wrote = true
                            }
                        }
                    }
                    if (wrote) primaryDesc = "Downloads/Progress Plus/progress_plus.json"
                }
            }
        } catch (_: Exception) {}

        // 2. Save Cross-Uninstall Persistent Vault PNG in Pictures/Progress Plus/ via MediaStore.Images
        //    (Always reuse and overwrite ONE owned vault image and remove any extra owned duplicates)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = contentResolver
                val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                var existingUri: Uri? = null
                val matchingPngs = mutableListOf<Uri>()
                resolver.query(
                    collection,
                    arrayOf(MediaStore.Images.Media._ID),
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?",
                    arrayOf("progress_plus_vault%", "%Progress Plus%"),
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
                )?.use { cursor ->
                    val idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                    while (cursor.moveToNext()) {
                        matchingPngs.add(ContentUris.withAppendedId(collection, cursor.getLong(idCol)))
                    }
                }

                for (candidate in matchingPngs) {
                    try {
                        resolver.openOutputStream(candidate, "wt")?.use { out ->
                            out.write(pngBytes)
                            out.flush()
                        }
                        existingUri = candidate
                        break
                    } catch (_: Exception) {}
                }

                if (existingUri != null) {
                    for (otherUri in matchingPngs) {
                        if (otherUri != existingUri) {
                            try { resolver.delete(otherUri, null, null) } catch (_: Exception) {}
                        }
                    }
                }

                if (existingUri == null) {
                    val values = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, "progress_plus_vault.png")
                        put(MediaStore.MediaColumns.MIME_TYPE, "image/png")
                        put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Progress Plus")
                    }
                    val newUri = resolver.insert(collection, values)
                    if (newUri != null) {
                        resolver.openOutputStream(newUri, "w")?.use { out ->
                            out.write(pngBytes)
                            out.flush()
                        }
                    }
                }
                primaryDesc = primaryDesc ?: "Device Storage Vault"
            } else {
                val picDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Progress Plus")
                if (!picDir.exists()) picDir.mkdirs()
                val picFile = File(picDir, "progress_plus_vault.png")
                picFile.writeBytes(pngBytes)
                primaryDesc = primaryDesc ?: "Device Storage Vault"
            }
        } catch (_: Exception) {}

        // 3. Also write app-external copy as fallback
        try {
            val extDir = getExternalFilesDir(null)
            if (extDir != null) {
                val appBackup = File(extDir, "progress_plus.json")
                appBackup.writeBytes(jsonBytes)
                primaryDesc = primaryDesc ?: appBackup.absolutePath
            }
        } catch (_: Exception) {}

        return primaryDesc
    }

    private fun readAllExternalBackupsNative(): List<Map<String, String>> {
        val results = mutableListOf<Map<String, String>>()

        // 1. Read PNG Vault backups from MediaStore.Images (survives uninstall & reinstall on Android 10-15!)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val resolver = contentResolver
                val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                resolver.query(
                    collection,
                    arrayOf(MediaStore.Images.Media._ID, MediaStore.MediaColumns.DISPLAY_NAME),
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
                    arrayOf("progress_plus_vault%"),
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
                )?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID))
                        val uri = ContentUris.withAppendedId(collection, id)
                        try {
                            val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
                            if (bytes != null) {
                                val json = decodeJsonFromPng(bytes)
                                if (!json.isNullOrBlank()) {
                                    results.add(mapOf("source" to "Device Backup Vault", "json" to json))
                                }
                            }
                        } catch (_: Exception) {}
                    }
                }
            } catch (_: Exception) {}

            // 2. Read Downloads JSON via MediaStore.Downloads
            try {
                val resolver = contentResolver
                val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
                resolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME),
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
                    arrayOf("%progress_plus%"),
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
                )?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                        val uri = ContentUris.withAppendedId(collection, id)
                        try {
                            val json = resolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) }
                            if (!json.isNullOrBlank() && json.trimStart().startsWith("{")) {
                                results.add(mapOf("source" to "Downloads/Progress Plus/progress_plus.json", "json" to json))
                            }
                        } catch (_: Exception) {}
                    }
                }
            } catch (_: Exception) {}
        }

        // 3. Fallback direct paths (Android <= 10 or legacy folders)
        val directPaths = listOf(
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Progress Plus/progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Progress Plus_progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS), "Progress Plus/progress_plus.json"),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Progress Plus/progress_plus_vault.png")
        )
        for (file in directPaths) {
            try {
                if (file.exists() && file.canRead()) {
                    val bytes = file.readBytes()
                    val json = if (file.name.endsWith(".png", ignoreCase = true)) {
                        decodeJsonFromPng(bytes)
                    } else {
                        String(bytes, Charsets.UTF_8)
                    }
                    if (!json.isNullOrBlank() && json.trimStart().startsWith("{")) {
                        results.add(mapOf("source" to file.absolutePath, "json" to json))
                    }
                }
            } catch (_: Exception) {}
        }

        return results
    }

    // Minimal valid 1x1 RGBA PNG + standard iTXt chunk containing Progress Plus JSON backup
    private fun encodeJsonIntoPng(jsonStr: String): ByteArray {
        val out = ByteArrayOutputStream()
        // PNG Signature
        out.write(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))

        // IHDR: 1x1, 8-bit RGBA
        val ihdrData = byteArrayOf(
            0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00
        )
        writePngChunk(out, "IHDR", ihdrData)

        // IDAT: 1x1 teal pixel zlib-compressed
        val idatData = byteArrayOf(
            0x78, 0x9C.toByte(), 0x63, 0x60, 0x94.toByte(), 0x8F.toByte(), 0xF8.toByte(),
            0x0F, 0x00, 0x02, 0x9D.toByte(), 0x01, 0x26
        )
        writePngChunk(out, "IDAT", idatData)

        // iTXt chunk: keyword="ProgressPlusBackup\0", compFlag=0, compMethod=0, lang="\0", transKeyword="\0", text=UTF-8 JSON
        val itxtOut = ByteArrayOutputStream()
        itxtOut.write("ProgressPlusBackup".toByteArray(Charsets.US_ASCII))
        itxtOut.write(0) // null terminator after keyword
        itxtOut.write(0) // compression flag = 0
        itxtOut.write(0) // compression method = 0
        itxtOut.write(0) // empty language tag + null
        itxtOut.write(0) // empty translated keyword + null
        itxtOut.write(jsonStr.toByteArray(Charsets.UTF_8))
        writePngChunk(out, "iTXt", itxtOut.toByteArray())

        // IEND
        writePngChunk(out, "IEND", ByteArray(0))
        return out.toByteArray()
    }

    private fun writePngChunk(out: ByteArrayOutputStream, type: String, data: ByteArray) {
        val dos = DataOutputStream(out)
        val typeBytes = type.toByteArray(Charsets.US_ASCII)
        dos.writeInt(data.size)
        dos.write(typeBytes)
        dos.write(data)
        val crc = CRC32()
        crc.update(typeBytes)
        crc.update(data)
        dos.writeInt(crc.value.toInt())
    }

    private fun isPng(bytes: ByteArray): Boolean {
        if (bytes.size < 8) return false
        val sig = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        for (i in sig.indices) {
            if (bytes[i] != sig[i]) return false
        }
        return true
    }

    private fun decodeJsonFromPng(bytes: ByteArray): String? {
        if (!isPng(bytes)) return null
        val dis = DataInputStream(bytes.inputStream())
        dis.skipBytes(8) // skip PNG signature
        val keywordPrefix = "ProgressPlusBackup\u0000".toByteArray(Charsets.US_ASCII)
        while (dis.available() >= 12) {
            val length = dis.readInt()
            if (length < 0 || length > dis.available()) break
            val typeBytes = ByteArray(4)
            dis.readFully(typeBytes)
            val type = String(typeBytes, Charsets.US_ASCII)
            val data = ByteArray(length)
            if (length > 0) dis.readFully(data)
            dis.readInt() // skip CRC

            if (type == "iTXt" && data.size > keywordPrefix.size + 4) {
                var match = true
                for (i in keywordPrefix.indices) {
                    if (data[i] != keywordPrefix[i]) {
                        match = false
                        break
                    }
                }
                if (match) {
                    val startIdx = keywordPrefix.size + 4 // skip compFlag, compMethod, langNull, transNull
                    if (startIdx < data.size) {
                        return String(data, startIdx, data.size - startIdx, Charsets.UTF_8)
                    }
                }
            }
            if (type == "IEND") break
        }
        return null
    }

    private fun ensureAlertNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val audioAttributes = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .build()

            val channel = NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                "Stock News & Portfolio Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                this.description = "High priority market and stock notifications with alert tone"
                enableLights(true)
                enableVibration(true)
                setSound(soundUri, audioAttributes)
            }
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun showSystemNotification(
        title: String,
        body: String,
        newsDescription: String?,
        url: String?,
        source: String?,
        notificationId: Int,
        symbol: String? = null,
        exchange: String = "NSE",
        timeframe: String = "m1"
    ) {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        ensureAlertNotificationChannel()

        // Prioritize opening Stock Pro Chart directly when alert carries a symbol
        val contentIntent: PendingIntent = if (!symbol.isNullOrBlank()) {
            val chartIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_OPEN_CHART_SYMBOL, symbol.trim().uppercase())
                putExtra(EXTRA_OPEN_CHART_EXCHANGE, exchange.trim().uppercase())
                putExtra(EXTRA_OPEN_CHART_TIMEFRAME, timeframe.trim())
            }
            PendingIntent.getActivity(
                this,
                notificationId,
                chartIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
        } else if (!url.isNullOrBlank()) {
            val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            PendingIntent.getActivity(
                this,
                notificationId,
                browserIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
        } else {
            val mainIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            PendingIntent.getActivity(
                this,
                0,
                mainIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
        }

        val statIcon = applicationContext.resources.getIdentifier("ic_stat_pv", "drawable", packageName)
        val smallIcon = if (statIcon != 0) statIcon else applicationContext.resources.getIdentifier("ic_launcher", "mipmap", packageName)
        val iconRes = if (smallIcon != 0) smallIcon else android.R.drawable.ic_dialog_info

        val alertGroupKey = "progress_view_alerts_group"
        val isAlertNotif = !symbol.isNullOrBlank()

        // Keep TradingView alert notifications crisp with only "Progress View" label (never append extra source strings)
        val detailedText = if (!isAlertNotif && !newsDescription.isNullOrBlank() && newsDescription != body) {
            "$body\n\n$newsDescription"
        } else {
            body
        }

        val bigTextStyle = NotificationCompat.BigTextStyle()
            .setBigContentTitle(title)
            .bigText(detailedText)
        if (!isAlertNotif && !source.isNullOrBlank()) {
            bigTextStyle.setSummaryText(source)
        }

        val notificationBuilder = NotificationCompat.Builder(this, NOTIFICATION_CHANNEL_ID)
            .setSmallIcon(iconRes)
            .setColor(0xFF16A34A.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(bigTextStyle)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setSound(soundUri)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)

        if (isAlertNotif) {
            notificationBuilder.setGroup(alertGroupKey)
        }

        if (!url.isNullOrBlank()) {
            val browserPi = PendingIntent.getActivity(
                this,
                notificationId + 50000,
                Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            notificationBuilder.addAction(
                android.R.drawable.ic_menu_view,
                "Read Full News",
                browserPi
            )
        }

        notificationManager.notify(notificationId, notificationBuilder.build())

        if (isAlertNotif) {
            val summary = NotificationCompat.Builder(this, NOTIFICATION_CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(0xFF16A34A.toInt())
                .setContentTitle("Progress View")
                .setContentText(body)
                .setStyle(NotificationCompat.InboxStyle())
                .setGroup(alertGroupKey)
                .setGroupSummary(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setAutoCancel(true)
                .build()
            notificationManager.notify(91000, summary)
        }
    }
}
