import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:universal_video_downloader_mobile/data/services/app_update_service.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_extractor_service.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_storage_service.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';

class UniversalDownloaderViewModel extends ChangeNotifier {
  UniversalDownloaderViewModel({
    UniversalExtractorService? extractorService,
    UniversalStorageService? storageService,
    AppUpdateService? updateService,
    Duration shareRetryDelay = const Duration(milliseconds: 650),
  })  : _extractor = extractorService ?? UniversalExtractorService(),
        _storage = storageService ?? UniversalStorageService(),
        _updateService = updateService ?? AppUpdateService(),
        _shareRetryDelay = shareRetryDelay {
    _storage.setBackgroundDownloadEventHandler(_handleBackgroundDownloadEvent);
  }

  static const MethodChannel _shareChannel = MethodChannel(
    'dev.sivaprasadnk.universal_video_downloader_mobile/share_intent',
  );

  final UniversalExtractorService _extractor;
  final UniversalStorageService _storage;
  final AppUpdateService _updateService;
  final Duration _shareRetryDelay;
  int _extractGeneration = 0;
  int _downloadGeneration = 0;

  bool _isDarkMode = true;
  bool get isDarkMode => _isDarkMode;

  bool _isExtracting = false;
  bool get isExtracting => _isExtracting;

  bool _autoDownloadOnShare = false;
  bool get autoDownloadOnShare => _autoDownloadOnShare;

  bool _autoDetectClipboard = true;
  bool get autoDetectClipboard => _autoDetectClipboard;

  String? _detectedClipboardUrl;
  String? get detectedClipboardUrl => _detectedClipboardUrl;

  String? _lastSharedSourceUrl;
  String? get lastSharedSourceUrl => _lastSharedSourceUrl;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  String? _statusMessage;
  String? get statusMessage => _statusMessage;

  ExtractedMediaDetails? _currentMedia;
  ExtractedMediaDetails? get currentMedia => _currentMedia;

  ExtractedMediaDetails? _pendingSharedMediaForPrompt;
  ExtractedMediaDetails? get pendingSharedMediaForPrompt =>
      _pendingSharedMediaForPrompt;

  int _sharePromptNonce = 0;
  int get sharePromptNonce => _sharePromptNonce;

  void clearPendingSharedPrompt() {
    if (_pendingSharedMediaForPrompt != null) {
      _pendingSharedMediaForPrompt = null;
      notifyListeners();
    }
  }

  SavedUniversalMediaRecord? _pendingOpenSavedRecord;
  SavedUniversalMediaRecord? get pendingOpenSavedRecord =>
      _pendingOpenSavedRecord;

  int _openSavedRecordNonce = 0;
  int get openSavedRecordNonce => _openSavedRecordNonce;

  void clearPendingOpenSavedRecord() {
    if (_pendingOpenSavedRecord != null) {
      _pendingOpenSavedRecord = null;
      notifyListeners();
    }
  }

  Completer<bool>? _activeBgDownloadCompleter;

  ActiveDownloadProgress? _activeDownload;
  ActiveDownloadProgress? get activeDownload => _activeDownload;
  String? get activeDownloadStreamId => _activeDownload?.streamId;

  SavedUniversalMediaRecord? _lastSavedRecord;
  SavedUniversalMediaRecord? get lastSavedRecord => _lastSavedRecord;

  String? _lastSavedStreamId;
  String? get lastSavedStreamId => _lastSavedStreamId;

  final Map<String, String> _streamErrors = {};
  Map<String, String> get streamErrors => Map.unmodifiable(_streamErrors);
  String? errorForStream(String streamId) => _streamErrors[streamId];

  List<SavedUniversalMediaRecord> _savedRecords = const [];
  List<SavedUniversalMediaRecord> get savedRecords => _savedRecords;

  MediaPlatform? _libraryFilterPlatform;
  MediaPlatform? get libraryFilterPlatform => _libraryFilterPlatform;

  AppVersionInfo _appVersionInfo = AppVersionInfo.fallback;
  AppVersionInfo get appVersionInfo => _appVersionInfo;

