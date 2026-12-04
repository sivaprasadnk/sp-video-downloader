package dev.sivaprasadnk.universal_video_downloader_mobile

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val shareChannelName = "dev.sivaprasadnk.universal_video_downloader_mobile/share_intent"
    private val nativeMediaChannelName = "dev.sivaprasadnk.universal_video_downloader_mobile/native_media"

    private val prefsName = "sp_video_downloader_prefs"
    private val prefKeyWhatsAppTreeUris = "whatsapp_status_tree_uris"
    private val reqWhatsAppFolderTree = 4101
    private val reqWhatsAppLegacyStoragePerm = 4102

    private var initialSharedText: String? = null
    private var pendingResumedSharedText: String? = null
    private var shareChannel: MethodChannel? = null
    private var pendingWhatsAppGrantResult: MethodChannel.Result? = null
    private val ioExecutor = Executors.newCachedThreadPool()

    override fun onCreate(savedInstanceState: Bundle?) {
        initialSharedText = consumeIncomingLink(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        shareChannel = MethodChannel(messenger, shareChannelName).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialSharedText" -> {
                        val pending = initialSharedText ?: consumeIncomingLink(intent)
                        initialSharedText = null
                        result.success(pending)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(messenger, nativeMediaChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "supportsAv1Muxing" -> {
                    result.success(Build.VERSION.SDK_INT >= 34)
                }

                "muxVideoAndAudio" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val audioPath = call.argument<String>("audioPath")
                    val outputPath = call.argument<String>("outputPath")
                    val container = call.argument<String>("container") ?: "mp4"

                    if (videoPath.isNullOrBlank() || audioPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing videoPath, audioPath, or outputPath", null)
                        return@setMethodCallHandler
                    }

                    ioExecutor.execute {
                        try {
                            muxVideoAndAudio(videoPath, audioPath, outputPath, container)
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            try {
                                File(outputPath).delete()
                            } catch (_: Exception) {
                            }
                            runOnUiThread {
                                result.error("MUX_FAILED", e.message ?: "MediaMuxer failed", null)
                            }
                        }
                    }
                }

                "openDownloadsFolder" -> {
                    try {
                        val dmIntent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(dmIntent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "saveFileToPublicDownloads" -> {
                    val filePath = call.argument<String>("filePath")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"

                    if (filePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing filePath or fileName", null)
                        return@setMethodCallHandler
                    }

                    ioExecutor.execute {
                        try {
                            val savedUri = saveFileToDownloads(filePath, fileName, mimeType)
                            runOnUiThread { result.success(savedUri) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("DOWNLOADS_SAVE_FAILED", e.message ?: "Save failed", null)
                            }
                        }
                    }
                }

                "getWhatsAppStatuses" -> {
                    val tempDirPath = call.argument<String>("tempDirPath") ?: cacheDir.absolutePath
                    ioExecutor.execute {
                        try {
                            val state = inspectAndListWhatsAppStatuses(tempDirPath)
                            runOnUiThread { result.success(state) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "WHATSAPP_LIST_FAILED",
                                    e.message ?: "Failed to read WhatsApp statuses",
                                    null
                                )
                            }
                        }
                    }
                }

                "requestWhatsAppStatusAccess" -> {
                    val variant = call.argument<String>("variant") ?: "whatsapp"
                    requestWhatsAppStatusFolderAccess(variant, result)
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqWhatsAppFolderTree) {
            val pending = pendingWhatsAppGrantResult
            pendingWhatsAppGrantResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val treeUri = data.data!!
                try {
                    val takeFlags = (data.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION))
                    val effectiveFlags = if (takeFlags != 0) {
                        takeFlags
                    } else {
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    }
                    contentResolver.takePersistableUriPermission(treeUri, effectiveFlags)
                } catch (_: Exception) {
                }
                persistWhatsAppTreeUri(treeUri.toString())
                pending?.success(true)
            } else {
                pending?.success(false)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqWhatsAppLegacyStoragePerm) {
            val pending = pendingWhatsAppGrantResult
            pendingWhatsAppGrantResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pending?.success(granted)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val shared = consumeIncomingLink(intent)
        if (!shared.isNullOrBlank()) {
            if (shareChannel != null) {
                pendingResumedSharedText = shared
            } else {
                initialSharedText = shared
            }
        }
    }

    override fun onResume() {
        super.onResume()
        val pending = pendingResumedSharedText
        val channel = shareChannel
        if (!pending.isNullOrBlank() && channel != null) {
            pendingResumedSharedText = null
            // Post onto decorView so the window & network stack are fully foregrounded before Dart extracts.
            window?.decorView?.post {
                channel.invokeMethod("onSharedText", pending)
            }
        }
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private fun consumeIncomingLink(intent: Intent?): String? {
        if (intent == null) return null
        val extracted: String? = when (intent.action) {
            Intent.ACTION_SEND -> {
                val direct = intent.getStringExtra(Intent.EXTRA_TEXT)
                    ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                val fromClip = if (direct.isNullOrBlank() && intent.clipData != null && intent.clipData!!.itemCount > 0) {
                    intent.clipData!!.getItemAt(0)?.coerceToText(this)?.toString()
                } else {
                    null
                }
                val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
                val combined = listOfNotNull(subject, direct ?: fromClip)
                    .map { it.trim() }
                    .filter { it.isNotEmpty() }
                    .joinToString(" ")
                combined.ifBlank { null }
            }

            Intent.ACTION_VIEW -> {
                intent.dataString?.trim()?.ifBlank { null }
            }

            else -> null
        }

        if (!extracted.isNullOrBlank()) {
            intent.action = Intent.ACTION_MAIN
            intent.removeExtra(Intent.EXTRA_TEXT)
        }
        return extracted
    }

    private fun muxVideoAndAudio(
        videoPath: String,
        audioPath: String,
        outputPath: String,
        container: String,
    ) {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) {
            outFile.delete()
        }

        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            videoExtractor.setDataSource(videoPath)
            audioExtractor.setDataSource(audioPath)

            var videoFormat: MediaFormat? = null
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("video/")) {
                    videoExtractor.selectTrack(i)
                    videoFormat = fmt
                    break
                }
            }

            var audioFormat: MediaFormat? = null
            for (i in 0 until audioExtractor.trackCount) {
                val fmt = audioExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioExtractor.selectTrack(i)
                    audioFormat = fmt
                    break
                }
            }

            if (videoFormat == null || audioFormat == null) {
                throw IllegalStateException("Could not find valid video/audio tracks to mux.")
            }

            val outputFormat = if (container.lowercase().contains("webm")) {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
            } else {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            }

            muxer = MediaMuxer(outputPath, outputFormat)
            val videoTrackIdx = muxer.addTrack(videoFormat)
            val audioTrackIdx = muxer.addTrack(audioFormat)
            muxer.start()
            muxerStarted = true

            var maxInputSize = 4 * 1024 * 1024
            if (videoFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                val reported = videoFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                if (reported > maxInputSize) {
                    maxInputSize = reported
                }
            }

            val buffer = ByteBuffer.allocateDirect(maxInputSize)
            val bufferInfo = MediaCodec.BufferInfo()

            var videoDurationUs = Long.MAX_VALUE
            if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
                val dur = videoFormat.getLong(MediaFormat.KEY_DURATION)
                if (dur > 0L) videoDurationUs = dur
            }
            var maxObservedVideoPtsUs = 0L

            while (true) {
                buffer.clear()
                val sampleSize = videoExtractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break
                val pts = videoExtractor.sampleTime
                if (pts < 0) break
                if (pts > maxObservedVideoPtsUs) {
                    maxObservedVideoPtsUs = pts
                }
                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = pts
                bufferInfo.flags = if ((videoExtractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                muxer.writeSampleData(videoTrackIdx, buffer, bufferInfo)
                videoExtractor.advance()
            }

            val audioCutoffUs = when {
                videoDurationUs != Long.MAX_VALUE -> videoDurationUs + 500_000L
                maxObservedVideoPtsUs > 0L -> maxObservedVideoPtsUs + 500_000L
                else -> Long.MAX_VALUE
            }

            var lastAudioPtsUs = -1L
            while (true) {
                buffer.clear()
                val sampleSize = audioExtractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break
                val pts = audioExtractor.sampleTime
                if (pts < 0 || pts > audioCutoffUs) break
                if (pts <= lastAudioPtsUs) {
                    audioExtractor.advance()
                    continue
                }
                lastAudioPtsUs = pts
                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = pts
                bufferInfo.flags = if ((audioExtractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                muxer.writeSampleData(audioTrackIdx, buffer, bufferInfo)
                audioExtractor.advance()
            }

            muxer.stop()
            muxerStarted = false
        } finally {
            try {
                videoExtractor.release()
            } catch (_: Exception) {
            }
            try {
                audioExtractor.release()
            } catch (_: Exception) {
            }
            try {
                if (muxerStarted) {
                    muxer?.stop()
                }
            } catch (_: Exception) {
            }
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun saveFileToDownloads(
        filePath: String,
        fileName: String,
        mimeType: String,
    ): String {
        val srcFile = File(filePath)
        if (!srcFile.exists()) {
            throw IllegalStateException("Source file does not exist: $filePath")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val contentValues = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    "${Environment.DIRECTORY_DOWNLOADS}/SP Video Downloader"
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, contentValues)
                ?: throw IllegalStateException("MediaStore.Downloads returned null URI")

            try {
                resolver.openOutputStream(uri)?.use { outStream ->
                    FileInputStream(srcFile).use { inStream ->
                        inStream.copyTo(outStream, bufferSize = 256 * 1024)
                    }
                } ?: throw IllegalStateException("Could not open MediaStore output stream")

                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, doneValues, null, null)
                return uri.toString()
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val downloadsRoot = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            val targetDir = File(downloadsRoot, "SP Video Downloader")
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val destFile = File(targetDir, fileName)
            FileInputStream(srcFile).use { inStream ->
                FileOutputStream(destFile).use { outStream ->
                    inStream.copyTo(outStream, bufferSize = 256 * 1024)
                }
            }
            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(destFile.absolutePath),
                arrayOf(mimeType),
                null
            )
            return destFile.absolutePath
        }
    }

    private fun getPersistedWhatsAppTreeUris(): MutableSet<String> {
        val prefs = getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val stored = prefs.getStringSet(prefKeyWhatsAppTreeUris, emptySet()) ?: emptySet()
        return stored.toMutableSet()
    }

    private fun persistWhatsAppTreeUri(uriString: String) {
        val uris = getPersistedWhatsAppTreeUris()
        uris.add(uriString)
        val prefs = getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        prefs.edit().putStringSet(prefKeyWhatsAppTreeUris, uris).apply()
    }

    private fun hasLegacyReadStoragePermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_EXTERNAL_STORAGE
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestWhatsAppStatusFolderAccess(
        variant: String,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            if (hasLegacyReadStoragePermission()) {
                result.success(true)
                return
            }
            pendingWhatsAppGrantResult?.success(false)
            pendingWhatsAppGrantResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE),
                reqWhatsAppLegacyStoragePerm
            )
            return
        }

        val docPaths = when (variant.lowercase()) {
            "business", "w4b" -> listOf(
                "primary:Android/media/com.whatsapp.w4b/WhatsApp Business/Media/.Statuses",
                "primary:Android/media/com.whatsapp.w4b/WhatsApp Business/Media",
                "primary:Android/media/com.whatsapp.w4b"
            )
            else -> listOf(
                "primary:Android/media/com.whatsapp/WhatsApp/Media/.Statuses",
                "primary:Android/media/com.whatsapp/WhatsApp/Media",
                "primary:Android/media/com.whatsapp"
            )
        }

        val initialUri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            docPaths.first()
        )
        val treeIntent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialUri)
            }
        }

        try {
            pendingWhatsAppGrantResult?.success(false)
            pendingWhatsAppGrantResult = result
            startActivityForResult(treeIntent, reqWhatsAppFolderTree)
        } catch (e: Exception) {
            pendingWhatsAppGrantResult = null
            result.error("FOLDER_PICKER_FAILED", e.message ?: "Unable to open folder picker", null)
        }
    }

    private fun isSupportedStatusExtension(fileName: String): Boolean {
        val lower = fileName.lowercase()
        if (lower.startsWith(".") || lower == "nomedia") return false
        return lower.endsWith(".mp4") ||
            lower.endsWith(".3gp") ||
            lower.endsWith(".mkv") ||
            lower.endsWith(".webm") ||
            lower.endsWith(".mov") ||
            lower.endsWith(".jpg") ||
            lower.endsWith(".jpeg") ||
            lower.endsWith(".png") ||
            lower.endsWith(".webp")
    }

    private fun containerFromFileName(fileName: String): String {
        val dotIdx = fileName.lastIndexOf('.')
        if (dotIdx < 0 || dotIdx == fileName.length - 1) return "MP4"
        return fileName.substring(dotIdx + 1).uppercase()
    }

    private fun isVideoExtension(extUpper: String): Boolean {
        return extUpper == "MP4" ||
            extUpper == "3GP" ||
            extUpper == "MKV" ||
            extUpper == "WEBM" ||
            extUpper == "MOV"
    }

    private fun sanitizeCacheId(raw: String): String {
        return raw.replace(Regex("[^A-Za-z0-9._-]+"), "_").take(80)
    }

    private fun inspectAndListWhatsAppStatuses(tempDirPath: String): Map<String, Any> {
        val statusCacheDir = File(tempDirPath, "whatsapp_status_cache").apply {
            if (!exists()) mkdirs()
        }

        val itemsByKey = LinkedHashMap<String, Map<String, Any>>()
        var hasDirectOrSafAccess = false

        // 1. Check direct filesystem paths (works on Android <= 10 or when directly readable)
        @Suppress("DEPRECATION")
        val extRoot = Environment.getExternalStorageDirectory()
        val candidateDirs = listOf(
            Pair("WhatsApp", File(extRoot, "Android/media/com.whatsapp/WhatsApp/Media/.Statuses")),
            Pair("WhatsApp", File(extRoot, "WhatsApp/Media/.Statuses")),
            Pair(
                "WhatsApp Business",
                File(extRoot, "Android/media/com.whatsapp.w4b/WhatsApp Business/Media/.Statuses")
            ),
            Pair("WhatsApp Business", File(extRoot, "WhatsApp Business/Media/.Statuses"))
        )

        for ((sourceApp, dir) in candidateDirs) {
            try {
                if (dir.exists() && dir.canRead()) {
                    val files = dir.listFiles()
                    if (files != null) {
                        hasDirectOrSafAccess = true
                        for (f in files) {
                            if (!f.isFile || f.length() <= 0L) continue
                            val name = f.name ?: continue
                            if (!isSupportedStatusExtension(name)) continue
                            val ext = containerFromFileName(name)
                            val modMs = f.lastModified()
                            val size = f.length()
                            val key = "${name}_$size"
                            val safeLocalPath = ensureAsciiStatusCacheFile(
                                sourceFile = f,
                                cacheDir = statusCacheDir,
                                name = name,
                                sizeBytes = size,
                                lastModifiedMs = modMs
                            )
                            itemsByKey[key] = mapOf(
                                "id" to sanitizeCacheId("wa_${sourceApp}_${name}_$modMs"),
                                "fileName" to name,
                                "filePath" to safeLocalPath,
                                "container" to ext,
                                "isVideo" to isVideoExtension(ext),
                                "sizeBytes" to size,
                                "modifiedAtMs" to modMs,
                                "sourceApp" to sourceApp
                            )
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }

        // 2. Check persisted SAF DocumentTree URIs (Android 11+)
        val persistedPermissions = contentResolver.persistedUriPermissions
            .filter { it.isReadPermission }
            .map { it.uri }
        val savedUriStrings = getPersistedWhatsAppTreeUris()
        val candidateTreeUris = LinkedHashSet<Uri>().apply {
            addAll(persistedPermissions)
            for (raw in savedUriStrings) {
                try {
                    add(Uri.parse(raw))
                } catch (_: Exception) {
                }
            }
        }

        for (treeUri in candidateTreeUris) {
            try {
                val collected = collectStatusesFromSafTree(treeUri, statusCacheDir)
                if (collected.hasValidAccess) {
                    hasDirectOrSafAccess = true
                }
                for (item in collected.items) {
                    val key = "${item["fileName"]}_${item["sizeBytes"]}"
                    if (!itemsByKey.containsKey(key)) {
                        itemsByKey[key] = item
                    }
                }
            } catch (_: Exception) {
            }
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R && hasLegacyReadStoragePermission()) {
            hasDirectOrSafAccess = true
        }

        val sortedItems = itemsByKey.values.sortedByDescending {
            (it["modifiedAtMs"] as? Long) ?: 0L
        }

        return mapOf(
            "hasAccess" to hasDirectOrSafAccess,
            "requiresSafGrant" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && !hasDirectOrSafAccess),
            "sdkInt" to Build.VERSION.SDK_INT,
            "items" to sortedItems
        )
    }

    private fun ensureAsciiStatusCacheFile(
        sourceFile: File,
        cacheDir: File,
        name: String,
        sizeBytes: Long,
        lastModifiedMs: Long,
    ): String {
        val safeName = sanitizeCacheId(name)
        if (safeName == name && sourceFile.canRead()) {
            return sourceFile.absolutePath
        }
        val cached = File(cacheDir, "${lastModifiedMs}_$safeName")
        if (cached.exists() && cached.length() == sizeBytes) {
            return cached.absolutePath
        }
        FileInputStream(sourceFile).use { input ->
            FileOutputStream(cached).use { output ->
                input.copyTo(output, bufferSize = 128 * 1024)
            }
        }
        return cached.absolutePath
    }

    private data class SafStatusScanResult(
        val hasValidAccess: Boolean,
        val items: List<Map<String, Any>>,
    )

    private fun collectStatusesFromSafTree(
        treeUri: Uri,
        cacheDir: File,
    ): SafStatusScanResult {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val sourceApp = if (rootDocId.contains("w4b", ignoreCase = true) ||
            rootDocId.contains("Business", ignoreCase = true)
        ) {
            "WhatsApp Business"
        } else {
            "WhatsApp"
        }

        val targetDirs = ArrayDeque<String>()
        val visitedDirs = HashSet<String>()
        targetDirs.add(rootDocId)

        val foundItems = mutableListOf<Map<String, Any>>()
        var anyQuerySucceeded = false

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )

        while (targetDirs.isNotEmpty() && visitedDirs.size < 16) {
            val currentDocId = targetDirs.removeFirst()
            if (!visitedDirs.add(currentDocId)) continue

            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                treeUri,
                currentDocId
            )

            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                anyQuerySucceeded = true
                val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                while (cursor.moveToNext()) {
                    val docId = if (idCol >= 0) cursor.getString(idCol) else null
                    val displayName = if (nameCol >= 0) cursor.getString(nameCol) else null
                    val mimeType = if (mimeCol >= 0) cursor.getString(mimeCol) else null
                    val sizeBytes = if (sizeCol >= 0 && !cursor.isNull(sizeCol)) cursor.getLong(sizeCol) else 0L
                    val modMs = if (modCol >= 0 && !cursor.isNull(modCol)) cursor.getLong(modCol) else System.currentTimeMillis()

                    if (docId.isNullOrBlank() || displayName.isNullOrBlank()) continue

                    if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) {
                        val lowerName = displayName.lowercase()
                        if (lowerName == ".statuses" ||
                            lowerName == "media" ||
                            lowerName == "whatsapp" ||
                            lowerName == "whatsapp business"
                        ) {
                            targetDirs.add(docId)
                        }
                        continue
                    }

                    val isInsideStatuses = currentDocId.contains(".Statuses", ignoreCase = true) ||
                        rootDocId.contains(".Statuses", ignoreCase = true) ||
                        docId.contains(".Statuses", ignoreCase = true)
                    if (!isInsideStatuses) continue
                    if (!isSupportedStatusExtension(displayName) || sizeBytes <= 0L) continue

                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                    val safeName = sanitizeCacheId(displayName)
                    val cachedFile = File(cacheDir, "${modMs}_$safeName")
                    if (!cachedFile.exists() || cachedFile.length() != sizeBytes) {
                        try {
                            contentResolver.openInputStream(docUri)?.use { input ->
                                FileOutputStream(cachedFile).use { output ->
                                    input.copyTo(output, bufferSize = 128 * 1024)
                                }
                            }
                        } catch (_: Exception) {
                            continue
                        }
                    }

                    if (!cachedFile.exists() || cachedFile.length() <= 0L) continue
                    val ext = containerFromFileName(displayName)
                    foundItems.add(
                        mapOf(
                            "id" to sanitizeCacheId("wa_${sourceApp}_${displayName}_$modMs"),
                            "fileName" to displayName,
                            "filePath" to cachedFile.absolutePath,
                            "container" to ext,
                            "isVideo" to isVideoExtension(ext),
                            "sizeBytes" to cachedFile.length(),
                            "modifiedAtMs" to modMs,
                            "sourceApp" to sourceApp
                        )
                    )
                }
            }
        }

        return SafStatusScanResult(
            hasValidAccess = anyQuerySucceeded,
            items = foundItems
        )
    }
}
