enum MediaPlatform {
  youtube,
  instagram,
  facebook,
  twitterX,
  tiktok,
  reddit,
  threads,
  bluesky,
  pinterest,
  linkedin,
  vimeo,
  dailymotion,
  whatsapp,
  directMedia,
  genericWeb;

  String get displayName => switch (this) {
        MediaPlatform.youtube => 'YouTube',
        MediaPlatform.instagram => 'Instagram',
        MediaPlatform.facebook => 'Facebook',
        MediaPlatform.twitterX => 'X / Twitter',
        MediaPlatform.tiktok => 'TikTok',
        MediaPlatform.reddit => 'Reddit',
        MediaPlatform.threads => 'Threads',
        MediaPlatform.bluesky => 'Bluesky',
        MediaPlatform.pinterest => 'Pinterest',
        MediaPlatform.linkedin => 'LinkedIn',
        MediaPlatform.vimeo => 'Vimeo',
        MediaPlatform.dailymotion => 'Dailymotion',
        MediaPlatform.whatsapp => 'WhatsApp',
        MediaPlatform.directMedia => 'Direct Video/Audio',
        MediaPlatform.genericWeb => 'Web Media',
      };

  String get shortTag => switch (this) {
        MediaPlatform.youtube => 'YT',
        MediaPlatform.instagram => 'IG',
        MediaPlatform.facebook => 'FB',
        MediaPlatform.twitterX => 'X',
        MediaPlatform.tiktok => 'TT',
        MediaPlatform.reddit => 'RD',
        MediaPlatform.threads => 'TH',
        MediaPlatform.bluesky => 'BS',
        MediaPlatform.pinterest => 'PN',
        MediaPlatform.linkedin => 'IN',
        MediaPlatform.vimeo => 'VM',
        MediaPlatform.dailymotion => 'DM',
        MediaPlatform.whatsapp => 'WA',
        MediaPlatform.directMedia => 'FILE',
        MediaPlatform.genericWeb => 'WEB',
      };

  int get accentColorValue => switch (this) {
        MediaPlatform.youtube => 0xFFEF4444,
        MediaPlatform.instagram => 0xFFEC4899,
        MediaPlatform.facebook => 0xFF2563EB,
        MediaPlatform.twitterX => 0xFF0EA5E9,
        MediaPlatform.tiktok => 0xFF14B8A6,
        MediaPlatform.reddit => 0xFFF97316,
        MediaPlatform.threads => 0xFFA855F7,
        MediaPlatform.bluesky => 0xFF0284C7,
        MediaPlatform.pinterest => 0xFFE11D48,
        MediaPlatform.linkedin => 0xFF0A66C2,
        MediaPlatform.vimeo => 0xFF06B6D4,
        MediaPlatform.dailymotion => 0xFF3B82F6,
        MediaPlatform.whatsapp => 0xFF25D366,
        MediaPlatform.directMedia => 0xFF10B981,
        MediaPlatform.genericWeb => 0xFF8B5CF6,
      };
}

enum StreamCategory {
  videoWithAudio,
  audioOnly,
  imageSlide,
  thumbnailCover,
  subtitleCaption,
}

enum AutoDownloadQuality {
  bestAvailable('Best HD'),
  fullHd1080p('1080p'),
  hd720p('720p Saver'),
  audioOnly('Audio Only');

  const AutoDownloadQuality(this.label);
  final String label;
}

enum LibraryMediaTypeFilter {
  all('All Types'),
  videos('Videos'),
  audio('Audio'),
  photos('Photos'),
  favorites('Favorites');

  const LibraryMediaTypeFilter(this.label);
  final String label;
}

enum LibrarySortOrder {
  newest('Newest'),
  largest('Largest'),
  titleAZ('Title A-Z');

  const LibrarySortOrder(this.label);
  final String label;
}

class StudioPreferences {
  const StudioPreferences({
    this.isDarkMode = true,
    this.autoDownloadOnShare = false,
    this.autoDetectClipboard = true,
    this.autoSaveToGallery = true,
    this.wifiOnlyDownloads = false,
    this.preferredQuality = AutoDownloadQuality.bestAvailable,
    this.vaultPin,
  });

  final bool isDarkMode;
  final bool autoDownloadOnShare;
  final bool autoDetectClipboard;
  final bool autoSaveToGallery;
  final bool wifiOnlyDownloads;
  final AutoDownloadQuality preferredQuality;
  final String? vaultPin;