  bool _isCheckingForUpdates = false;
  bool get isCheckingForUpdates => _isCheckingForUpdates;

  AppUpdateCandidate? _availableUpdate;
  AppUpdateCandidate? get availableUpdate => _availableUpdate;

  String? _updateStatusMessage;
  String? get updateStatusMessage => _updateStatusMessage;

  List<WhatsAppStatusMediaItem> _whatsappStatuses = const [];
  List<WhatsAppStatusMediaItem> get whatsappStatuses => _whatsappStatuses;

  bool _isLoadingWhatsAppStatuses = false;
  bool get isLoadingWhatsAppStatuses => _isLoadingWhatsAppStatuses;

  bool _hasWhatsAppStatusAccess = false;
  bool get hasWhatsAppStatusAccess => _hasWhatsAppStatusAccess;

  bool _requiresWhatsAppSafGrant = false;
  bool get requiresWhatsAppSafGrant => _requiresWhatsAppSafGrant;

  bool _hasAttemptedAutoWhatsAppPermission = false;
  Future<void>? _inFlightWhatsAppLoad;

  final Set<String> _savedWhatsAppStatusIds = {};
  final Set<String> _savingWhatsAppStatusIds = {};

  bool isSavingWhatsAppStatus(String statusId) =>
      _savingWhatsAppStatusIds.contains(statusId);

  bool isWhatsAppStatusSaved(WhatsAppStatusMediaItem item) =>
      _savedWhatsAppStatusIds.contains(item.id) ||
      _savedRecords.any((r) => r.id.startsWith('${item.id}_'));

  List<SavedUniversalMediaRecord> get filteredSavedRecords {
    if (_libraryFilterPlatform == null) return _savedRecords;
    return _savedRecords
        .where((r) => r.platform == _libraryFilterPlatform)
        .toList();
  }

  bool get isBusyWithDownload =>
      _activeDownload != null &&
      (_activeDownload!.phase == DownloadPhase.connecting ||
          _activeDownload!.phase == DownloadPhase.downloading ||
          _activeDownload!.phase == DownloadPhase.merging ||
          _activeDownload!.phase == DownloadPhase.saving);

