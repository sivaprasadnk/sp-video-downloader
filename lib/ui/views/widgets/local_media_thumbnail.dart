import 'dart:io';

import 'package:flutter/material.dart';

/// Displays a media thumbnail from a remote URL, a pre-generated local thumbnail
/// file, a local image file, or an asynchronously extracted local video frame.
class LocalMediaThumbnail extends StatefulWidget {
  const LocalMediaThumbnail({
    super.key,
    required this.mediaFilePath,
    required this.isVideo,
    required this.isImage,
    required this.placeholder,
    this.thumbnailUrlOrPath = '',
    this.thumbnailLoader,
    this.fit = BoxFit.cover,
  });

  final String mediaFilePath;
  final String thumbnailUrlOrPath;
  final bool isVideo;
  final bool isImage;
  final Widget placeholder;
  final Future<String?> Function(String videoPath)? thumbnailLoader;
  final BoxFit fit;

  static bool isRemoteUrl(String value) {
    final trimmed = value.trim().toLowerCase();
    return trimmed.startsWith('http://') || trimmed.startsWith('https://');
  }

  @override
  State<LocalMediaThumbnail> createState() => _LocalMediaThumbnailState();
}

class _LocalMediaThumbnailState extends State<LocalMediaThumbnail> {
  String? _resolvedVideoThumbPath;
  bool _remoteImageFailed = false;
  bool _requestedGeneration = false;

  @override
  void initState() {
    super.initState();
    _syncStateAndMaybeGenerate();
  }

  @override
  void didUpdateWidget(covariant LocalMediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaFilePath != widget.mediaFilePath ||
        oldWidget.thumbnailUrlOrPath != widget.thumbnailUrlOrPath ||
        oldWidget.isVideo != widget.isVideo) {
      _resolvedVideoThumbPath = null;
      _remoteImageFailed = false;
      _requestedGeneration = false;
      _syncStateAndMaybeGenerate();
    }
  }

  void _syncStateAndMaybeGenerate() {
    final rawThumb = widget.thumbnailUrlOrPath.trim();
    if (rawThumb.isNotEmpty && !LocalMediaThumbnail.isRemoteUrl(rawThumb)) {
      if (File(rawThumb).existsSync()) {
        _resolvedVideoThumbPath = rawThumb;
        return;
      }
    }

    // If there is a valid remote URL and it hasn't failed, let Image.network try first.
    if (rawThumb.isNotEmpty &&
        LocalMediaThumbnail.isRemoteUrl(rawThumb) &&
        !_remoteImageFailed) {
      return;
    }

    _triggerVideoThumbGenerationIfNeeded();
  }

  void _triggerVideoThumbGenerationIfNeeded() {
    if (_requestedGeneration || !widget.isVideo) return;
    final loader = widget.thumbnailLoader;
    final path = widget.mediaFilePath.trim();
    if (loader == null || path.isEmpty) return;

    _requestedGeneration = true;
    loader(path).then((generatedPath) {
      if (!mounted) return;
      if (generatedPath != null &&
          generatedPath.isNotEmpty &&
          File(generatedPath).existsSync()) {
        setState(() {
          _resolvedVideoThumbPath = generatedPath;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rawThumb = widget.thumbnailUrlOrPath.trim();

    // 1. Remote URL thumbnail (with automatic fallback to local file/video frame on error)
    if (rawThumb.isNotEmpty &&
        LocalMediaThumbnail.isRemoteUrl(rawThumb) &&
        !_remoteImageFailed) {
      return Image.network(
        rawThumb,
        fit: widget.fit,
        errorBuilder: (_, _, _) {
          if (!_remoteImageFailed) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                _remoteImageFailed = true;
              });
              _triggerVideoThumbGenerationIfNeeded();
            });
          }
          return _buildLocalOrPlaceholder();
        },
      );
    }

    return _buildLocalOrPlaceholder();
  }

  Widget _buildLocalOrPlaceholder() {
    // 2. Resolved or pre-cached local thumbnail file
    final thumbPath = _resolvedVideoThumbPath;
    if (thumbPath != null && thumbPath.isNotEmpty) {
      final thumbFile = File(thumbPath);
      if (thumbFile.existsSync()) {
        return Image.file(
          key: ValueKey('local_thumb_$thumbPath'),
          thumbFile,
          fit: widget.fit,
          errorBuilder: (_, _, _) => widget.placeholder,
        );
      }
    }

    // 3. Local image file directly (e.g., WhatsApp photo status or saved image)
    if (widget.isImage && widget.mediaFilePath.isNotEmpty) {
      final imgFile = File(widget.mediaFilePath);
      if (imgFile.existsSync()) {
        return Image.file(
          key: ValueKey('local_img_${widget.mediaFilePath}'),
          imgFile,
          fit: widget.fit,
          errorBuilder: (_, _, _) => widget.placeholder,
        );
      }
    }

    return widget.placeholder;
  }
}
