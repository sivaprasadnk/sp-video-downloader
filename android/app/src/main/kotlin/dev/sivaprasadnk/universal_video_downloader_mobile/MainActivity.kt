package dev.sivaprasadnk.universal_video_downloader_mobile

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val shareChannelName = "dev.sivaprasadnk.universal_video_downloader_mobile/share_intent"
    private val nativeMediaChannelName = "dev.sivaprasadnk.universal_video_downloader_mobile/native_media"

    private val prefsName = "sp_video_downloader_prefs"
    private val prefKeyWhatsAppTreeUris = "whatsapp_status_tree_uris"
    private val reqWhatsAppFolderTree = 4101
    private val reqWhatsAppLegacyStoragePerm = 4102
    private val reqPostNotificationsPerm = 4103

    private var initialSharedText: String? = null
    private var pendingResumedSharedText: String? = null
    private var initialOpenRecordId: String? = null
    private var pendingResumedOpenRecordId: String? = null
    private var shareChannel: MethodChannel? = null
    private var nativeMediaChannel: MethodChannel? = null
    private var pendingWhatsAppGrantResult: MethodChannel.Result? = null
    private val ioExecutor = Executors.newCachedThreadPool()
    private val thumbExecutor = Executors.newFixedThreadPool(3)

    override fun onCreate(savedInstanceState: Bundle?) {
        initialOpenRecordId = consumeOpenSavedRecordId(intent)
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
                    "getInitialOpenRecordId" -> {
                        val pendingRec = initialOpenRecordId ?: consumeOpenSavedRecordId(intent)
                        initialOpenRecordId = null
                        result.success(pendingRec)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        val mediaChan = MethodChannel(messenger, nativeMediaChannelName)
        nativeMediaChannel = mediaChan

        BackgroundDownloadEngine.setEventListener { event ->
            mediaChan.invokeMethod("onBackgroundDownloadEvent", event)
        }

        mediaChan.setMethodCallHandler { call, result ->
            when (call.method) {
                "supportsAv1Muxing" -> {
                    result.success(Build.VERSION.SDK_INT >= 34)
                }

                "startBackgroundDownload" -> {
                    val payloadJson = call.argument<String>("payloadJson")
                    if (payloadJson.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing payloadJson", null)
                        return@setMethodCallHandler
                    }
                    ensurePostNotificationPermissionIfNeeded()
                    try {
                        BackgroundDownloadEngine.startDownload(this, payloadJson)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("BG_SERVICE_FAILED", e.message ?: "Could not start download", null)
                    }
                }

                "cancelBackgroundDownload" -> {
                    BackgroundDownloadEngine.requestCancel(this)
                    result.success(true)
                }

                "getActiveBackgroundDownload" -> {
                    result.success(BackgroundDownloadEngine.getOrRecoverActiveState(this))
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
                            NativeMediaProcessor.muxVideoAndAudio(videoPath, audioPath, outputPath, container)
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
                            val savedUri = NativeMediaProcessor.saveFileToDownloads(
                                this,
                                filePath,
                                fileName,
                                mimeType
                            )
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
                    val variant = call.argument<String>("variant") ?: "auto"
                    requestWhatsAppStatusFolderAccess(variant, result)
                }

                "generateVideoThumbnail" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val tempDirPath = call.argument<String>("tempDirPath") ?: cacheDir.absolutePath
                    if (videoPath.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    thumbExecutor.execute {
                        try {
                            val thumbDir = File(tempDirPath, "video_thumb_cache")
                            val thumbPath = NativeMediaProcessor.extractOrGetCachedVideoThumbnail(
                                videoPath,
                                thumbDir
                            )
                            runOnUiThread { result.success(thumbPath) }
                        } catch (_: Exception) {
                            runOnUiThread { result.success(null) }
                        }
                    }
                }

                "isWifiConnected" -> {
                    try {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                        val isWifi = if (cm == null) {
                            true
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val net = cm.activeNetwork
                            val caps = if (net != null) cm.getNetworkCapabilities(net) else null
                            caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                                caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true
                        } else {
                            @Suppress("DEPRECATION")
                            cm.activeNetworkInfo?.type == ConnectivityManager.TYPE_WIFI
                        }
                        result.success(isWifi)
                    } catch (_: Exception) {
                        result.success(true)
                    }
                }

                "enterPictureInPicture" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val params = PictureInPictureParams.Builder().build()
                            val ok = enterPictureInPictureMode(params)
                            result.success(ok)
                        } else {
                            result.success(false)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "getVideoDurationMs" -> {
                    val videoPath = call.argument<String>("videoPath")
                    if (videoPath.isNullOrBlank()) {
                        result.success(0)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        val dur = NativeMediaProcessor.getVideoDurationMs(videoPath)
                        runOnUiThread { result.success(dur) }
                    }
                }

                "extractAudioFromVideo" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (videoPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing videoPath or outputPath", null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        try {
                            NativeMediaProcessor.extractAudioFromVideo(videoPath, outputPath)
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            try {
                                File(outputPath).delete()
                            } catch (_: Exception) {
                            }
                            runOnUiThread {
                                result.error("AUDIO_EXTRACT_FAILED", e.message ?: "Failed to extract audio", null)
                            }
                        }
                    }
                }

                "trimVideoClip" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val outputPath = call.argument<String>("outputPath")
                    val startMs = (call.argument<Number>("startMs")?.toLong()) ?: 0L
                    val endMs = (call.argument<Number>("endMs")?.toLong()) ?: 0L
                    val container = call.argument<String>("container") ?: "mp4"
                    if (videoPath.isNullOrBlank() || outputPath.isNullOrBlank() || endMs <= startMs) {
                        result.error("INVALID_ARGS", "Invalid trim parameters", null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        try {
                            NativeMediaProcessor.trimVideoClip(
                                videoPath = videoPath,
                                outputPath = outputPath,
                                startMs = startMs,
                                endMs = endMs,
                                container = container
                            )
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            try {
                                File(outputPath).delete()
                            } catch (_: Exception) {
                            }
                            runOnUiThread {
                                result.error("TRIM_FAILED", e.message ?: "Failed to trim video", null)
                            }
                        }
                    }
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

        val openRecId = consumeOpenSavedRecordId(intent)
        if (!openRecId.isNullOrBlank()) {
            if (shareChannel != null) {
                pendingResumedOpenRecordId = openRecId
            } else {
                initialOpenRecordId = openRecId
            }
        }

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
        val channel = shareChannel
        val pendingOpen = pendingResumedOpenRecordId
        if (!pendingOpen.isNullOrBlank() && channel != null) {
            pendingResumedOpenRecordId = null
            window?.decorView?.post {
                channel.invokeMethod("onOpenSavedRecord", pendingOpen)
            }
        }

        val pending = pendingResumedSharedText
        if (!pending.isNullOrBlank() && channel != null) {
            pendingResumedSharedText = null
            // Post onto decorView so the window & network stack are fully foregrounded before Dart extracts.
            window?.decorView?.post {
                channel.invokeMethod("onSharedText", pending)
            }
        }
    }

    override fun onDestroy() {
        BackgroundDownloadEngine.setEventListener(null)
        nativeMediaChannel = null
        ioExecutor.shutdown()
        thumbExecutor.shutdown()
        super.onDestroy()
    }

    private fun ensurePostNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    reqPostNotificationsPerm
                )
            }
        }
    }

    private fun consumeOpenSavedRecordId(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action != BackgroundDownloadEngine.ACTION_OPEN_SAVED_RECORD) return null
        val recId = intent.getStringExtra(BackgroundDownloadEngine.EXTRA_SAVED_RECORD_ID)
            ?.trim()
            ?.ifBlank { null }
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(BackgroundDownloadEngine.EXTRA_SAVED_RECORD_ID)
        return recId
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

    private fun isPackageInstalled(packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun buildWhatsAppTreePickerIntent(targetRelPath: String): Intent {
        val storageManager = getSystemService(Context.STORAGE_SERVICE) as? StorageManager
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && storageManager != null) {
            storageManager.primaryStorageVolume.createOpenDocumentTreeIntent()
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        }
        intent.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
        )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val encodedRel = Uri.encode(targetRelPath)
            val baseInitial: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(DocumentsContract.EXTRA_INITIAL_URI)
            }
            val initialUri = if (baseInitial != null && baseInitial.toString().contains("/root/")) {
                Uri.parse("${baseInitial.toString().replace("/root/", "/document/")}%3A$encodedRel")
            } else {
                DocumentsContract.buildDocumentUri(
                    "com.android.externalstorage.documents",
                    "primary:$targetRelPath"
                )
            }
            intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialUri)
        }
        return intent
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

        val hasRegularWa = isPackageInstalled("com.whatsapp")
        val hasBusinessWa = isPackageInstalled("com.whatsapp.w4b")

        // Target non-hidden parent directories so DocumentsUI opens right inside
        // without failing on hidden dot-folders (.Statuses) or requiring manual folder taps.
        val targetRelPath = when (variant.lowercase()) {
            "all" -> "Android/media"
            "business", "w4b" -> "Android/media/com.whatsapp.w4b/WhatsApp Business/Media"
            "whatsapp" -> "Android/media/com.whatsapp/WhatsApp/Media"
            else -> when {
                hasRegularWa && hasBusinessWa -> "Android/media"
                hasBusinessWa && !hasRegularWa -> "Android/media/com.whatsapp.w4b/WhatsApp Business/Media"
                hasRegularWa -> "Android/media/com.whatsapp/WhatsApp/Media"
                else -> "Android/media"
            }
        }

        val treeIntent = buildWhatsAppTreePickerIntent(targetRelPath)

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
        return NativeMediaProcessor.sanitizeCacheId(raw)
    }

    private fun inspectAndListWhatsAppStatuses(tempDirPath: String): Map<String, Any> {
        val statusCacheDir = File(tempDirPath, "whatsapp_status_cache").apply {
            if (!exists()) mkdirs()
        }
        val thumbCacheDir = File(tempDirPath, "video_thumb_cache").apply {
            if (!exists()) mkdirs()
        }

        val itemsByKey = LinkedHashMap<String, MutableMap<String, Any>>()
        var hasDirectOrSafAccess = false

        // 1. Check direct filesystem paths across primary & dual-app storage roots
        @Suppress("DEPRECATION")
        val primaryExtRoot = Environment.getExternalStorageDirectory()
        val storageRoots = LinkedHashSet<File>().apply {
            add(primaryExtRoot)
            add(File("/storage/emulated/0"))
            add(File("/storage/emulated/999")) // Dual Apps / Clone space on Xiaomi/OnePlus/Samsung
        }

        val relativeCandidates = listOf(
            "WhatsApp" to "Android/media/com.whatsapp/WhatsApp/Media/.Statuses",
            "WhatsApp" to "Android/media/com.whatsapp/WhatsApp/Media/Statuses",
            "WhatsApp" to "WhatsApp/Media/.Statuses",
            "WhatsApp Business" to "Android/media/com.whatsapp.w4b/WhatsApp Business/Media/.Statuses",
            "WhatsApp Business" to "Android/media/com.whatsapp.w4b/WhatsApp Business/Media/Statuses",
            "WhatsApp Business" to "WhatsApp Business/Media/.Statuses"
        )

        for (root in storageRoots) {
            for ((sourceApp, relPath) in relativeCandidates) {
                try {
                    val dir = File(root, relPath)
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
                                if (itemsByKey.containsKey(key)) continue
                                val safeLocalPath = ensureAsciiStatusCacheFile(
                                    sourceFile = f,
                                    cacheDir = statusCacheDir,
                                    name = name,
                                    sizeBytes = size,
                                    lastModifiedMs = modMs
                                )
                                itemsByKey[key] = mutableMapOf(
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
                        itemsByKey[key] = item.toMutableMap()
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

        // Populate cached thumbnails immediately & warm up the first batch of uncached videos
        var inlineGeneratedCount = 0
        for (item in sortedItems) {
            val isVid = (item["isVideo"] as? Boolean) ?: false
            if (!isVid) continue
            val localPath = item["filePath"] as? String ?: continue
            val localFile = File(localPath)
            if (!localFile.exists()) continue
            val existingThumb = NativeMediaProcessor.videoThumbCacheFileFor(localFile, thumbCacheDir)
            if (existingThumb.exists() && existingThumb.length() > 128L) {
                item["thumbnailPath"] = existingThumb.absolutePath
            } else if (inlineGeneratedCount < 10) {
                val generated = NativeMediaProcessor.extractOrGetCachedVideoThumbnail(localPath, thumbCacheDir)
                if (!generated.isNullOrBlank()) {
                    item["thumbnailPath"] = generated
                    inlineGeneratedCount++
                }
            }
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

    private fun isDescendantOrSameDocId(parentDocId: String, childDocId: String): Boolean {
        if (parentDocId.endsWith(":")) {
            return childDocId.startsWith(parentDocId, ignoreCase = true)
        }
        return childDocId.equals(parentDocId, ignoreCase = true) ||
            childDocId.startsWith("$parentDocId/", ignoreCase = true)
    }

    private fun collectStatusesFromSafTree(
        treeUri: Uri,
        cacheDir: File,
    ): SafStatusScanResult {
        val rawRootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val rootDocId = if (rawRootDocId.endsWith(":")) rawRootDocId else rawRootDocId.trimEnd('/')
        val volume = rootDocId.substringBefore(':', "primary")

        val defaultSourceApp = if (rootDocId.contains("w4b", ignoreCase = true) ||
            rootDocId.contains("Business", ignoreCase = true)
        ) {
            "WhatsApp Business"
        } else {
            "WhatsApp"
        }

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )

        val foundByKey = LinkedHashMap<String, Map<String, Any>>()

        fun materializeStatusDoc(
            docId: String,
            displayName: String,
            sizeBytes: Long,
            modMs: Long,
            sourceApp: String,
        ) {
            if (!isSupportedStatusExtension(displayName) || sizeBytes <= 0L) return
            val key = "${displayName}_$sizeBytes"
            if (foundByKey.containsKey(key)) return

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
                    return
                }
            }
            if (!cachedFile.exists() || cachedFile.length() <= 0L) return
            val ext = containerFromFileName(displayName)
            foundByKey[key] = mapOf(
                "id" to sanitizeCacheId("wa_${sourceApp}_${displayName}_$modMs"),
                "fileName" to displayName,
                "filePath" to cachedFile.absolutePath,
                "container" to ext,
                "isVideo" to isVideoExtension(ext),
                "sizeBytes" to cachedFile.length(),
                "modifiedAtMs" to modMs,
                "sourceApp" to sourceApp
            )
        }

        // Direct O(1) lookup of hidden .Statuses directories under ANY granted parent tree
        // (e.g., Android/media, com.whatsapp, WhatsApp, Media, or .Statuses itself).
        // Because FileSystemProvider omits dot-prefixed folders when listing parent directories,
        // querying the exact .Statuses child document ID directly bypasses hidden-folder filtering.
        val knownStatusDocTargets = LinkedHashSet<Pair<String, String>>().apply {
            add("WhatsApp" to "$volume:Android/media/com.whatsapp/WhatsApp/Media/.Statuses")
            add("WhatsApp" to "$volume:Android/media/com.whatsapp/WhatsApp/Media/Statuses")
            add("WhatsApp" to "$volume:WhatsApp/Media/.Statuses")
            add("WhatsApp Business" to "$volume:Android/media/com.whatsapp.w4b/WhatsApp Business/Media/.Statuses")
            add("WhatsApp Business" to "$volume:Android/media/com.whatsapp.w4b/WhatsApp Business/Media/Statuses")
            add("WhatsApp Business" to "$volume:WhatsApp Business/Media/.Statuses")
            if (rootDocId.endsWith("/.Statuses", ignoreCase = true) ||
                rootDocId.endsWith("/Statuses", ignoreCase = true)
            ) {
                add(defaultSourceApp to rootDocId)
            } else if (rootDocId.endsWith("/Media", ignoreCase = true)) {
                add(defaultSourceApp to "$rootDocId/.Statuses")
                add(defaultSourceApp to "$rootDocId/Statuses")
            }
        }

        val matchingTargets = knownStatusDocTargets.filter { (_, targetDocId) ->
            isDescendantOrSameDocId(rootDocId, targetDocId)
        }

        var directStatusDirQueried = false
        for ((targetSourceApp, statusDirDocId) in matchingTargets) {
            try {
                val statusChildrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                    treeUri,
                    statusDirDocId
                )
                contentResolver.query(statusChildrenUri, projection, null, null, null)?.use { cursor ->
                    directStatusDirQueried = true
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
                        if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) continue
                        materializeStatusDoc(docId, displayName, sizeBytes, modMs, targetSourceApp)
                    }
                }
            } catch (_: Exception) {
            }
        }

        // Verify whether the tree root itself is still readable & relevant to WhatsApp
        var rootTreeReadable = directStatusDirQueried
        if (!rootTreeReadable && matchingTargets.isNotEmpty()) {
            try {
                val rootChildrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                    treeUri,
                    rawRootDocId
                )
                contentResolver.query(rootChildrenUri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null)?.use {
                    rootTreeReadable = true
                }
            } catch (_: Exception) {
            }
        }

        // Fallback BFS traversal if custom subfolder layout exists
        if (foundByKey.isEmpty() && (matchingTargets.isNotEmpty() || rootDocId.contains("whatsapp", ignoreCase = true))) {
            val targetDirs = ArrayDeque<String>()
            val visitedDirs = HashSet<String>()
            targetDirs.add(rawRootDocId)

            while (targetDirs.isNotEmpty() && visitedDirs.size < 64) {
                val currentDocId = targetDirs.removeFirst()
                if (!visitedDirs.add(currentDocId)) continue

                try {
                    val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                        treeUri,
                        currentDocId
                    )
                    contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                        rootTreeReadable = true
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
                                    lowerName == "statuses" ||
                                    lowerName == "media" ||
                                    lowerName == "whatsapp" ||
                                    lowerName == "whatsapp business" ||
                                    lowerName == "com.whatsapp" ||
                                    lowerName == "com.whatsapp.w4b" ||
                                    lowerName == "android"
                                ) {
                                    targetDirs.add(docId)
                                }
                                continue
                            }

                            val isInsideStatuses = currentDocId.contains("Statuses", ignoreCase = true) ||
                                rootDocId.contains("Statuses", ignoreCase = true) ||
                                docId.contains("Statuses", ignoreCase = true)
                            if (!isInsideStatuses) continue
                            val itemSource = if (docId.contains("w4b", ignoreCase = true) ||
                                docId.contains("Business", ignoreCase = true)
                            ) {
                                "WhatsApp Business"
                            } else {
                                defaultSourceApp
                            }
                            materializeStatusDoc(docId, displayName, sizeBytes, modMs, itemSource)
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }

        val coversWhatsApp = matchingTargets.isNotEmpty() ||
            rootDocId.contains("whatsapp", ignoreCase = true) ||
            rootDocId.contains("Statuses", ignoreCase = true)

        return SafStatusScanResult(
            hasValidAccess = coversWhatsApp && (rootTreeReadable || foundByKey.isNotEmpty()),
            items = foundByKey.values.toList()
        )
    }
}