  Future<void> initialize({
    required void Function(String sharedUrl) onSharedLinkReceived,
  }) async {
    _savedRecords = await _storage.loadSavedRecords();
    _appVersionInfo = await _updateService.getCurrentVersionInfo();
    notifyListeners();

    // Preload WhatsApp statuses automatically when already readable.
    loadWhatsAppStatuses();

    // Re-attach to any active native background download (e.g., if Activity was killed mid-download).
    final activeBg = await _storage.getActiveBackgroundDownload();
    if (activeBg != null) {
      _applyBackgroundDownloadProgressEvent(activeBg);
    }

    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        final raw = call.arguments as String?;
        if (raw != null && raw.trim().isNotEmpty) {
          final clean =
              UniversalExtractorService.extractUrlFromSharedText(raw) ??
                  raw.trim();
          onSharedLinkReceived(clean);
          await handleIncomingSharedLink(clean);
        }
      } else if (call.method == 'onOpenSavedRecord') {
        final recordId = call.arguments as String?;
        if (recordId != null && recordId.trim().isNotEmpty) {
          await openSavedRecordById(recordId.trim());
        }
      }
    });

    try {
      final openRecId =
          await _shareChannel.invokeMethod<String>('getInitialOpenRecordId');
      if (openRecId != null && openRecId.trim().isNotEmpty) {
        await openSavedRecordById(openRecId.trim());
        return;
      }

      final initialShared =
          await _shareChannel.invokeMethod<String>('getInitialSharedText');
      if (initialShared != null && initialShared.trim().isNotEmpty) {
        final clean =
            UniversalExtractorService.extractUrlFromSharedText(initialShared) ??
                initialShared.trim();
        onSharedLinkReceived(clean);
        await handleIncomingSharedLink(clean);
      } else {
        await checkClipboardForMediaUrl();
      }
    } catch (_) {
      await checkClipboardForMediaUrl();
    }
  }

  Future<void> openSavedRecordById(String recordId) async {
    _savedRecords = await _storage.loadSavedRecords();
    final match = _savedRecords.where((r) => r.id == recordId).firstOrNull ??
        (_savedRecords.isNotEmpty ? _savedRecords.first : null);
    if (match != null) {
      _pendingOpenSavedRecord = match;
      _openSavedRecordNonce++;
      notifyListeners();
    }
  }

  void toggleTheme() {
    _isDarkMode = !_isDarkMode;
    notifyListeners();
  }

  void setAutoDownloadOnShare(bool value) {
    _autoDownloadOnShare = value;
    notifyListeners();
  }

  void setAutoDetectClipboard(bool value) {
    _autoDetectClipboard = value;
    if (!value) {
      _detectedClipboardUrl = null;
    }
    notifyListeners();
  }

  void setLibraryFilterPlatform(MediaPlatform? platform) {
    _libraryFilterPlatform = platform;
    notifyListeners();
  }

  void dismissClipboardBanner() {
    _detectedClipboardUrl = null;
    notifyListeners();
  }

  Future<void> checkClipboardForMediaUrl() async {
    if (!_autoDetectClipboard) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      final url = UniversalExtractorService.extractUrlFromSharedText(text);
      if (url != null &&
          url != _currentMedia?.sourceUrl &&
          url != _lastSharedSourceUrl) {
        _detectedClipboardUrl = url;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Called automatically when another app shares a link to SP Video Downloader via the Android Share Sheet.
  Future<void> handleIncomingSharedLink(String rawSharedText) async {
    final cleanUrl =
        UniversalExtractorService.extractUrlFromSharedText(rawSharedText) ??
            rawSharedText.trim();
    if (cleanUrl.isEmpty) return;
    _lastSharedSourceUrl = cleanUrl;
    _detectedClipboardUrl = null;
    _pendingSharedMediaForPrompt = null;

    await extractFromUrl(cleanUrl, detectedFromShare: true);

    if (_currentMedia != null && _currentMedia!.streams.isNotEmpty) {
      if (_autoDownloadOnShare && _currentMedia!.videoStreams.isNotEmpty) {
        await downloadStream(_currentMedia!.videoStreams.first);
      } else {
        _pendingSharedMediaForPrompt = _currentMedia;
        _sharePromptNonce++;
        notifyListeners();
      }
    }
  }

  Future<void> extractFromUrl(
    String rawInput, {
    bool detectedFromShare = false,
  }) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      _errorMessage =
          'Share a video from YouTube, Instagram, Facebook, X/Twitter, TikTok, or paste a link first.';
      _statusMessage = null;
      notifyListeners();
      return;
    }

    final gen = ++_extractGeneration;
    if (_currentMedia?.sourceUrl != trimmed) {
      _currentMedia = null;
    }
    _isExtracting = true;
    _errorMessage = null;
    _statusMessage = null;
    _lastSavedRecord = null;
    _lastSavedStreamId = null;
    _streamErrors.clear();
    _detectedClipboardUrl = null;
    notifyListeners();

    final maxAttempts = detectedFromShare ? 3 : 1;
    Object? lastError;

    try {
      final allowAv1Mux = await _storage.supportsAv1Muxing();
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        if (gen != _extractGeneration) return;
        try {
          final media = await _extractor.extractMedia(
            trimmed,
            detectedFromShare: detectedFromShare,
            allowAv1Mux: allowAv1Mux,
          );
          if (gen != _extractGeneration) return;
          _currentMedia = media;
          _statusMessage = detectedFromShare
              ? 'Auto-detected ${media.platform.displayName} link from Share! Found ${media.streams.length} stream(s).'
              : 'Detected ${media.platform.displayName} • ${media.streams.length} downloadable stream(s) ready.';
          return;
        } on FormatException {
          rethrow;
        } catch (e) {
          lastError = e;
          if (attempt + 1 < maxAttempts && gen == _extractGeneration) {
            await Future<void>.delayed(_shareRetryDelay);
          }
        }
      }

      if (gen != _extractGeneration) return;
      _errorMessage = 'Could not extract media: $lastError';
    } on FormatException catch (e) {
      if (gen != _extractGeneration) return;
      _errorMessage = e.message;
    } finally {
      if (gen == _extractGeneration) {
        _isExtracting = false;
        notifyListeners();
      }
    }
  }

  void _safeDeleteTempFile(File? file) {
    if (file == null) return;
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  Future<bool> downloadStream(MediaStreamOption stream) async {
    final media = _currentMedia;
    if (media == null || isBusyWithDownload) return false;

    final dlGen = ++_downloadGeneration;
    _errorMessage = null;
    _statusMessage = null;
    _lastSavedRecord = null;
    _lastSavedStreamId = null;
    _streamErrors.remove(stream.id);
    _activeDownload = ActiveDownloadProgress(
      mediaId: media.id,
      streamId: stream.id,
      streamLabel: '${stream.label} (${stream.qualityLabel})',
      phase: DownloadPhase.connecting,
    );
    notifyListeners();

    if (_storage.supportsNativeBackgroundDownload) {
      final completer = Completer<bool>();
      _activeBgDownloadCompleter = completer;
      try {
        final started = await _storage.startNativeBackgroundDownload(
          media: media,
          stream: stream,
        );
        if (started) {
          return await completer.future;
        }
      } catch (_) {
        // Fall through to in-isolate download if foreground service launch fails.
      } finally {
        if (identical(_activeBgDownloadCompleter, completer)) {
          _activeBgDownloadCompleter = null;
        }
      }
    }

    File? tempFile;
    File? tempVideoFile;
    File? tempAudioFile;

    try {
      final workDir = await _storage.getTempWorkDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      tempFile = File('${workDir.path}/temp_$ts.${stream.container}');
      final pairedAudio = stream.pairedAudioStream;

      if (pairedAudio != null) {
        tempVideoFile =
            File('${workDir.path}/temp_${ts}_v.${stream.container}');
        tempAudioFile =
            File('${workDir.path}/temp_${ts}_a.${pairedAudio.container}');

        final estVideoBytes = stream.estimatedSizeBytes;
        final estAudioBytes = pairedAudio.estimatedSizeBytes;
        final combinedEst = (estVideoBytes > 0 && estAudioBytes > 0)
            ? estVideoBytes + estAudioBytes
            : 0;
        var completedVideoBytes = 0;

        await _extractor.downloadStreamToFile(
          stream: stream,
          destinationFile: tempVideoFile,
          onProgress: (received, total) {
            if (dlGen != _downloadGeneration) return;
            completedVideoBytes = received;
            final effectiveTotal = combinedEst > 0
                ? combinedEst
                : (total > 0 ? total + estAudioBytes : 0);
            _activeDownload = ActiveDownloadProgress(
              mediaId: media.id,
              streamId: stream.id,
              streamLabel: '${stream.label} (${stream.qualityLabel})',
              phase: DownloadPhase.downloading,
              receivedBytes: received,
              totalBytes: effectiveTotal,
              stagePrefix: 'Video',
            );
            notifyListeners();
          },
        );
        if (dlGen != _downloadGeneration) {
          throw const UniversalDownloadCancelledException();
        }
        if (tempVideoFile.existsSync()) {
          completedVideoBytes = tempVideoFile.lengthSync();
        }

        await _extractor.downloadStreamToFile(
          stream: pairedAudio,
          destinationFile: tempAudioFile,
          onProgress: (received, total) {
            if (dlGen != _downloadGeneration) return;
            final combinedRecv = completedVideoBytes + received;
            final effectiveTotal = combinedEst > 0
                ? combinedEst
                : (total > 0 ? completedVideoBytes + total : 0);
            _activeDownload = ActiveDownloadProgress(
              mediaId: media.id,
              streamId: stream.id,
              streamLabel: '${stream.label} (${stream.qualityLabel})',
              phase: DownloadPhase.downloading,
              receivedBytes: combinedRecv,
              totalBytes: effectiveTotal,
              stagePrefix: 'Audio',
            );
            notifyListeners();
          },
        );
        if (dlGen != _downloadGeneration) {
          throw const UniversalDownloadCancelledException();
        }

        _activeDownload = ActiveDownloadProgress(
          mediaId: media.id,
          streamId: stream.id,
          streamLabel: '${stream.label} (${stream.qualityLabel})',
          phase: DownloadPhase.merging,
        );
        notifyListeners();

        final muxedOk = await _storage.muxVideoAndAudio(
          videoPath: tempVideoFile.path,
          audioPath: tempAudioFile.path,
          outputPath: tempFile.path,
          container: stream.container,
        );
        if (dlGen != _downloadGeneration) {
          throw const UniversalDownloadCancelledException();
        }

        if (!muxedOk) {
          if (tempVideoFile.existsSync()) {
            tempVideoFile.renameSync(tempFile.path);
          } else {
            throw const FileSystemException(
              'Video track missing after download.',
            );
          }
        }
      } else {
        await _extractor.downloadStreamToFile(
          stream: stream,
          destinationFile: tempFile,
          onProgress: (received, total) {
            if (dlGen != _downloadGeneration) return;
            _activeDownload = ActiveDownloadProgress(
              mediaId: media.id,
              streamId: stream.id,
              streamLabel: '${stream.label} (${stream.qualityLabel})',
              phase: DownloadPhase.downloading,
              receivedBytes: received,
              totalBytes: total,
            );
            notifyListeners();
          },
        );
        if (dlGen != _downloadGeneration) {
          throw const UniversalDownloadCancelledException();
        }
      }

      _activeDownload = ActiveDownloadProgress(
        mediaId: media.id,
        streamId: stream.id,
        streamLabel: '${stream.label} (${stream.qualityLabel})',
        phase: DownloadPhase.saving,
      );
      notifyListeners();

      final saved = await _storage.persistDownloadedFile(
        tempFile: tempFile,
        media: media,
        stream: stream,
      );
      _savedRecords = await _storage.loadSavedRecords();
      _lastSavedRecord = saved;
      _lastSavedStreamId = stream.id;
      _streamErrors.remove(stream.id);
      _activeDownload = null;
      _statusMessage = saved.savedToGallery
          ? 'Saved to Gallery (${saved.formattedSize})'
          : 'Saved to Downloads (${saved.formattedSize})';
      return true;
    } catch (e) {
      _activeDownload = null;
      _safeDeleteTempFile(tempFile);
      if (e is UniversalDownloadCancelledException) {
        _statusMessage = 'Download cancelled.';
      } else {
        _streamErrors[stream.id] = 'Download failed: $e';
      }
      return false;
    } finally {
      _safeDeleteTempFile(tempVideoFile);
      _safeDeleteTempFile(tempAudioFile);
      notifyListeners();
    }
  }

  void cancelActiveOperation() {
    _extractGeneration++;
    _downloadGeneration++;
    _extractor.cancelActiveOperations();
    _storage.cancelNativeBackgroundDownload();
    final pendingBg = _activeBgDownloadCompleter;
    _activeBgDownloadCompleter = null;
    if (pendingBg != null && !pendingBg.isCompleted) {
      pendingBg.complete(false);
    }
    _activeDownload = null;
    _isExtracting = false;
    _statusMessage = 'Cancelled active operation.';
    notifyListeners();
  }

  void _applyBackgroundDownloadProgressEvent(Map<String, dynamic> event) {
    final phaseStr = (event['phase'] as String?) ?? 'downloading';
    final phase = switch (phaseStr) {
      'connecting' => DownloadPhase.connecting,
      'downloading' => DownloadPhase.downloading,
      'merging' => DownloadPhase.merging,
      'saving' => DownloadPhase.saving,
      'completed' => DownloadPhase.completed,
      'failed' => DownloadPhase.failed,
      'cancelled' => DownloadPhase.cancelled,
      _ => DownloadPhase.downloading,
    };

    if (phase == DownloadPhase.connecting ||
        phase == DownloadPhase.downloading ||
        phase == DownloadPhase.merging ||
        phase == DownloadPhase.saving) {
      _activeDownload = ActiveDownloadProgress(
        mediaId: (event['mediaId'] as String?) ?? '',
        streamId: (event['streamId'] as String?) ?? '',
        streamLabel: (event['streamLabel'] as String?) ?? 'Video',
        phase: phase,
        receivedBytes: (event['receivedBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (event['totalBytes'] as num?)?.toInt() ?? 0,
        stagePrefix: event['stagePrefix'] as String?,
      );
      notifyListeners();
    }
  }

  Future<void> _handleBackgroundDownloadEvent(
    Map<String, dynamic> event,
  ) async {
    final phaseStr = (event['phase'] as String?) ?? '';
    final streamId = (event['streamId'] as String?) ?? '';

    if (phaseStr == 'connecting' ||
        phaseStr == 'downloading' ||
        phaseStr == 'merging' ||
        phaseStr == 'saving') {
      _applyBackgroundDownloadProgressEvent(event);
      return;
    }

    if (phaseStr == 'completed') {
      SavedUniversalMediaRecord? parsedRecord;
      final rawJson = event['recordJson'] as String?;
      if (rawJson != null && rawJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawJson);
          if (decoded is Map<String, dynamic>) {
            parsedRecord = SavedUniversalMediaRecord.fromJson(decoded);
          }
        } catch (_) {}
      }
      _savedRecords = await _storage.loadSavedRecords();
      final saved = parsedRecord ??
          (_savedRecords.isNotEmpty ? _savedRecords.first : null);
      _activeDownload = null;
      if (saved != null) {
        _lastSavedRecord = saved;
        _lastSavedStreamId = streamId;
        _streamErrors.remove(streamId);
        _statusMessage = saved.savedToGallery
            ? 'Saved to Gallery (${saved.formattedSize})'
            : 'Saved to Downloads (${saved.formattedSize})';
      }
      final completer = _activeBgDownloadCompleter;
      _activeBgDownloadCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete(true);
      }
      notifyListeners();
      return;
    }

    if (phaseStr == 'cancelled') {
      _activeDownload = null;
      _statusMessage = 'Download cancelled.';
      final completer = _activeBgDownloadCompleter;
      _activeBgDownloadCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete(false);
      }
      notifyListeners();
      return;
    }

    if (phaseStr == 'failed') {
      _activeDownload = null;
      final err = (event['error'] as String?) ?? 'Download failed.';
      if (streamId.isNotEmpty) {
        _streamErrors[streamId] = err;
      } else {
        _errorMessage = err;
      }
      final completer = _activeBgDownloadCompleter;
      _activeBgDownloadCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete(false);
      }
      notifyListeners();
    }
  }

  Future<void> shareRecord(
    SavedUniversalMediaRecord record, {
    bool includeCaption = true,
  }) async {
    await _storage.shareSavedRecord(
      record,
      includeCaption: includeCaption,
    );
  }

  Future<void> deleteRecord(SavedUniversalMediaRecord record) async {
    _savedRecords = await _storage.deleteRecord(record);
    if (_lastSavedRecord?.id == record.id) {
      _lastSavedRecord = null;
    }
    notifyListeners();
  }

  Future<void> openDownloadsFolder() async {
    await _storage.openDownloadsFolder();
  }

  Future<AppUpdateCandidate?> checkForUpdates() async {
    if (_isCheckingForUpdates) return _availableUpdate;
    _isCheckingForUpdates = true;
    _updateStatusMessage = 'Checking for updates...';
    notifyListeners();

    try {
      final candidate = await _updateService.checkForUpdate(
        current: _appVersionInfo,
      );
      _availableUpdate = candidate;
      _updateStatusMessage = candidate != null
          ? 'Update v${candidate.latestVersion} available!'
          : 'You are up to date (${_appVersionInfo.displayLabel})';
      return candidate;
    } catch (_) {
      _updateStatusMessage = 'Could not check updates right now.';
      return null;
    } finally {
      _isCheckingForUpdates = false;
      notifyListeners();
    }
  }

  Future<bool> downloadAvailableUpdate(AppUpdateCandidate candidate) async {
    return _updateService.triggerUpdateDownload(candidate);
  }

  Future<bool> openPlayStoreReview() async {
    return _updateService.openPlayStoreReview(current: _appVersionInfo);
  }

  Future<void> loadWhatsAppStatuses({
    bool autoRequestPermissionIfNeeded = false,
  }) async {
    if (_inFlightWhatsAppLoad != null) {
      await _inFlightWhatsAppLoad;
      if (autoRequestPermissionIfNeeded &&
          !_hasWhatsAppStatusAccess &&
          _whatsappStatuses.isEmpty &&
          !_hasAttemptedAutoWhatsAppPermission) {
        await requestWhatsAppStatusAccess(variant: 'auto');
      }
      return;
    }

    final future = _performLoadWhatsAppStatuses(
      autoRequestPermissionIfNeeded: autoRequestPermissionIfNeeded,
    );
    _inFlightWhatsAppLoad = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightWhatsAppLoad, future)) {
        _inFlightWhatsAppLoad = null;
      }
    }
  }

  Future<void> _performLoadWhatsAppStatuses({
    required bool autoRequestPermissionIfNeeded,
  }) async {
    _isLoadingWhatsAppStatuses = true;
    notifyListeners();

    try {
      var snapshot = await _storage.getWhatsAppStatuses();
      _hasWhatsAppStatusAccess = snapshot.hasAccess;
      _requiresWhatsAppSafGrant = snapshot.requiresSafGrant;
      _whatsappStatuses = snapshot.items;

      if (autoRequestPermissionIfNeeded &&
          !_hasWhatsAppStatusAccess &&
          _whatsappStatuses.isEmpty &&
          !_hasAttemptedAutoWhatsAppPermission) {
        _hasAttemptedAutoWhatsAppPermission = true;
        notifyListeners();
        final granted = await _storage.requestWhatsAppStatusAccess(
          variant: 'auto',
        );
        if (granted) {
          snapshot = await _storage.getWhatsAppStatuses();
          _hasWhatsAppStatusAccess = snapshot.hasAccess;
          _requiresWhatsAppSafGrant = snapshot.requiresSafGrant;
          _whatsappStatuses = snapshot.items;
        }
      }
    } catch (_) {
      _whatsappStatuses = const [];
    } finally {
      _isLoadingWhatsAppStatuses = false;
      notifyListeners();
    }
  }

  Future<bool> requestWhatsAppStatusAccess({
    String variant = 'auto',
  }) async {
    _hasAttemptedAutoWhatsAppPermission = true;
    final granted = await _storage.requestWhatsAppStatusAccess(
      variant: variant,
    );
    await loadWhatsAppStatuses();
    return granted;
  }

  Future<String?> getVideoThumbnail(String videoPath) {
    return _storage.generateVideoThumbnail(videoPath);
  }

  Future<SavedUniversalMediaRecord?> saveWhatsAppStatus(
    WhatsAppStatusMediaItem item,
  ) async {
    if (_savingWhatsAppStatusIds.contains(item.id)) return null;
    _savingWhatsAppStatusIds.add(item.id);
    notifyListeners();

    try {
      final saved = await _storage.saveWhatsAppStatusItem(item);
      _savedWhatsAppStatusIds.add(item.id);
      _savedRecords = await _storage.loadSavedRecords();
      _lastSavedRecord = saved;
      return saved;
    } finally {
      _savingWhatsAppStatusIds.remove(item.id);
      notifyListeners();
    }
  }

  Future<void> shareWhatsAppStatus(WhatsAppStatusMediaItem item) async {
    await _storage.shareWhatsAppStatusItem(item);
  }
}
