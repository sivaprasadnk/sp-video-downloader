import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';

class UniversalStorageService {
  static const MethodChannel _nativeChannel = MethodChannel(
    'dev.sivaprasadnk.universal_video_downloader_mobile/native_media',
  );
  static const String _indexFileName = 'omnisave_library_index.json';
  static const String _prefsFileName = 'omnisave_preferences.json';
  static const String _historyFileName = 'omnisave_extraction_history.json';
  static const String galleryAlbumName = 'SP Video Downloader';

  final Map<String, String> _videoThumbCache = {};
  final Map<String, Future<String?>> _inFlightThumbRequests = {};
  void Function(Map<String, dynamic> event)? _bgDownloadEventHandler;
  bool _nativeCallbackInstalled = false;

  bool get supportsNativeBackgroundDownload => !kIsWeb && Platform.isAndroid;

  void setBackgroundDownloadEventHandler(
    void Function(Map<String, dynamic> event)? handler,
  ) {
    _bgDownloadEventHandler = handler;
    if (!_nativeCallbackInstalled && !kIsWeb && Platform.isAndroid) {
      _nativeCallbackInstalled = true;
      _nativeChannel.setMethodCallHandler((call) async {
        if (call.method == 'onBackgroundDownloadEvent' &&
            call.arguments is Map) {
          final raw = call.arguments as Map<dynamic, dynamic>;
          final mapped = raw.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          _bgDownloadEventHandler?.call(mapped);
        }
      });
    }
  }

