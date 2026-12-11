import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_extractor_service.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:video_player/video_player.dart';

class UniversalMediaPreviewDialog extends StatefulWidget {
  const UniversalMediaPreviewDialog({
    super.key,
    this.record,
    this.playlistRecords,
    this.initialIndex = 0,
    this.onShare,
    this.onShareRecord,
    this.onEnterPip,
    this.onExtractAudio,
    this.media,
    this.stream,
    this.onDownloadStream,
  }) : assert(
         record != null ||
             (playlistRecords != null && playlistRecords.length > 0) ||
             (media != null && stream != null),
         'Provide either a saved record, playlistRecords, or a detected (media, stream) pair.',
       );

  final SavedUniversalMediaRecord? record;
  final List<SavedUniversalMediaRecord>? playlistRecords;
  final int initialIndex;
  final VoidCallback? onShare;
  final void Function(SavedUniversalMediaRecord record)? onShareRecord;
  final VoidCallback? onEnterPip;
  final void Function(SavedUniversalMediaRecord record)? onExtractAudio;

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
  late int _currentIndex;
  bool _isInitializing = true;
  bool _isMuted = false;
  bool _isLooping = true;
  bool _isFullscreen = false;
  bool _isLandscape = false;
  double _playbackSpeed = 1.0;
  String? _subtitleFilePreviewText;
  String? _errorText;

  SavedUniversalMediaRecord? get _activeRecord {
    final list = widget.playlistRecords;
    if (list != null && list.isNotEmpty) {
      final safeIdx = _currentIndex.clamp(0, list.length - 1);
      return list[safeIdx];
    }
    return widget.record;
  }

  bool get _hasPlaylist =>
      widget.playlistRecords != null && widget.playlistRecords!.length > 1;

  bool get _isRemoteStream => _activeRecord == null && widget.stream != null;

  MediaPlatform get _platform =>
      _activeRecord?.platform ??
      widget.media?.platform ??
      MediaPlatform.genericWeb;

  String get _title {
    final raw = _activeRecord?.title ?? widget.media?.title ?? '';
    final clean = UniversalExtractorService.sanitizeMetadataText(raw);
    return clean.isNotEmpty ? clean : '${_platform.displayName} Preview';
  }

  String get _subtitle {
    final rec = _activeRecord;
    if (rec != null) {
      final author = UniversalExtractorService.sanitizeAuthor(rec.author);
      final base = author.isNotEmpty
          ? '$author • ${rec.qualityLabel} • ${rec.formattedSize}'
          : '${rec.qualityLabel} • ${rec.formattedSize}';
      if (_hasPlaylist) {
        return '(${_currentIndex + 1}/${widget.playlistRecords!.length}) • $base';
      }
      return base;
    }
    final m = widget.media!;
    final s = widget.stream!;
    final author = UniversalExtractorService.sanitizeAuthor(m.author);
    return author.isNotEmpty
        ? '$author • ${s.qualityLabel} (${s.formattedSize}) • Live Stream'
        : '${s.qualityLabel} (${s.formattedSize}) • Live Stream';
  }

  String get _containerLower =>
      (_activeRecord?.container ?? widget.stream?.container ?? 'mp4')
          .trim()
          .toLowerCase();

  bool get _isVideo {
    if (_activeRecord != null) return _activeRecord!.isVideo;
    if (widget.stream != null) return widget.stream!.isVideo;
    return _containerLower == 'mp4' ||
        _containerLower == 'mov' ||
        _containerLower == 'webm';
  }

  bool get _isAudio {
    if (_activeRecord != null) return _activeRecord!.isAudio;
    if (widget.stream != null) return widget.stream!.isAudio;
    return _containerLower == 'm4a' ||
        _containerLower == 'mp3' ||
        _containerLower == 'wav';
  }

  bool get _isImage {
    if (_activeRecord != null) return _activeRecord!.isImage;
    if (widget.stream != null) return widget.stream!.isImage;
    return _containerLower == 'jpg' ||
        _containerLower == 'jpeg' ||
        _containerLower == 'png' ||
        _containerLower == 'webp';
  }

  bool get _isSubtitle {
    if (_activeRecord != null) return _activeRecord!.isSubtitle;
    if (widget.stream != null) return widget.stream!.isSubtitle;
    return _containerLower == 'vtt' || _containerLower == 'srt';
  }

  bool get _isPlayableMedia => _isVideo || _isAudio;

