package dev.sivaprasadnk.universal_video_downloader_mobile

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.media.ThumbnailUtils
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer

object NativeMediaProcessor {
    const val ALBUM_NAME = "SP Video Downloader"

    fun sanitizeCacheId(raw: String): String {
        return raw.replace(Regex("[^A-Za-z0-9._-]+"), "_").take(80)
    }

    fun sanitizeAsciiFileName(raw: String): String {
        val ascii = raw
            .replace(Regex("[^A-Za-z0-9._-]+"), "_")
            .replace(Regex("_+"), "_")
            .replace(Regex("^[._]+|[._]+$"), "")
        if (ascii.isEmpty()) return "sp_video_downloader_media"
        if (ascii.length <= 64) return ascii
        return ascii.substring(0, 64).replace(Regex("[._]+$"), "")
    }

    fun videoThumbCacheFileFor(sourceFile: File, thumbCacheDir: File): File {
        val key = sanitizeCacheId("${sourceFile.name}_${sourceFile.length()}_${sourceFile.lastModified()}")
        return File(thumbCacheDir, "vthumb_$key.jpg")
    }

    fun extractOrGetCachedVideoThumbnail(
        videoPath: String,
        thumbCacheDir: File,
    ): String? {
        val src = File(videoPath)
        if (!src.exists() || src.length() <= 0L) return null
        if (!thumbCacheDir.exists()) {
            thumbCacheDir.mkdirs()
        }
        val thumbFile = videoThumbCacheFileFor(src, thumbCacheDir)
        if (thumbFile.exists() && thumbFile.length() > 128L) {
            return thumbFile.absolutePath
        }

        var bitmap: Bitmap? = null
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(videoPath)
            val durMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            val targetTimeUs = when {
                durMs > 3000L -> 1_000_000L
                durMs > 300L -> (durMs * 1000L) / 3L
                else -> 0L
            }
            bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                retriever.getScaledFrameAtTime(
                    targetTimeUs,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    480,
                    480
                ) ?: retriever.getScaledFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    480,
                    480
                )
            } else {
                retriever.getFrameAtTime(targetTimeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            }
            if (bitmap == null) {
                bitmap = retriever.getFrameAtTime()
            }
        } catch (_: Exception) {
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }

        if (bitmap == null) {
            try {
                @Suppress("DEPRECATION")
                bitmap = ThumbnailUtils.createVideoThumbnail(
                    videoPath,
                    MediaStore.Images.Thumbnails.MINI_KIND
                )
            } catch (_: Exception) {
            }
        }

        val rawBitmap = bitmap ?: return null
        var finalBitmap = rawBitmap
        try {
            val maxDim = maxOf(rawBitmap.width, rawBitmap.height)
            if (maxDim > 480 && rawBitmap.width > 0 && rawBitmap.height > 0) {
                val scale = 480f / maxDim.toFloat()
                val targetW = (rawBitmap.width * scale).toInt().coerceAtLeast(1)
                val targetH = (rawBitmap.height * scale).toInt().coerceAtLeast(1)
                finalBitmap = Bitmap.createScaledBitmap(rawBitmap, targetW, targetH, true)
            }
            FileOutputStream(thumbFile).use { out ->
                finalBitmap.compress(Bitmap.CompressFormat.JPEG, 82, out)
            }
            if (finalBitmap !== rawBitmap) {
                finalBitmap.recycle()
            }
            rawBitmap.recycle()
        } catch (_: Exception) {
            try {
                thumbFile.delete()
            } catch (_: Exception) {
            }
            return null
        }

        return if (thumbFile.exists() && thumbFile.length() > 128L) {
            thumbFile.absolutePath
        } else {
            null
        }
    }

    fun muxVideoAndAudio(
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

    fun getVideoDurationMs(videoPath: String): Long {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(videoPath)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
        } catch (_: Exception) {
            0L
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    fun extractAudioFromVideo(
        videoPath: String,
        outputPath: String,
    ) {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(videoPath)
            var audioFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    extractor.selectTrack(i)
                    audioFormat = fmt
                    break
                }
            }
            if (audioFormat == null) {
                throw IllegalStateException("This video does not contain an audio track.")
            }

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val audioTrackIdx = muxer.addTrack(audioFormat)
            muxer.start()
            muxerStarted = true

            var maxInputSize = 512 * 1024
            if (audioFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                val reported = audioFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                if (reported > maxInputSize) maxInputSize = reported
            }

            val buffer = ByteBuffer.allocateDirect(maxInputSize)
            val bufferInfo = MediaCodec.BufferInfo()
            var lastPtsUs = -1L

            while (true) {
                buffer.clear()
                val sampleSize = extractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break
                val pts = extractor.sampleTime
                if (pts < 0) break
                if (pts <= lastPtsUs) {
                    extractor.advance()
                    continue
                }
                lastPtsUs = pts
                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = pts
                bufferInfo.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                muxer.writeSampleData(audioTrackIdx, buffer, bufferInfo)
                extractor.advance()
            }

            muxer.stop()
            muxerStarted = false
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {
            }
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
        }
    }

    fun trimVideoClip(
        videoPath: String,
        outputPath: String,
        startMs: Long,
        endMs: Long,
        container: String,
    ) {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val startUs = (startMs.coerceAtLeast(0L)) * 1000L
        val endUs = (endMs.coerceAtLeast(startMs + 500L)) * 1000L

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(videoPath)
            val outputFormat = if (container.lowercase().contains("webm")) {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
            } else {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            }
            muxer = MediaMuxer(outputPath, outputFormat)

            val indexMap = HashMap<Int, Int>()
            var maxBufferSize = 2 * 1024 * 1024

            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    extractor.selectTrack(i)
                    val dstIdx = muxer.addTrack(fmt)
                    indexMap[i] = dstIdx
                    if (fmt.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        val sz = fmt.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                        if (sz > maxBufferSize) maxBufferSize = sz
                    }
                }
            }
            if (indexMap.isEmpty()) {
                throw IllegalStateException("No playable tracks found in video.")
            }

            if (startUs > 0L) {
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            }

            muxer.start()
            muxerStarted = true

            val buffer = ByteBuffer.allocateDirect(maxBufferSize)
            val bufferInfo = MediaCodec.BufferInfo()
            var basePtsUs = -1L

            while (true) {
                val trackIndex = extractor.sampleTrackIndex
                if (trackIndex < 0) break
                val dstTrack = indexMap[trackIndex]
                if (dstTrack == null) {
                    extractor.advance()
                    continue
                }
                buffer.clear()
                val sampleSize = extractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break
                val sampleTimeUs = extractor.sampleTime
                if (sampleTimeUs < 0 || sampleTimeUs > endUs) break

                if (basePtsUs < 0L) {
                    basePtsUs = sampleTimeUs
                }
                val normalizedPts = (sampleTimeUs - basePtsUs).coerceAtLeast(0L)
                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = normalizedPts
                bufferInfo.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                muxer.writeSampleData(dstTrack, buffer, bufferInfo)
                extractor.advance()
            }

            muxer.stop()
            muxerStarted = false
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {
            }
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
        }
    }

    fun saveMediaToGallery(
        context: Context,
        filePath: String,
        fileName: String,
        extLower: String,
    ): Boolean {
        val srcFile = File(filePath)
        if (!srcFile.exists() || srcFile.length() <= 0L) return false

        val isVideo = extLower == "mp4" || extLower == "mov" || extLower == "webm" || extLower == "3gp" || extLower == "mkv"
        val isImage = extLower == "jpg" || extLower == "jpeg" || extLower == "png" || extLower == "webp"
        if (!isVideo && !isImage) return false

        val mimeType = mimeTypeForExt(extLower)
        val appCtx = context.applicationContext

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = appCtx.contentResolver
            val collection = if (isVideo) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            val baseDir = if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$baseDir/$ALBUM_NAME")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values) ?: return false
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(srcFile).use { input ->
                        input.copyTo(out, bufferSize = 256 * 1024)
                    }
                } ?: throw IllegalStateException("Null output stream")
                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, doneValues, null, null)
                return true
            } catch (_: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                return false
            }
        } else {
            return try {
                @Suppress("DEPRECATION")
                val pubDir = Environment.getExternalStoragePublicDirectory(
                    if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                )
                val albumDir = File(pubDir, ALBUM_NAME)
                if (!albumDir.exists()) albumDir.mkdirs()
                val dest = File(albumDir, fileName)
                FileInputStream(srcFile).use { input ->
                    FileOutputStream(dest).use { out ->
                        input.copyTo(out, bufferSize = 256 * 1024)
                    }
                }
                MediaScannerConnection.scanFile(
                    appCtx,
                    arrayOf(dest.absolutePath),
                    arrayOf(mimeType),
                    null
                )
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    fun saveFileToDownloads(
        context: Context,
        filePath: String,
        fileName: String,
        mimeType: String,
    ): String {
        val srcFile = File(filePath)
        if (!srcFile.exists()) {
            throw IllegalStateException("Source file does not exist: $filePath")
        }
        val appCtx = context.applicationContext

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = appCtx.contentResolver
            val contentValues = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    "${Environment.DIRECTORY_DOWNLOADS}/$ALBUM_NAME"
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
            val targetDir = File(downloadsRoot, ALBUM_NAME)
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
                appCtx,
                arrayOf(destFile.absolutePath),
                arrayOf(mimeType),
                null
            )
            return destFile.absolutePath
        }
    }

    fun mimeTypeForExt(extLower: String): String = when (extLower) {
        "mp4" -> "video/mp4"
        "webm" -> "video/webm"
        "mov" -> "video/quicktime"
        "3gp" -> "video/3gpp"
        "mkv" -> "video/x-matroska"
        "m4a" -> "audio/mp4"
        "mp3" -> "audio/mpeg"
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "webp" -> "image/webp"
        "vtt" -> "text/vtt"
        "srt" -> "application/x-subrip"
        else -> "application/octet-stream"
    }
}
