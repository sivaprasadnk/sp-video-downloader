package dev.sivaprasadnk.universal_video_downloader_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors

class DownloadForegroundService : Service() {

    companion object {
        const val ACTION_START_DOWNLOAD =
            "dev.sivaprasadnk.universal_video_downloader_mobile.START_DOWNLOAD"
        const val ACTION_CANCEL_DOWNLOAD =
            "dev.sivaprasadnk.universal_video_downloader_mobile.CANCEL_DOWNLOAD"
        const val ACTION_OPEN_SAVED_RECORD =
            "dev.sivaprasadnk.universal_video_downloader_mobile.OPEN_SAVED_RECORD"

        const val EXTRA_PAYLOAD_JSON = "payload_json"
        const val EXTRA_SAVED_RECORD_ID = "saved_record_id"

        private const val CHANNEL_PROGRESS_ID = "sp_video_dl_progress"
        private const val CHANNEL_COMPLETE_ID = "sp_video_dl_complete"
        private const val NOTIF_ID_PROGRESS = 5201

        private const val BROWSER_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        var currentActiveState: Map<String, Any?>? = null
            private set

        @Volatile
        private var eventListener: ((Map<String, Any?>) -> Unit)? = null

        @Volatile
        private var cancelRequested: Boolean = false

        @Volatile
        private var activeHttpConnection: HttpURLConnection? = null

        fun setEventListener(listener: ((Map<String, Any?>) -> Unit)?) {
            eventListener = listener
        }

        fun requestCancelFromApp() {
            cancelRequested = true
            val conn = activeHttpConnection
            if (conn != null) {
                Thread {
                    try {
                        conn.disconnect()
                    } catch (_: Exception) {
                    }
                }.start()
            }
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
    }

    private val workerExecutor = Executors.newSingleThreadExecutor()
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastNotifUpdateMs: Long = 0L
    private var lastNotifPercent: Int = -1
    private var lastUiDispatchMs: Long = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL_DOWNLOAD -> {
                requestCancelFromApp()
                if (currentActiveState == null) {
                    stopForegroundCompat()
                    stopSelf()
                }
                return START_NOT_STICKY
            }

            ACTION_START_DOWNLOAD -> {
                val payloadRaw = intent.getStringExtra(EXTRA_PAYLOAD_JSON)
                if (payloadRaw.isNullOrBlank()) {
                    stopSelf()
                    return START_NOT_STICKY
                }

                val payload = try {
                    JSONObject(payloadRaw)
                } catch (_: Exception) {
                    stopSelf()
                    return START_NOT_STICKY
                }

                cancelRequested = false
                lastNotifUpdateMs = 0L
                lastNotifPercent = -1
                lastUiDispatchMs = 0L

                val title = payload.optString("title", "Video Download").ifBlank { "Video Download" }
                val qualityLabel = payload.optString("qualityLabel", "HD")
                val initialNotif = buildProgressNotification(
                    title = title,
                    qualityLabel = qualityLabel,
                    phase = "connecting",
                    receivedBytes = 0L,
                    totalBytes = 0L,
                    stagePrefix = null
                )
                startForegroundWithType(initialNotif)

                workerExecutor.execute {
                    executeDownloadJob(payload)
                }
                return START_REDELIVER_INTENT
            }

            else -> {
                if (currentActiveState == null) {
                    stopSelf()
                }
                return START_NOT_STICKY
            }
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        workerExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun startForegroundWithType(notification: Notification) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIF_ID_PROGRESS,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(NOTIF_ID_PROGRESS, notification)
            }
        } catch (_: Exception) {
            try {
                startForeground(NOTIF_ID_PROGRESS, notification)
            } catch (_: Exception) {
            }
        }
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock?.isHeld == true) return
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "SPVideoDownloader::BackgroundDownloadLock"
            ).apply {
                setReferenceCounted(false)
                acquire(45 * 60 * 1000L) // 45-minute safety ceiling for large 4K downloads
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        } finally {
            wakeLock = null
        }
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val progressChannel = NotificationChannel(
            CHANNEL_PROGRESS_ID,
            "Active Video Downloads",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Shows live download progress percent while saving videos in the background"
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

    private fun executeDownloadJob(payload: JSONObject) {
        acquireWakeLock()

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
        val libraryDirPath = payload.optString("libraryDirPath", "").ifBlank {
            File(filesDir.parentFile ?: filesDir, "app_flutter/omnisave_library").absolutePath
        }
        val tempWorkDirPath = payload.optString("tempWorkDirPath", "").ifBlank {
            File(cacheDir, "omnisave_work").absolutePath
        }

        val workDir = File(tempWorkDirPath).apply { if (!exists()) mkdirs() }
        val libDir = File(libraryDirPath).apply { if (!exists()) mkdirs() }
        val ts = System.currentTimeMillis()

        val tempFinalFile = File(workDir, "bg_temp_$ts.$container")
        var tempVideoFile: File? = null
        var tempAudioFile: File? = null

        fun emitState(
            phase: String,
            received: Long = 0L,
            total: Long = 0L,
            stagePrefix: String? = null,
            forceDispatch: Boolean = false,
        ) {
            val now = System.currentTimeMillis()
            val pct = if (total > 0L) ((received * 100L) / total).toInt().coerceIn(0, 100) else -1

            if (forceDispatch || (now - lastUiDispatchMs) >= 120L || pct == 100) {
                lastUiDispatchMs = now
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

            val shouldUpdateNotif = forceDispatch ||
                (pct != lastNotifPercent && (now - lastNotifUpdateMs) >= 250L) ||
                (now - lastNotifUpdateMs) >= 600L

            if (shouldUpdateNotif) {
                lastNotifUpdateMs = now
                lastNotifPercent = pct
                val notif = buildProgressNotification(
                    title = title,
                    qualityLabel = qualityLabel,
                    phase = phase,
                    receivedBytes = received,
                    totalBytes = total,
                    stagePrefix = stagePrefix
                )
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.notify(NOTIF_ID_PROGRESS, notif)
            }
        }

        try {
            emitState(phase = "connecting", forceDispatch = true)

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

                downloadSingleTrack(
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

                downloadSingleTrack(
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
                emitState(phase = "merging", forceDispatch = true)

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
                downloadSingleTrack(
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
                        emitState(
                            phase = "downloading",
                            received = rec,
                            total = tot
                        )
                    }
                )
            }

            checkCancelled()
            emitState(phase = "saving", forceDispatch = true)

            // Persist into omnisave_library, export to Gallery/Downloads, and update JSON index
            val safeBase = NativeMediaProcessor.sanitizeAsciiFileName(
                "${platformShortTag}_${title}_$qualityLabel"
            )
            val saveTimestamp = System.currentTimeMillis()
            val finalFileName = "${safeBase}_$saveTimestamp.$container"
            val savedLibFile = File(libDir, finalFileName)
            tempFinalFile.copyTo(savedLibFile, overwrite = true)
            safeDelete(tempFinalFile)

            val finalSizeBytes = savedLibFile.length()
            val savedToGallery = NativeMediaProcessor.saveMediaToGallery(
                context = applicationContext,
                filePath = savedLibFile.absolutePath,
                fileName = finalFileName,
                extLower = container
            )

            var publicDownloadsUri: String? = null
            if (!savedToGallery) {
                publicDownloadsUri = try {
                    NativeMediaProcessor.saveFileToDownloads(
                        context = applicationContext,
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

            stopForegroundCompat()
            postCompletionNotification(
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
        } catch (_: DownloadCancelledException) {
            safeDelete(tempFinalFile)
            stopForegroundCompat()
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
            stopForegroundCompat()
            val errMsg = e.message ?: "Network error while downloading."
            postFailureNotification(title = title, errorMessage = errMsg)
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
            releaseWakeLock()
            stopSelf()
        }
    }

    private class DownloadCancelledException : IOException("Cancelled")

    private fun checkCancelled() {
        if (cancelRequested) {
            throw DownloadCancelledException()
        }
    }

    private fun downloadSingleTrack(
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
            return
        }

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
        val host = try {
            URI(initialUrl).host?.lowercase() ?: ""
        } catch (_: Exception) {
            ""
        }
        val wantsReferer = host.contains("instagram") ||
            host.contains("cdninstagram") ||
            host.contains("fbcdn") ||
            host.contains("facebook")

        fun openFollowingRedirects(includeReferer: Boolean): HttpURLConnection {
            var currentUrl = initialUrl
            for (hop in 0 until 6) {
                checkCancelled()
                val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    instanceFollowRedirects = false
                    connectTimeout = 20_000
                    readTimeout = 25_000
                    setRequestProperty("User-Agent", BROWSER_USER_AGENT)
                    setRequestProperty("Accept", "*/*")
                    setRequestProperty("Accept-Encoding", "identity")
                    for ((k, v) in extraHeaders) {
                        setRequestProperty(k, v)
                    }
                    if (includeReferer) {
                        if (host.contains("instagram") || host.contains("cdninstagram")) {
                            setRequestProperty("Referer", "https://www.instagram.com/")
                        } else if (host.contains("fbcdn") || host.contains("facebook")) {
                            setRequestProperty("Referer", "https://www.facebook.com/")
                        }
                    }
                }
                activeHttpConnection = conn
                val code = conn.responseCode
                if (code in 300..399) {
                    val loc = conn.getHeaderField("Location")
                    conn.disconnect()
                    if (!loc.isNullOrBlank()) {
                        currentUrl = URL(URL(currentUrl), loc).toString()
                        continue
                    }
                }
                return conn
            }
            throw IOException("Too many redirects while connecting to stream.")
        }

        var conn = openFollowingRedirects(includeReferer = wantsReferer)
        try {
            if (conn.responseCode == 403 && wantsReferer) {
                conn.disconnect()
                conn = openFollowingRedirects(includeReferer = false)
            }
            val status = conn.responseCode
            if (status !in 200..299) {
                throw IOException("HTTP $status while downloading.")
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

            val contentLength = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                conn.contentLengthLong
            } else {
                conn.contentLength.toLong()
            }
            val total = if (contentLength > 0L) contentLength else estimatedBytes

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

            if (received <= 0L) {
                throw IOException("Downloaded file was empty (0 bytes).")
            }
            if (isVideo && !isValidVideoHeader(headerProbe, headerProbeLen, container)) {
                throw IOException("Stream URL did not return a valid video file.")
            }
        } catch (e: Exception) {
            safeDelete(destFile)
            if (cancelRequested || e is DownloadCancelledException) {
                throw DownloadCancelledException()
            }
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
        val effectiveHeaders = if (headers.isNotEmpty()) {
            headers
        } else {
            inferYouTubeHeaders(initialUrl)
        }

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
                            if (offset == last403Offset) {
                                consecutive403++
                            } else {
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
                            if (offset == 0L && consecutive403 == 1) {
                                continue
                            }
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
                                    if (parsed != null && parsed > 0L) {
                                        resolvedTotal = parsed
                                    }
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
                        if (resolvedTotal == null && chunkRead < chunkSize) {
                            break
                        }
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
            if (cancelRequested || e is DownloadCancelledException) {
                throw DownloadCancelledException()
            }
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
                            if (candidateUrl.startsWith("http")) {
                                return candidateUrl
                            }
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
        title: String,
        qualityLabel: String,
        phase: String,
        receivedBytes: Long,
        totalBytes: Long,
        stagePrefix: String?,
    ): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPending = PendingIntent.getActivity(
            this,
            501,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val cancelIntent = Intent(this, DownloadForegroundService::class.java).apply {
            action = ACTION_CANCEL_DOWNLOAD
        }
        val cancelPending = PendingIntent.getService(
            this,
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

        val builder = NotificationCompat.Builder(this, CHANNEL_PROGRESS_ID)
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

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        }

        return builder.build()
    }

    private fun postCompletionNotification(
        recordId: String,
        title: String,
        qualityLabel: String,
        sizeBytes: Long,
        savedToGallery: Boolean,
    ) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val openIntent = Intent(this, MainActivity::class.java).apply {
            action = ACTION_OPEN_SAVED_RECORD
            putExtra(EXTRA_SAVED_RECORD_ID, recordId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val notifId = 5300 + (System.currentTimeMillis() % 900).toInt()
        val openPending = PendingIntent.getActivity(
            this,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val sizeLabel = formatMb(sizeBytes)
        val locationLabel = if (savedToGallery) "Gallery & Offline Library" else "Downloads & Offline Library"
        val notif = NotificationCompat.Builder(this, CHANNEL_COMPLETE_ID)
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

    private fun postFailureNotification(title: String, errorMessage: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val notifId = 6300 + (System.currentTimeMillis() % 500).toInt()
        val openPending = PendingIntent.getActivity(
            this,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notif = NotificationCompat.Builder(this, CHANNEL_COMPLETE_ID)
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
        if (mb >= 1.0) {
            return String.format(Locale.US, "%.1f MB", mb)
        }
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
            if (v.isNotEmpty()) {
                map[k] = v
            }
        }
        return map
    }

    private fun safeDelete(file: File?) {
        if (file == null) return
        try {
            if (file.exists()) {
                file.delete()
            }
        } catch (_: Exception) {
        }
    }
}