  @override
  void initState() {
    super.initState();
    final list = widget.playlistRecords;
    _currentIndex = (list != null && list.isNotEmpty)
        ? widget.initialIndex.clamp(0, list.length - 1)
        : 0;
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

  Future<void> _switchPlaylistOffset(int delta) async {
    final list = widget.playlistRecords;
    if (list == null || list.length <= 1) return;
    final nextIdx = (_currentIndex + delta) % list.length;
    final wrapped = nextIdx < 0 ? list.length - 1 : nextIdx;
    if (wrapped == _currentIndex) return;

    final oldCtrl = _controller;
    _controller = null;
    await oldCtrl?.dispose();
    await _cleanupStagedPlaybackFile();
    if (!mounted) return;
    setState(() {
      _currentIndex = wrapped;
      _errorText = null;
      _subtitleFilePreviewText = null;
      _isInitializing = true;
    });
    await _initMedia();
  }

  Future<void> _toggleFullscreen() async {
    final nextFull = !_isFullscreen;
    setState(() => _isFullscreen = nextFull);
    if (!nextFull && _isLandscape) {
      _isLandscape = false;
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _toggleOrientation() async {
    final nextLandscape = !_isLandscape;
    setState(() {
      _isLandscape = nextLandscape;
      if (nextLandscape) _isFullscreen = true;
    });
    if (nextLandscape) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  Future<void> _retryInitMedia() async {
    final oldCtrl = _controller;
    _controller = null;
    await oldCtrl?.dispose();
    await _cleanupStagedPlaybackFile();
    if (!mounted) return;
    setState(() {
      _errorText = null;
      _subtitleFilePreviewText = null;
      _isInitializing = true;
    });
    await _initMedia();
  }

  Future<void> _initMedia() async {
    if (_isRemoteStream) {
      final stream = widget.stream!;
      if (_isImage || _isSubtitle) {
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

    final record = _activeRecord!;
    final file = File(record.filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorText = 'Local file not found on device.';
      });
      return;
    }

    if (_isSubtitle) {
      try {
        final txt = await file.readAsString();
        if (mounted) {
          setState(() {
            _subtitleFilePreviewText = txt;
            _isInitializing = false;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorText = 'Could not read subtitle file: $e';
            _isInitializing = false;
          });
        }
      }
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
    if (_isLandscape) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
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

  void _triggerShare() {
    final active = _activeRecord;
    if (active != null && widget.onShareRecord != null) {
      widget.onShareRecord!(active);
    } else {
      widget.onShare?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final bg = _isFullscreen ? Colors.black : palette.surface;
    final textPrimary = _isFullscreen ? Colors.white : palette.textPrimary;
    final textMuted =
        _isFullscreen ? Colors.white70 : palette.textMuted;
    final accent = Color(_platform.accentColorValue);
    final activeRec = _activeRecord;

    return Dialog(
      backgroundColor: bg,
      insetPadding: _isFullscreen
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_isFullscreen ? 0 : 22),
        side: _isFullscreen
            ? BorderSide.none
            : BorderSide(color: palette.border),
      ),
      child: ConstrainedBox(
        constraints: _isFullscreen
            ? const BoxConstraints.expand()
            : const BoxConstraints(maxWidth: 480, maxHeight: 760),
        child: SafeArea(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: _hasPlaylist
                ? (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx < -250) {
                      _switchPlaylistOffset(1);
                    } else if (vx > 250) {
                      _switchPlaylistOffset(-1);
                    }
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize:
                    _isFullscreen ? MainAxisSize.max : MainAxisSize.min,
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
                                fontSize: 14.5,
                                color: textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(fontSize: 11.5, color: textMuted),
                            ),
                          ],
                        ),
                      ),
                      if (_isVideo && widget.onEnterPip != null)
                        IconButton(
                          key: const ValueKey('player_pip_btn'),
                          tooltip: 'Picture-in-Picture',
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onEnterPip,
                          icon: Icon(
                            Icons.picture_in_picture_alt_rounded,
                            color: textPrimary,
                            size: 20,
                          ),
                        ),
                      IconButton(
                        key: const ValueKey('player_fullscreen_btn'),
                        tooltip:
                            _isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
                        visualDensity: VisualDensity.compact,
                        onPressed: _toggleFullscreen,
                        icon: Icon(
                          _isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          color: textPrimary,
                          size: 22,
                        ),
                      ),
                      if (widget.onShare != null ||
                          widget.onShareRecord != null)
                        IconButton(
                          tooltip: 'Share File',
                          visualDensity: VisualDensity.compact,
                          onPressed: _triggerShare,
                          icon: Icon(
                            Icons.share_rounded,
                            color: textPrimary,
                            size: 20,
                          ),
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
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: textMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_isFullscreen)
                    Expanded(
                      child: _buildBody(
                        accent: accent,
                        textPrimary: textPrimary,
                        textMuted: textMuted,
                        activeRecord: activeRec,
                      ),
                    )
                  else
                    Flexible(
                      child: _buildBody(
                        accent: accent,
                        textPrimary: textPrimary,
                        textMuted: textMuted,
                        activeRecord: activeRec,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody({
    required Color accent,
    required Color textPrimary,
    required Color textMuted,
    required SavedUniversalMediaRecord? activeRecord,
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

    if (_isSubtitle) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(14),
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            _subtitleFilePreviewText ??
                'Subtitle track ready to save (${widget.stream?.qualityLabel ?? "VTT"}).',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              height: 1.45,
              color: textPrimary,
            ),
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
        mainAxisSize: _isFullscreen ? MainAxisSize.max : MainAxisSize.min,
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
                                      color:
                                          Colors.black.withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: accent.withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: Text(
                                      'AUDIO PLAYER',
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
          const SizedBox(height: 10),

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
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_hasPlaylist)
                        IconButton(
                          key: const ValueKey('player_prev_item_btn'),
                          tooltip: 'Previous Item',
                          onPressed: () => _switchPlaylistOffset(-1),
                          icon: Icon(
                            Icons.chevron_left_rounded,
                            color: textPrimary,
                            size: 28,
                          ),
                        )
                      else
                        IconButton(
                          tooltip: 'Restart from beginning',
                          onPressed: _restartFromBeginning,
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            color: textPrimary,
                            size: 24,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Rewind 10 seconds',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: -10)),
                        icon: Icon(
                          Icons.replay_10_rounded,
                          color: textPrimary,
                          size: 25,
                        ),
                      ),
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
                      IconButton(
                        tooltip: 'Forward 10 seconds',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: 10)),
                        icon: Icon(
                          Icons.forward_10_rounded,
                          color: textPrimary,
                          size: 25,
                        ),
                      ),
                      if (_hasPlaylist)
                        IconButton(
                          key: const ValueKey('player_next_item_btn'),
                          tooltip: 'Next Item',
                          onPressed: () => _switchPlaylistOffset(1),
                          icon: Icon(
                            Icons.chevron_right_rounded,
                            color: textPrimary,
                            size: 28,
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
                      if (_isVideo)
                        _PreviewUtilityPill(
                          icon: Icons.screen_rotation_rounded,
                          label: _isLandscape ? 'Portrait' : 'Landscape',
                          color: _isLandscape ? accent : textPrimary,
                          isActive: _isLandscape,
                          onTap: _toggleOrientation,
                        ),
                      if (_isVideo &&
                          activeRecord != null &&
                          widget.onExtractAudio != null)
                        _PreviewUtilityPill(
                          icon: Icons.audiotrack_rounded,
                          label: 'Extract Audio',
                          color: accent,
                          isActive: false,
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onExtractAudio!(activeRecord);
                          },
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
      return Column(
        mainAxisSize: _isFullscreen ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: _isRemoteStream
                    ? Image.network(
                        widget.stream!.downloadUrl,
                        headers:
                            buildHttpHeadersForUrl(widget.stream!.downloadUrl),
                        fit: BoxFit.contain,
                      )
                    : Image.file(
                        File(activeRecord!.filePath),
                        fit: BoxFit.contain,
                      ),
              ),
            ),
          ),
          if (_hasPlaylist) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  key: const ValueKey('player_prev_item_btn'),
                  tooltip: 'Previous Photo',
                  onPressed: () => _switchPlaylistOffset(-1),
                  icon: Icon(Icons.chevron_left_rounded, color: textPrimary),
                ),
                Text(
                  'Swipe or tap arrows (${_currentIndex + 1}/${widget.playlistRecords!.length})',
                  style: TextStyle(fontSize: 12, color: textMuted),
                ),
                IconButton(
                  key: const ValueKey('player_next_item_btn'),
                  tooltip: 'Next Photo',
                  onPressed: () => _switchPlaylistOffset(1),
                  icon: Icon(Icons.chevron_right_rounded, color: textPrimary),
                ),
              ],
            ),
          ],
        ],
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
