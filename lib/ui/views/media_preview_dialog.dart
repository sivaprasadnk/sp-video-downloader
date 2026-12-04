import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_extractor_service.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:video_player/video_player.dart';

class UniversalMediaPreviewDialog extends StatefulWidget {
  const UniversalMediaPreviewDialog({
    super.key,
    this.record,
    this.onShare,
    this.media,
    this.stream,
    this.onDownloadStream,
  }) : assert(
         record != null || (media != null && stream != null),
         'Provide either a saved record or a detected (media, stream) pair.',
       );

  final SavedUniversalMediaRecord? record;
  final VoidCallback? onShare;

  final ExtractedMediaDetails? media;
  final MediaStreamOption? stream;
  final VoidCallback? onDownloadStream;

  static final RegExp _safeAsciiBasenameRegex = RegExp(r'^[A-Za-z0-9._-]+$');

  /// Returns `true` only when the filename consists of pure URI-safe ASCII
  /// characters so ExoPlayer's `FileDataSource` never trips on emojis, `#`, `%`,
  /// spaces, or split UTF-16 surrogates.
  static bool isSafeAsciiPlaybackPath(String filePath) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return false;
    final slashIdx = trimmed.lastIndexOf('/');
    final backslashIdx = trimmed.lastIndexOf('\\');
    final sepIdx = slashIdx > backslashIdx ? slashIdx : backslashIdx;
    final baseName = sepIdx >= 0 ? trimmed.substring(sepIdx + 1) : trimmed;
    if (baseName.isEmpty) return false;
    return _safeAsciiBasenameRegex.hasMatch(baseName);
  }

  @override
  State<UniversalMediaPreviewDialog> createState() =>
      _UniversalMediaPreviewDialogState();
}