  Future<StudioPreferences> loadPreferences() async {
    try {
      final dir = await getLibraryDirectory();
      final file = File('${dir.path}/$_prefsFileName');
      if (!await file.exists()) return const StudioPreferences();
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map<String, dynamic>) {
        return StudioPreferences.fromJson(raw);
      }
      return const StudioPreferences();
    } catch (_) {
      return const StudioPreferences();
    }
  }

  Future<void> savePreferences(StudioPreferences prefs) async {
    try {
      final dir = await getLibraryDirectory();
      final file = File('${dir.path}/$_prefsFileName');
      await file.writeAsString(jsonEncode(prefs.toJson()));
    } catch (_) {}
  }

  Future<List<RecentExtractionRecord>> loadExtractionHistory() async {
    try {
      final dir = await getLibraryDirectory();
      final file = File('${dir.path}/$_historyFileName');
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(RecentExtractionRecord.fromJson)
          .where((r) => r.sourceUrl.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveExtractionHistory(
    List<RecentExtractionRecord> history,
  ) async {
    try {
      final dir = await getLibraryDirectory();
      final file = File('${dir.path}/$_historyFileName');
      await file.writeAsString(
        jsonEncode(history.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<bool> isWifiConnected() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final wifi = await _nativeChannel.invokeMethod<bool>('isWifiConnected');
      return wifi ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> enterPictureInPicture() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final ok =
          await _nativeChannel.invokeMethod<bool>('enterPictureInPicture');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> getActiveBackgroundDownload() async {
    if (!supportsNativeBackgroundDownload) return null;
    try {
      final raw = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getActiveBackgroundDownload',
      );
      if (raw == null) return null;
      return raw.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      return null;
    }
  }

  Future<bool> startNativeBackgroundDownload({
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    bool saveToGallery = true,
  }) async {
    if (!supportsNativeBackgroundDownload) return false;
    final libDir = await getLibraryDirectory();
    final workDir = await getTempWorkDirectory();
    final paired = stream.pairedAudioStream;

    final payload = <String, dynamic>{
      'mediaId': media.id,
      'platform': media.platform.name,
      'platformShortTag': media.platform.shortTag,
      'title': media.title,
      'author': media.author,
      'description': media.description,
      'sourceUrl': media.sourceUrl,
      'thumbnailUrl': media.thumbnailUrl,
      'streamId': stream.id,
      'streamLabel': stream.label,
      'qualityLabel': stream.qualityLabel,
      'container': stream.container,
      'category': stream.category.name,
      'downloadUrl': stream.downloadUrl,
      'estimatedSizeBytes': stream.estimatedSizeBytes,
      'ytVideoId': stream.ytVideoId,
      'ytStreamTag': stream.ytStreamTag,
      'durationSeconds': stream.durationSeconds,
      'requestHeaders': stream.requestHeaders,
      'libraryDirPath': libDir.path,
      'tempWorkDirPath': workDir.path,
      'saveToGallery': saveToGallery,
      if (paired != null)
        'pairedAudio': <String, dynamic>{
          'id': paired.id,
          'container': paired.container,
          'downloadUrl': paired.downloadUrl,
          'estimatedSizeBytes': paired.estimatedSizeBytes,
          'ytVideoId': paired.ytVideoId,
          'ytStreamTag': paired.ytStreamTag,
          'durationSeconds': paired.durationSeconds,
          'requestHeaders': paired.requestHeaders,
        },
    };

    final started = await _nativeChannel.invokeMethod<bool>(
      'startBackgroundDownload',
      <String, dynamic>{'payloadJson': jsonEncode(payload)},
    );
    return started ?? false;
  }

  Future<void> cancelNativeBackgroundDownload() async {
    if (!supportsNativeBackgroundDownload) return;
    try {
      await _nativeChannel.invokeMethod<bool>('cancelBackgroundDownload');
    } catch (_) {}
  }

  Future<Directory> getLibraryDirectory() async {
    final baseDir = await getApplicationDocumentsDirectory();
    final libDir = Directory('${baseDir.path}/omnisave_library');
    if (!await libDir.exists()) {
      await libDir.create(recursive: true);
    }
    return libDir;
  }

  Future<Directory> getVaultDirectory() async {
    final baseDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${baseDir.path}/omnisave_vault');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    final nomedia = File('${vaultDir.path}/.nomedia');
    if (!await nomedia.exists()) {
      try {
        await nomedia.writeAsString('');
      } catch (_) {}
    }
    return vaultDir;
  }

  Future<Directory> getTempWorkDirectory() async {
    final tempDir = await getTemporaryDirectory();
    final workDir = Directory('${tempDir.path}/omnisave_work');
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }
    return workDir;
  }

  String sanitizeFileName(String raw) {
    final ascii = raw
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    if (ascii.isEmpty) return 'sp_video_downloader_media';
    if (ascii.length <= 64) return ascii;
    return ascii.substring(0, 64).replaceAll(RegExp(r'[._]+$'), '');
  }

  Future<List<SavedUniversalMediaRecord>> loadSavedRecords() async {
    try {
      final dir = await getLibraryDirectory();
      final indexFile = File('${dir.path}/$_indexFileName');
      if (!await indexFile.exists()) return const [];
      final content = await indexFile.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is! List) return const [];
      final records = <SavedUniversalMediaRecord>[];
      for (final raw in decoded) {
        if (raw is Map<String, dynamic>) {
          final record = SavedUniversalMediaRecord.fromJson(raw);
          if (record.filePath.isNotEmpty &&
              await File(record.filePath).exists()) {
            records.add(record);
          }
        }
      }
      records.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return records;
    } catch (_) {
      return const [];
    }
  }

  Future<SavedUniversalMediaRecord> persistDownloadedFile({
    required File tempFile,
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    bool saveToGallery = true,
  }) async {
    final libDir = await getLibraryDirectory();
    final safeBase = sanitizeFileName(
      '${media.platform.shortTag}_${media.title}_${stream.qualityLabel}',
    );
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final ext = stream.container.toLowerCase().replaceAll('.', '');
    final fileName = '${safeBase}_$timestamp.$ext';
    final destPath = '${libDir.path}/$fileName';

    final savedFile = await tempFile.copy(destPath);
    try {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {}

    final sizeBytes = await savedFile.length();
    var savedToGallery = false;

    if (saveToGallery && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        if (ext == 'mp4' || ext == 'mov') {
          await Gal.putVideo(savedFile.path, album: galleryAlbumName);
          savedToGallery = true;
        } else if (ext == 'jpg' || ext == 'jpeg' || ext == 'png') {
          await Gal.putImage(savedFile.path, album: galleryAlbumName);
          savedToGallery = true;
        }
      } catch (_) {
        savedToGallery = false;
      }
    }

    String? publicDownloadsUri;
    if (!kIsWeb && Platform.isAndroid && !savedToGallery) {
      try {
        final mimeType = switch (ext) {
          'mp4' => 'video/mp4',
          'webm' => 'video/webm',
          'm4a' => 'audio/mp4',
          'mp3' => 'audio/mpeg',
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          'vtt' => 'text/vtt',
          'srt' => 'application/x-subrip',
          _ => 'application/octet-stream',
        };
        publicDownloadsUri = await _nativeChannel.invokeMethod<String>(
          'saveFileToPublicDownloads',
          {
            'filePath': savedFile.path,
            'fileName': fileName,
            'mimeType': mimeType,
          },
        );
      } catch (_) {
        publicDownloadsUri = null;
      }
    }

    var effectiveThumbnail = media.thumbnailUrl;
    if (effectiveThumbnail.isEmpty && stream.isVideo) {
      effectiveThumbnail = await generateVideoThumbnail(savedFile.path) ?? '';
    }

    final record = SavedUniversalMediaRecord(
      id: '${media.id}_$timestamp',
      platform: media.platform,
      title: media.title,
      author: media.author,
      qualityLabel: stream.qualityLabel,
      container: ext.toUpperCase(),
      filePath: savedFile.path,
      thumbnailUrl: effectiveThumbnail,
      savedAt: DateTime.now(),
      sizeBytes: sizeBytes,
      savedToGallery: savedToGallery,
      sourceUrl: media.sourceUrl,
      caption: media.description.trim().isNotEmpty
          ? media.description.trim()
          : media.title.trim(),
      publicDownloadsUri: publicDownloadsUri,
    );

    final existing = await loadSavedRecords();
    final updated = [record, ...existing];
    await _saveIndex(updated);
    return record;
  }

  Future<List<SavedUniversalMediaRecord>> deleteRecord(
    SavedUniversalMediaRecord record,
  ) async {
    return deleteRecordsBatch({record.id});
  }

  Future<List<SavedUniversalMediaRecord>> deleteRecordsBatch(
    Set<String> recordIds,
  ) async {
    final existing = await loadSavedRecords();
    for (final r in existing) {
      if (recordIds.contains(r.id)) {
        try {
          final f = File(r.filePath);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    }
    final updated =
        existing.where((r) => !recordIds.contains(r.id)).toList();
    await _saveIndex(updated);
    return updated;
  }

  Future<List<SavedUniversalMediaRecord>> toggleRecordFavorite(
    String recordId,
  ) async {
    final existing = await loadSavedRecords();
    final updated = existing
        .map(
          (r) => r.id == recordId ? r.copyWith(isFavorite: !r.isFavorite) : r,
        )
        .toList();
    await _saveIndex(updated);
    return updated;
  }

  Future<List<SavedUniversalMediaRecord>> renameRecord(
    String recordId,
    String newTitle,
  ) async {
    final cleaned = newTitle.trim();
    if (cleaned.isEmpty) return loadSavedRecords();
    final existing = await loadSavedRecords();
    final updated = existing
        .map((r) => r.id == recordId ? r.copyWith(title: cleaned) : r)
        .toList();
    await _saveIndex(updated);
    return updated;
  }

  Future<List<SavedUniversalMediaRecord>> setRecordsVaulted(
    Set<String> recordIds, {
    required bool toVault,
  }) async {
    final existing = await loadSavedRecords();
    Directory? targetDir;
    try {
      targetDir = toVault
          ? await getVaultDirectory()
          : await getLibraryDirectory();
    } catch (_) {
      targetDir = null;
    }

    final updated = <SavedUniversalMediaRecord>[];
    for (final rec in existing) {
      if (!recordIds.contains(rec.id) || rec.isVaulted == toVault) {
        updated.add(rec);
        continue;
      }

      var nextPath = rec.filePath;
      if (targetDir != null && rec.filePath.isNotEmpty) {
        try {
          final src = File(rec.filePath);
          if (await src.exists()) {
            final baseName = rec.filePath.split(RegExp(r'[/\\]')).last;
            final dest = File('${targetDir.path}/$baseName');
            if (src.path != dest.path) {
              await src.copy(dest.path);
              await src.delete();
              nextPath = dest.path;
            }
          }
        } catch (_) {}
      }
      updated.add(
        rec.copyWith(
          filePath: nextPath,
          isVaulted: toVault,
          savedToGallery: toVault ? false : rec.savedToGallery,
        ),
      );
    }

    await _saveIndex(updated);
    return updated;
  }

  /// Extracts the audio track from a downloaded video losslessly into an M4A record.
  Future<SavedUniversalMediaRecord?> extractAudioFromSavedVideo(
    SavedUniversalMediaRecord videoRecord,
  ) async {
    if (!videoRecord.isVideo) return null;
    final srcFile = File(videoRecord.filePath);
    if (!await srcFile.exists()) return null;

    final libDir = videoRecord.isVaulted
        ? await getVaultDirectory()
        : await getLibraryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final safeBase = sanitizeFileName('${videoRecord.platform.shortTag}_${videoRecord.title}_audio');
    final outPath = '${libDir.path}/${safeBase}_$ts.m4a';

    final ok = await extractAudioTrackNative(
      videoPath: videoRecord.filePath,
      outputPath: outPath,
    );
    if (!ok || !await File(outPath).exists()) return null;

    final outFile = File(outPath);
    final sizeBytes = await outFile.length();

    final audioRecord = SavedUniversalMediaRecord(
      id: '${videoRecord.id}_aud_$ts',
      platform: videoRecord.platform,
      title: '${videoRecord.title} (Audio)',
      author: videoRecord.author,
      qualityLabel: 'Extracted HQ M4A',
      container: 'M4A',
      filePath: outPath,
      thumbnailUrl: videoRecord.thumbnailUrl,
      savedAt: DateTime.now(),
      sizeBytes: sizeBytes,
      savedToGallery: false,
      sourceUrl: videoRecord.sourceUrl,
      caption: videoRecord.caption,
      isVaulted: videoRecord.isVaulted,
    );

    final existing = await loadSavedRecords();
    final updated = [audioRecord, ...existing];
    await _saveIndex(updated);
    return audioRecord;
  }

  Future<bool> extractAudioTrackNative({
    required String videoPath,
    required String outputPath,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final ok = await _nativeChannel.invokeMethod<bool>(
        'extractAudioFromVideo',
        <String, dynamic>{
          'videoPath': videoPath,
          'outputPath': outputPath,
        },
      );
      return ok == true && await File(outputPath).exists();
    } catch (_) {
      return false;
    }
  }

  /// Trims a video record between [startMs] and [endMs] losslessly and adds it to Saved Library.
  Future<SavedUniversalMediaRecord?> trimSavedVideoClip(
    SavedUniversalMediaRecord videoRecord, {
    required int startMs,
    required int endMs,
    String? clipSuffix,
    bool saveToGallery = true,
  }) async {
    if (!videoRecord.isVideo || endMs <= startMs) return null;
    final srcFile = File(videoRecord.filePath);
    if (!await srcFile.exists()) return null;

    final targetDir = videoRecord.isVaulted
        ? await getVaultDirectory()
        : await getLibraryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final ext = videoRecord.container.toLowerCase();
    final safeBase = sanitizeFileName(
      '${videoRecord.platform.shortTag}_${videoRecord.title}_clip',
    );
    final outPath = '${targetDir.path}/${safeBase}_$ts.$ext';

    final ok = await trimVideoClipNative(
      videoPath: videoRecord.filePath,
      outputPath: outPath,
      startMs: startMs,
      endMs: endMs,
      container: ext,
    );
    if (!ok || !await File(outPath).exists()) return null;

    final outFile = File(outPath);
    final sizeBytes = await outFile.length();
    var savedToGal = false;
    if (saveToGallery &&
        !videoRecord.isVaulted &&
        !kIsWeb &&
        (Platform.isAndroid || Platform.isIOS) &&
        (ext == 'mp4' || ext == 'mov')) {
      try {
        await Gal.putVideo(outPath, album: galleryAlbumName);
        savedToGal = true;
      } catch (_) {}
    }

    final durSec = ((endMs - startMs) / 1000).round();
    final labelSuffix = clipSuffix ?? 'Clip ${durSec}s';
    final thumb = await generateVideoThumbnail(outPath) ?? videoRecord.thumbnailUrl;

    final trimmedRecord = SavedUniversalMediaRecord(
      id: '${videoRecord.id}_trim_$ts',
      platform: videoRecord.platform,
      title: '${videoRecord.title} ($labelSuffix)',
      author: videoRecord.author,
      qualityLabel: '$labelSuffix • ${videoRecord.container}',
      container: videoRecord.container,
      filePath: outPath,
      thumbnailUrl: thumb,
      savedAt: DateTime.now(),
      sizeBytes: sizeBytes,
      savedToGallery: savedToGal,
      sourceUrl: videoRecord.sourceUrl,
      caption: videoRecord.caption,
      isVaulted: videoRecord.isVaulted,
    );

    final existing = await loadSavedRecords();
    final updated = [trimmedRecord, ...existing];
    await _saveIndex(updated);
    return trimmedRecord;
  }

  Future<bool> trimVideoClipNative({
    required String videoPath,
    required String outputPath,
    required int startMs,
    required int endMs,
    required String container,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final ok = await _nativeChannel.invokeMethod<bool>(
        'trimVideoClip',
        <String, dynamic>{
          'videoPath': videoPath,
          'outputPath': outputPath,
          'startMs': startMs,
          'endMs': endMs,
          'container': container,
        },
      );
      return ok == true && await File(outputPath).exists();
    } catch (_) {
      return false;
    }
  }

  /// Splits a long video into 30-second WhatsApp Status clips losslessly.
  Future<List<SavedUniversalMediaRecord>> splitVideoForWhatsAppStatus(
    SavedUniversalMediaRecord videoRecord, {
    int segmentSeconds = 30,
    bool saveToGallery = true,
  }) async {
    if (!videoRecord.isVideo) return const [];
    final durationMs = await getLocalVideoDurationMs(videoRecord.filePath);
    if (durationMs <= 0) return const [];

    final segMs = segmentSeconds * 1000;
    if (durationMs <= segMs) {
      final single = await trimSavedVideoClip(
        videoRecord,
        startMs: 0,
        endMs: durationMs,
        clipSuffix: 'WA Part 1',
        saveToGallery: saveToGallery,
      );
      return single != null ? [single] : const [];
    }

    final created = <SavedUniversalMediaRecord>[];
    var part = 1;
    for (var start = 0; start < durationMs && part <= 12; start += segMs) {
      final end = (start + segMs > durationMs) ? durationMs : (start + segMs);
      if (end - start < 1000) break;
      final clip = await trimSavedVideoClip(
        videoRecord,
        startMs: start,
        endMs: end,
        clipSuffix: 'WA Part $part',
        saveToGallery: saveToGallery,
      );
      if (clip != null) {
        created.add(clip);
      }
      part++;
    }
    return created;
  }

  Future<int> getLocalVideoDurationMs(String videoPath) async {
    if (kIsWeb || !Platform.isAndroid) return 0;
    try {
      final ms = await _nativeChannel.invokeMethod<int>(
        'getVideoDurationMs',
        <String, dynamic>{'videoPath': videoPath},
      );
      return ms ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Builds the caption text to include when sharing [record], omitting any platform label.
  /// Returns `null` when [includeCaption] is `false` or the record has no caption/title.
  static String? buildShareText(
    SavedUniversalMediaRecord record, {
    required bool includeCaption,
  }) {
    if (!includeCaption) return null;
    final text = record.shareCaption;
    return text.isNotEmpty ? text : null;
  }

  Future<void> shareSavedRecord(
    SavedUniversalMediaRecord record, {
    bool includeCaption = true,
  }) async {
    final file = File(record.filePath);
    if (!await file.exists()) return;
    final shareText = buildShareText(
      record,
      includeCaption: includeCaption,
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: shareText,
      ),
    );
  }

  Future<void> shareMultipleRecords(
    List<SavedUniversalMediaRecord> records,
  ) async {
    final xfiles = <XFile>[];
    for (final rec in records) {
      final file = File(rec.filePath);
      if (await file.exists()) {
        xfiles.add(XFile(file.path));
      }
    }
    if (xfiles.isEmpty) return;
    await SharePlus.instance.share(ShareParams(files: xfiles));
  }

  Future<bool> supportsAv1Muxing() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final supported = await _nativeChannel.invokeMethod<bool>(
        'supportsAv1Muxing',
      );
      return supported ?? true;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> muxVideoAndAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    required String container,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final ok = await _nativeChannel.invokeMethod<bool>(
        'muxVideoAndAudio',
        <String, dynamic>{
          'videoPath': videoPath,
          'audioPath': audioPath,
          'outputPath': outputPath,
          'container': container,
        },
      );
      return ok == true && await File(outputPath).exists();
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openDownloadsFolder() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _nativeChannel.invokeMethod<bool>('openDownloadsFolder');
    } catch (_) {}
  }

  Future<WhatsAppStatusFolderSnapshot> getWhatsAppStatuses() async {
    if (kIsWeb || !Platform.isAndroid) {
      return const WhatsAppStatusFolderSnapshot(
        hasAccess: false,
        requiresSafGrant: false,
        items: [],
      );
    }
    try {
      final workDir = await getTempWorkDirectory();
      final raw = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getWhatsAppStatuses',
        <String, dynamic>{'tempDirPath': workDir.path},
      );
      if (raw == null) {
        return const WhatsAppStatusFolderSnapshot(
          hasAccess: false,
          requiresSafGrant: true,
          items: [],
        );
      }
      final hasAccess = (raw['hasAccess'] as bool?) ?? false;
      final requiresSafGrant =
          (raw['requiresSafGrant'] as bool?) ?? !hasAccess;
      final rawItems = (raw['items'] as List<dynamic>?) ?? const [];
      final items = <WhatsAppStatusMediaItem>[];
      for (final item in rawItems) {
        if (item is Map) {
          final parsed = WhatsAppStatusMediaItem.fromMap(item);
          if (parsed.filePath.isNotEmpty) {
            items.add(parsed);
          }
        }
      }
      return WhatsAppStatusFolderSnapshot(
        hasAccess: hasAccess,
        requiresSafGrant: requiresSafGrant,
        items: items,
      );
    } catch (_) {
      return const WhatsAppStatusFolderSnapshot(
        hasAccess: false,
        requiresSafGrant: true,
        items: [],
      );
    }
  }

  Future<bool> requestWhatsAppStatusAccess({String variant = 'auto'}) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final granted = await _nativeChannel.invokeMethod<bool>(
        'requestWhatsAppStatusAccess',
        <String, dynamic>{'variant': variant},
      );
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> generateVideoThumbnail(String videoPath) async {
    if (videoPath.isEmpty || kIsWeb || !Platform.isAndroid) return null;
    final cached = _videoThumbCache[videoPath];
    if (cached != null && File(cached).existsSync()) {
      return cached;
    }
    final existingInFlight = _inFlightThumbRequests[videoPath];
    if (existingInFlight != null) {
      return existingInFlight;
    }
    final future = _generateVideoThumbnailInternal(videoPath);
    _inFlightThumbRequests[videoPath] = future;
    try {
      return await future;
    } finally {
      _inFlightThumbRequests.remove(videoPath);
    }
  }

  Future<String?> _generateVideoThumbnailInternal(String videoPath) async {
    try {
      final workDir = await getTempWorkDirectory();
      final thumbPath = await _nativeChannel.invokeMethod<String>(
        'generateVideoThumbnail',
        <String, dynamic>{
          'videoPath': videoPath,
          'tempDirPath': workDir.path,
        },
      );
      if (thumbPath != null &&
          thumbPath.isNotEmpty &&
          await File(thumbPath).exists()) {
        _videoThumbCache[videoPath] = thumbPath;
        return thumbPath;
      }
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<SavedUniversalMediaRecord> saveWhatsAppStatusItem(
    WhatsAppStatusMediaItem statusItem,
  ) async {
    final sourceFile = File(statusItem.filePath);
    if (!await sourceFile.exists()) {
      throw const FileSystemException('Status file is no longer available.');
    }

    final libDir = await getLibraryDirectory();
    final ext = statusItem.container.toLowerCase().replaceAll('.', '');
    final baseName = statusItem.fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    final safeBase = sanitizeFileName('WA_Status_$baseName');
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = '${safeBase}_$timestamp.$ext';
    final destPath = '${libDir.path}/$fileName';

    final savedFile = await sourceFile.copy(destPath);
    final sizeBytes = await savedFile.length();
    var savedToGallery = false;

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        if (statusItem.isVideo) {
          await Gal.putVideo(savedFile.path, album: galleryAlbumName);
          savedToGallery = true;
        } else {
          await Gal.putImage(savedFile.path, album: galleryAlbumName);
          savedToGallery = true;
        }
      } catch (_) {
        savedToGallery = false;
      }
    }

    String? publicDownloadsUri;
    if (!kIsWeb && Platform.isAndroid && !savedToGallery) {
      try {
        final mimeType = switch (ext) {
          'mp4' => 'video/mp4',
          '3gp' => 'video/3gpp',
          'mkv' => 'video/x-matroska',
          'webm' => 'video/webm',
          'mov' => 'video/quicktime',
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => 'application/octet-stream',
        };
        publicDownloadsUri = await _nativeChannel.invokeMethod<String>(
          'saveFileToPublicDownloads',
          {
            'filePath': savedFile.path,
            'fileName': fileName,
            'mimeType': mimeType,
          },
        );
      } catch (_) {
        publicDownloadsUri = null;
      }
    }

    var resolvedThumbnail = '';
    if (statusItem.isVideo) {
      if (statusItem.thumbnailPath.isNotEmpty &&
          await File(statusItem.thumbnailPath).exists()) {
        resolvedThumbnail = statusItem.thumbnailPath;
      } else {
        resolvedThumbnail = await generateVideoThumbnail(savedFile.path) ?? '';
      }
    } else {
      resolvedThumbnail = savedFile.path;
    }

    final record = SavedUniversalMediaRecord(
      id: '${statusItem.id}_$timestamp',
      platform: MediaPlatform.whatsapp,
      title: statusItem.displayTitle,
      author: '@${statusItem.sourceApp}',
      qualityLabel: statusItem.qualityLabel,
      container: ext.toUpperCase(),
      filePath: savedFile.path,
      thumbnailUrl: resolvedThumbnail,
      savedAt: DateTime.now(),
      sizeBytes: sizeBytes,
      savedToGallery: savedToGallery,
      sourceUrl: '',
      caption: '',
      publicDownloadsUri: publicDownloadsUri,
    );

    final existing = await loadSavedRecords();
    final updated = [record, ...existing];
    await _saveIndex(updated);
    return record;
  }

  Future<void> shareWhatsAppStatusItem(WhatsAppStatusMediaItem item) async {
    final file = File(item.filePath);
    if (!await file.exists()) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
      ),
    );
  }

  Future<void> _saveIndex(List<SavedUniversalMediaRecord> records) async {
    final dir = await getLibraryDirectory();
    final indexFile = File('${dir.path}/$_indexFileName');
    await indexFile.writeAsString(
      jsonEncode(records.map((r) => r.toJson()).toList()),
    );
  }
}
