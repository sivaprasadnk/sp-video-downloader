package dev.sivaprasadnk.universal_video_downloader_mobile

import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

object BackgroundDownloadEngine {
    const val ACTION_CANCEL_DOWNLOAD =
        "dev.sivaprasadnk.universal_video_downloader_mobile.CANCEL_DOWNLOAD"
    const val ACTION_OPEN_SAVED_RECORD =
        "dev.sivaprasadnk.universal_video_downloader_mobile.OPEN_SAVED_RECORD"
    const val EXTRA_SAVED_RECORD_ID = "saved_record_id"

    private const val PREFS_DM_JOBS = "sp_bg_dm_jobs"
    private const val CHANNEL_PROGRESS_ID = "sp_video_dl_progress"
    private const val CHANNEL_COMPLETE_ID = "sp_video_dl_complete"
    private const val NOTIF_ID_PROGRESS = 5201

    private const val BROWSER_USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newCachedThreadPool()
    private val dmFinalizeLock = Any()
    private val activePolledDmIds = ConcurrentHashMap.newKeySet<Long>()

    @Volatile
    private var currentActiveState: Map<String, Any?>? = null

    @Volatile
    private var activeDownloadManagerId: Long? = null

    @Volatile
    private var eventListener: ((Map<String, Any?>) -> Unit)? = null

    @Volatile
    private var cancelRequested: Boolean = false

    @Volatile
    private var activeHttpConnection: HttpURLConnection? = null

    fun setEventListener(listener: ((Map<String, Any?>) -> Unit)?) {
        eventListener = listener
    }

