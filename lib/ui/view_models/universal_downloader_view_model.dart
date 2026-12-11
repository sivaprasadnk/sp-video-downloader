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
  int _queueTaskSeq = 0;

  StudioPreferences _preferences = const StudioPreferences();
  StudioPreferences get preferences => _preferences;

  bool get isDarkMode => _preferences.isDarkMode;
  bool get autoDownloadOnShare => _preferences.autoDownloadOnShare;
  bool get autoDetectClipboard => _preferences.autoDetectClipboard;
  bool get autoSaveToGallery => _preferences.autoSaveToGallery;
  bool get wifiOnlyDownloads => _preferences.wifiOnlyDownloads;
  AutoDownloadQuality get preferredQuality => _preferences.preferredQuality;
  bool get hasVaultPin => _preferences.hasVaultPin;

  bool _isExtracting = false;
  bool get isExtracting => _isExtracting;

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

  List<RecentExtractionRecord> _extractionHistory = const [];
  List<RecentExtractionRecord> get extractionHistory => _extractionHistory;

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

  // Multi-download queue state
  final List<QueuedDownloadTask> _downloadQueue = [];
  final Map<String, Completer<bool>> _queueCompleters = {};
  bool _isDrainingQueue = false;
  String? _activeQueueTaskId;
  bool _pauseCurrentTaskRequested = false;

  List<QueuedDownloadTask> get downloadQueue =>
      List.unmodifiable(_downloadQueue);

  int get pendingQueueCount =>
      _downloadQueue.where((t) => t.isActiveOrPending).length;

  bool isStreamQueued(String streamId) => _downloadQueue.any(
        (t) =>
            t.stream.id == streamId &&
            (t.status == QueuedTaskStatus.queued ||
                t.status == QueuedTaskStatus.paused),
      );

  bool _isQueueingPlaylist = false;
  bool get isQueueingPlaylist => _isQueueingPlaylist;

  SavedUniversalMediaRecord? _lastSavedRecord;
  SavedUniversalMediaRecord? get lastSavedRecord => _lastSavedRecord;

  String? _lastSavedStreamId;
  String? get lastSavedStreamId => _lastSavedStreamId;

  final Map<String, String> _streamErrors = {};
  Map<String, String> get streamErrors => Map.unmodifiable(_streamErrors);
  String? errorForStream(String streamId) => _streamErrors[streamId];

  List<SavedUniversalMediaRecord> _savedRecords = const [];
  List<SavedUniversalMediaRecord> get savedRecords =>
      _savedRecords.where((r) => !r.isVaulted).toList();
  List<SavedUniversalMediaRecord> get allSavedRecordsIncludingVault =>
      _savedRecords;
  List<SavedUniversalMediaRecord> get vaultedRecords =>
      _savedRecords.where((r) => r.isVaulted).toList();
  int get vaultedRecordCount => _savedRecords.where((r) => r.isVaulted).length;

  // Saved Library filtering, search, sorting, view mode, multi-select, and Vault
  MediaPlatform? _libraryFilterPlatform;
  MediaPlatform? get libraryFilterPlatform => _libraryFilterPlatform;

  LibraryMediaTypeFilter _libraryMediaTypeFilter = LibraryMediaTypeFilter.all;
  LibraryMediaTypeFilter get libraryMediaTypeFilter => _libraryMediaTypeFilter;

  LibrarySortOrder _librarySortOrder = LibrarySortOrder.newest;
  LibrarySortOrder get librarySortOrder => _librarySortOrder;

  String _librarySearchQuery = '';
  String get librarySearchQuery => _librarySearchQuery;

  bool _isLibraryGridView = false;
  bool get isLibraryGridView => _isLibraryGridView;

  bool _isSelectionMode = false;
  bool get isSelectionMode => _isSelectionMode;

  final Set<String> _selectedRecordIds = {};
  Set<String> get selectedRecordIds => Set.unmodifiable(_selectedRecordIds);

  bool _isViewingVault = false;
  bool get isViewingVault => _isViewingVault;

  bool _isVaultUnlocked = false;
  bool get isVaultUnlocked => _isVaultUnlocked;

  bool _isProcessingMediaTool = false;
  bool get isProcessingMediaTool => _isProcessingMediaTool;

  String? _mediaToolStatus;
  String? get mediaToolStatus => _mediaToolStatus;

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
    final showVault = _isViewingVault && _isVaultUnlocked;
    var list =
        _savedRecords.where((r) => r.isVaulted == showVault).toList();

    if (_libraryFilterPlatform != null) {
      list = list.where((r) => r.platform == _libraryFilterPlatform).toList();
    }

    switch (_libraryMediaTypeFilter) {
      case LibraryMediaTypeFilter.all:
        break;
      case LibraryMediaTypeFilter.videos:
        list = list.where((r) => r.isVideo).toList();
      case LibraryMediaTypeFilter.audio:
        list = list.where((r) => r.isAudio).toList();
      case LibraryMediaTypeFilter.photos:
        list = list.where((r) => r.isImage).toList();
      case LibraryMediaTypeFilter.favorites:
        list = list.where((r) => r.isFavorite).toList();
    }

    final q = _librarySearchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((r) {
        return r.title.toLowerCase().contains(q) ||
            r.author.toLowerCase().contains(q) ||
            r.caption.toLowerCase().contains(q) ||
            r.platform.displayName.toLowerCase().contains(q);
      }).toList();
    }

    switch (_librarySortOrder) {
      case LibrarySortOrder.newest:
        list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      case LibrarySortOrder.largest:
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case LibrarySortOrder.titleAZ:
        list.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
    }

    return list;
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
    final results = await Future.wait<Object>([
      _storage.loadPreferences(),
      _storage.loadSavedRecords(),
      _storage.loadExtractionHistory(),
      _updateService.getCurrentVersionInfo(),
    ]);
    _preferences = results[0] as StudioPreferences;
    _savedRecords = results[1] as List<SavedUniversalMediaRecord>;
    _extractionHistory = results[2] as List<RecentExtractionRecord>;
    _appVersionInfo = results[3] as AppVersionInfo;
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
    final publicRecords = savedRecords;
    final match =
        publicRecords.where((r) => r.id == recordId).firstOrNull ??
            (publicRecords.isNotEmpty ? publicRecords.first : null);
    if (match != null) {
      _pendingOpenSavedRecord = match;
      _openSavedRecordNonce++;
      notifyListeners();
    }
  }

  void _persistPrefs(StudioPreferences next) {
    _preferences = next;
    notifyListeners();
    unawaited(_storage.savePreferences(next));
  }

  void toggleTheme() {
    _persistPrefs(_preferences.copyWith(isDarkMode: !_preferences.isDarkMode));
  }

  void setAutoDownloadOnShare(bool value) {
    _persistPrefs(_preferences.copyWith(autoDownloadOnShare: value));
  }

  void setAutoDetectClipboard(bool value) {
    if (!value) {
      _detectedClipboardUrl = null;
    }
    _persistPrefs(_preferences.copyWith(autoDetectClipboard: value));
  }

  void setAutoSaveToGallery(bool value) {
    _persistPrefs(_preferences.copyWith(autoSaveToGallery: value));
  }

  void setWifiOnlyDownloads(bool value) {
    _persistPrefs(_preferences.copyWith(wifiOnlyDownloads: value));
  }

  void setPreferredQuality(AutoDownloadQuality quality) {
    _persistPrefs(_preferences.copyWith(preferredQuality: quality));
  }

  void setVaultPin(String pin) {
    final cleaned = pin.trim();
    if (cleaned.length < 4) return;
    _isVaultUnlocked = true;
    _persistPrefs(_preferences.copyWith(vaultPin: cleaned));
  }

  void removeVaultPin() {
    _isVaultUnlocked = false;
    _isViewingVault = false;
    _persistPrefs(_preferences.copyWith(clearVaultPin: true));
  }

  bool verifyAndUnlockVault(String pin) {
    if (!_preferences.hasVaultPin) {
      _isVaultUnlocked = true;
      notifyListeners();
      return true;
    }
    if (_preferences.vaultPin == pin.trim()) {
      _isVaultUnlocked = true;
      notifyListeners();
      return true;
    }
    return false;
  }

  void lockVault() {
    _isVaultUnlocked = false;
    _isViewingVault = false;
    _clearSelectionInternal();
    notifyListeners();
  }

  void setViewingVault(bool viewing) {
    if (viewing && _preferences.hasVaultPin && !_isVaultUnlocked) {
      return;
    }
    if (viewing && !_preferences.hasVaultPin) {
      _isVaultUnlocked = true;
    }
    _isViewingVault = viewing;
    _clearSelectionInternal();
    notifyListeners();
  }

  void setLibraryFilterPlatform(MediaPlatform? platform) {
    _libraryFilterPlatform = platform;
    notifyListeners();
  }

  void setLibraryMediaTypeFilter(LibraryMediaTypeFilter filter) {
    _libraryMediaTypeFilter = filter;
    notifyListeners();
  }

  void setLibrarySortOrder(LibrarySortOrder order) {
    _librarySortOrder = order;
    notifyListeners();
  }

  void setLibrarySearchQuery(String query) {
    _librarySearchQuery = query;
    notifyListeners();
  }

  void toggleLibraryViewMode() {
    _isLibraryGridView = !_isLibraryGridView;
    notifyListeners();
  }

  void toggleSelectionMode([bool? enable]) {
    final next = enable ?? !_isSelectionMode;
    _isSelectionMode = next;
    if (!next) {
      _selectedRecordIds.clear();
    }
    notifyListeners();
  }

  void toggleRecordSelection(String recordId) {
    if (!_isSelectionMode) {
      _isSelectionMode = true;
    }
    if (!_selectedRecordIds.remove(recordId)) {
      _selectedRecordIds.add(recordId);
    }
    if (_selectedRecordIds.isEmpty) {
      _isSelectionMode = false;
    }
    notifyListeners();
  }

  void selectAllVisibleRecords() {
    _isSelectionMode = true;
    for (final rec in filteredSavedRecords) {
      _selectedRecordIds.add(rec.id);
    }
    notifyListeners();
  }

  void _clearSelectionInternal() {
    _isSelectionMode = false;
    _selectedRecordIds.clear();
  }

  void dismissClipboardBanner() {
    _detectedClipboardUrl = null;
    notifyListeners();
  }

  Future<void> checkClipboardForMediaUrl() async {
    if (!autoDetectClipboard) return;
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

  void _recordExtractionInHistory(ExtractedMediaDetails media) {
    final cleanTitle =
        UniversalExtractorService.sanitizeMetadataText(media.title);
    final entry = RecentExtractionRecord(
      id: media.id,
      platform: media.platform,
      sourceUrl: media.sourceUrl,
      title: cleanTitle.isNotEmpty
          ? cleanTitle
          : '${media.platform.displayName} Media',
      author: UniversalExtractorService.sanitizeAuthor(media.author),
      thumbnailUrl: media.thumbnailUrl,
      durationLabel: media.durationLabel,
      streamCount: media.streams.length,
      extractedAt: DateTime.now(),
    );
    final filtered = _extractionHistory
        .where((e) => e.sourceUrl != media.sourceUrl)
        .take(24)
        .toList();
    _extractionHistory = [entry, ...filtered];
    unawaited(_storage.saveExtractionHistory(_extractionHistory));
  }

  Future<void> removeExtractionHistoryItem(String sourceUrl) async {
    _extractionHistory =
        _extractionHistory.where((e) => e.sourceUrl != sourceUrl).toList();
    notifyListeners();
    await _storage.saveExtractionHistory(_extractionHistory);
  }

  Future<void> clearExtractionHistory() async {
    _extractionHistory = const [];
    notifyListeners();
    await _storage.saveExtractionHistory(const []);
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
      if (autoDownloadOnShare) {
        final target =
            _currentMedia!.selectStreamForPreference(preferredQuality);
        if (target != null) {
          await downloadStream(target, forMedia: _currentMedia);
        }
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
          _recordExtractionInHistory(media);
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

  /// Downloads [stream] immediately if idle, or enqueues it into the Multi-Download Queue if another download is active.
  Future<bool> downloadStream(
    MediaStreamOption stream, {
    ExtractedMediaDetails? forMedia,
  }) async {
    final media = forMedia ?? _currentMedia;
    if (media == null) return false;

    if (wifiOnlyDownloads) {
      final onWifi = await _storage.isWifiConnected();
      if (!onWifi) {
        _streamErrors[stream.id] =
            'Wi-Fi Only mode is active. Connect to Wi-Fi or disable Wi-Fi Only in Settings.';
        notifyListeners();
        return false;
      }
    }

    if (isBusyWithDownload || _isDrainingQueue) {
      return enqueueStreamDownload(stream, forMedia: media);
    }

    return _executeSingleDownload(media: media, stream: stream);
  }

  Future<bool> enqueueStreamDownload(
    MediaStreamOption stream, {
    ExtractedMediaDetails? forMedia,
  }) {
    final media = forMedia ?? _currentMedia;
    if (media == null) return Future.value(false);

    // Avoid duplicate queued entry for the exact same stream
    final existingIdx = _downloadQueue.indexWhere(
      (t) =>
          t.media.id == media.id &&
          t.stream.id == stream.id &&
          (t.status == QueuedTaskStatus.queued ||
              t.status == QueuedTaskStatus.downloading),
    );
    if (existingIdx >= 0) {
      final existingId = _downloadQueue[existingIdx].taskId;
      return _queueCompleters[existingId]?.future ?? Future.value(true);
    }

    final taskId = 'q_${++_queueTaskSeq}_${stream.id}';
    final completer = Completer<bool>();
    _queueCompleters[taskId] = completer;

    _downloadQueue.add(
      QueuedDownloadTask(
        taskId: taskId,
        media: media,
        stream: stream,
        status: QueuedTaskStatus.queued,
        enqueuedAt: DateTime.now(),
        totalBytes: stream.totalEstimatedSizeBytes,
        stageLabel: 'Waiting in queue...',
      ),
    );
    _streamErrors.remove(stream.id);
    _statusMessage =
        'Queued ${stream.qualityLabel} ($pendingQueueCount active/queued)';
    notifyListeners();

    unawaited(_drainDownloadQueue());
    return completer.future;
  }

  /// Batch-queues all slides in a multi-slide Carousel post (Instagram, X/Twitter, Reddit, Bluesky).
  Future<int> downloadAllCarouselSlides([ExtractedMediaDetails? forMedia]) async {
    final media = forMedia ?? _currentMedia;
    if (media == null) return 0;
    final slides = media.carouselBatchStreams;
    if (slides.isEmpty) return 0;

    for (final slide in slides) {
      unawaited(enqueueStreamDownload(slide, forMedia: media));
    }
    return slides.length;
  }

  /// Batch-extracts and queues selected videos (or audio tracks) from a YouTube Playlist.
  Future<int> enqueuePlaylistEntries(
    List<PlaylistVideoEntry> entries, {
    bool audioOnly = false,
  }) async {
    if (entries.isEmpty || _isQueueingPlaylist) return 0;
    _isQueueingPlaylist = true;
    _statusMessage =
        'Preparing ${entries.length} playlist item(s) for batch download...';
    notifyListeners();

    var queuedCount = 0;
    try {
      final allowAv1Mux = await _storage.supportsAv1Muxing();
      for (final entry in entries) {
        try {
          final extracted = await _extractor.extractMedia(
            entry.watchUrl,
            allowAv1Mux: allowAv1Mux,
          );
          final targetStream = audioOnly
              ? (extracted.audioStreams.firstOrNull ??
                  extracted.highestQualityStream)
              : extracted.selectStreamForPreference(preferredQuality);
          if (targetStream != null) {
            unawaited(
              enqueueStreamDownload(targetStream, forMedia: extracted),
            );
            queuedCount++;
          }
        } catch (_) {}
      }
      _statusMessage = queuedCount > 0
          ? 'Queued $queuedCount playlist item(s) for download!'
          : 'Could not queue playlist items.';
      return queuedCount;
    } finally {
      _isQueueingPlaylist = false;
      notifyListeners();
    }
  }

  Future<void> _drainDownloadQueue() async {
    if (_isDrainingQueue) return;
    _isDrainingQueue = true;

    try {
      while (true) {
        if (isBusyWithDownload && _activeQueueTaskId == null) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          continue;
        }

        final nextIdx = _downloadQueue.indexWhere(
          (t) => t.status == QueuedTaskStatus.queued,
        );
        if (nextIdx < 0) break;

        final task = _downloadQueue[nextIdx];
        _activeQueueTaskId = task.taskId;
        _pauseCurrentTaskRequested = false;
        _updateQueueTask(
          task.taskId,
          (t) => t.copyWith(
            status: QueuedTaskStatus.downloading,
            stageLabel: 'Starting download...',
            clearError: true,
          ),
        );

        final ok = await _executeSingleDownload(
          media: task.media,
          stream: task.stream,
          queueTaskId: task.taskId,
        );

        final currentTask = _downloadQueue
            .where((t) => t.taskId == task.taskId)
            .firstOrNull;
        if (currentTask != null &&
            currentTask.status == QueuedTaskStatus.downloading) {
          _updateQueueTask(
            task.taskId,
            (t) => t.copyWith(
              status: ok ? QueuedTaskStatus.completed : QueuedTaskStatus.failed,
              stageLabel: ok ? 'Saved!' : (t.errorMessage ?? 'Failed'),
              errorMessage: ok ? null : (_streamErrors[task.stream.id] ?? 'Failed'),
            ),
          );
        }

        final currentAfter = _downloadQueue
            .where((t) => t.taskId == task.taskId)
            .firstOrNull;
        if (currentAfter?.status != QueuedTaskStatus.paused) {
          final completer = _queueCompleters.remove(task.taskId);
          if (completer != null && !completer.isCompleted) {
            completer.complete(ok);
          }
        }
        _activeQueueTaskId = null;
      }
    } finally {
      _isDrainingQueue = false;
      _activeQueueTaskId = null;
      notifyListeners();
    }
  }

  void _updateQueueTask(
    String taskId,
    QueuedDownloadTask Function(QueuedDownloadTask current) updater,
  ) {
    final idx = _downloadQueue.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    _downloadQueue[idx] = updater(_downloadQueue[idx]);
    notifyListeners();
  }

  void pauseQueuedTask(String taskId) {
    final idx = _downloadQueue.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final task = _downloadQueue[idx];
    if (task.status == QueuedTaskStatus.queued) {
      _downloadQueue[idx] = task.copyWith(
        status: QueuedTaskStatus.paused,
        stageLabel: 'Paused',
      );
      notifyListeners();
    } else if (task.status == QueuedTaskStatus.downloading &&
        _activeQueueTaskId == taskId) {
      _pauseCurrentTaskRequested = true;
      _downloadQueue[idx] = task.copyWith(
        status: QueuedTaskStatus.paused,
        stageLabel: 'Paused',
      );
      _cancelActiveTransferOnly();
      notifyListeners();
    }
  }

  void resumeQueuedTask(String taskId) {
    final idx = _downloadQueue.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final task = _downloadQueue[idx];
    if (task.status == QueuedTaskStatus.paused ||
        task.status == QueuedTaskStatus.failed) {
      _downloadQueue[idx] = task.copyWith(
        status: QueuedTaskStatus.queued,
        receivedBytes: 0,
        stageLabel: 'Waiting in queue...',
        clearError: true,
      );
      notifyListeners();
      unawaited(_drainDownloadQueue());
    }
  }

  void removeQueuedTask(String taskId) {
    final idx = _downloadQueue.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final task = _downloadQueue[idx];
    if (task.status == QueuedTaskStatus.downloading &&
        _activeQueueTaskId == taskId) {
      _cancelActiveTransferOnly();
    }
    _downloadQueue.removeAt(idx);
    final completer = _queueCompleters.remove(taskId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
    notifyListeners();
  }

  void clearFinishedQueueTasks() {
    _downloadQueue.removeWhere(
      (t) =>
          t.status == QueuedTaskStatus.completed ||
          t.status == QueuedTaskStatus.cancelled ||
          t.status == QueuedTaskStatus.failed,
    );
    notifyListeners();
  }

  void _cancelActiveTransferOnly() {
    _downloadGeneration++;
    _extractor.cancelActiveOperations();
    _storage.cancelNativeBackgroundDownload();
    final pendingBg = _activeBgDownloadCompleter;
    _activeBgDownloadCompleter = null;
    if (pendingBg != null && !pendingBg.isCompleted) {
      pendingBg.complete(false);
    }
    _activeDownload = null;
  }

  Future<bool> _executeSingleDownload({
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    String? queueTaskId,
  }) async {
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
          saveToGallery: autoSaveToGallery,
        );
        if (started) {
          return await completer.future;
        }
      } catch (_) {
        // Fall through to in-isolate download if background worker launch fails.
      } finally {
        if (identical(_activeBgDownloadCompleter, completer)) {
          _activeBgDownloadCompleter = null;
        }
      }
    }

    File? tempFile;
    File? tempVideoFile;
    File? tempAudioFile;

    void syncQueueProgress() {
      if (queueTaskId == null || _activeDownload == null) return;
      final dl = _activeDownload!;
      final idx = _downloadQueue.indexWhere((t) => t.taskId == queueTaskId);
      if (idx >= 0 &&
          _downloadQueue[idx].status == QueuedTaskStatus.downloading) {
        _downloadQueue[idx] = _downloadQueue[idx].copyWith(
          receivedBytes: dl.receivedBytes,
          totalBytes: dl.totalBytes,
          stageLabel: dl.stageLabel,
        );
      }
    }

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
            syncQueueProgress();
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
            syncQueueProgress();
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
        syncQueueProgress();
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
            syncQueueProgress();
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
      syncQueueProgress();
      notifyListeners();

      final saved = await _storage.persistDownloadedFile(
        tempFile: tempFile,
        media: media,
        stream: stream,
        saveToGallery: autoSaveToGallery,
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
        _statusMessage = _pauseCurrentTaskRequested
            ? 'Download paused.'
            : 'Download cancelled.';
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
    _pauseCurrentTaskRequested = false;
    _cancelActiveTransferOnly();
    for (var i = 0; i < _downloadQueue.length; i++) {
      final t = _downloadQueue[i];
      if (t.status == QueuedTaskStatus.queued ||
          t.status == QueuedTaskStatus.downloading) {
        _downloadQueue[i] = t.copyWith(
          status: QueuedTaskStatus.cancelled,
          stageLabel: 'Cancelled',
        );
        final c = _queueCompleters.remove(t.taskId);
        if (c != null && !c.isCompleted) c.complete(false);
      }
    }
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
      if (_activeQueueTaskId != null && _activeDownload != null) {
        final dl = _activeDownload!;
        _updateQueueTask(
          _activeQueueTaskId!,
          (t) => t.copyWith(
            receivedBytes: dl.receivedBytes,
            totalBytes: dl.totalBytes,
            stageLabel: dl.stageLabel,
          ),
        );
      }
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
      _statusMessage =
          _pauseCurrentTaskRequested ? 'Download paused.' : 'Download cancelled.';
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

  Future<void> shareSelectedRecords() async {
    if (_selectedRecordIds.isEmpty) return;
    final selected = _savedRecords
        .where((r) => _selectedRecordIds.contains(r.id))
        .toList();
    _clearSelectionInternal();
    notifyListeners();
    await _storage.shareMultipleRecords(selected);
  }

  Future<void> deleteRecord(SavedUniversalMediaRecord record) async {
    _savedRecords = await _storage.deleteRecord(record);
    _selectedRecordIds.remove(record.id);
    if (_lastSavedRecord?.id == record.id) {
      _lastSavedRecord = null;
    }
    notifyListeners();
  }

  Future<int> deleteSelectedRecords() async {
    if (_selectedRecordIds.isEmpty) return 0;
    final ids = Set<String>.from(_selectedRecordIds);
    _savedRecords = await _storage.deleteRecordsBatch(ids);
    if (_lastSavedRecord != null && ids.contains(_lastSavedRecord!.id)) {
      _lastSavedRecord = null;
    }
    _clearSelectionInternal();
    notifyListeners();
    return ids.length;
  }

  Future<void> toggleFavorite(SavedUniversalMediaRecord record) async {
    _savedRecords = await _storage.toggleRecordFavorite(record.id);
    notifyListeners();
  }

  Future<void> renameSavedRecord(
    SavedUniversalMediaRecord record,
    String newTitle,
  ) async {
    _savedRecords = await _storage.renameRecord(record.id, newTitle);
    notifyListeners();
  }

  Future<void> moveRecordVaultState(
    SavedUniversalMediaRecord record, {
    required bool toVault,
  }) async {
    _savedRecords = await _storage.setRecordsVaulted(
      {record.id},
      toVault: toVault,
    );
    notifyListeners();
  }

  Future<int> moveSelectedRecordsVaultState({required bool toVault}) async {
    if (_selectedRecordIds.isEmpty) return 0;
    final ids = Set<String>.from(_selectedRecordIds);
    _savedRecords = await _storage.setRecordsVaulted(ids, toVault: toVault);
    _clearSelectionInternal();
    notifyListeners();
    return ids.length;
  }

  Future<SavedUniversalMediaRecord?> extractAudioFromVideoRecord(
    SavedUniversalMediaRecord videoRecord,
  ) async {
    if (_isProcessingMediaTool) return null;
    _isProcessingMediaTool = true;
    _mediaToolStatus = 'Extracting lossless M4A audio...';
    notifyListeners();

    try {
      final created = await _storage.extractAudioFromSavedVideo(videoRecord);
      if (created != null) {
        _savedRecords = await _storage.loadSavedRecords();
        _lastSavedRecord = created;
      }
      return created;
    } finally {
      _isProcessingMediaTool = false;
      _mediaToolStatus = null;
      notifyListeners();
    }
  }

  Future<SavedUniversalMediaRecord?> trimVideoRecord(
    SavedUniversalMediaRecord videoRecord, {
    required int startMs,
    required int endMs,
  }) async {
    if (_isProcessingMediaTool) return null;
    _isProcessingMediaTool = true;
    _mediaToolStatus = 'Trimming lossless video clip...';
    notifyListeners();

    try {
      final created = await _storage.trimSavedVideoClip(
        videoRecord,
        startMs: startMs,
        endMs: endMs,
        saveToGallery: autoSaveToGallery,
      );
      if (created != null) {
        _savedRecords = await _storage.loadSavedRecords();
        _lastSavedRecord = created;
      }
      return created;
    } finally {
      _isProcessingMediaTool = false;
      _mediaToolStatus = null;
      notifyListeners();
    }
  }

  Future<List<SavedUniversalMediaRecord>> splitVideoForWhatsApp(
    SavedUniversalMediaRecord videoRecord,
  ) async {
    if (_isProcessingMediaTool) return const [];
    _isProcessingMediaTool = true;
    _mediaToolStatus = 'Splitting into 30s WhatsApp Status clips...';
    notifyListeners();

    try {
      final clips = await _storage.splitVideoForWhatsAppStatus(
        videoRecord,
        segmentSeconds: 30,
        saveToGallery: autoSaveToGallery,
      );
      if (clips.isNotEmpty) {
        _savedRecords = await _storage.loadSavedRecords();
        _lastSavedRecord = clips.first;
      }
      return clips;
    } finally {
      _isProcessingMediaTool = false;
      _mediaToolStatus = null;
      notifyListeners();
    }
  }

  Future<bool> enterPictureInPictureMode() {
    return _storage.enterPictureInPicture();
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