class _UniversalMediaPreviewDialogState
    extends State<UniversalMediaPreviewDialog> {
  static const List<double> _speedOptions = [0.5, 1.0, 1.25, 1.5, 2.0];
  static const String _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  VideoPlayerController? _controller;
  File? _stagedPlaybackFile;
  bool _isInitializing = true;
  bool _isMuted = false;
  bool _isLooping = true;
  double _playbackSpeed = 1.0;
  String? _errorText;

  bool get _isRemoteStream => widget.record == null && widget.stream != null;

  MediaPlatform get _platform =>
      widget.record?.platform ??
      widget.media?.platform ??
      MediaPlatform.genericWeb;

  String get _title {
    final raw = widget.record?.title ?? widget.media?.title ?? '';
    final clean = UniversalExtractorService.sanitizeMetadataText(raw);
    return clean.isNotEmpty ? clean : '${_platform.displayName} Preview';
  }

  String get _subtitle {
    if (widget.record != null) {
      final r = widget.record!;
      final author = UniversalExtractorService.sanitizeAuthor(r.author);
      return author.isNotEmpty
          ? '$author • ${r.qualityLabel} • ${r.formattedSize}'
          : '${r.qualityLabel} • ${r.formattedSize}';
    }
    final m = widget.media!;
    final s = widget.stream!;
    final author = UniversalExtractorService.sanitizeAuthor(m.author);
    return author.isNotEmpty
        ? '$author • ${s.qualityLabel} (${s.formattedSize}) • Live Stream'
        : '${s.qualityLabel} (${s.formattedSize}) • Live Stream';
  }

  String get _containerLower =>
      (widget.record?.container ?? widget.stream?.container ?? 'mp4')
          .trim()
          .toLowerCase();

  bool get _isVideo {
    if (widget.record != null) return widget.record!.isVideo;
    if (widget.stream != null) return widget.stream!.isVideo;
    return _containerLower == 'mp4' ||
        _containerLower == 'mov' ||
        _containerLower == 'webm';
  }

  bool get _isAudio {
    if (widget.stream != null) return widget.stream!.isAudio;
    return _containerLower == 'm4a' ||
        _containerLower == 'mp3' ||
        _containerLower == 'wav';
  }

  bool get _isImage {
    if (widget.stream != null) return widget.stream!.isImage;
    return _containerLower == 'jpg' ||
        _containerLower == 'jpeg' ||
        _containerLower == 'png';
  }

  bool get _isPlayableMedia => _isVideo || _isAudio;

  @override
  void initState() {
    super.initState();
    _initMedia();
  }

  static Map<String, String> buildHttpHeadersForUrl(String url) {
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    final headers = <String, String>{
      'User-Agent': _browserUserAgent,
      'Accept': '*/*',
    };
    if (host.contains('instagram') || host.contains('cdninstagram')) {
      headers['Referer'] = 'https://www.instagram.com/';
    } else if (host.contains('fbcdn') || host.contains('facebook')) {
      headers['Referer'] = 'https://www.facebook.com/';
    }
    return headers;
  }

  Future<void> _cleanupStagedPlaybackFile() async {
    final staged = _stagedPlaybackFile;
    _stagedPlaybackFile = null;
    if (staged == null) return;
    try {
      if (await staged.exists()) {
        await staged.delete();
      }
    } catch (_) {}
  }

  Future<File> _stageAsciiPlaybackCopy(File sourceFile, String ext) async {
    await _cleanupStagedPlaybackFile();
    Directory tempDir;
    try {
      tempDir = await getTemporaryDirectory();
    } catch (_) {
      tempDir = Directory.systemTemp;
    }
    final cleanExt = ext.replaceAll(RegExp(r'[^a-z0-9]'), '');
    final suffix = cleanExt.isNotEmpty ? cleanExt : 'mp4';
    final dest = File(
      '${tempDir.path}/preview_${DateTime.now().millisecondsSinceEpoch}.$suffix',
    );
    final copied = await sourceFile.copy(dest.path);
    _stagedPlaybackFile = copied;
    return copied;
  }

  Future<List<int>> _readHeadBytes(File file) async {
    try {
      final raf = await file.open();
      try {
        return await raf.read(32);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return const [];
    }
  }

  Future<void> _startController(VideoPlayerController ctrl) async {
    await ctrl.initialize();
    await ctrl.setLooping(_isLooping);
    await ctrl.setVolume(_isMuted ? 0.0 : 1.0);
    await ctrl.setPlaybackSpeed(_playbackSpeed);
    await ctrl.play();
  }

  Future<void> _retryInitMedia() async {
    final oldCtrl = _controller;
    _controller = null;
    await oldCtrl?.dispose();
    await _cleanupStagedPlaybackFile();
    if (!mounted) return;
    setState(() {
      _errorText = null;
      _isInitializing = true;
    });
    await _initMedia();
  }

  Future<void> _initMedia() async {
    if (_isRemoteStream) {
      final stream = widget.stream!;
      if (_isImage) {
        if (mounted) setState(() => _isInitializing = false);
        return;
      }

      final uri = Uri.parse(stream.downloadUrl);
      final primaryHeaders = stream.requestHeaders.isNotEmpty
          ? stream.requestHeaders
          : buildHttpHeadersForUrl(stream.downloadUrl);
      final hasReferer =
          primaryHeaders.keys.any((k) => k.toLowerCase() == 'referer');
      final headerAttempts = <Map<String, String>>[
        primaryHeaders,
        if (hasReferer) const {'User-Agent': _browserUserAgent, 'Accept': '*/*'},
      ];

      Object? lastError;
      for (final headers in headerAttempts) {
        final ctrl = VideoPlayerController.networkUrl(
          uri,
          httpHeaders: headers,
        );
        try {
          await _startController(ctrl);
          if (!mounted) {
            await ctrl.dispose();
            return;
          }
          _controller = ctrl;
          setState(() => _isInitializing = false);
          return;
        } catch (e) {
          lastError = e;
          await ctrl.dispose();
        }
      }

      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorText = 'Unable to stream preview: $lastError';
      });
      return;
    }

    final record = widget.record!;
    final file = File(record.filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorText = 'Local file not found on device.';
      });
      return;
    }

    if (_isPlayableMedia) {
      final sizeBytes = await file.length();
      if (sizeBytes <= 0) {
        if (!mounted) return;
        setState(() {
          _isInitializing = false;
          _errorText =
              'Saved media file is empty. Please delete and re-download.';
        });
        return;
      }

      final hasSafeName =
          UniversalMediaPreviewDialog.isSafeAsciiPlaybackPath(file.path);
      final attempts = <Future<VideoPlayerController> Function()>[];

      if (hasSafeName) {
        attempts.add(() async => VideoPlayerController.file(file));
        attempts.add(() async {
          final staged = await _stageAsciiPlaybackCopy(file, _containerLower);
          return VideoPlayerController.file(staged);
        });
      } else {
        attempts.add(() async {
          final staged = await _stageAsciiPlaybackCopy(file, _containerLower);
          return VideoPlayerController.file(staged);
        });
        attempts.add(() async => VideoPlayerController.file(file));
      }

      final contentUri = record.publicDownloadsUri;
      if (contentUri != null && contentUri.startsWith('content://')) {
        attempts.add(
          () async => VideoPlayerController.contentUri(Uri.parse(contentUri)),
        );
      }

      Object? lastError;
      for (final createController in attempts) {
        VideoPlayerController? ctrl;
        try {
          ctrl = await createController();
          await _startController(ctrl);
          if (!mounted) {
            await ctrl.dispose();
            return;
          }
          _controller = ctrl;
          setState(() => _isInitializing = false);
          return;
        } catch (e) {
          lastError = e;
          await ctrl?.dispose();
        }
      }

      final headBytes = await _readHeadBytes(file);
      final invalidVideo = _isVideo &&
          headBytes.isNotEmpty &&
          !UniversalExtractorService.isValidVideoHeader(
            headBytes,
            _containerLower,
          );

      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorText = invalidVideo
            ? 'Saved file is corrupted or not a playable video. Please delete and re-download.'
            : 'Unable to play media: $lastError';
      });
      return;
    }

    if (mounted) {
      setState(() => _isInitializing = false);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _cleanupStagedPlaybackFile();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds.clamp(0, 86400);
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _togglePlayPause() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isPlaying) {
      await ctrl.pause();
    } else {
      await ctrl.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _seekRelative(Duration offset) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final duration = ctrl.value.duration;
    final target = ctrl.value.position + offset;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > duration ? duration : target);
    await ctrl.seekTo(clamped);
    if (mounted) setState(() {});
  }

  Future<void> _restartFromBeginning() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    await ctrl.seekTo(Duration.zero);
    await ctrl.play();
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final nextMuted = !_isMuted;
    await ctrl.setVolume(nextMuted ? 0.0 : 1.0);
    if (mounted) setState(() => _isMuted = nextMuted);
  }

  Future<void> _toggleLoop() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final nextLoop = !_isLooping;
    await ctrl.setLooping(nextLoop);
    if (mounted) setState(() => _isLooping = nextLoop);
  }

  Future<void> _cycleSpeed() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final currentIndex = _speedOptions.indexOf(_playbackSpeed);
    final nextSpeed =
        _speedOptions[(currentIndex + 1) % _speedOptions.length];
    await ctrl.setPlaybackSpeed(nextSpeed);
    if (mounted) setState(() => _playbackSpeed = nextSpeed);
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final bg = palette.surface;
    final textPrimary = palette.textPrimary;
    final textMuted = palette.textMuted;
    final accent = Color(_platform.accentColorValue);

    return Dialog(
      backgroundColor: bg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: palette.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _platform.shortTag,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onShare != null)
                    IconButton(
                      tooltip: 'Share File',
                      onPressed: widget.onShare,
                      icon: Icon(Icons.share_rounded, color: textPrimary),
                    ),
                  if (_isRemoteStream && widget.onDownloadStream != null)
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onDownloadStream!();
                      },
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: const Text('Save'),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: _buildBody(
                  accent: accent,
                  textPrimary: textPrimary,
                  textMuted: textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody({
    required Color accent,
    required Color textPrimary,
    required Color textMuted,
  }) {
    if (_isInitializing) {
      return SizedBox(
        height: 260,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: accent),
              const SizedBox(height: 10),
              Text(
                _isRemoteStream
                    ? 'Buffering live stream preview...'
                    : 'Opening media...',
                style: TextStyle(fontSize: 12.5, color: textMuted),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorText != null) {
      return SizedBox(
        height: 240,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Color(0xFFEF4444),
                size: 42,
              ),
              const SizedBox(height: 10),
              Text(
                _errorText!,
                textAlign: TextAlign.center,
                style: TextStyle(color: textMuted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _retryInitMedia,
                icon: Icon(Icons.refresh_rounded, size: 17, color: accent),
                label: Text(
                  'Retry',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_isPlayableMedia && _controller != null) {
      final ctrl = _controller!;
      final aspect = (_isVideo && ctrl.value.aspectRatio > 0)
          ? ctrl.value.aspectRatio
          : (16 / 9);

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: GestureDetector(
                    onTap: _togglePlayPause,
                    onDoubleTapDown: (details) {
                      final box = context.findRenderObject() as RenderBox?;
                      final width = box?.size.width ?? 360;
                      if (details.localPosition.dx < width / 2) {
                        _seekRelative(const Duration(seconds: -10));
                      } else {
                        _seekRelative(const Duration(seconds: 10));
                      }
                    },
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_isVideo)
                          VideoPlayer(ctrl)
                        else
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  accent.withValues(alpha: 0.30),
                                  const Color(0xFF0F172A),
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Container(
                                  width: 148,
                                  height: 148,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.22),
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 108,
                                  height: 108,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: accent.withValues(alpha: 0.14),
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.graphic_eq_rounded,
                                    size: 52,
                                    color: accent,
                                  ),
                                ),
                                Positioned(
                                  top: 10,
                                  left: 10,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: accent.withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: Text(
                                      'AUDIO PREVIEW',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ValueListenableBuilder<VideoPlayerValue>(
                          valueListenable: ctrl,
                          builder: (_, value, _) {
                            if (value.isBuffering) {
                              return CircularProgressIndicator(color: accent);
                            }
                            if (value.isPlaying) {
                              return const SizedBox.shrink();
                            }
                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.35),
                                  width: 1.5,
                                ),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 42,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: ctrl,
            builder: (_, value, _) {
              final posMs = value.position.inMilliseconds.toDouble();
              final durMs = value.duration.inMilliseconds.toDouble();
              final maxMs = durMs > 0 ? durMs : 1.0;
              final sliderVal = posMs.clamp(0.0, maxMs);

              return Column(
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6.5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 14,
                      ),
                      activeTrackColor: accent,
                      thumbColor: accent,
                      inactiveTrackColor: textMuted.withValues(alpha: 0.25),
                    ),
                    child: Slider(
                      value: sliderVal,
                      max: maxMs,
                      onChanged: (nextMs) {
                        ctrl.seekTo(Duration(milliseconds: nextMs.round()));
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(value.position),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: textPrimary,
                          ),
                        ),
                        Text(
                          _formatDuration(value.duration),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Restart from beginning',
                        onPressed: _restartFromBeginning,
                        icon: Icon(
                          Icons.skip_previous_rounded,
                          color: textPrimary,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Rewind 10 seconds',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: -10)),
                        icon: Icon(
                          Icons.replay_10_rounded,
                          color: textPrimary,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: value.isPlaying ? 'Pause' : 'Play',
                        onPressed: _togglePlayPause,
                        icon: Icon(
                          value.isPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_fill_rounded,
                          color: accent,
                          size: 46,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Forward 10 seconds',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: 10)),
                        icon: Icon(
                          Icons.forward_10_rounded,
                          color: textPrimary,
                          size: 26,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _PreviewUtilityPill(
                        icon: Icons.speed_rounded,
                        label: '${_playbackSpeed}x',
                        color: accent,
                        isActive: true,
                        onTap: _cycleSpeed,
                      ),
                      _PreviewUtilityPill(
                        icon: Icons.repeat_rounded,
                        label: _isLooping ? 'Loop On' : 'Loop Off',
                        color: _isLooping ? accent : textMuted,
                        isActive: _isLooping,
                        onTap: _toggleLoop,
                      ),
                      _PreviewUtilityPill(
                        icon: _isMuted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        label: _isMuted ? 'Muted' : 'Sound On',
                        color:
                            _isMuted ? const Color(0xFFEF4444) : textPrimary,
                        isActive: _isMuted,
                        onTap: _toggleMute,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      );
    }

    if (_isImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 4.0,
          child: _isRemoteStream
              ? Image.network(
                  widget.stream!.downloadUrl,
                  headers: buildHttpHeadersForUrl(widget.stream!.downloadUrl),
                  fit: BoxFit.contain,
                )
              : Image.file(
                  File(widget.record!.filePath),
                  fit: BoxFit.contain,
                ),
        ),
      );
    }

    return const SizedBox(
      height: 160,
      child: Center(child: Icon(Icons.insert_drive_file_outlined, size: 48)),
    );
  }
}

class _PreviewUtilityPill extends StatelessWidget {
  const _PreviewUtilityPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.isActive,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isActive
              ? color.withValues(alpha: 0.14)
              : palette.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isActive ? color.withValues(alpha: 0.45) : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