    fun getOrRecoverActiveState(context: Context): Map<String, Any?>? {
        val current = currentActiveState
        if (current != null) return current

        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
        val allEntries = prefs.all
        if (allEntries.isEmpty()) return null

        val dm = appCtx.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager ?: return null
        for ((key, rawVal) in allEntries) {
            if (!key.startsWith("dm_job_")) continue
            val dmId = key.removePrefix("dm_job_").toLongOrNull() ?: continue
            val jobObj = try {
                JSONObject(rawVal as? String ?: continue)
            } catch (_: Exception) {
                continue
            }
            val payload = jobObj.optJSONObject("payload") ?: continue
            val query = DownloadManager.Query().setFilterById(dmId)
            dm.query(query)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val status = cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
                    val downloaded = cursor.getLong(
                        cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                    )
                    val total = cursor.getLong(
                        cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                    )
                    when (status) {
                        DownloadManager.STATUS_PENDING,
                        DownloadManager.STATUS_RUNNING,
                        DownloadManager.STATUS_PAUSED -> {
                            activeDownloadManagerId = dmId
                            startPollingDownloadManagerJob(appCtx, dmId, payload)
                            val mediaId = payload.optString("mediaId", "media")
                            val streamId = payload.optString("streamId", "stream")
                            val streamLabel = payload.optString("streamLabel", "Video")
                            val qualityLabel = payload.optString("qualityLabel", "HD")
                            val state = mapOf<String, Any?>(
                                "mediaId" to mediaId,
                                "streamId" to streamId,
                                "streamLabel" to "$streamLabel ($qualityLabel)",
                                "phase" to if (downloaded > 0L) "downloading" else "connecting",
                                "receivedBytes" to downloaded.coerceAtLeast(0L),
                                "totalBytes" to total.coerceAtLeast(0L),
                                "stagePrefix" to null
                            )
                            currentActiveState = state
                            return state
                        }
                        DownloadManager.STATUS_SUCCESSFUL -> {
                            workerExecutor.execute {
                                finalizeDownloadManagerJobOnce(appCtx, dmId)
                            }
                        }
                        DownloadManager.STATUS_FAILED -> {
                            prefs.edit().remove(key).apply()
                        }
                    }
                } else {
                    prefs.edit().remove(key).apply()
                }
            }
        }
        return null
    }

    fun startDownload(context: Context, payloadJson: String) {
        val appCtx = context.applicationContext
        ensureNotificationChannels(appCtx)
        val payload = JSONObject(payloadJson)

        cancelRequested = false
        val pairedObj = payload.optJSONObject("pairedAudio")
        val downloadUrl = payload.optString("downloadUrl", "")
        val ytVideoId = payload.optString("ytVideoId", "").ifBlank { null }
        val host = try {
            URI(downloadUrl).host?.lowercase() ?: ""
        } catch (_: Exception) {
            ""
        }
        val isYouTubeRange = !ytVideoId.isNullOrBlank() || host.endsWith("googlevideo.com")

        // Use Android OS system DownloadManager for single-stream HTTP/HTTPS downloads
        // (runs in Android's system download daemon with OS notification tray progress even if app is killed!).
        // Use direct chunked Range + MediaMuxer + NotificationManager worker for YouTube Range / paired HD streams.
        if (pairedObj == null && !isYouTubeRange) {
            workerExecutor.execute {
                enqueueSystemDownloadManagerJob(appCtx, payload)
            }
        } else {
            workerExecutor.execute {
                executeDirectChunkedOrMuxedJob(appCtx, payload)
            }
        }
    }

    fun requestCancel(context: Context) {
        val appCtx = context.applicationContext
        cancelRequested = true

        val dmId = activeDownloadManagerId
        if (dmId != null) {
            activeDownloadManagerId = null
            val prefs = appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
            val rawJob = prefs.getString("dm_job_$dmId", null)
            prefs.edit().remove("dm_job_$dmId").apply()
            try {
                val dm = appCtx.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
                dm?.remove(dmId)
            } catch (_: Exception) {
            }
            if (rawJob != null) {
                try {
                    val jobObj = JSONObject(rawJob)
                    val destPath = jobObj.optString("destPath", "")
                    if (destPath.isNotEmpty()) {
                        safeDelete(File(destPath))
                    }
                    val payload = jobObj.optJSONObject("payload")
                    if (payload != null) {
                        dispatchEvent(
                            mapOf(
                                "mediaId" to payload.optString("mediaId", ""),
                                "streamId" to payload.optString("streamId", ""),
                                "streamLabel" to "${payload.optString("streamLabel", "Video")} (${payload.optString("qualityLabel", "HD")})",
                                "phase" to "cancelled"
                            )
                        )
                    }
                } catch (_: Exception) {
                }
            }
        }

        val conn = activeHttpConnection
        if (conn != null) {
            workerExecutor.execute {
                try {
                    conn.disconnect()
                } catch (_: Exception) {
                }
            }
        }
        clearProgressNotification(appCtx)
    }

    private fun dispatchEvent(event: Map<String, Any?>) {
        val phase = event["phase"] as? String
        if (phase == "connecting" ||
            phase == "downloading" ||
            phase == "merging" ||
            phase == "saving"
        ) {
            currentActiveState = event
        } else {
            currentActiveState = null
        }

        mainHandler.post {
            eventListener?.invoke(event)
        }
    }

    internal fun ensureNotificationChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val progressChannel = NotificationChannel(
            CHANNEL_PROGRESS_ID,
            "Active Video Downloads",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Shows live download progress percent while saving videos"
            setShowBadge(false)
        }

        val completeChannel = NotificationChannel(
            CHANNEL_COMPLETE_ID,
            "Completed Video Downloads",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Notifies when background video downloads finish so you can tap to open"
            setShowBadge(true)
        }

        nm.createNotificationChannel(progressChannel)
        nm.createNotificationChannel(completeChannel)
    }

    private fun clearProgressNotification(context: Context) {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(NOTIF_ID_PROGRESS)
        } catch (_: Exception) {
        }
    }

    // -------------------------------------------------------------------------
    // Mode A: Android System DownloadManager (Zero-FGS, survives app kill)
    // -------------------------------------------------------------------------

    private data class ResolvedHttpTarget(
        val finalUrl: String,
        val headers: Map<String, String>,
        val estimatedTotal: Long,
    )

    private fun resolveDirectUrlAndValidate(
        initialUrl: String,
        isVideo: Boolean,
        isAudio: Boolean,
        extraHeaders: Map<String, String>,
    ): ResolvedHttpTarget {
        val host = try {
            URI(initialUrl).host?.lowercase() ?: ""
        } catch (_: Exception) {
            ""
        }
        val wantsReferer = host.contains("instagram") ||
            host.contains("cdninstagram") ||
            host.contains("fbcdn") ||
            host.contains("facebook")

        fun probe(includeReferer: Boolean): Pair<Int, ResolvedHttpTarget?> {
            var currentUrl = initialUrl
            for (hop in 0 until 6) {
                if (cancelRequested) throw DownloadCancelledException()
                val reqHeaders = LinkedHashMap<String, String>().apply {
                    put("User-Agent", BROWSER_USER_AGENT)
                    put("Accept", "*/*")
                    putAll(extraHeaders)
                    if (includeReferer) {
                        if (host.contains("instagram") || host.contains("cdninstagram")) {
                            put("Referer", "https://www.instagram.com/")
                        } else if (host.contains("fbcdn") || host.contains("facebook")) {
                            put("Referer", "https://www.facebook.com/")
                        }
                    }
                }

                val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    instanceFollowRedirects = false
                    connectTimeout = 15_000
                    readTimeout = 15_000
                    for ((k, v) in reqHeaders) {
                        setRequestProperty(k, v)
                    }
                    setRequestProperty("Range", "bytes=0-31")
                }
                try {
                    val code = conn.responseCode
                    if (code in 300..399) {
                        val loc = conn.getHeaderField("Location")
                        if (!loc.isNullOrBlank()) {
                            currentUrl = URL(URL(currentUrl), loc).toString()
                            continue
                        }
                    }
                    if (code == 403) {
                        return code to null
                    }
                    if (code !in 200..299) {
                        throw IOException("HTTP $code while connecting to stream.")
                    }
                    val contentType = (conn.contentType ?: "").lowercase()
                    if (isVideo || isAudio) {
                        if (contentType.contains("text/html")) {
                            throw IOException("Stream URL returned an HTML page instead of a video stream.")
                        }
                        if (contentType.startsWith("text/") ||
                            contentType.startsWith("image/") ||
                            contentType.contains("json") ||
                            contentType.contains("xml")
                        ) {
                            throw IOException("Stream URL returned unexpected content type ($contentType).")
                        }
                    }
                    var totalLen = 0L
                    val cr = conn.getHeaderField("Content-Range")
                    if (!cr.isNullOrBlank()) {
                        val slash = cr.lastIndexOf('/')
                        if (slash >= 0) {
                            totalLen = cr.substring(slash + 1).trim().toLongOrNull() ?: 0L
                        }
                    }
                    if (totalLen <= 0L && code == 200) {
                        totalLen = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            conn.contentLengthLong
                        } else {
                            conn.contentLength.toLong()
                        }
                    }
                    return code to ResolvedHttpTarget(
                        finalUrl = currentUrl,
                        headers = reqHeaders,
                        estimatedTotal = totalLen.coerceAtLeast(0L)
                    )
                } finally {
                    try {
                        conn.disconnect()
                    } catch (_: Exception) {
                    }
                }
            }
            throw IOException("Too many redirects while resolving stream URL.")
        }

        val (firstCode, firstTarget) = probe(includeReferer = wantsReferer)
        if (firstTarget != null) return firstTarget
        if (firstCode == 403 && wantsReferer) {
            val (_, retryTarget) = probe(includeReferer = false)
            if (retryTarget != null) return retryTarget
        }
        throw IOException("HTTP $firstCode while connecting to stream.")
    }

    private fun enqueueSystemDownloadManagerJob(appCtx: Context, payload: JSONObject) {
        val mediaId = payload.optString("mediaId", "media")
        val title = payload.optString("title", "Saved Video").ifBlank { "Saved Video" }
        val streamId = payload.optString("streamId", "stream")
        val streamLabel = payload.optString("streamLabel", "Video")
        val qualityLabel = payload.optString("qualityLabel", "HD")
        val container = payload.optString("container", "mp4").lowercase().replace(".", "")
        val category = payload.optString("category", "videoWithAudio")
        val isVideo = category == "videoWithAudio"
        val isAudio = category == "audioOnly"
        val downloadUrl = payload.optString("downloadUrl", "")
        val extraHeaders = jsonObjectToStringMap(payload.optJSONObject("requestHeaders"))

        dispatchEvent(
            mapOf(
                "mediaId" to mediaId,
                "streamId" to streamId,
                "streamLabel" to "$streamLabel ($qualityLabel)",
                "phase" to "connecting",
                "receivedBytes" to 0L,
                "totalBytes" to payload.optLong("estimatedSizeBytes", 0L),
                "stagePrefix" to null
            )
        )

        try {
            val resolved = resolveDirectUrlAndValidate(
                initialUrl = downloadUrl,
                isVideo = isVideo,
                isAudio = isAudio,
                extraHeaders = extraHeaders
            )
            if (cancelRequested) throw DownloadCancelledException()

            val dm = appCtx.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
                ?: throw IOException("Android DownloadManager unavailable.")

            val extDownloadsDir = appCtx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                ?: throw IOException("External storage unavailable.")
            if (!extDownloadsDir.exists()) extDownloadsDir.mkdirs()

            val ts = System.currentTimeMillis()
            val tempSubName = "sp_dm_${ts}_${NativeMediaProcessor.sanitizeCacheId(streamId)}.$container"
            val destFile = File(extDownloadsDir, tempSubName)
            if (destFile.exists()) destFile.delete()

            val req = DownloadManager.Request(Uri.parse(resolved.finalUrl)).apply {
                setTitle("$title ($qualityLabel)")
                setDescription("SP Video Downloader")
                setMimeType(NativeMediaProcessor.mimeTypeForExt(container))
                // VISIBILITY_VISIBLE shows live OS progress bar (%) while downloading and clears automatically
                // when finished so our custom "Tap to open & play" notification takes over cleanly!
                setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
                setAllowedOverMetered(true)
                setAllowedOverRoaming(true)
                for ((k, v) in resolved.headers) {
                    addRequestHeader(k, v)
                }
                setDestinationInExternalFilesDir(
                    appCtx,
                    Environment.DIRECTORY_DOWNLOADS,
                    tempSubName
                )
            }

            if (resolved.estimatedTotal > 0L && payload.optLong("estimatedSizeBytes", 0L) <= 0L) {
                payload.put("estimatedSizeBytes", resolved.estimatedTotal)
            }

            val dmId = dm.enqueue(req)
            activeDownloadManagerId = dmId

            val jobRecord = JSONObject().apply {
                put("dmId", dmId)
                put("destPath", destFile.absolutePath)
                put("enqueuedAtMs", ts)
                put("payload", payload)
            }
            appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
                .edit()
                .putString("dm_job_$dmId", jobRecord.toString())
                .apply()

            startPollingDownloadManagerJob(appCtx, dmId, payload)
        } catch (_: DownloadCancelledException) {
            dispatchEvent(
                mapOf(
                    "mediaId" to mediaId,
                    "streamId" to streamId,
                    "streamLabel" to "$streamLabel ($qualityLabel)",
                    "phase" to "cancelled"
                )
            )
        } catch (e: Exception) {
            // Fallback to direct HTTP worker if DownloadManager rejects a custom URI/scheme
            val msg = e.message ?: "Download failed."
            if (msg.contains("HTML page") || msg.contains("HTTP ") || msg.contains("unexpected content type")) {
                postFailureNotification(appCtx, title = title, errorMessage = msg)
                dispatchEvent(
                    mapOf(
                        "mediaId" to mediaId,
                        "streamId" to streamId,
                        "streamLabel" to "$streamLabel ($qualityLabel)",
                        "phase" to "failed",
                        "error" to "Download failed: $msg"
                    )
                )
            } else {
                executeDirectChunkedOrMuxedJob(appCtx, payload)
            }
        }
    }

    private fun startPollingDownloadManagerJob(
        appCtx: Context,
        dmId: Long,
        payload: JSONObject,
    ) {
        if (!activePolledDmIds.add(dmId)) return
        workerExecutor.execute {
            val dm = appCtx.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
            val mediaId = payload.optString("mediaId", "media")
            val streamId = payload.optString("streamId", "stream")
            val streamLabel = payload.optString("streamLabel", "Video")
            val qualityLabel = payload.optString("qualityLabel", "HD")
            val fallbackTotal = payload.optLong("estimatedSizeBytes", 0L)

            try {
                while (!cancelRequested && activeDownloadManagerId == dmId && dm != null) {
                    val query = DownloadManager.Query().setFilterById(dmId)
                    var done = false
                    dm.query(query)?.use { cursor: Cursor ->
                        if (!cursor.moveToFirst()) {
                            // Removed/cancelled externally (e.g., user tapped Cancel in Android system notification)
                            val prefs = appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
                            if (prefs.contains("dm_job_$dmId")) {
                                prefs.edit().remove("dm_job_$dmId").apply()
                                activeDownloadManagerId = null
                                dispatchEvent(
                                    mapOf(
                                        "mediaId" to mediaId,
                                        "streamId" to streamId,
                                        "streamLabel" to "$streamLabel ($qualityLabel)",
                                        "phase" to "cancelled"
                                    )
                                )
                            }
                            done = true
                            return@use
                        }

                        val status = cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
                        val downloaded = cursor.getLong(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                        ).coerceAtLeast(0L)
                        val rawTotal = cursor.getLong(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                        )
                        val effectiveTotal = if (rawTotal > 0L) rawTotal else fallbackTotal

                        when (status) {
                            DownloadManager.STATUS_PENDING -> {
                                dispatchEvent(
                                    mapOf(
                                        "mediaId" to mediaId,
                                        "streamId" to streamId,
                                        "streamLabel" to "$streamLabel ($qualityLabel)",
                                        "phase" to "connecting",
                                        "receivedBytes" to 0L,
                                        "totalBytes" to effectiveTotal
                                    )
                                )
                            }
                            DownloadManager.STATUS_RUNNING,
                            DownloadManager.STATUS_PAUSED -> {
                                dispatchEvent(
                                    mapOf(
                                        "mediaId" to mediaId,
                                        "streamId" to streamId,
                                        "streamLabel" to "$streamLabel ($qualityLabel)",
                                        "phase" to "downloading",
                                        "receivedBytes" to downloaded,
                                        "totalBytes" to effectiveTotal
                                    )
                                )
                            }
                            DownloadManager.STATUS_SUCCESSFUL -> {
                                finalizeDownloadManagerJobOnce(appCtx, dmId)
                                done = true
                            }
                            DownloadManager.STATUS_FAILED -> {
                                val reason = cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))
                                finalizeDownloadManagerFailureOnce(appCtx, dmId, "HTTP/Network error ($reason)")
                                done = true
                            }
                        }
                    }
                    if (done) break
                    Thread.sleep(250L)
                }
            } catch (_: InterruptedException) {
            } catch (_: Exception) {
            } finally {
                activePolledDmIds.remove(dmId)
            }
        }
    }

    internal fun handleSystemDownloadCompleteBroadcast(context: Context, dmId: Long) {
        if (dmId <= 0L) return
        val appCtx = context.applicationContext
        ensureNotificationChannels(appCtx)
        val dm = appCtx.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager ?: return
        val query = DownloadManager.Query().setFilterById(dmId)
        dm.query(query)?.use { cursor ->
            if (!cursor.moveToFirst()) return
            val status = cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
            if (status == DownloadManager.STATUS_SUCCESSFUL) {
                finalizeDownloadManagerJobOnce(appCtx, dmId)
            } else if (status == DownloadManager.STATUS_FAILED) {
                val reason = cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))
                finalizeDownloadManagerFailureOnce(appCtx, dmId, "HTTP/Network error ($reason)")
            }
        }
    }

    private fun finalizeDownloadManagerFailureOnce(appCtx: Context, dmId: Long, reasonMsg: String) {
        val jobObj: JSONObject = synchronized(dmFinalizeLock) {
            val prefs = appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
            val raw = prefs.getString("dm_job_$dmId", null) ?: return
            prefs.edit().remove("dm_job_$dmId").apply()
            if (activeDownloadManagerId == dmId) {
                activeDownloadManagerId = null
            }
            JSONObject(raw)
        }

        val destPath = jobObj.optString("destPath", "")
        if (destPath.isNotEmpty()) safeDelete(File(destPath))
        val payload = jobObj.optJSONObject("payload") ?: return
        val title = payload.optString("title", "Saved Video").ifBlank { "Saved Video" }
        val mediaId = payload.optString("mediaId", "media")
        val streamId = payload.optString("streamId", "stream")
        val streamLabel = payload.optString("streamLabel", "Video")
        val qualityLabel = payload.optString("qualityLabel", "HD")

        postFailureNotification(appCtx, title = title, errorMessage = reasonMsg)
        dispatchEvent(
            mapOf(
                "mediaId" to mediaId,
                "streamId" to streamId,
                "streamLabel" to "$streamLabel ($qualityLabel)",
                "phase" to "failed",
                "error" to "Download failed: $reasonMsg"
            )
        )
    }

    private fun finalizeDownloadManagerJobOnce(appCtx: Context, dmId: Long) {
        val jobObj: JSONObject = synchronized(dmFinalizeLock) {
            val prefs = appCtx.getSharedPreferences(PREFS_DM_JOBS, Context.MODE_PRIVATE)
            val raw = prefs.getString("dm_job_$dmId", null) ?: return
            prefs.edit().remove("dm_job_$dmId").apply()
            if (activeDownloadManagerId == dmId) {
                activeDownloadManagerId = null
            }
            JSONObject(raw)
        }

        val destFile = File(jobObj.optString("destPath", ""))
        val payload = jobObj.optJSONObject("payload") ?: return
        val mediaId = payload.optString("mediaId", "media")
        val streamId = payload.optString("streamId", "stream")
        val streamLabel = payload.optString("streamLabel", "Video")
        val qualityLabel = payload.optString("qualityLabel", "HD")
        val title = payload.optString("title", "Saved Video").ifBlank { "Saved Video" }
        val container = payload.optString("container", "mp4").lowercase().replace(".", "")
        val category = payload.optString("category", "videoWithAudio")
        val isVideo = category == "videoWithAudio"

        try {
            if (!destFile.exists() || destFile.length() <= 0L) {
                throw IOException("Downloaded file was empty (0 bytes).")
            }
            if (isVideo) {
                val header = ByteArray(32)
                val readLen = FileInputStream(destFile).use { it.read(header) }
                if (!isValidVideoHeader(header, readLen, container)) {
                    throw IOException("Downloaded file is not a valid video container.")
                }
            }

            dispatchEvent(
                mapOf(
                    "mediaId" to mediaId,
                    "streamId" to streamId,
                    "streamLabel" to "$streamLabel ($qualityLabel)",
                    "phase" to "saving",
                    "receivedBytes" to destFile.length(),
                    "totalBytes" to destFile.length()
                )
            )

            persistCompletedFileAndNotify(appCtx, destFile, payload)
        } catch (e: Exception) {
            safeDelete(destFile)
            val errMsg = e.message ?: "Could not save downloaded file."
            postFailureNotification(appCtx, title = title, errorMessage = errMsg)
            dispatchEvent(
                mapOf(
                    "mediaId" to mediaId,
                    "streamId" to streamId,
                    "streamLabel" to "$streamLabel ($qualityLabel)",
                    "phase" to "failed",
                    "error" to "Download failed: $errMsg"
                )
            )
        }
    }

    // -------------------------------------------------------------------------
    // Mode B: Direct Chunked Range / MediaMuxer Worker + NotificationManager (%)
    // -------------------------------------------------------------------------

    private fun executeDirectChunkedOrMuxedJob(appCtx: Context, payload: JSONObject) {
        var wakeLock: PowerManager.WakeLock? = null
        try {
            val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = pm?.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "SPVideoDownloader::MediaDownloadWakeLock"
            )?.apply {
                setReferenceCounted(false)
                acquire(45 * 60 * 1000L)
            }
        } catch (_: Exception) {
        }

        val mediaId = payload.optString("mediaId", "media")
        val title = payload.optString("title", "Saved Video").ifBlank { "Saved Video" }
        val streamId = payload.optString("streamId", "stream")
        val streamLabel = payload.optString("streamLabel", "Video")
        val qualityLabel = payload.optString("qualityLabel", "HD")
        val container = payload.optString("container", "mp4").lowercase().replace(".", "")
        val category = payload.optString("category", "videoWithAudio")
        val isVideo = category == "videoWithAudio"
        val isAudio = category == "audioOnly"
        val downloadUrl = payload.optString("downloadUrl", "")
        val estimatedSizeBytes = payload.optLong("estimatedSizeBytes", 0L)
        val ytVideoId = payload.optString("ytVideoId", "").ifBlank { null }
        val ytStreamTag = if (payload.has("ytStreamTag") && !payload.isNull("ytStreamTag")) {
            payload.optInt("ytStreamTag", -1).takeIf { it > 0 }
        } else {
            null
        }
        val durationSeconds = payload.optInt("durationSeconds", 0)
        val requestHeaders = jsonObjectToStringMap(payload.optJSONObject("requestHeaders"))
        val pairedObj = payload.optJSONObject("pairedAudio")

        val tempWorkDirPath = payload.optString("tempWorkDirPath", "").ifBlank {
            File(appCtx.cacheDir, "omnisave_work").absolutePath
        }
        val workDir = File(tempWorkDirPath).apply { if (!exists()) mkdirs() }
        val ts = System.currentTimeMillis()

        val tempFinalFile = File(workDir, "bg_temp_$ts.$container")
        var tempVideoFile: File? = null
        var tempAudioFile: File? = null

        var lastNotifMs = 0L
        var lastNotifPct = -1
        var lastUiMs = 0L

        fun emitState(
            phase: String,
            received: Long = 0L,
            total: Long = 0L,
            stagePrefix: String? = null,
            force: Boolean = false,
        ) {
            val now = System.currentTimeMillis()
            val pct = if (total > 0L) ((received * 100L) / total).toInt().coerceIn(0, 100) else -1

            if (force || (now - lastUiMs) >= 120L || pct == 100) {
                lastUiMs = now
                dispatchEvent(
                    mapOf(
                        "mediaId" to mediaId,
                        "streamId" to streamId,
                        "streamLabel" to "$streamLabel ($qualityLabel)",
                        "phase" to phase,
                        "receivedBytes" to received,
                        "totalBytes" to total,
                        "stagePrefix" to stagePrefix
                    )
                )
            }

            if (force ||
                (pct != lastNotifPct && (now - lastNotifMs) >= 250L) ||
                (now - lastNotifMs) >= 600L
            ) {
                lastNotifMs = now
                lastNotifPct = pct
                val notif = buildProgressNotification(
                    context = appCtx,
                    title = title,
                    qualityLabel = qualityLabel,
                    phase = phase,
                    receivedBytes = received,
                    totalBytes = total,
                    stagePrefix = stagePrefix
                )
                val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.notify(NOTIF_ID_PROGRESS, notif)
            }
        }

        try {
            emitState(phase = "connecting", force = true)

            if (pairedObj != null) {
                val audioContainer = pairedObj.optString("container", "m4a").lowercase().replace(".", "")
                val audioUrl = pairedObj.optString("downloadUrl", "")
                val audioEstBytes = pairedObj.optLong("estimatedSizeBytes", 0L)
                val audioYtVideoId = pairedObj.optString("ytVideoId", "").ifBlank { ytVideoId }
                val audioYtTag = if (pairedObj.has("ytStreamTag") && !pairedObj.isNull("ytStreamTag")) {
                    pairedObj.optInt("ytStreamTag", -1).takeIf { it > 0 }
                } else {
                    null
                }
                val audioDurationSecs = pairedObj.optInt("durationSeconds", durationSeconds)
                val audioHeaders = jsonObjectToStringMap(pairedObj.optJSONObject("requestHeaders"))

                tempVideoFile = File(workDir, "bg_temp_${ts}_v.$container")
                tempAudioFile = File(workDir, "bg_temp_${ts}_a.$audioContainer")

                val combinedEst = if (estimatedSizeBytes > 0L && audioEstBytes > 0L) {
                    estimatedSizeBytes + audioEstBytes
                } else {
                    0L
                }
                var completedVideoBytes = 0L

                downloadTrackToFile(
                    url = downloadUrl,
                    destFile = tempVideoFile,
                    container = container,
                    isVideo = true,
                    isAudio = false,
                    estimatedBytes = estimatedSizeBytes,
                    ytVideoId = ytVideoId,
                    ytStreamTag = ytStreamTag,
                    durationSeconds = durationSeconds,
                    headers = requestHeaders,
                    onProgress = { rec, tot ->
                        completedVideoBytes = rec
                        val effectiveTot = when {
                            combinedEst > 0L -> combinedEst
                            tot > 0L -> tot + audioEstBytes
                            else -> 0L
                        }
                        emitState(
                            phase = "downloading",
                            received = rec,
                            total = effectiveTot,
                            stagePrefix = "Video"
                        )
                    }
                )

                checkCancelled()
                if (tempVideoFile.exists()) {
                    completedVideoBytes = tempVideoFile.length()
                }

                downloadTrackToFile(
                    url = audioUrl,
                    destFile = tempAudioFile,
                    container = audioContainer,
                    isVideo = false,
                    isAudio = true,
                    estimatedBytes = audioEstBytes,
                    ytVideoId = audioYtVideoId,
                    ytStreamTag = audioYtTag,
                    durationSeconds = audioDurationSecs,
                    headers = audioHeaders,
                    onProgress = { rec, tot ->
                        val effectiveTot = when {
                            combinedEst > 0L -> combinedEst
                            tot > 0L -> completedVideoBytes + tot
                            else -> 0L
                        }
                        emitState(
                            phase = "downloading",
                            received = completedVideoBytes + rec,
                            total = effectiveTot,
                            stagePrefix = "Audio"
                        )
                    }
                )

                checkCancelled()
                emitState(phase = "merging", force = true)

                val muxedOk = try {
                    NativeMediaProcessor.muxVideoAndAudio(
                        videoPath = tempVideoFile.absolutePath,
                        audioPath = tempAudioFile.absolutePath,
                        outputPath = tempFinalFile.absolutePath,
                        container = container
                    )
                    tempFinalFile.exists() && tempFinalFile.length() > 0L
                } catch (_: Exception) {
                    false
                }

                checkCancelled()
                if (!muxedOk) {
                    if (tempVideoFile.exists()) {
                        tempVideoFile.copyTo(tempFinalFile, overwrite = true)
                    } else {
                        throw IOException("Video track missing after download.")
                    }
                }
            } else {
                downloadTrackToFile(
                    url = downloadUrl,
                    destFile = tempFinalFile,
                    container = container,
                    isVideo = isVideo,
                    isAudio = isAudio,
                    estimatedBytes = estimatedSizeBytes,
                    ytVideoId = ytVideoId,
                    ytStreamTag = ytStreamTag,
                    durationSeconds = durationSeconds,
                    headers = requestHeaders,
                    onProgress = { rec, tot ->
                        emitState(phase = "downloading", received = rec, total = tot)
                    }
                )
            }

            checkCancelled()
            emitState(phase = "saving", force = true)
            clearProgressNotification(appCtx)
            persistCompletedFileAndNotify(appCtx, tempFinalFile, payload)
        } catch (_: DownloadCancelledException) {
            safeDelete(tempFinalFile)
            clearProgressNotification(appCtx)
            dispatchEvent(
                mapOf(
                    "mediaId" to mediaId,
                    "streamId" to streamId,
                    "streamLabel" to "$streamLabel ($qualityLabel)",
                    "phase" to "cancelled"
                )
            )
        } catch (e: Exception) {
            safeDelete(tempFinalFile)
            clearProgressNotification(appCtx)
            val errMsg = e.message ?: "Network error while downloading."
            postFailureNotification(appCtx, title = title, errorMessage = errMsg)
            dispatchEvent(
                mapOf(
                    "mediaId" to mediaId,
                    "streamId" to streamId,
                    "streamLabel" to "$streamLabel ($qualityLabel)",
                    "phase" to "failed",
                    "error" to "Download failed: $errMsg"
                )
            )
        } finally {
            safeDelete(tempVideoFile)
            safeDelete(tempAudioFile)
            activeHttpConnection = null
            try {
                if (wakeLock?.isHeld == true) wakeLock.release()
            } catch (_: Exception) {
            }
        }
    }

    // -------------------------------------------------------------------------
    // Shared Persistence, Notifications & Stream Download Helpers
    // -------------------------------------------------------------------------

    private fun persistCompletedFileAndNotify(
        appCtx: Context,
        sourceTempFile: File,
        payload: JSONObject,
    ) {
        val mediaId = payload.optString("mediaId", "media")
        val platformName = payload.optString("platform", "genericWeb")
        val platformShortTag = payload.optString("platformShortTag", "VID")
        val title = payload.optString("title", "Saved Video").ifBlank { "Saved Video" }
        val author = payload.optString("author", "")
        val description = payload.optString("description", "")
        val sourceUrl = payload.optString("sourceUrl", "")
        val initialThumbUrl = payload.optString("thumbnailUrl", "")
        val streamId = payload.optString("streamId", "stream")
        val streamLabel = payload.optString("streamLabel", "Video")
        val qualityLabel = payload.optString("qualityLabel", "HD")
        val container = payload.optString("container", "mp4").lowercase().replace(".", "")
        val category = payload.optString("category", "videoWithAudio")
        val isVideo = category == "videoWithAudio"
        val isAudio = category == "audioOnly"

        val libraryDirPath = payload.optString("libraryDirPath", "").ifBlank {
            File(appCtx.filesDir.parentFile ?: appCtx.filesDir, "app_flutter/omnisave_library").absolutePath
        }
        val tempWorkDirPath = payload.optString("tempWorkDirPath", "").ifBlank {
            File(appCtx.cacheDir, "omnisave_work").absolutePath
        }
        val libDir = File(libraryDirPath).apply { if (!exists()) mkdirs() }
        val workDir = File(tempWorkDirPath).apply { if (!exists()) mkdirs() }

        val safeBase = NativeMediaProcessor.sanitizeAsciiFileName(
            "${platformShortTag}_${title}_$qualityLabel"
        )
        val saveTimestamp = System.currentTimeMillis()
        val finalFileName = "${safeBase}_$saveTimestamp.$container"
        val savedLibFile = File(libDir, finalFileName)
        sourceTempFile.copyTo(savedLibFile, overwrite = true)
        safeDelete(sourceTempFile)

        val finalSizeBytes = savedLibFile.length()
        val shouldSaveToGallery = payload.optBoolean("saveToGallery", true)
        val savedToGallery = if (shouldSaveToGallery) {
            NativeMediaProcessor.saveMediaToGallery(
                context = appCtx,
                filePath = savedLibFile.absolutePath,
                fileName = finalFileName,
                extLower = container
            )
        } else {
            false
        }

        var publicDownloadsUri: String? = null
        if (!savedToGallery) {
            publicDownloadsUri = try {
                NativeMediaProcessor.saveFileToDownloads(
                    context = appCtx,
                    filePath = savedLibFile.absolutePath,
                    fileName = finalFileName,
                    mimeType = NativeMediaProcessor.mimeTypeForExt(container)
                )
            } catch (_: Exception) {
                null
            }
        }

        var resolvedThumbnail = initialThumbUrl
        if (resolvedThumbnail.isBlank() && isVideo) {
            val thumbCacheDir = File(workDir, "video_thumb_cache")
            resolvedThumbnail = NativeMediaProcessor.extractOrGetCachedVideoThumbnail(
                savedLibFile.absolutePath,
                thumbCacheDir
            ) ?: ""
        } else if (resolvedThumbnail.isBlank() && !isVideo && !isAudio) {
            resolvedThumbnail = savedLibFile.absolutePath
        }

        val recordId = "${mediaId}_$saveTimestamp"
        val isoSavedAt = formatIso8601(saveTimestamp)
        val cleanCaption = description.trim().ifEmpty { title.trim() }

        val recordJson = JSONObject().apply {
            put("id", recordId)
            put("platform", platformName)
            put("title", title)
            put("author", author)
            put("qualityLabel", qualityLabel)
            put("container", container.uppercase())
            put("filePath", savedLibFile.absolutePath)
            put("thumbnailUrl", resolvedThumbnail)
            put("savedAt", isoSavedAt)
            put("sizeBytes", finalSizeBytes)
            put("savedToGallery", savedToGallery)
            put("sourceUrl", sourceUrl)
            put("caption", cleanCaption)
            if (publicDownloadsUri != null) {
                put("publicDownloadsUri", publicDownloadsUri)
            } else {
                put("publicDownloadsUri", JSONObject.NULL)
            }
        }

        prependRecordToLibraryIndex(libDir, recordJson)

        postCompletionNotification(
            context = appCtx,
            recordId = recordId,
            title = title,
            qualityLabel = qualityLabel,
            sizeBytes = finalSizeBytes,
            savedToGallery = savedToGallery
        )

        dispatchEvent(
            mapOf(
                "mediaId" to mediaId,
                "streamId" to streamId,
                "streamLabel" to "$streamLabel ($qualityLabel)",
                "phase" to "completed",
                "receivedBytes" to finalSizeBytes,
                "totalBytes" to finalSizeBytes,
                "recordJson" to recordJson.toString()
            )
        )
    }

    private class DownloadCancelledException : IOException("Cancelled")

    private fun checkCancelled() {
        if (cancelRequested) throw DownloadCancelledException()
    }

    private fun downloadTrackToFile(
        url: String,
        destFile: File,
        container: String,
        isVideo: Boolean,
        isAudio: Boolean,
        estimatedBytes: Long,
        ytVideoId: String?,
        ytStreamTag: Int?,
        durationSeconds: Int,
        headers: Map<String, String>,
        onProgress: (Long, Long) -> Unit,
    ) {
        val host = try {
            URI(url).host?.lowercase() ?: ""
        } catch (_: Exception) {
            ""
        }
        val isYouTube = !ytVideoId.isNullOrBlank() || host.endsWith("googlevideo.com")
        if (isYouTube) {
            downloadYouTubeRangeTrack(
                initialUrl = url,
                destFile = destFile,
                isVideo = isVideo,
                isAudio = isAudio,
                estimatedBytes = estimatedBytes,
                ytVideoId = ytVideoId,
                ytStreamTag = ytStreamTag,
                durationSeconds = durationSeconds,
                headers = headers,
                onProgress = onProgress
            )
        } else {
            downloadStandardHttpTrack(
                initialUrl = url,
                destFile = destFile,
                container = container,
                isVideo = isVideo,
                isAudio = isAudio,
                estimatedBytes = estimatedBytes,
                extraHeaders = headers,
                onProgress = onProgress
            )
        }
    }

    private fun downloadStandardHttpTrack(
        initialUrl: String,
        destFile: File,
        container: String,
        isVideo: Boolean,
        isAudio: Boolean,
        estimatedBytes: Long,
        extraHeaders: Map<String, String>,
        onProgress: (Long, Long) -> Unit,
    ) {
        destFile.parentFile?.mkdirs()
        val resolved = resolveDirectUrlAndValidate(
            initialUrl = initialUrl,
            isVideo = isVideo,
            isAudio = isAudio,
            extraHeaders = extraHeaders
        )
        val conn = (URL(resolved.finalUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = true
            connectTimeout = 20_000
            readTimeout = 25_000
            setRequestProperty("Accept-Encoding", "identity")
            for ((k, v) in resolved.headers) {
                setRequestProperty(k, v)
            }
        }
        activeHttpConnection = conn
        try {
            val status = conn.responseCode
            if (status !in 200..299) {
                throw IOException("HTTP $status while downloading.")
            }
            val len = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                conn.contentLengthLong
            } else {
                conn.contentLength.toLong()
            }
            val total = when {
                len > 0L -> len
                resolved.estimatedTotal > 0L -> resolved.estimatedTotal
                else -> estimatedBytes
            }
            var received = 0L
            val headerProbe = ByteArray(32)
            var headerProbeLen = 0
            val buf = ByteArray(64 * 1024)

            BufferedInputStream(conn.inputStream, 64 * 1024).use { input ->
                FileOutputStream(destFile).use { out ->
                    while (true) {
                        checkCancelled()
                        val read = input.read(buf)
                        if (read < 0) break
                        if (read == 0) continue
                        if (headerProbeLen < headerProbe.size) {
                            val toCopy = minOf(read, headerProbe.size - headerProbeLen)
                            System.arraycopy(buf, 0, headerProbe, headerProbeLen, toCopy)
                            headerProbeLen += toCopy
                        }
                        out.write(buf, 0, read)
                        received += read
                        onProgress(received, total)
                    }
                    out.flush()
                }
            }
            if (received <= 0L) throw IOException("Downloaded file was empty (0 bytes).")
            if (isVideo && !isValidVideoHeader(headerProbe, headerProbeLen, container)) {
                throw IOException("Stream URL did not return a valid video file.")
            }
        } catch (e: Exception) {
            safeDelete(destFile)
            if (cancelRequested || e is DownloadCancelledException) throw DownloadCancelledException()
            throw e
        } finally {
            try {
                conn.disconnect()
            } catch (_: Exception) {
            }
            activeHttpConnection = null
        }
    }

    private fun downloadYouTubeRangeTrack(
        initialUrl: String,
        destFile: File,
        isVideo: Boolean,
        isAudio: Boolean,
        estimatedBytes: Long,
        ytVideoId: String?,
        ytStreamTag: Int?,
        durationSeconds: Int,
        headers: Map<String, String>,
        onProgress: (Long, Long) -> Unit,
    ) {
        destFile.parentFile?.mkdirs()
        var currentUrl = initialUrl
        val effectiveHeaders = if (headers.isNotEmpty()) headers else inferYouTubeHeaders(initialUrl)

        val clenParam = extractQueryParam(initialUrl, "clen")?.toLongOrNull() ?: 0L
        var resolvedTotal: Long? = when {
            estimatedBytes > 0L -> estimatedBytes
            clenParam > 0L -> clenParam
            else -> null
        }

        val initialChunk = if (resolvedTotal != null && resolvedTotal > 0L && durationSeconds > 0) {
            val bytesPerSec = (resolvedTotal / durationSeconds) + 1L
            (bytesPerSec * 25L).coerceIn(128L * 1024L, 1024L * 1024L).toInt()
        } else {
            if (isAudio) 512 * 1024 else 1024 * 1024
        }

        var chunkSize = initialChunk
        var offset = 0L
        var transientRetries = 0
        var last403Offset = -1L
        var consecutive403 = 0

        try {
            FileOutputStream(destFile).use { out ->
                val buf = ByteArray(64 * 1024)
                while (resolvedTotal == null || offset < resolvedTotal!!) {
                    checkCancelled()
                    val end = if (resolvedTotal != null) {
                        minOf(offset + chunkSize - 1L, resolvedTotal!! - 1L)
                    } else {
                        offset + chunkSize - 1L
                    }

                    var conn: HttpURLConnection? = null
                    try {
                        conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                            requestMethod = "GET"
                            instanceFollowRedirects = true
                            connectTimeout = 15_000
                            readTimeout = 20_000
                            setRequestProperty("Accept-Encoding", "identity")
                            for ((k, v) in effectiveHeaders) {
                                setRequestProperty(k, v)
                            }
                            setRequestProperty("Range", "bytes=$offset-$end")
                        }
                        activeHttpConnection = conn

                        val status = conn.responseCode
                        if (status == 403) {
                            conn.disconnect()
                            checkCancelled()
                            if (offset == last403Offset) consecutive403++ else {
                                last403Offset = offset
                                consecutive403 = 1
                            }
                            if (consecutive403 > 5) {
                                throw IOException("YouTube returned HTTP 403 at ${formatMb(offset)}.")
                            }
                            if (consecutive403 > 1 || (offset == 0L && chunkSize > 128 * 1024)) {
                                chunkSize = (chunkSize / 2).coerceIn(128 * 1024, 1024 * 1024)
                            }
                            if (!ytVideoId.isNullOrBlank() && ytStreamTag != null) {
                                val refreshed = refreshYouTubeStreamUrl(ytVideoId, ytStreamTag)
                                if (!refreshed.isNullOrBlank()) {
                                    currentUrl = refreshed
                                    continue
                                }
                            }
                            if (offset == 0L && consecutive403 == 1) continue
                            throw IOException("Stream returned HTTP 403 while downloading.")
                        }

                        val isFullFromStart = status == 200 && offset == 0L
                        if (status != 206 && !isFullFromStart) {
                            throw IOException("HTTP $status while downloading stream.")
                        }

                        val contentType = (conn.contentType ?: "").lowercase()
                        if ((isVideo || isAudio) && contentType.contains("text/html")) {
                            throw IOException("Stream URL returned HTML instead of media.")
                        }

                        if (resolvedTotal == null) {
                            val cr = conn.getHeaderField("Content-Range")
                            if (!cr.isNullOrBlank()) {
                                val slashIdx = cr.lastIndexOf('/')
                                if (slashIdx >= 0) {
                                    val parsed = cr.substring(slashIdx + 1).trim().toLongOrNull()
                                    if (parsed != null && parsed > 0L) resolvedTotal = parsed
                                }
                            }
                            if (resolvedTotal == null && isFullFromStart) {
                                val len = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                    conn.contentLengthLong
                                } else {
                                    conn.contentLength.toLong()
                                }
                                if (len > 0L) resolvedTotal = len
                            }
                        }

                        var chunkRead = 0L
                        BufferedInputStream(conn.inputStream, 64 * 1024).use { input ->
                            while (true) {
                                checkCancelled()
                                val n = input.read(buf)
                                if (n < 0) break
                                if (n == 0) continue
                                out.write(buf, 0, n)
                                offset += n
                                chunkRead += n
                                onProgress(offset, resolvedTotal ?: 0L)
                            }
                        }

                        transientRetries = 0
                        if (isFullFromStart) break
                        if (chunkRead == 0L) {
                            if (resolvedTotal == null && offset > 0L) break
                            throw IOException("Connection closed before reading range bytes.")
                        }
                        if (resolvedTotal == null && chunkRead < chunkSize) break
                    } catch (e: Exception) {
                        if (cancelRequested || e is DownloadCancelledException) {
                            throw DownloadCancelledException()
                        }
                        transientRetries++
                        if (transientRetries > 2) throw e
                    } finally {
                        try {
                            conn?.disconnect()
                        } catch (_: Exception) {
                        }
                        activeHttpConnection = null
                    }
                }
                out.flush()
            }
        } catch (e: Exception) {
            safeDelete(destFile)
            if (cancelRequested || e is DownloadCancelledException) throw DownloadCancelledException()
            throw e
        }
    }

    private fun inferYouTubeHeaders(url: String): Map<String, String> {
        val cParam = extractQueryParam(url, "c")?.uppercase() ?: ""
        return if (cParam.contains("VR")) {
            mapOf(
                "User-Agent" to "com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)"
            )
        } else {
            mapOf(
                "User-Agent" to "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip"
            )
        }
    }

    private fun refreshYouTubeStreamUrl(videoId: String, itag: Int): String? {
        val clients = listOf(
            Triple(
                "ANDROID",
                "20.10.38",
                "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip"
            ),
            Triple(
                "ANDROID_VR",
                "1.61.48",
                "com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)"
            )
        )

        for ((clientName, clientVersion, ua) in clients) {
            checkCancelled()
            var conn: HttpURLConnection? = null
            try {
                val bodyJson = JSONObject().apply {
                    put("videoId", videoId)
                    put("contentCheckOk", true)
                    put("racyCheckOk", true)
                    put(
                        "context",
                        JSONObject().apply {
                            put(
                                "client",
                                JSONObject().apply {
                                    put("clientName", clientName)
                                    put("clientVersion", clientVersion)
                                    put("androidSdkVersion", 30)
                                    put("hl", "en")
                                    put("gl", "US")
                                }
                            )
                        }
                    )
                }

                conn = (URL("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
                    .openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    doOutput = true
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("User-Agent", ua)
                }
                conn.outputStream.use { os ->
                    os.write(bodyJson.toString().toByteArray(Charsets.UTF_8))
                }
                if (conn.responseCode != 200) continue
                val respText = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                val root = JSONObject(respText)
                val sd = root.optJSONObject("streamingData") ?: continue

                for (arrKey in listOf("formats", "adaptiveFormats")) {
                    val arr = sd.optJSONArray(arrKey) ?: continue
                    for (i in 0 until arr.length()) {
                        val fmt = arr.optJSONObject(i) ?: continue
                        if (fmt.optInt("itag", -1) == itag) {
                            val candidateUrl = fmt.optString("url", "")
                            if (candidateUrl.startsWith("http")) return candidateUrl
                        }
                    }
                }
            } catch (_: Exception) {
            } finally {
                try {
                    conn?.disconnect()
                } catch (_: Exception) {
                }
            }
        }
        return null
    }

    private fun isValidVideoHeader(bytes: ByteArray, length: Int, container: String): Boolean {
        if (length < 12) return false
        val b0 = bytes[0].toInt() and 0xFF
        val b1 = bytes[1].toInt() and 0xFF
        val b2 = bytes[2].toInt() and 0xFF
        val b3 = bytes[3].toInt() and 0xFF

        if (b0 == 0xFF && b1 == 0xD8 && b2 == 0xFF) return false
        if (b0 == 0x89 && b1 == 0x50 && b2 == 0x4E && b3 == 0x47) return false
        if (b0 == 0x47 && b1 == 0x49 && b2 == 0x46 && b3 == 0x38) return false

        var idx = 0
        while (idx < length) {
            val c = bytes[idx].toInt() and 0xFF
            if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) {
                if (c == 0x3C || c == 0x7B || c == 0x5B) return false
                break
            }
            idx++
        }

        val norm = container.trim().lowercase().replace(".", "")
        if (norm == "mp4" || norm == "mov" || norm == "m4v") {
            val box = String(bytes, 4, 4, Charsets.US_ASCII)
            return box in setOf("ftyp", "moov", "mdat", "free", "wide", "skip", "pnot", "styp", "moof")
        }
        if (norm == "webm" || norm == "mkv") {
            return b0 == 0x1A && b1 == 0x45 && b2 == 0xDF && b3 == 0xA3
        }
        return true
    }

    private fun prependRecordToLibraryIndex(libDir: File, newRecord: JSONObject) {
        val indexFile = File(libDir, "omnisave_library_index.json")
        val existingArray = if (indexFile.exists()) {
            try {
                JSONArray(indexFile.readText(Charsets.UTF_8))
            } catch (_: Exception) {
                JSONArray()
            }
        } else {
            JSONArray()
        }

        val updated = JSONArray()
        updated.put(newRecord)
        val newId = newRecord.optString("id")
        for (i in 0 until existingArray.length()) {
            val item = existingArray.optJSONObject(i) ?: continue
            if (item.optString("id") != newId) {
                updated.put(item)
            }
        }

        val tmpFile = File(libDir, "omnisave_library_index.json.tmp")
        tmpFile.writeText(updated.toString(), Charsets.UTF_8)
        if (!tmpFile.renameTo(indexFile)) {
            tmpFile.copyTo(indexFile, overwrite = true)
            safeDelete(tmpFile)
        }
    }

    private fun buildProgressNotification(
        context: Context,
        title: String,
        qualityLabel: String,
        phase: String,
        receivedBytes: Long,
        totalBytes: Long,
        stagePrefix: String?,
    ): Notification {
        val openAppIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPending = PendingIntent.getActivity(
            context,
            501,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val cancelIntent = Intent(context, CancelDownloadReceiver::class.java).apply {
            action = ACTION_CANCEL_DOWNLOAD
        }
        val cancelPending = PendingIntent.getBroadcast(
            context,
            502,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val pct = if (totalBytes > 0L) {
            ((receivedBytes * 100L) / totalBytes).toInt().coerceIn(0, 100)
        } else {
            0
        }

        val stageTag = if (!stagePrefix.isNullOrBlank()) " ($stagePrefix)" else ""
        val (notifTitle, notifText, subText, indeterminate, progressVal) = when (phase) {
            "connecting" -> NTuple5(
                "Starting Download • 0%",
                "$title ($qualityLabel)",
                "0%",
                true,
                0
            )
            "merging" -> NTuple5(
                "Merging HD Video + Audio • 99%",
                "$title ($qualityLabel)",
                "99%",
                true,
                99
            )
            "saving" -> NTuple5(
                "Saving to Gallery • 100%",
                "$title ($qualityLabel)",
                "100%",
                true,
                100
            )
            else -> {
                if (totalBytes > 0L) {
                    NTuple5(
                        "Downloading$stageTag • $pct%",
                        "$title • ${formatMb(receivedBytes)} / ${formatMb(totalBytes)} ($qualityLabel)",
                        "$pct%",
                        false,
                        pct
                    )
                } else {
                    NTuple5(
                        "Downloading$stageTag • ${formatMb(receivedBytes)}",
                        "$title ($qualityLabel)",
                        null,
                        true,
                        0
                    )
                }
            }
        }

        val builder = NotificationCompat.Builder(context, CHANNEL_PROGRESS_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(notifTitle)
            .setContentText(notifText)
            .setProgress(100, progressVal, indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentPending)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Cancel",
                cancelPending
            )

        if (subText != null) {
            builder.setSubText(subText)
        }
        return builder.build()
    }

    private fun postCompletionNotification(
        context: Context,
        recordId: String,
        title: String,
        qualityLabel: String,
        sizeBytes: Long,
        savedToGallery: Boolean,
    ) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN_SAVED_RECORD
            putExtra(EXTRA_SAVED_RECORD_ID, recordId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val notifId = 5300 + (System.currentTimeMillis() % 900).toInt()
        val openPending = PendingIntent.getActivity(
            context,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val sizeLabel = formatMb(sizeBytes)
        val locationLabel = if (savedToGallery) "Gallery & Offline Library" else "Downloads & Offline Library"
        val notif = NotificationCompat.Builder(context, CHANNEL_COMPLETE_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Download Complete • $sizeLabel")
            .setSubText("100%")
            .setContentText("$title — Tap to open & play")
            .setStyle(
                NotificationCompat.BigTextStyle().bigText(
                    "$title\nSaved $qualityLabel ($sizeLabel) to $locationLabel. Tap to open and play."
                )
            )
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(openPending)
            .addAction(
                android.R.drawable.ic_media_play,
                "Open Video",
                openPending
            )
            .build()

        nm.notify(notifId, notif)
    }

    private fun postFailureNotification(context: Context, title: String, errorMessage: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val notifId = 6300 + (System.currentTimeMillis() % 500).toInt()
        val openPending = PendingIntent.getActivity(
            context,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notif = NotificationCompat.Builder(context, CHANNEL_COMPLETE_ID)
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .setContentTitle("Download Failed")
            .setContentText("$title — $errorMessage")
            .setAutoCancel(true)
            .setContentIntent(openPending)
            .build()

        nm.notify(notifId, notif)
    }

    private data class NTuple5<A, B, C, D, E>(
        val a: A,
        val b: B,
        val c: C,
        val d: D,
        val e: E,
    )

    private fun formatMb(bytes: Long): String {
        val mb = bytes.toDouble() / (1024.0 * 1024.0)
        if (mb >= 1.0) return String.format(Locale.US, "%.1f MB", mb)
        val kb = bytes.toDouble() / 1024.0
        return String.format(Locale.US, "%.0f KB", kb)
    }

    private fun formatIso8601(epochMs: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        return sdf.format(Date(epochMs))
    }

    private fun extractQueryParam(rawUrl: String, param: String): String? {
        return try {
            val query = URI(rawUrl).rawQuery ?: return null
            for (pair in query.split('&')) {
                val eq = pair.indexOf('=')
                if (eq > 0 && pair.substring(0, eq) == param) {
                    return pair.substring(eq + 1)
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun jsonObjectToStringMap(obj: JSONObject?): Map<String, String> {
        if (obj == null) return emptyMap()
        val map = LinkedHashMap<String, String>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val v = obj.optString(k, "")
            if (v.isNotEmpty()) map[k] = v
        }
        return map
    }

    private fun safeDelete(file: File?) {
        if (file == null) return
        try {
            if (file.exists()) file.delete()
        } catch (_: Exception) {
        }
    }
}

class DownloadCompleteReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null || intent?.action != DownloadManager.ACTION_DOWNLOAD_COMPLETE) return
        val dmId = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
        if (dmId <= 0L) return

        val pendingResult = goAsync()
        val appCtx = context.applicationContext
        Thread {
            try {
                BackgroundDownloadEngine.handleSystemDownloadCompleteBroadcast(appCtx, dmId)
            } finally {
                pendingResult.finish()
            }
        }.start()
    }
}

class CancelDownloadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null) return
        BackgroundDownloadEngine.requestCancel(context.applicationContext)
    }
}