  bool get hasVaultPin => vaultPin != null && vaultPin!.trim().isNotEmpty;

  StudioPreferences copyWith({
    bool? isDarkMode,
    bool? autoDownloadOnShare,
    bool? autoDetectClipboard,
    bool? autoSaveToGallery,
    bool? wifiOnlyDownloads,
    AutoDownloadQuality? preferredQuality,
    String? vaultPin,
    bool clearVaultPin = false,
  }) {
    return StudioPreferences(
      isDarkMode: isDarkMode ?? this.isDarkMode,
      autoDownloadOnShare: autoDownloadOnShare ?? this.autoDownloadOnShare,
      autoDetectClipboard: autoDetectClipboard ?? this.autoDetectClipboard,
      autoSaveToGallery: autoSaveToGallery ?? this.autoSaveToGallery,
      wifiOnlyDownloads: wifiOnlyDownloads ?? this.wifiOnlyDownloads,
      preferredQuality: preferredQuality ?? this.preferredQuality,
      vaultPin: clearVaultPin ? null : (vaultPin ?? this.vaultPin),
    );
  }

  Map<String, dynamic> toJson() => {
        'isDarkMode': isDarkMode,
        'autoDownloadOnShare': autoDownloadOnShare,
        'autoDetectClipboard': autoDetectClipboard,
        'autoSaveToGallery': autoSaveToGallery,
        'wifiOnlyDownloads': wifiOnlyDownloads,
        'preferredQuality': preferredQuality.name,
        'vaultPin': vaultPin,
      };

  factory StudioPreferences.fromJson(Map<String, dynamic> json) {
    final qualityName = json['preferredQuality'] as String?;
    final quality = AutoDownloadQuality.values.firstWhere(
      (q) => q.name == qualityName,
      orElse: () => AutoDownloadQuality.bestAvailable,
    );
    return StudioPreferences(
      isDarkMode: json['isDarkMode'] as bool? ?? true,
      autoDownloadOnShare: json['autoDownloadOnShare'] as bool? ?? false,
      autoDetectClipboard: json['autoDetectClipboard'] as bool? ?? true,
      autoSaveToGallery: json['autoSaveToGallery'] as bool? ?? true,
      wifiOnlyDownloads: json['wifiOnlyDownloads'] as bool? ?? false,
      preferredQuality: quality,
      vaultPin: json['vaultPin'] as String?,
    );
  }
}

class PlaylistVideoEntry {
  const PlaylistVideoEntry({
    required this.videoId,
    required this.title,
    required this.author,
    required this.durationLabel,
    required this.thumbnailUrl,
    required this.watchUrl,
  });

  final String videoId;
  final String title;
  final String author;
  final String durationLabel;
  final String thumbnailUrl;
  final String watchUrl;
}

class RecentExtractionRecord {
  const RecentExtractionRecord({
    required this.id,
    required this.platform,
    required this.sourceUrl,
    required this.title,
    required this.author,
    required this.thumbnailUrl,
    required this.durationLabel,
    required this.streamCount,
    required this.extractedAt,
  });

