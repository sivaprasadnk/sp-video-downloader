enum MediaPlatform {
  youtube,
  instagram,
  facebook,
  twitterX,
  tiktok,
  reddit,
  vimeo,
  pinterest,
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
        MediaPlatform.vimeo => 'Vimeo',
        MediaPlatform.pinterest => 'Pinterest',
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
        MediaPlatform.vimeo => 'VM',
        MediaPlatform.pinterest => 'PN',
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
        MediaPlatform.vimeo => 0xFF06B6D4,
        MediaPlatform.pinterest => 0xFFE11D48,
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
  });

  final String id;
  final String label;
  final String qualityLabel; // e.g., "1080p Full HD", "720p HD", "160kbps M4A"
  final String container; // "mp4", "m4a", "mp3", "jpg"
  final StreamCategory category;
  final String downloadUrl;
  final int estimatedSizeBytes;
  final int slideIndex;
  final String? ytVideoId;
  final int? ytStreamTag;
  final Map<String, String> requestHeaders;
  final int durationSeconds;
  final MediaStreamOption? pairedAudioStream;

  bool get isVideo => category == StreamCategory.videoWithAudio;
  bool get isAudio => category == StreamCategory.audioOnly;
  bool get isImage =>
      category == StreamCategory.imageSlide ||
      category == StreamCategory.thumbnailCover;
  bool get requiresAudioMux => pairedAudioStream != null;

  int get totalEstimatedSizeBytes {
    final audio = pairedAudioStream;
    if (audio != null && estimatedSizeBytes > 0 && audio.estimatedSizeBytes > 0) {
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

  List<MediaStreamOption> get videoStreams =>
      streams.where((s) => s.category == StreamCategory.videoWithAudio).toList();

  List<MediaStreamOption> get audioStreams =>
      streams.where((s) => s.category == StreamCategory.audioOnly).toList();

  List<MediaStreamOption> get imageAndCoverStreams =>
      streams.where((s) => s.isImage).toList();

  MediaStreamOption? get highestQualityStream {
    if (videoStreams.isNotEmpty) return videoStreams.first;
    if (audioStreams.isNotEmpty) return audioStreams.first;
    if (streams.isNotEmpty) return streams.first;
    return null;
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
        final prefix =
            (stagePrefix != null && stagePrefix!.isNotEmpty) ? '$stagePrefix • ' : '';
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

  bool get isVideo {
    final ext = container.toLowerCase();
    return ext == 'mp4' ||
        ext == 'mov' ||
        ext == 'webm' ||
        ext == '3gp' ||
        ext == 'mkv';
  }

  bool get isImage {
    final ext = container.toLowerCase();
    return ext == 'jpg' || ext == 'jpeg' || ext == 'png' || ext == 'webp';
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