  final String id;
  final MediaPlatform platform;
  final String sourceUrl;
  final String title;
  final String author;
  final String thumbnailUrl;
  final String durationLabel;
  final int streamCount;
  final DateTime extractedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'platform': platform.name,
        'sourceUrl': sourceUrl,
        'title': title,
        'author': author,
        'thumbnailUrl': thumbnailUrl,
        'durationLabel': durationLabel,
        'streamCount': streamCount,
        'extractedAt': extractedAt.toIso8601String(),
      };

  factory RecentExtractionRecord.fromJson(Map<String, dynamic> json) {
    final platformName = json['platform'] as String? ?? 'genericWeb';
    final platform = MediaPlatform.values.firstWhere(
      (p) => p.name == platformName,
      orElse: () => MediaPlatform.genericWeb,
    );
    return RecentExtractionRecord(
      id: json['id'] as String? ?? '',
      platform: platform,
      sourceUrl: json['sourceUrl'] as String? ?? '',
      title: json['title'] as String? ?? 'Extracted Media',
      author: json['author'] as String? ?? '',
      thumbnailUrl: json['thumbnailUrl'] as String? ?? '',
      durationLabel: json['durationLabel'] as String? ?? '',
      streamCount: (json['streamCount'] as num?)?.toInt() ?? 0,
      extractedAt: DateTime.tryParse(json['extractedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

enum QueuedTaskStatus {
  queued,
  downloading,
  paused,
  completed,
  failed,
  cancelled,
}

class QueuedDownloadTask {
  const QueuedDownloadTask({
    required this.taskId,
    required this.media,
    required this.stream,
    required this.status,
    required this.enqueuedAt,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.stageLabel = 'Queued',
    this.errorMessage,
  });

  final String taskId;
  final ExtractedMediaDetails media;
  final MediaStreamOption stream;
  final QueuedTaskStatus status;
  final DateTime enqueuedAt;
  final int receivedBytes;
  final int totalBytes;
  final String stageLabel;
  final String? errorMessage;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  bool get isActiveOrPending =>
      status == QueuedTaskStatus.queued ||
      status == QueuedTaskStatus.downloading ||
      status == QueuedTaskStatus.paused;

  QueuedDownloadTask copyWith({
    QueuedTaskStatus? status,
    int? receivedBytes,
    int? totalBytes,
    String? stageLabel,
    String? errorMessage,
    bool clearError = false,
  }) {
    return QueuedDownloadTask(
      taskId: taskId,
      media: media,
      stream: stream,
      status: status ?? this.status,
      enqueuedAt: enqueuedAt,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      stageLabel: stageLabel ?? this.stageLabel,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class MediaStreamOption {
  const MediaStreamOption({
    required this.id,
    required this.label,
    required this.qualityLabel,
    required this.container,
    required this.category,
    required this.downloadUrl,
    this.estimatedSizeBytes = 0,
    this.slideIndex = 1,
    this.ytVideoId,
    this.ytStreamTag,
    this.requestHeaders = const {},
    this.durationSeconds = 0,
    this.pairedAudioStream,
    this.languageCode,
  });

  final String id;
  final String label;
  final String qualityLabel; // e.g., "1080p Full HD", "720p HD", "160kbps M4A"
  final String container; // "mp4", "m4a", "mp3", "jpg", "vtt", "srt"
  final StreamCategory category;
  final String downloadUrl;
  final int estimatedSizeBytes;
  final int slideIndex;
  final String? ytVideoId;
  final int? ytStreamTag;
  final Map<String, String> requestHeaders;
  final int durationSeconds;
  final MediaStreamOption? pairedAudioStream;
  final String? languageCode;

  bool get isVideo => category == StreamCategory.videoWithAudio;
  bool get isAudio => category == StreamCategory.audioOnly;
  bool get isSubtitle => category == StreamCategory.subtitleCaption;
  bool get isImage =>
      category == StreamCategory.imageSlide ||
      category == StreamCategory.thumbnailCover;
  bool get requiresAudioMux => pairedAudioStream != null;

  int get totalEstimatedSizeBytes {
    final audio = pairedAudioStream;
    if (audio != null &&
        estimatedSizeBytes > 0 &&
        audio.estimatedSizeBytes > 0) {
      return estimatedSizeBytes + audio.estimatedSizeBytes;
    }
    return estimatedSizeBytes;
  }

  String? get sizeOnlyLabel {
    final displayBytes = totalEstimatedSizeBytes;
    if (displayBytes <= 0) return null;
    final mb = displayBytes / (1024 * 1024);
    if (mb >= 1.0) {
      return '${mb.toStringAsFixed(1)} MB';
    }
    final kb = displayBytes / 1024;
    return '${kb.toStringAsFixed(0)} KB';
  }

  String get formattedSize {
    final sizeText = sizeOnlyLabel;
    if (sizeText == null) return container.toUpperCase();
    return '$sizeText • ${container.toUpperCase()}';
  }

  MediaStreamOption copyWith({
    int? estimatedSizeBytes,
    MediaStreamOption? pairedAudioStream,
  }) {
    return MediaStreamOption(
      id: id,
      label: label,
      qualityLabel: qualityLabel,
      container: container,
      category: category,
      downloadUrl: downloadUrl,
      estimatedSizeBytes: estimatedSizeBytes ?? this.estimatedSizeBytes,
      slideIndex: slideIndex,
      ytVideoId: ytVideoId,
      ytStreamTag: ytStreamTag,
      requestHeaders: requestHeaders,
      durationSeconds: durationSeconds,
      pairedAudioStream: pairedAudioStream ?? this.pairedAudioStream,
      languageCode: languageCode,
    );
  }
}

class ExtractedMediaDetails {
  const ExtractedMediaDetails({
    required this.id,
    required this.platform,
    required this.sourceUrl,
    required this.title,
    required this.author,
    required this.description,
    required this.thumbnailUrl,
    required this.durationLabel,
    required this.streams,
    this.detectedFromShare = false,
    this.playlistTitle,
    this.playlistEntries = const [],
  });

  final String id;
  final MediaPlatform platform;
  final String sourceUrl;
  final String title;
  final String author;
  final String description;
  final String thumbnailUrl;
  final String durationLabel;
  final List<MediaStreamOption> streams;
  final bool detectedFromShare;
  final String? playlistTitle;
  final List<PlaylistVideoEntry> playlistEntries;

  bool get isPlaylist => playlistEntries.isNotEmpty;

  List<MediaStreamOption> get videoStreams =>
      streams.where((s) => s.category == StreamCategory.videoWithAudio).toList();

  List<MediaStreamOption> get audioStreams =>
      streams.where((s) => s.category == StreamCategory.audioOnly).toList();

  List<MediaStreamOption> get imageAndCoverStreams =>
      streams.where((s) => s.isImage).toList();

  List<MediaStreamOption> get subtitleStreams => streams
      .where((s) => s.category == StreamCategory.subtitleCaption)
      .toList();

  /// Returns distinct carousel items (multi-image slides or multi-video items) when a post has 2+ slides.
  List<MediaStreamOption> get carouselBatchStreams {
    final slideVideos = <int, MediaStreamOption>{};
    for (final v in videoStreams) {
      slideVideos.putIfAbsent(v.slideIndex, () => v);
    }
    final slideImages = imageAndCoverStreams
        .where((s) => s.category == StreamCategory.imageSlide)
        .toList();

    if (slideVideos.length + slideImages.length >= 2) {
      final combined = <MediaStreamOption>[
        ...slideVideos.values,
        ...slideImages,
      ];
      combined.sort((a, b) => a.slideIndex.compareTo(b.slideIndex));
      return combined;
    }
    if (slideImages.length >= 2) {
      return slideImages;
    }
    return const [];
  }

  MediaStreamOption? get highestQualityStream {
    if (videoStreams.isNotEmpty) return videoStreams.first;
    if (audioStreams.isNotEmpty) return audioStreams.first;
    if (streams.isNotEmpty) return streams.first;
    return null;
  }

  MediaStreamOption? selectStreamForPreference(AutoDownloadQuality pref) {
    if (streams.isEmpty) return null;
    switch (pref) {
      case AutoDownloadQuality.bestAvailable:
        return highestQualityStream;
      case AutoDownloadQuality.audioOnly:
        if (audioStreams.isNotEmpty) return audioStreams.first;
        return highestQualityStream;
      case AutoDownloadQuality.fullHd1080p:
        for (final v in videoStreams) {
          if (v.qualityLabel.contains('1080')) return v;
        }
        return highestQualityStream;
      case AutoDownloadQuality.hd720p:
        for (final v in videoStreams) {
          if (v.qualityLabel.contains('720') ||
              v.qualityLabel.contains('480') ||
              v.qualityLabel.toUpperCase().contains('SD')) {
            return v;
          }
        }
        return videoStreams.isNotEmpty ? videoStreams.last : highestQualityStream;
    }
  }
}

enum DownloadPhase {
  connecting,
  downloading,
  merging,
  saving,
  completed,
  failed,
  cancelled,
}

class ActiveDownloadProgress {
  const ActiveDownloadProgress({
    required this.mediaId,
    required this.streamId,
    required this.streamLabel,
    required this.phase,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.stagePrefix,
  });

  final String mediaId;
  final String streamId;
  final String streamLabel;
  final DownloadPhase phase;
  final int receivedBytes;
  final int totalBytes;
  final String? stagePrefix;

  double? get fraction {
    if (phase == DownloadPhase.merging || phase == DownloadPhase.saving) {
      return null;
    }
    return totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
  }

  String get stageLabel {
    switch (phase) {
      case DownloadPhase.connecting:
        return '0% • Connecting...';
      case DownloadPhase.downloading:
        final prefix = (stagePrefix != null && stagePrefix!.isNotEmpty)
            ? '$stagePrefix • '
            : '';
        final recMb = (receivedBytes / (1024 * 1024)).toStringAsFixed(2);
        if (totalBytes > 0) {
          final totMb = (totalBytes / (1024 * 1024)).toStringAsFixed(2);
          final pct = ((receivedBytes / totalBytes) * 100)
              .clamp(0, 100)
              .toStringAsFixed(0);
          return '$prefix$pct% • $recMb / $totMb MB';
        }
        return '${prefix}Downloading • $recMb MB';
      case DownloadPhase.merging:
        return 'Merging HD Video + Audio...';
      case DownloadPhase.saving:
        return '100% • Saving to Gallery...';
      case DownloadPhase.completed:
        return '100% • Saved!';
      case DownloadPhase.failed:
        return 'Download failed';
      case DownloadPhase.cancelled:
        return 'Cancelled';
    }
  }
}

class SavedUniversalMediaRecord {
  const SavedUniversalMediaRecord({
    required this.id,
    required this.platform,
    required this.title,
    required this.author,
    required this.qualityLabel,
    required this.container,
    required this.filePath,
    required this.thumbnailUrl,
    required this.savedAt,
    required this.sizeBytes,
    required this.savedToGallery,
    required this.sourceUrl,
    this.caption = '',
    this.publicDownloadsUri,
    this.isVaulted = false,
    this.isFavorite = false,
  });

  final String id;
  final MediaPlatform platform;
  final String title;
  final String author;
  final String qualityLabel;
  final String container;
  final String filePath;
  final String thumbnailUrl;
  final DateTime savedAt;
  final int sizeBytes;
  final bool savedToGallery;
  final String sourceUrl;
  final String caption;
  final String? publicDownloadsUri;
  final bool isVaulted;
  final bool isFavorite;

  bool get isVideo {
    final ext = container.toLowerCase();
    return ext == 'mp4' ||
        ext == 'mov' ||
        ext == 'webm' ||
        ext == '3gp' ||
        ext == 'mkv';
  }

  bool get isAudio {
    final ext = container.toLowerCase();
    return ext == 'm4a' ||
        ext == 'mp3' ||
        ext == 'wav' ||
        ext == 'aac' ||
        ext == 'ogg' ||
        ext == 'opus';
  }

  bool get isImage {
    final ext = container.toLowerCase();
    return ext == 'jpg' || ext == 'jpeg' || ext == 'png' || ext == 'webp';
  }

  bool get isSubtitle {
    final ext = container.toLowerCase();
    return ext == 'vtt' || ext == 'srt';
  }

  /// Returns the clean caption (or title fallback) for sharing, without any platform suffix.
  String get shareCaption {
    final cleanCaption = caption.trim();
    if (cleanCaption.isNotEmpty) return cleanCaption;
    return title.trim();
  }

  String get formattedSize {
    final mb = sizeBytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} MB';
    final kb = sizeBytes / 1024;
    return '${kb.toStringAsFixed(0)} KB';
  }

  SavedUniversalMediaRecord copyWith({
    String? title,
    String? filePath,
    bool? savedToGallery,
    bool? isVaulted,
    bool? isFavorite,
  }) {
    return SavedUniversalMediaRecord(
      id: id,
      platform: platform,
      title: title ?? this.title,
      author: author,
      qualityLabel: qualityLabel,
      container: container,
      filePath: filePath ?? this.filePath,
      thumbnailUrl: thumbnailUrl,
      savedAt: savedAt,
      sizeBytes: sizeBytes,
      savedToGallery: savedToGallery ?? this.savedToGallery,
      sourceUrl: sourceUrl,
      caption: caption,
      publicDownloadsUri: publicDownloadsUri,
      isVaulted: isVaulted ?? this.isVaulted,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'platform': platform.name,
        'title': title,
        'author': author,
        'qualityLabel': qualityLabel,
        'container': container,
        'filePath': filePath,
        'thumbnailUrl': thumbnailUrl,
        'savedAt': savedAt.toIso8601String(),
        'sizeBytes': sizeBytes,
        'savedToGallery': savedToGallery,
        'sourceUrl': sourceUrl,
        'caption': caption,
        'publicDownloadsUri': publicDownloadsUri,
        'isVaulted': isVaulted,
        'isFavorite': isFavorite,
      };

  factory SavedUniversalMediaRecord.fromJson(Map<String, dynamic> json) {
    final platformName = json['platform'] as String? ?? 'genericWeb';
    final platform = MediaPlatform.values.firstWhere(
      (p) => p.name == platformName,
      orElse: () => MediaPlatform.genericWeb,
    );
    return SavedUniversalMediaRecord(
      id: json['id'] as String? ?? '',
      platform: platform,
      title: json['title'] as String? ?? 'Saved Media',
      author: json['author'] as String? ?? '@creator',
      qualityLabel: json['qualityLabel'] as String? ?? 'HD',
      container: json['container'] as String? ?? 'MP4',
      filePath: json['filePath'] as String? ?? '',
      thumbnailUrl: json['thumbnailUrl'] as String? ?? '',
      savedAt: DateTime.tryParse(json['savedAt'] as String? ?? '') ??
          DateTime.now(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      savedToGallery: json['savedToGallery'] as bool? ?? false,
      sourceUrl: json['sourceUrl'] as String? ?? '',
      caption: json['caption'] as String? ?? '',
      publicDownloadsUri: json['publicDownloadsUri'] as String?,
      isVaulted: json['isVaulted'] as bool? ?? false,
      isFavorite: json['isFavorite'] as bool? ?? false,
    );
  }
}

class SampleUniversalMediaItem {
  const SampleUniversalMediaItem({
    required this.id,
    required this.platform,
    required this.url,
    required this.title,
    required this.author,
    required this.badge,
    required this.durationLabel,
  });

  final String id;
  final MediaPlatform platform;
  final String url;
  final String title;
  final String author;
  final String badge;
  final String durationLabel;
}

class WhatsAppStatusMediaItem {
  const WhatsAppStatusMediaItem({
    required this.id,
    required this.fileName,
    required this.filePath,
    required this.container,
    required this.isVideo,
    required this.sizeBytes,
    required this.modifiedAt,
    this.sourceApp = 'WhatsApp',
    this.thumbnailPath = '',
  });

  final String id;
  final String fileName;
  final String filePath;
  final String container; // e.g. 'MP4', 'JPG'
  final bool isVideo;
  final int sizeBytes;
  final DateTime modifiedAt;
  final String sourceApp; // 'WhatsApp' or 'WhatsApp Business'
  final String thumbnailPath;

  String get formattedSize {
    final mb = sizeBytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} MB';
    final kb = sizeBytes / 1024;
    return '${kb.toStringAsFixed(0)} KB';
  }

  String get displayTitle =>
      isVideo ? '$sourceApp Video Status' : '$sourceApp Photo Status';

  String get qualityLabel =>
      isVideo ? 'Status Video • $container' : 'Status Photo • $container';

  SavedUniversalMediaRecord toPreviewRecord() {
    return SavedUniversalMediaRecord(
      id: id,
      platform: MediaPlatform.whatsapp,
      title: displayTitle,
      author: '@$sourceApp',
      qualityLabel: qualityLabel,
      container: container,
      filePath: filePath,
      thumbnailUrl: thumbnailPath,
      savedAt: modifiedAt,
      sizeBytes: sizeBytes,
      savedToGallery: false,
      sourceUrl: '',
      caption: '',
    );
  }

  factory WhatsAppStatusMediaItem.fromMap(Map<dynamic, dynamic> map) {
    final modMs = (map['modifiedAtMs'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    return WhatsAppStatusMediaItem(
      id: (map['id'] as String?) ?? 'wa_$modMs',
      fileName: (map['fileName'] as String?) ?? 'status.mp4',
      filePath: (map['filePath'] as String?) ?? '',
      container: ((map['container'] as String?) ?? 'MP4').toUpperCase(),
      isVideo: (map['isVideo'] as bool?) ?? false,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(modMs),
      sourceApp: (map['sourceApp'] as String?) ?? 'WhatsApp',
      thumbnailPath: (map['thumbnailPath'] as String?) ?? '',
    );
  }
}

class WhatsAppStatusFolderSnapshot {
  const WhatsAppStatusFolderSnapshot({
    required this.hasAccess,
    required this.requiresSafGrant,
    required this.items,
  });

  final bool hasAccess;
  final bool requiresSafGrant;
  final List<WhatsAppStatusMediaItem> items;
}
