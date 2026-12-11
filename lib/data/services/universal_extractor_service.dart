import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yte;

class UniversalDownloadCancelledException implements Exception {
  const UniversalDownloadCancelledException([
    this.message = 'Download cancelled.',
  ]);
  final String message;

  @override
  String toString() => message;
}

class UniversalExtractorService {
  UniversalExtractorService({
    http.Client Function()? clientFactory,
    yte.YoutubeExplode? youtubeExplode,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _yt = youtubeExplode ?? yte.YoutubeExplode();

  final http.Client Function() _clientFactory;
  final yte.YoutubeExplode _yt;

  http.Client? _activeClient;
  HttpClient? _activeIoClient;
  bool _cancelRequested = false;

  static const List<String> _fallbackInvidiousNodes = [
    'https://yt.chocolatemoo53.com',
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
  ];

  static const int _ytDefaultVideoChunkSize = 512 * 1024;
  static const int _ytDefaultAudioChunkSize = 256 * 1024;
  static final RegExp _ytVideoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  static const String _botUserAgent =
      'Mozilla/5.0 (compatible; Discordbot/2.0; +https://discordapp.com)';
  static const String _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const List<SampleUniversalMediaItem> sampleItems = [
    SampleUniversalMediaItem(
      id: 'sample_yt_1',
      platform: MediaPlatform.youtube,
      url: 'https://www.youtube.com/watch?v=aqz-KE-bpKQ',
      title: 'Big Buck Bunny 60fps 4K — Open Movie Project',
      author: '@BlenderFoundation',
      badge: 'YOUTUBE • 1080p + M4A',
      durationLabel: '10:34',
    ),
    SampleUniversalMediaItem(
      id: 'sample_ig_1',
      platform: MediaPlatform.instagram,
      url: 'https://www.instagram.com/reel/C8ReelsNeon1/',
      title: 'Cyberpunk Night City Motion Reel • 60FPS Vertical Cut',
      author: '@neonvisuals.studio',
      badge: 'INSTAGRAM REEL • 1080p',
      durationLabel: '00:15',
    ),
    SampleUniversalMediaItem(
      id: 'sample_fb_1',
      platform: MediaPlatform.facebook,
      url: 'https://fb.watch/AlpineRidgeFPV/',
      title: 'FPV Alpine Mountain Ridge Dive • Facebook Watch HD',
      author: 'FPV Horizon Media',
      badge: 'FACEBOOK WATCH • HD MP4',
      durationLabel: '00:18',
    ),
    SampleUniversalMediaItem(
      id: 'sample_x_1',
      platform: MediaPlatform.twitterX,
      url: 'https://x.com/space_station/status/18500192831',
      title: 'Orbital Sunrise Time-Lapse from Low Earth Orbit',
      author: '@space_station',
      badge: 'X / TWITTER • 1080p MP4',
      durationLabel: '00:22',
    ),
  ];

  void cancelActiveOperations() {
    _cancelRequested = true;
    try {
      _activeClient?.close();
    } catch (_) {}
    _activeClient = null;
    try {
      _activeIoClient?.close(force: true);
    } catch (_) {}
    _activeIoClient = null;
  }

  /// Extracts an 11-character YouTube video ID from watch, Shorts, live, embed, or youtu.be URLs.
  static String? parseYouTubeVideoId(String rawUrl) {
    final extracted = extractUrlFromSharedText(rawUrl) ?? rawUrl.trim();
    if (extracted.isEmpty) return null;
    if (_ytVideoIdRegex.hasMatch(extracted)) return extracted;

    var normalized = extracted.replaceAll(RegExp(r'[).,!?;]+$'), '');
    if (!normalized.startsWith('http://') &&
        !normalized.startsWith('https://')) {
      normalized = 'https://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) return null;

    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    if (host == 'youtu.be') {
      if (segments.isNotEmpty && _ytVideoIdRegex.hasMatch(segments.first)) {
        return segments.first;
      }
      return null;
    }

    final isYoutubeDomain = host == 'youtube.com' ||
        host == 'm.youtube.com' ||
        host == 'music.youtube.com' ||
        host == 'youtube-nocookie.com';
    if (!isYoutubeDomain) return null;

    final vParam = uri.queryParameters['v'];
    if (vParam != null && _ytVideoIdRegex.hasMatch(vParam)) {
      return vParam;
    }

    if (segments.length >= 2) {
      final prefix = segments[0].toLowerCase();
      final candidate = segments[1];
      if (_ytVideoIdRegex.hasMatch(candidate) &&
          (prefix == 'shorts' ||
              prefix == 'live' ||
              prefix == 'embed' ||
              prefix == 'v')) {
        return candidate;
      }
    }
    return null;
  }

  /// Extracts a YouTube playlist ID (`PL...`, `OLAK5uy_...`, `UU...`, `FL...`) from playlist or watch URLs.
  static String? parseYouTubePlaylistId(String rawUrl) {
    final extracted = extractUrlFromSharedText(rawUrl) ?? rawUrl.trim();
    if (extracted.isEmpty) return null;
    var normalized = extracted.replaceAll(RegExp(r'[).,!?;]+$'), '');
    if (!normalized.startsWith('http://') &&
        !normalized.startsWith('https://')) {
      normalized = 'https://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    final isYt = host == 'youtube.com' ||
        host == 'm.youtube.com' ||
        host == 'music.youtube.com' ||
        host == 'youtu.be';
    if (!isYt) return null;
    final listId = uri.queryParameters['list']?.trim() ?? '';
    if (listId.length < 10) return null;
    final isDedicatedPlaylistPage =
        uri.pathSegments.any((s) => s.toLowerCase() == 'playlist');
    if (!isDedicatedPlaylistPage && listId.startsWith('RD')) {
      // Ignore infinite auto-generated Radio mixes on single video watch links.
      return null;
    }
    return listId;
  }

  static Map<String, String> _extractYouTubeClientHeaders(
    yte.YoutubeApiClient client,
  ) {
    final headers = <String, String>{
      ...client.headers.map((k, v) => MapEntry(k, '$v')),
    };
    final hasUa = headers.keys.any((k) => k.toLowerCase() == 'user-agent');
    if (!hasUa) {
      final ctx = client.payload['context'];
      final clientMap = ctx is Map ? ctx['client'] : null;
      final ua = clientMap is Map ? clientMap['userAgent'] as String? : null;
      final clientName =
          clientMap is Map ? clientMap['clientName'] as String? : null;
      if (ua != null && ua.trim().isNotEmpty) {
        headers['User-Agent'] = ua.trim();
      } else if (clientName == 'ANDROID_VR') {
        headers['User-Agent'] =
            'com.google.android.apps.youtube.vr.oculus/1.56.21 (Linux; U; Android 12; Quest 3) gzip';
      } else if (clientName == 'ANDROID') {
        headers['User-Agent'] =
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
      } else if (clientName == 'IOS') {
        headers['User-Agent'] =
            'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
      }
    }
    return headers;
  }

  static Map<String, String> _inferYouTubeHeadersForUrl(String url) {
    final uri = Uri.tryParse(url);
    final clientParam = (uri?.queryParameters['c'] ?? '').toUpperCase();
    if (clientParam == 'ANDROID') {
      return _extractYouTubeClientHeaders(yte.YoutubeApiClient.androidSdkless);
    }
    if (clientParam == 'ANDROID_VR') {
      return _extractYouTubeClientHeaders(yte.YoutubeApiClient.androidVr);
    }
    if (clientParam == 'IOS') {
      return _extractYouTubeClientHeaders(yte.YoutubeApiClient.ios);
    }
    return const {};
  }

  static bool _isValidHttpUrl(String candidate) {
    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host;
    if (host.isEmpty) return false;
    if (host == 'localhost' || host.contains(':')) return true;
    return !host.startsWith('.') &&
        !host.endsWith('.') &&
        !host.contains('..') &&
        host.contains('.');
  }

  static String? _extractHttpUrlFromText(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;

    final matches = RegExp(
      r'https?://[^\s"<>]+',
      caseSensitive: false,
    ).allMatches(trimmed);
    for (final match in matches) {
      var found = match.group(0)!;
      while (found.isNotEmpty &&
          (found.endsWith('.') ||
              found.endsWith(',') ||
              found.endsWith(')') ||
              found.endsWith(']'))) {
        found = found.substring(0, found.length - 1);
      }
      if (_isValidHttpUrl(found)) {
        return found;
      }
    }
    return null;
  }

  /// Extracts the first clean HTTP/HTTPS URL from any shared text or custom deep link.
  static String? extractUrlFromSharedText(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('spvideosaver://') ||
        trimmed.startsWith('omnisave://')) {
      final uri = Uri.tryParse(trimmed);
      final embedded =
          uri?.queryParameters['url'] ?? uri?.queryParameters['text'];
      if (embedded != null && embedded.trim().isNotEmpty) {
        return _extractHttpUrlFromText(embedded);
      }
      return null;
    }

    return _extractHttpUrlFromText(trimmed);
  }

  /// Automatically detects which platform a URL belongs to using parsed hostname matching
  /// so domains like `reddit.com` / `pinterest.com` never false-match `t.co`, and `dropbox.com` never false-matches `x.com`.
  static MediaPlatform detectPlatform(String rawInput) {
    final url = extractUrlFromSharedText(rawInput) ?? rawInput.trim();
    final lower = url.toLowerCase();
    final normalized =
        (lower.startsWith('http://') || lower.startsWith('https://'))
            ? lower
            : 'https://$lower';
    final host =
        (Uri.tryParse(normalized)?.host ?? '').toLowerCase().replaceFirst(
              RegExp(r'^www\.'),
              '',
            );

    bool matchesDomain(String domain) =>
        host == domain || host.endsWith('.$domain');

    if (matchesDomain('youtube.com') ||
        matchesDomain('youtu.be') ||
        matchesDomain('youtube-nocookie.com')) {
      return MediaPlatform.youtube;
    }
    if (matchesDomain('instagram.com') ||
        matchesDomain('instagr.am') ||
        matchesDomain('ddinstagram.com') ||
        matchesDomain('eeinstagram.com')) {
      return MediaPlatform.instagram;
    }
    if (matchesDomain('facebook.com') ||
        matchesDomain('fb.watch') ||
        matchesDomain('fb.com')) {
      return MediaPlatform.facebook;
    }
    if (matchesDomain('x.com') ||
        matchesDomain('twitter.com') ||
        matchesDomain('fxtwitter.com') ||
        matchesDomain('vxtwitter.com') ||
        host == 't.co') {
      return MediaPlatform.twitterX;
    }
    if (matchesDomain('tiktok.com')) {
      return MediaPlatform.tiktok;
    }
    if (matchesDomain('reddit.com') || matchesDomain('redd.it')) {
      return MediaPlatform.reddit;
    }
    if (matchesDomain('threads.net') || matchesDomain('threads.com')) {
      return MediaPlatform.threads;
    }
    if (matchesDomain('bsky.app')) {
      return MediaPlatform.bluesky;
    }
    if (matchesDomain('vimeo.com')) {
      return MediaPlatform.vimeo;
    }
    if (matchesDomain('dailymotion.com') || matchesDomain('dai.ly')) {
      return MediaPlatform.dailymotion;
    }
    if (matchesDomain('linkedin.com') || matchesDomain('lnkd.in')) {
      return MediaPlatform.linkedin;
    }
    if (matchesDomain('pinterest.com') || matchesDomain('pin.it')) {
      return MediaPlatform.pinterest;
    }
    if (RegExp(r'\.(mp4|mov|webm|m4v|mp3|m4a|wav|jpg|jpeg|png)(\?|$)',
            caseSensitive: false)
        .hasMatch(lower)) {
      return MediaPlatform.directMedia;
    }
    return MediaPlatform.genericWeb;
  }

  /// Universal extraction entry point: detects platform and extracts all video, audio & image streams.
  Future<ExtractedMediaDetails> extractMedia(
    String rawInput, {
    bool detectedFromShare = false,
    bool allowAv1Mux = true,
  }) async {
    _cancelRequested = false;
    final cleanUrl = extractUrlFromSharedText(rawInput) ?? rawInput.trim();
    if (cleanUrl.isEmpty) {
      throw const FormatException(
        'Paste or share a valid link from YouTube, Instagram, Facebook, X/Twitter, TikTok, Reddit, Threads, or a direct media URL.',
      );
    }

    final platform = detectPlatform(cleanUrl);

    final preset = _matchPresetIfSample(cleanUrl, detectedFromShare);
    if (preset != null) {
      return preset;
    }

    final ExtractedMediaDetails extracted;
    switch (platform) {
      case MediaPlatform.youtube:
        extracted = await _extractYouTube(
          cleanUrl,
          detectedFromShare: detectedFromShare,
          allowAv1Mux: allowAv1Mux,
        );
      case MediaPlatform.instagram:
        extracted = await _extractInstagram(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.facebook:
        extracted = await _extractFacebook(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.twitterX:
        extracted = await _extractTwitterX(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.tiktok:
        extracted = await _extractTikTok(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.reddit:
        extracted = await _extractReddit(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.threads:
        extracted = await _extractThreads(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.bluesky:
        extracted = await _extractBluesky(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.pinterest:
        extracted = await _extractPinterest(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.linkedin:
        extracted = await _extractLinkedIn(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.dailymotion:
        extracted = await _extractDailymotion(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      case MediaPlatform.directMedia:
        extracted = await _extractDirectFile(
          cleanUrl,
          detectedFromShare: detectedFromShare,
        );
      default:
        extracted = await _extractGenericWebMedia(
          cleanUrl,
          platform: platform,
          detectedFromShare: detectedFromShare,
        );
    }

    return _populateMissingStreamSizes(extracted);
  }

  static int _parseVideoHeight(String label, int fallbackHeight) {
    final m = RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(label);
    if (m != null) {
      final parsed = int.tryParse(m.group(1)!) ?? 0;
      if (parsed > 0) return parsed;
    }
    return fallbackHeight;
  }

  static String _shortCodecTag(String rawCodec) {
    final lower = rawCodec.toLowerCase();
    if (lower.contains('avc') || lower.contains('h264')) return 'h264';
    if (lower.contains('av01') || lower.contains('av1')) return 'av1';
    if (lower.contains('vp9') || lower.contains('vp09')) return 'vp9';
    return lower;
  }

  /// Selects the best compatible video stream per resolution tier (`4K` down to `144p`),
  /// pairing adaptive video-only tracks with the best matching audio stream (`m4a` or `webm`)
  /// while gating AV1 tracks on [allowAv1Mux].
  static List<MediaStreamOption> selectBestYouTubeVideoStreams({
    required List<({MediaStreamOption option, int height, int fps, int bitrate, String codec, bool isDirectMuxed})>
        candidates,
    required MediaStreamOption? bestM4aAudio,
    required MediaStreamOption? bestWebmAudio,
    required bool allowAv1Mux,
  }) {
    final paired = <({MediaStreamOption option, int height, int fps, int bitrate, String codec, bool isDirectMuxed})>[];

    for (final c in candidates) {
      if (c.height <= 0) continue;
      if (c.isDirectMuxed) {
        paired.add(c);
        continue;
      }

      final container = c.option.container.toLowerCase();
      final codec = _shortCodecTag(c.codec);
      if (codec == 'av1' && !allowAv1Mux) continue;

      MediaStreamOption? audio;
      if (container == 'mp4' && bestM4aAudio != null) {
        audio = bestM4aAudio;
      } else if (container == 'webm' && bestWebmAudio != null) {
        audio = bestWebmAudio;
      }
      if (audio == null) continue;

      paired.add((
        option: MediaStreamOption(
          id: c.option.id,
          label: c.option.label,
          qualityLabel: c.option.qualityLabel,
          container: c.option.container,
          category: StreamCategory.videoWithAudio,
          downloadUrl: c.option.downloadUrl,
          estimatedSizeBytes: c.option.estimatedSizeBytes,
          slideIndex: c.option.slideIndex,
          ytVideoId: c.option.ytVideoId,
          ytStreamTag: c.option.ytStreamTag,
          requestHeaders: c.option.requestHeaders,
          durationSeconds: c.option.durationSeconds,
          pairedAudioStream: audio,
        ),
        height: c.height,
        fps: c.fps,
        bitrate: c.bitrate,
        codec: codec,
        isDirectMuxed: false,
      ));
    }

    int compatRank(
      ({MediaStreamOption option, int height, int fps, int bitrate, String codec, bool isDirectMuxed}) c,
    ) {
      if (c.isDirectMuxed) return 4;
      if (c.option.container.toLowerCase() == 'mp4') {
        return c.codec == 'h264' ? 3 : 2;
      }
      return 1; // webm
    }

    paired.sort((a, b) {
      final resCmp = b.height.compareTo(a.height);
      if (resCmp != 0) return resCmp;
      final rankCmp = compatRank(b).compareTo(compatRank(a));
      if (rankCmp != 0) return rankCmp;
      final fpsCmp = b.fps.compareTo(a.fps);
      if (fpsCmp != 0) return fpsCmp;
      return b.bitrate.compareTo(a.bitrate);
    });

    final selected = <MediaStreamOption>[];
    final seenHeights = <int>{};
    for (final c in paired) {
      if (!seenHeights.add(c.height)) continue;
      selected.add(c.option);
    }
    return selected;
  }

  Future<ExtractedMediaDetails> _extractYouTube(
    String url, {
    required bool detectedFromShare,
    bool allowAv1Mux = true,
  }) async {
    final videoId = parseYouTubeVideoId(url);
    final playlistId = parseYouTubePlaylistId(url);

    // Standalone YouTube Playlist page (e.g. youtube.com/playlist?list=PL...)
    if (videoId == null && playlistId != null) {
      return _extractYouTubePlaylist(
        url,
        playlistId: playlistId,
        detectedFromShare: detectedFromShare,
      );
    }

    if (videoId == null) {
      throw const FormatException(
        'Could not recognize YouTube video ID from this link.',
      );
    }

    final Future<(String?, List<PlaylistVideoEntry>)>? playlistFuture =
        playlistId != null
            ? _tryFetchYouTubePlaylistEntries(playlistId)
            : null;

    // Engine 1: InnerTube (androidSdkless / androidVr / android / ios, requireWatchPage: false)
    try {
      final metaFuture = _fetchYouTubeMeta(videoId);
      final manifestBundle = await _fetchBestYouTubeManifest(videoId);
      if (manifestBundle != null) {
        final (manifest, manifestHeaders) = manifestBundle;
        final meta = await metaFuture;

        // 1. Sort and prepare audio tracks first so adaptive HD videos can pair with best audio
        final audioSorted = manifest.audioOnly.toList()
          ..sort((a, b) {
            final aDrc = a.url.toString().toLowerCase().contains('drc');
            final bDrc = b.url.toString().toLowerCase().contains('drc');
            if (aDrc != bDrc) return aDrc ? 1 : -1;
            final aStdM4a = a.container.name.toLowerCase() == 'mp4' &&
                a.bitrate.bitsPerSecond >= 100000;
            final bStdM4a = b.container.name.toLowerCase() == 'mp4' &&
                b.bitrate.bitsPerSecond >= 100000;
            if (aStdM4a != bStdM4a) return aStdM4a ? -1 : 1;
            return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
          });

        final allAudioOptions = <MediaStreamOption>[];
        final seenAudioTags = <int>{};
        MediaStreamOption? bestM4aAudio;
        MediaStreamOption? bestWebmAudio;
        for (final a in audioSorted) {
          if (!seenAudioTags.add(a.tag)) continue;
          final kbps = (a.bitrate.bitsPerSecond / 1000).round();
          final normContainer = a.container.name.toLowerCase() == 'mp4'
              ? 'm4a'
              : a.container.name.toLowerCase();
          final opt = MediaStreamOption(
            id: 'yt_aud_${a.tag}',
            label: 'Audio (${kbps}kbps)',
            qualityLabel: '${kbps}kbps HQ Audio',
            container: normContainer,
            category: StreamCategory.audioOnly,
            downloadUrl: a.url.toString(),
            estimatedSizeBytes: a.size.totalBytes,
            ytVideoId: videoId,
            ytStreamTag: a.tag,
            requestHeaders: manifestHeaders,
            durationSeconds: meta.lengthSeconds,
          );
          allAudioOptions.add(opt);
          if (normContainer == 'm4a' && bestM4aAudio == null) {
            bestM4aAudio = opt;
          } else if (normContainer == 'webm' && bestWebmAudio == null) {
            bestWebmAudio = opt;
          }
        }

        // 2. Collect both direct muxed streams and adaptive HD video-only streams
        final videoCandidates = <({
          MediaStreamOption option,
          int height,
          int fps,
          int bitrate,
          String codec,
          bool isDirectMuxed,
        })>[];

        final seenMuxedTags = <int>{};
        for (final s in manifest.muxed) {
          if (!seenMuxedTags.add(s.tag)) continue;
          final rawLabel = s.qualityLabel.trim().isNotEmpty
              ? s.qualityLabel.trim()
              : '${s.videoResolution.height}p';
          final height = _parseVideoHeight(rawLabel, s.videoResolution.height);
          final fps = s.framerate.framesPerSecond.round();
          final container = s.container.name.toLowerCase();
          videoCandidates.add((
            option: MediaStreamOption(
              id: 'yt_mux_${s.tag}',
              label: 'Video ($rawLabel • Fast)',
              qualityLabel: '$rawLabel ${container.toUpperCase()}',
              container: container,
              category: StreamCategory.videoWithAudio,
              downloadUrl: s.url.toString(),
              estimatedSizeBytes: s.size.totalBytes,
              ytVideoId: videoId,
              ytStreamTag: s.tag,
              requestHeaders: manifestHeaders,
              durationSeconds: meta.lengthSeconds,
            ),
            height: height,
            fps: fps > 0 ? fps : 30,
            bitrate: s.bitrate.bitsPerSecond,
            codec: s.videoCodec,
            isDirectMuxed: true,
          ));
        }

        final seenVideoOnlyTags = <int>{};
        for (final s in manifest.videoOnly) {
          if (!seenVideoOnlyTags.add(s.tag)) continue;
          final rawLabel = s.qualityLabel.trim().isNotEmpty
              ? s.qualityLabel.trim()
              : '${s.videoResolution.height}p';
          final height = _parseVideoHeight(rawLabel, s.videoResolution.height);
          if (height <= 0) continue;
          final fps = s.framerate.framesPerSecond.round();
          final container = s.container.name.toLowerCase();
          videoCandidates.add((
            option: MediaStreamOption(
              id: 'yt_vid_${s.tag}',
              label: 'HD Video + Audio ($rawLabel)',
              qualityLabel: '$rawLabel ${container.toUpperCase()}',
              container: container,
              category: StreamCategory.videoWithAudio,
              downloadUrl: s.url.toString(),
              estimatedSizeBytes: s.size.totalBytes,
              ytVideoId: videoId,
              ytStreamTag: s.tag,
              requestHeaders: manifestHeaders,
              durationSeconds: meta.lengthSeconds,
            ),
            height: height,
            fps: fps > 0 ? fps : 30,
            bitrate: s.bitrate.bitsPerSecond,
            codec: s.videoCodec,
            isDirectMuxed: false,
          ));
        }

        final selectedVideos = selectBestYouTubeVideoStreams(
          candidates: videoCandidates,
          bestM4aAudio: bestM4aAudio,
          bestWebmAudio: bestWebmAudio,
          allowAv1Mux: allowAv1Mux,
        );

        final streams = <MediaStreamOption>[
          ...selectedVideos,
          ...allAudioOptions.take(2),
        ];

        // If InnerTube returned no playable video streams, try Invidious first
        if (selectedVideos.isEmpty) {
          final invidiousFallback = await _tryYouTubeViaInvidious(
            videoId,
            sourceUrl: url,
            detectedFromShare: detectedFromShare,
            allowAv1Mux: allowAv1Mux,
          );
          if (invidiousFallback != null &&
              invidiousFallback.videoStreams.isNotEmpty) {
            return invidiousFallback;
          }
        }

        if (streams.any((s) => s.isVideo || s.isAudio)) {
          streams.add(
            MediaStreamOption(
              id: 'yt_thumb_$videoId',
              label: 'HD Thumbnail Cover',
              qualityLabel: 'MaxRes Cover JPG',
              container: 'jpg',
              category: StreamCategory.thumbnailCover,
              downloadUrl: 'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg',
            ),
          );
          streams.addAll(meta.captionStreams);

          String? playlistTitle;
          List<PlaylistVideoEntry> playlistEntries = const [];
          if (playlistFuture != null) {
            final res = await playlistFuture;
            playlistTitle = res.$1;
            playlistEntries = res.$2;
          }

          return ExtractedMediaDetails(
            id: 'yt_$videoId',
            platform: MediaPlatform.youtube,
            sourceUrl: url,
            title: meta.title,
            author: meta.author,
            description: meta.description,
            thumbnailUrl: meta.thumbnailUrl,
            durationLabel: meta.durationLabel,
            streams: streams,
            detectedFromShare: detectedFromShare,
            playlistTitle: playlistTitle,
            playlistEntries: playlistEntries,
          );
        }
      }
    } catch (_) {}

    // Engine 2: Invidious fallback
    final fromInvidious = await _tryYouTubeViaInvidious(
      videoId,
      sourceUrl: url,
      detectedFromShare: detectedFromShare,
      allowAv1Mux: allowAv1Mux,
    );
    if (fromInvidious != null &&
        fromInvidious.streams.any((s) => s.isVideo || s.isAudio)) {
      return fromInvidious;
    }

    throw const SocketException(
      'Could not extract downloadable YouTube streams. Make sure the video is public and tap Retry.',
    );
  }

  Future<(yte.StreamManifest, Map<String, String>)?> _fetchBestYouTubeManifest(
    String videoId,
  ) async {
    final clients = <yte.YoutubeApiClient>[
      yte.YoutubeApiClient.androidSdkless,
      yte.YoutubeApiClient.androidVr,
      yte.YoutubeApiClient.android,
      yte.YoutubeApiClient.ios,
    ];
    (yte.StreamManifest, Map<String, String>)? fallbackNonMuxed;
    for (final client in clients) {
      try {
        final manifest = await _yt.videos.streamsClient
            .getManifest(
              videoId,
              ytClients: [client],
              requireWatchPage: false,
            )
            .timeout(const Duration(seconds: 12));
        final headers = _extractYouTubeClientHeaders(client);
        if (manifest.muxed.isNotEmpty) {
          return (manifest, headers);
        }
        if (fallbackNonMuxed == null &&
            (manifest.videoOnly.isNotEmpty || manifest.audioOnly.isNotEmpty)) {
          fallbackNonMuxed = (manifest, headers);
        }
      } catch (_) {}
    }
    return fallbackNonMuxed;
  }

  Future<_YouTubeMeta> _fetchYouTubeMeta(String videoId) async {
    final clients = <yte.YoutubeApiClient>[
      yte.YoutubeApiClient.androidSdkless,
      yte.YoutubeApiClient.android,
      yte.YoutubeApiClient.ios,
      yte.YoutubeApiClient.androidVr,
    ];

    for (final apiClient in clients) {
      final httpClient = _clientFactory();
      try {
        final payload =
            jsonDecode(jsonEncode(apiClient.payload)) as Map<String, dynamic>;
        payload['videoId'] = videoId;
        final headers = <String, String>{
          'Content-Type': 'application/json',
          ..._extractYouTubeClientHeaders(apiClient),
        };
        final res = await httpClient
            .post(
              Uri.parse(
                'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
              ),
              headers: headers,
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body);
          if (decoded is Map<String, dynamic>) {
            final playability =
                decoded['playabilityStatus'] as Map<String, dynamic>?;
            final status = playability?['status'] as String?;
            final vd = decoded['videoDetails'] as Map<String, dynamic>?;
            final title = (vd?['title'] as String?)?.trim() ?? '';
            if (status == 'OK' && title.isNotEmpty) {
              final micro = (decoded['microformat'] as Map<String, dynamic>?)?[
                  'playerMicroformatRenderer'] as Map<String, dynamic>?;
              final author =
                  (vd?['author'] as String?)?.trim() ?? 'YouTube Creator';
              final description = (vd?['shortDescription'] as String?) ??
                  ((micro?['description']
                          as Map<String, dynamic>?)?['simpleText']
                      as String?) ??
                  '';
              final lenSecs = _parseIntAny(vd?['lengthSeconds']);
              final captionStreams =
                  _parseInnerTubeCaptions(videoId, decoded['captions']);
              return _YouTubeMeta(
                title: title,
                author: author,
                description: description,
                thumbnailUrl:
                    'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
                lengthSeconds: lenSecs,
                durationLabel: lenSecs > 0
                    ? _formatDuration(Duration(seconds: lenSecs))
                    : 'Video',
                captionStreams: captionStreams,
              );
            }
          }
        }
      } catch (_) {
      } finally {
        httpClient.close();
      }
    }

    // oEmbed fallback
    final watchUrl =
        Uri.encodeComponent('https://www.youtube.com/watch?v=$videoId');
    for (final ep in [
      'https://www.youtube.com/oembed?url=$watchUrl&format=json',
      'https://noembed.com/embed?url=$watchUrl',
    ]) {
      final httpClient = _clientFactory();
      try {
        final res =
            await httpClient.get(Uri.parse(ep)).timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final json = jsonDecode(res.body);
          if (json is Map<String, dynamic>) {
            final title = (json['title'] as String?)?.trim() ?? '';
            if (title.isNotEmpty) {
              return _YouTubeMeta(
                title: title,
                author: (json['author_name'] as String?)?.trim() ??
                    'YouTube Creator',
                description: '',
                thumbnailUrl:
                    'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
                lengthSeconds: 0,
                durationLabel: 'Video',
              );
            }
          }
        }
      } catch (_) {
      } finally {
        httpClient.close();
      }
    }

    // YoutubeExplode fallback
    try {
      final video =
          await _yt.videos.get(videoId).timeout(const Duration(seconds: 10));
      return _YouTubeMeta(
        title: video.title,
        author: video.author,
        description: video.description,
        thumbnailUrl: video.thumbnails.highResUrl,
        lengthSeconds: video.duration?.inSeconds ?? 0,
        durationLabel: _formatDuration(video.duration),
      );
    } catch (_) {
      return _YouTubeMeta(
        title: 'YouTube Video ($videoId)',
        author: 'YouTube Creator',
        description: '',
        thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
        lengthSeconds: 0,
        durationLabel: 'Video',
      );
    }
  }

  Future<ExtractedMediaDetails?> _tryYouTubeViaInvidious(
    String videoId, {
    required String sourceUrl,
    required bool detectedFromShare,
    bool allowAv1Mux = true,
  }) async {
    for (final baseUrl in _fallbackInvidiousNodes) {
      final client = _clientFactory();
      try {
        final res = await client
            .get(Uri.parse('$baseUrl/api/v1/videos/$videoId'))
            .timeout(const Duration(seconds: 7));
        if (res.statusCode != 200) continue;
        final data = jsonDecode(res.body);
        if (data is! Map<String, dynamic>) continue;
        final title = (data['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) continue;

        final lengthSeconds = _parseIntAny(data['lengthSeconds']);

        final adaptive = data['adaptiveFormats'] as List<dynamic>? ?? const [];
        final audioOptions = <MediaStreamOption>[];
        final seenAudioTags = <String>{};
        MediaStreamOption? bestM4aAudio;
        MediaStreamOption? bestWebmAudio;

        final videoCandidates = <({
          MediaStreamOption option,
          int height,
          int fps,
          int bitrate,
          String codec,
          bool isDirectMuxed,
        })>[];

        for (final raw in adaptive) {
          if (raw is! Map<String, dynamic>) continue;
          final type = (raw['type'] as String?) ?? '';
          final resolved = _resolveInvidiousStreamUrl(baseUrl, raw);
          if (resolved.isEmpty) continue;
          final bitrate = _parseIntAny(raw['bitrate']);
          final clen = _parseInvidiousContentLength(raw['clen'], resolved);

          if (type.startsWith('audio/')) {
            final itag = '${raw['itag'] ?? '140'}';
            if (!seenAudioTags.add(itag)) continue;
            final rawContainer = ((raw['container'] as String?) ??
                    (type.contains('webm') ? 'webm' : 'm4a'))
                .toLowerCase();
            final container = rawContainer == 'mp4' ? 'm4a' : rawContainer;
            final kbps = bitrate > 0 ? (bitrate / 1000).round() : 128;
            final opt = MediaStreamOption(
              id: 'inv_aud_$itag',
              label: 'Audio (${kbps}kbps)',
              qualityLabel: '${kbps}kbps HQ Audio',
              container: container,
              category: StreamCategory.audioOnly,
              downloadUrl: resolved,
              estimatedSizeBytes: clen,
              ytVideoId: videoId,
              ytStreamTag: int.tryParse(itag),
              durationSeconds: lengthSeconds,
            );
            audioOptions.add(opt);
            if (container == 'm4a' && bestM4aAudio == null) {
              bestM4aAudio = opt;
            } else if (container == 'webm' && bestWebmAudio == null) {
              bestWebmAudio = opt;
            }
          } else if (type.startsWith('video/')) {
            final itag = '${raw['itag'] ?? '137'}';
            final quality = (raw['qualityLabel'] as String?) ?? 'HD';
            final container = ((raw['container'] as String?) ??
                    (type.contains('webm') ? 'webm' : 'mp4'))
                .toLowerCase();
            final height = _parseVideoHeight(quality, 0);
            final fps = _parseIntAny(raw['fps']);
            final codec = (raw['encoding'] as String?) ?? type;
            videoCandidates.add((
              option: MediaStreamOption(
                id: 'inv_vid_$itag',
                label: 'HD Video + Audio ($quality)',
                qualityLabel: '$quality ${container.toUpperCase()}',
                container: container,
                category: StreamCategory.videoWithAudio,
                downloadUrl: resolved,
                estimatedSizeBytes: clen,
                ytVideoId: videoId,
                ytStreamTag: int.tryParse(itag),
                durationSeconds: lengthSeconds,
              ),
              height: height,
              fps: fps > 0 ? fps : 30,
              bitrate: bitrate,
              codec: codec,
              isDirectMuxed: false,
            ));
          }
        }

        final formats = data['formatStreams'] as List<dynamic>? ?? const [];
        final seenMuxedTags = <String>{};
        for (final raw in formats) {
          if (raw is! Map<String, dynamic>) continue;
          final resolved = _resolveInvidiousStreamUrl(baseUrl, raw);
          if (resolved.isEmpty) continue;
          final itag = '${raw['itag'] ?? '18'}';
          if (!seenMuxedTags.add(itag)) continue;
          final quality = (raw['qualityLabel'] as String?) ?? '360p';
          final container =
              ((raw['container'] as String?) ?? 'mp4').toLowerCase();
          final clen = _parseInvidiousContentLength(raw['clen'], resolved);
          final height = _parseVideoHeight(quality, 360);
          videoCandidates.add((
            option: MediaStreamOption(
              id: 'inv_mux_$itag',
              label: 'Video ($quality • Fast)',
              qualityLabel: '$quality ${container.toUpperCase()}',
              container: container,
              category: StreamCategory.videoWithAudio,
              downloadUrl: resolved,
              estimatedSizeBytes: clen,
              ytVideoId: videoId,
              ytStreamTag: int.tryParse(itag),
              durationSeconds: lengthSeconds,
            ),
            height: height,
            fps: 30,
            bitrate: 0,
            codec: 'h264',
            isDirectMuxed: true,
          ));
        }

        final selectedVideos = selectBestYouTubeVideoStreams(
          candidates: videoCandidates,
          bestM4aAudio: bestM4aAudio,
          bestWebmAudio: bestWebmAudio,
          allowAv1Mux: allowAv1Mux,
        );
        final streams = <MediaStreamOption>[
          ...selectedVideos,
          ...audioOptions.take(2),
        ];

        if (!streams.any((s) => s.isVideo || s.isAudio)) continue;

        streams.add(
          MediaStreamOption(
            id: 'yt_thumb_$videoId',
            label: 'HD Thumbnail Cover',
            qualityLabel: 'MaxRes Cover JPG',
            container: 'jpg',
            category: StreamCategory.thumbnailCover,
            downloadUrl: 'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg',
          ),
        );

        final rawCaptions = data['captions'] as List<dynamic>? ?? const [];
        final seenLangs = <String>{};
        for (final c in rawCaptions.take(6)) {
          if (c is! Map<String, dynamic>) continue;
          final cUrl = (c['url'] as String?)?.trim() ?? '';
          if (cUrl.isEmpty) continue;
          final langCode =
              ((c['language_code'] ?? c['languageCode']) as String? ?? 'en')
                  .trim();
          if (!seenLangs.add(langCode)) continue;
          final label = (c['label'] as String?)?.trim() ?? langCode.toUpperCase();
          final resolvedCaptionUrl =
              cUrl.startsWith('http') ? cUrl : '$baseUrl$cUrl';
          streams.add(
            MediaStreamOption(
              id: 'yt_sub_${videoId}_$langCode',
              label: 'Subtitles ($label)',
              qualityLabel: '$label VTT Subtitles',
              container: 'vtt',
              category: StreamCategory.subtitleCaption,
              downloadUrl: resolvedCaptionUrl,
              languageCode: langCode,
            ),
          );
        }

        return ExtractedMediaDetails(
          id: 'yt_$videoId',
          platform: MediaPlatform.youtube,
          sourceUrl: sourceUrl,
          title: title,
          author: (data['author'] as String?)?.trim() ?? 'YouTube Creator',
          description: (data['description'] as String?) ?? '',
          thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
          durationLabel: lengthSeconds > 0
              ? _formatDuration(Duration(seconds: lengthSeconds))
              : 'Video',
          streams: streams,
          detectedFromShare: detectedFromShare,
        );
      } catch (_) {
      } finally {
        client.close();
      }
    }
    return null;
  }

  static String _resolveInvidiousStreamUrl(
    String baseUrl,
    Map<String, dynamic> raw,
  ) {
    final rawUrl = (raw['url'] as String?)?.trim() ?? '';
    if (rawUrl.isEmpty) return '';
    final fullUrl = rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
        ? rawUrl
        : '$baseUrl${rawUrl.startsWith('/') ? '' : '/'}$rawUrl';
    final parsed = Uri.tryParse(fullUrl);
    if (parsed == null) return fullUrl;

    final issuer = parsed.queryParameters['issuer'];
    if (issuer != null &&
        issuer.isNotEmpty &&
        parsed.path.contains('videoplayback')) {
      final cleanParams = Map<String, String>.from(parsed.queryParameters)
        ..remove('issuer');
      return Uri(
        scheme: 'https',
        host: issuer,
        path: '/videoplayback',
        queryParameters: cleanParams,
      ).toString();
    }

    if (parsed.host.endsWith('googlevideo.com')) {
      final itag = '${raw['itag'] ?? parsed.queryParameters['itag'] ?? ''}';
      final id = parsed.queryParameters['id'];
      if (itag.isNotEmpty && id != null) {
        return '$baseUrl/latest_version?id=$id&itag=$itag&local=true';
      }
    }
    return fullUrl;
  }

  static int _parseIntAny(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? 0;
    return 0;
  }

  static int _parseInvidiousContentLength(Object? clen, String url) {
    final direct = _parseIntAny(clen);
    if (direct > 0) return direct;
    final uri = Uri.tryParse(url);
    return _parseIntAny(uri?.queryParameters['clen']);
  }

  /// Extracts Instagram Reels, Videos, and Carousels using multi-tier resolution:
  /// 1. Resolves `/share/...` short links to canonical `/reel/<shortcode>/`
  /// 2. Tier 1: `eeinstagram.com` direct video/image redirect resolver (`/videos/<shortcode>/<slide>?audio=1`)
  /// 3. Tier 2: Instagram GraphQL (`xdt_shortcode_media` / `video_versions`)
  /// 4. Tier 3: Instagram Captioned Embed (`/p/<shortcode>/embed/captioned/`)
  Future<ExtractedMediaDetails> _extractInstagram(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;

    try {
      var workingUrl = url;
      if (workingUrl.toLowerCase().contains('/share/')) {
        final resolved = await _resolveRedirectLocation(client, workingUrl);
        if (resolved != null && resolved.isNotEmpty) {
          workingUrl = resolved;
        }
      }

      final shortcode = _parseInstagramShortcode(workingUrl) ??
          'IG_${DateTime.now().millisecondsSinceEpoch}';

      // Tier 1: eeinstagram direct video & carousel slide resolver
      final fromEe = await _tryInstagramViaEe(
        client,
        shortcode: shortcode,
        sourceUrl: url,
        detectedFromShare: detectedFromShare,
      );
      if (fromEe != null && fromEe.videoStreams.isNotEmpty) {
        return fromEe;
      }

      // Tier 2: Instagram GraphQL endpoint
      final fromGraphQl = await _tryInstagramViaGraphQl(
        client,
        shortcode: shortcode,
        sourceUrl: url,
        detectedFromShare: detectedFromShare,
      );
      if (fromGraphQl != null && fromGraphQl.videoStreams.isNotEmpty) {
        return fromGraphQl;
      }

      // Tier 3: Instagram Captioned Embed page
      final fromEmbed = await _tryInstagramViaEmbed(
        client,
        shortcode: shortcode,
        sourceUrl: url,
        detectedFromShare: detectedFromShare,
      );
      if (fromEmbed != null && fromEmbed.videoStreams.isNotEmpty) {
        return fromEmbed;
      }

      // If it's a photo/carousel post without video and Tier 1/2/3 found images, return them
      if (fromEe != null && fromEe.streams.isNotEmpty) return fromEe;
      if (fromGraphQl != null && fromGraphQl.streams.isNotEmpty) {
        return fromGraphQl;
      }
      if (fromEmbed != null && fromEmbed.streams.isNotEmpty) return fromEmbed;

      // Tier 4: Direct OpenGraph metadata probe
      final fromOg = await _tryInstagramViaOpenGraph(
        client,
        shortcode: shortcode,
        sourceUrl: url,
        workingUrl: workingUrl,
        detectedFromShare: detectedFromShare,
      );
      if (fromOg != null && fromOg.streams.isNotEmpty) return fromOg;

      throw const SocketException(
        'Could not extract media from this Instagram link. Make sure the Reel or Post is public and tap Retry.',
      );
    } finally {
      client.close();
      _activeClient = null;
    }
  }

  static String? _parseInstagramShortcode(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri != null) {
      final segments =
          uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
      for (var i = 0; i < segments.length; i++) {
        final seg = segments[i].toLowerCase();
        if ((seg == 'reel' ||
                seg == 'reels' ||
                seg == 'p' ||
                seg == 'tv' ||
                seg == 'share') &&
            i + 1 < segments.length) {
          final nextSeg = segments[i + 1];
          if ((nextSeg == 'reel' || nextSeg == 'p' || nextSeg == 'tv') &&
              i + 2 < segments.length) {
            return segments[i + 2];
          }
          return nextSeg;
        }
      }
    }
    final match = RegExp(
      r'(?:instagram\.com|instagr\.am)/(?:[A-Za-z0-9_.\-]+/)?(?:reel|reels|p|tv)/([A-Za-z0-9_\-]+)',
      caseSensitive: false,
    ).firstMatch(rawUrl);
    return match?.group(1);
  }

  Future<String?> _resolveRedirectLocation(
    http.Client client,
    String targetUrl,
  ) async {
    try {
      var currentUrl = targetUrl;
      for (var hop = 0; hop < 4; hop++) {
        final req = http.Request('GET', Uri.parse(currentUrl))
          ..followRedirects = false
          ..headers['User-Agent'] = _browserUserAgent;
        final res = await client.send(req).timeout(const Duration(seconds: 7));
        final location = res.headers['location'];
        await res.stream.drain<void>();
        if (res.statusCode >= 300 &&
            res.statusCode < 400 &&
            location != null &&
            location.isNotEmpty) {
          currentUrl = Uri.parse(currentUrl).resolve(location).toString();
          if (currentUrl.contains('/reel/') || currentUrl.contains('/p/')) {
            return currentUrl;
          }
        } else {
          break;
        }
      }
      return currentUrl;
    } catch (_) {
      return null;
    }
  }

  Future<ExtractedMediaDetails?> _tryInstagramViaEe(
    http.Client client, {
    required String shortcode,
    required String sourceUrl,
    required bool detectedFromShare,
  }) async {
    const baseHost = 'https://eeinstagram.com';
    String html = '';
    try {
      final pageResp = await client
          .get(
            Uri.parse('$baseHost/reel/$shortcode/'),
            headers: const {'User-Agent': _botUserAgent, 'Accept': '*/*'},
          )
          .timeout(const Duration(seconds: 8));
      if (pageResp.statusCode == 200) {
        html = pageResp.body;
      }
    } catch (_) {}

    final author = sanitizeAuthor(_extractMetaContent(html, 'twitter:title'));
    final rawCaption = sanitizeMetadataText(
      _unescapeHtml(_extractMetaContent(html, 'og:description') ?? ''),
    );

    final streams = <MediaStreamOption>[];
    String primaryThumb = '';

    Future<void> probeSlide(int slideIdx) async {
      await Future.wait<void>([
        // 1) Probe video redirect endpoint: /videos/<shortcode>/<slideIdx>?audio=1
        () async {
          try {
            final req = http.Request(
              'GET',
              Uri.parse('$baseHost/videos/$shortcode/$slideIdx?audio=1'),
            )
              ..followRedirects = false
              ..headers['User-Agent'] = _botUserAgent;
            final res =
                await client.send(req).timeout(const Duration(seconds: 8));
            final rawLoc = res.headers['location'];
            final width = res.headers['x-video-width'] ?? '';
            final height = res.headers['x-video-height'] ?? '';
            await res.stream.drain<void>();

            if (rawLoc != null && rawLoc.isNotEmpty) {
              final location = Uri.parse(baseHost).resolve(rawLoc).toString();
              final lowerLoc = location.toLowerCase();
              final looksLikeImage =
                  RegExp(r'\.(jpg|jpeg|png|webp)(\?|$)').hasMatch(lowerLoc);
              if (lowerLoc.contains('.mp4') ||
                  (res.headers['x-video-width'] != null && !looksLikeImage)) {
                final resLabel = (width.isNotEmpty && height.isNotEmpty)
                    ? '${width}x$height HD MP4'
                    : '1080p HD MP4';
                streams.add(
                  MediaStreamOption(
                    id: 'ig_ee_vid_$slideIdx',
                    label: slideIdx == 1
                        ? 'HD Reel Video (MP4 + Audio)'
                        : 'Slide $slideIdx Video (MP4)',
                    qualityLabel:
                        slideIdx == 1 ? resLabel : 'Slide $slideIdx • $resLabel',
                    container: 'mp4',
                    category: StreamCategory.videoWithAudio,
                    downloadUrl: location,
                    slideIndex: slideIdx,
                  ),
                );
              }
            }
          } catch (_) {}
        }(),
        // 2) Probe cover / image endpoint: /images/<shortcode>/<slideIdx>
        () async {
          try {
            final req = http.Request(
              'GET',
              Uri.parse('$baseHost/images/$shortcode/$slideIdx'),
            )
              ..followRedirects = false
              ..headers['User-Agent'] = _botUserAgent;
            final res =
                await client.send(req).timeout(const Duration(seconds: 8));
            final rawLoc = res.headers['location'];
            await res.stream.drain<void>();
            if (rawLoc != null && rawLoc.isNotEmpty) {
              final location = Uri.parse(baseHost).resolve(rawLoc).toString();
              if (primaryThumb.isEmpty) primaryThumb = location;
              streams.add(
                MediaStreamOption(
                  id: 'ig_ee_img_$slideIdx',
                  label: slideIdx == 1
                      ? 'HD Cover / Photo'
                      : 'Slide $slideIdx Photo',
                  qualityLabel:
                      slideIdx == 1 ? 'HD Cover JPG' : 'Slide $slideIdx JPG',
                  container: 'jpg',
                  category: slideIdx == 1
                      ? StreamCategory.thumbnailCover
                      : StreamCategory.imageSlide,
                  downloadUrl: location,
                  slideIndex: slideIdx,
                ),
              );
            }
          } catch (_) {}
        }(),
      ]);
    }

    await probeSlide(1);
    if (streams.isEmpty) return null;

    final lowerSource = sourceUrl.toLowerCase();
    final maybeCarousel = lowerSource.contains('/p/') ||
        html.toLowerCase().contains('carousel') ||
        html.contains('Slide ');
    if (maybeCarousel) {
      for (var slide = 2; slide <= 10; slide++) {
        final before = streams.length;
        await probeSlide(slide);
        if (streams.length == before) break;
      }
    }

    final cleanTitle = rawCaption.isNotEmpty
        ? _buildConciseTitle(rawCaption, fallback: '')
        : '';

    return ExtractedMediaDetails(
      id: 'ig_$shortcode',
      platform: MediaPlatform.instagram,
      sourceUrl: sourceUrl,
      title: cleanTitle,
      author: author,
      description: rawCaption,
      thumbnailUrl: primaryThumb,
      durationLabel: 'REEL • HD',
      streams: streams,
      detectedFromShare: detectedFromShare,
    );
  }

  Future<ExtractedMediaDetails?> _tryInstagramViaGraphQl(
    http.Client client, {
    required String shortcode,
    required String sourceUrl,
    required bool detectedFromShare,
  }) async {
    const docIds = ['8845758582119845', '10015901848480474'];
    const endpoints = [
      'https://www.instagram.com/api/graphql',
      'https://www.instagram.com/graphql/query',
    ];
    for (final endpoint in endpoints) {
      for (final docId in docIds) {
        try {
          final response = await client
              .post(
                Uri.parse(endpoint),
                headers: {
                  'User-Agent': _browserUserAgent,
                  'Content-Type': 'application/x-www-form-urlencoded',
                  'X-IG-App-ID': '936619743392459',
                  'X-FB-LSD': 'AVqbxe3J_YA',
                  'X-ASBD-ID': '129477',
                  'Origin': 'https://www.instagram.com',
                  'Sec-Fetch-Site': 'same-origin',
                  'Referer': 'https://www.instagram.com/reel/$shortcode/',
                },
                body: {
                  'variables': jsonEncode({'shortcode': shortcode}),
                  'doc_id': docId,
                },
              )
              .timeout(const Duration(seconds: 8));

          if (response.statusCode == 200 &&
              response.body.trimLeft().startsWith('{')) {
          final decoded = jsonDecode(response.body) as Map<String, dynamic>;
          final data = decoded['data'] as Map<String, dynamic>?;
          final media = (data?['xdt_shortcode_media'] ??
              data?['shortcode_media']) as Map<String, dynamic>?;
          if (media == null) continue;

          final owner = media['owner'] as Map<String, dynamic>? ?? const {};
          final username = sanitizeAuthor(owner['username'] as String?);
          String caption = '';
          final captionEdges = (media['edge_media_to_caption']
              as Map<String, dynamic>?)?['edges'];
          if (captionEdges is List && captionEdges.isNotEmpty) {
            final node = (captionEdges.first as Map<String, dynamic>?)?['node']
                as Map<String, dynamic>?;
            caption = sanitizeMetadataText(
              _unescapeHtml((node?['text'] as String?)?.trim() ?? ''),
            );
          }

          final displayUrl =
              (media['display_url'] as String?) ??
              (media['thumbnail_src'] as String?) ??
              '';
          final streams = <MediaStreamOption>[];

          final videoVersions = media['video_versions'];
          if (videoVersions is List) {
            for (var i = 0; i < videoVersions.length; i++) {
              final v = videoVersions[i];
              if (v is Map<String, dynamic>) {
                final vUrl = v['url'] as String?;
                if (vUrl != null && vUrl.isNotEmpty) {
                  final vw = (v['width'] as num?)?.toInt() ?? 1080;
                  final vh = (v['height'] as num?)?.toInt() ?? 1920;
                  streams.add(
                    MediaStreamOption(
                      id: 'ig_gql_vid_$i',
                      label: i == 0 ? 'Full HD Reel MP4' : 'Fast SD Reel MP4',
                      qualityLabel:
                          i == 0 ? '1080p HD (${vw}x$vh) MP4' : 'SD (${vw}x$vh) MP4',
                      container: 'mp4',
                      category: StreamCategory.videoWithAudio,
                      downloadUrl: vUrl,
                    ),
                  );
                }
              }
            }
          }

          final mainVideoUrl = media['video_url'] as String?;
          if (streams.isEmpty &&
              mainVideoUrl != null &&
              mainVideoUrl.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'ig_gql_main',
                label: '1080p Full HD Reel Video',
                qualityLabel: '1080p Full HD MP4',
                container: 'mp4',
                category: StreamCategory.videoWithAudio,
                downloadUrl: mainVideoUrl,
              ),
            );
          }

          // Multi-slide Instagram Carousel children (edge_sidecar_to_children)
          final sidecarEdges = (media['edge_sidecar_to_children']
              as Map<String, dynamic>?)?['edges'];
          if (sidecarEdges is List && sidecarEdges.length >= 2) {
            streams.clear();
            for (var idx = 0; idx < sidecarEdges.length; idx++) {
              final edge = sidecarEdges[idx];
              final node = (edge is Map<String, dynamic>)
                  ? edge['node'] as Map<String, dynamic>?
                  : null;
              if (node == null) continue;
              final slideNo = idx + 1;
              final slideVid = node['video_url'] as String?;
              final slideImg = node['display_url'] as String?;
              if (slideVid != null && slideVid.isNotEmpty) {
                streams.add(
                  MediaStreamOption(
                    id: 'ig_gql_slide_vid_$slideNo',
                    label: 'Carousel Slide $slideNo Video',
                    qualityLabel: 'Slide $slideNo • HD MP4',
                    container: 'mp4',
                    category: StreamCategory.videoWithAudio,
                    downloadUrl: slideVid,
                    slideIndex: slideNo,
                  ),
                );
              } else if (slideImg != null && slideImg.isNotEmpty) {
                streams.add(
                  MediaStreamOption(
                    id: 'ig_gql_slide_img_$slideNo',
                    label: 'Carousel Slide $slideNo Photo',
                    qualityLabel: 'Slide $slideNo • HD JPG',
                    container: 'jpg',
                    category: StreamCategory.imageSlide,
                    downloadUrl: slideImg,
                    slideIndex: slideNo,
                  ),
                );
              }
            }
          }

          if (displayUrl.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'ig_gql_cover',
                label: 'HD Cover Photo',
                qualityLabel: 'HD Cover JPG',
                container: 'jpg',
                category: StreamCategory.thumbnailCover,
                downloadUrl: displayUrl,
              ),
            );
          }

          if (streams.isNotEmpty) {
            return ExtractedMediaDetails(
              id: 'ig_$shortcode',
              platform: MediaPlatform.instagram,
              sourceUrl: sourceUrl,
              title: caption.isNotEmpty
                  ? _buildConciseTitle(caption, fallback: '')
                  : '',
              author: username,
              description: caption,
              thumbnailUrl: displayUrl,
              durationLabel: 'REEL • HD',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<ExtractedMediaDetails?> _tryInstagramViaEmbed(
    http.Client client, {
    required String shortcode,
    required String sourceUrl,
    required bool detectedFromShare,
  }) async {
    try {
      final embedUri = Uri.parse(
        'https://www.instagram.com/p/$shortcode/embed/captioned/',
      );
      final response = await client
          .get(
            embedUri,
            headers: const {
              'User-Agent': _browserUserAgent,
              'Accept':
                  'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 || response.body.isEmpty) return null;

      final html = response.body;
      String? cleanJsonUrl(String? raw) {
        if (raw == null || raw.isEmpty) return null;
        return raw
            .replaceAll(r'\/', '/')
            .replaceAll(r'\u0026', '&')
            .replaceAll('&amp;', '&');
      }

      final videoMatch = RegExp(
        r'\\?"video_url\\?"\s*:\s*\\?"(https?:[^"\\]+(?:\\.[^"\\]*)*)\\?"',
      ).firstMatch(html);
      final displayMatch = RegExp(
        r'\\?"display_url\\?"\s*:\s*\\?"(https?:[^"\\]+(?:\\.[^"\\]*)*)\\?"',
      ).firstMatch(html);
      final usernameMatch = RegExp(
        r'\\?"username\\?"\s*:\s*\\?"([A-Za-z0-9_.\-]+)\\?"',
      ).firstMatch(html);

      final videoUrl = cleanJsonUrl(videoMatch?.group(1));
      final displayUrl = cleanJsonUrl(displayMatch?.group(1)) ?? '';
      final username = sanitizeAuthor(usernameMatch?.group(1));

      final streams = <MediaStreamOption>[];
      if (videoUrl != null && videoUrl.isNotEmpty) {
        streams.add(
          MediaStreamOption(
            id: 'ig_embed_vid',
            label: '1080p Full HD Reel Video',
            qualityLabel: '1080p Full HD MP4',
            container: 'mp4',
            category: StreamCategory.videoWithAudio,
            downloadUrl: videoUrl,
          ),
        );
      }
      if (displayUrl.isNotEmpty) {
        streams.add(
          MediaStreamOption(
            id: 'ig_embed_cover',
            label: 'HD Cover Image',
            qualityLabel: 'HD Cover JPG',
            container: 'jpg',
            category: StreamCategory.thumbnailCover,
            downloadUrl: displayUrl,
          ),
        );
      }

      if (streams.isEmpty) return null;
      return ExtractedMediaDetails(
        id: 'ig_$shortcode',
        platform: MediaPlatform.instagram,
        sourceUrl: sourceUrl,
        title: '',
        author: username,
        description: '',
        thumbnailUrl: displayUrl,
        durationLabel: 'REEL • HD',
        streams: streams,
        detectedFromShare: detectedFromShare,
      );
    } catch (_) {
      return null;
    }
  }

  Future<ExtractedMediaDetails?> _tryInstagramViaOpenGraph(
    http.Client client, {
    required String shortcode,
    required String sourceUrl,
    required String workingUrl,
    required bool detectedFromShare,
  }) async {
    try {
      final response = await client
          .get(
            Uri.parse('https://www.instagram.com/reel/$shortcode/'),
            headers: const {'User-Agent': _botUserAgent, 'Accept': 'text/html'},
          )
          .timeout(const Duration(seconds: 7));

      if (response.statusCode != 200 || response.body.isEmpty) return null;
      final html = response.body;
      final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
          _extractMetaContent(html, 'og:video');
      final ogImage = _extractMetaContent(html, 'og:image') ?? '';
      final ogTitle = sanitizeMetadataText(_extractMetaContent(html, 'og:title'));
      final ogDesc =
          sanitizeMetadataText(_extractMetaContent(html, 'og:description'));

      final streams = <MediaStreamOption>[];
      if (ogVideo != null && ogVideo.isNotEmpty) {
        streams.add(
          MediaStreamOption(
            id: 'ig_og_vid',
            label: 'HD Reel / Video (MP4)',
            qualityLabel: '1080p Full HD MP4',
            container: 'mp4',
            category: StreamCategory.videoWithAudio,
            downloadUrl: _unescapeHtml(ogVideo),
          ),
        );
      }

      final isReelUrl = workingUrl.toLowerCase().contains('/reel/');
      if (ogImage.isNotEmpty && (streams.isNotEmpty || !isReelUrl)) {
        streams.add(
          MediaStreamOption(
            id: 'ig_og_cover',
            label: 'HD Cover Photo',
            qualityLabel: 'HD Cover JPG',
            container: 'jpg',
            category: StreamCategory.thumbnailCover,
            downloadUrl: _unescapeHtml(ogImage),
          ),
        );
      }

      if (streams.isEmpty) return null;

      return ExtractedMediaDetails(
        id: 'ig_$shortcode',
        platform: MediaPlatform.instagram,
        sourceUrl: sourceUrl,
        title: ogTitle.isNotEmpty ? _buildConciseTitle(ogTitle, fallback: '') : '',
        author: '',
        description: ogDesc,
        thumbnailUrl: _unescapeHtml(ogImage),
        durationLabel: ogVideo != null ? 'REEL • HD' : 'POST • JPG',
        streams: streams,
        detectedFromShare: detectedFromShare,
      );
    } catch (_) {
      return null;
    }
  }

  Future<ExtractedMediaDetails> _extractFacebook(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final fetched = await _fetchHtmlFollowingRedirects(
        client,
        url,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9',
          'Sec-Fetch-Mode': 'navigate',
          'Sec-Fetch-Site': 'none',
          'Sec-Fetch-User': '?1',
          'Sec-Fetch-Dest': 'document',
          'Upgrade-Insecure-Requests': '1',
        },
      );

      final html = fetched.body;
      final resolvedUrl = fetched.resolvedUrl;

      if (html.isNotEmpty) {
        final hdUrl = _extractJsonFieldUrl(html, const [
          'browser_native_hd_url',
          'playable_url_quality_hd',
          'hd_src_no_ratelimit',
          'hd_src',
        ]);
        final sdUrl = _extractJsonFieldUrl(html, const [
          'browser_native_sd_url',
          'playable_url',
          'sd_src_no_ratelimit',
          'sd_src',
        ]);
        final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
            _extractMetaContent(html, 'og:video');

        // Extract thumbnail from preferred_thumbnail.image.uri or og:image
        final prefThumbMatch = RegExp(
          r'"preferred_thumbnail"\s*:\s*\{\s*"image"\s*:\s*\{\s*"uri"\s*:\s*"([^"]+)"',
        ).firstMatch(html);
        final prefThumb = prefThumbMatch != null
            ? _cleanEscapedJsonUrl(prefThumbMatch.group(1)!)
            : null;
        final ogImage = prefThumb ??
            _extractMetaContent(html, 'og:image') ??
            '';

        // Extract Reel/Video ID from resolved URL if present
        final reelIdMatch =
            RegExp(r'/(?:reel|videos|watch)/(\d+)').firstMatch(resolvedUrl);
        final fbId = reelIdMatch?.group(1) ??
            '${DateTime.now().millisecondsSinceEpoch}';

        // Extract caption/title from meta or Relay message.text
        final msgTextMatch = RegExp(
          r'"message"\s*:\s*\{\s*"text"\s*:\s*"([^"]+)"',
        ).firstMatch(html);
        final relayCaption = msgTextMatch != null
            ? _decodeJsonUnicodeEscapes(msgTextMatch.group(1)!)
            : '';

        final metaTitle = sanitizeMetadataText(
          _extractMetaContent(html, 'og:title'),
        );
        final cleanRelayCaption = sanitizeMetadataText(relayCaption);
        final rawTitle = cleanRelayCaption.isNotEmpty
            ? cleanRelayCaption
            : metaTitle;
        final rawDesc = sanitizeMetadataText(
          _extractMetaContent(html, 'og:description') ?? cleanRelayCaption,
        );

        // Extract duration if present in efg or Relay JSON
        final durMatch =
            RegExp(r'"duration_s"\s*:\s*(\d+)').firstMatch(html) ??
                RegExp(r'"playable_duration_in_ms"\s*:\s*(\d+)')
                    .firstMatch(html);
        String durationLabel = 'REEL • MP4';
        if (durMatch != null) {
          final rawVal = int.tryParse(durMatch.group(1)!) ?? 0;
          final secs = rawVal > 1000 ? (rawVal ~/ 1000) : rawVal;
          durationLabel = _formatDuration(Duration(seconds: secs));
        }

        final streams = <MediaStreamOption>[];
        if (hdUrl != null) {
          final hdSize = await _probeContentLength(
            client,
            hdUrl,
            referer: 'https://www.facebook.com/',
          );
          streams.add(
            MediaStreamOption(
              id: 'fb_hd_$fbId',
              label: 'Facebook HD Reel / Video',
              qualityLabel: '1080p / 720p HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: hdUrl,
              estimatedSizeBytes: hdSize,
            ),
          );
        }
        if (sdUrl != null && sdUrl != hdUrl) {
          final sdSize = await _probeContentLength(
            client,
            sdUrl,
            referer: 'https://www.facebook.com/',
          );
          streams.add(
            MediaStreamOption(
              id: 'fb_sd_$fbId',
              label: 'Facebook SD Fast Video',
              qualityLabel: '480p / 360p SD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: sdUrl,
              estimatedSizeBytes: sdSize,
            ),
          );
        }
        if (streams.isEmpty &&
            ogVideo != null &&
            !ogVideo.contains('lookaside.fbsbx.com')) {
          streams.add(
            MediaStreamOption(
              id: 'fb_og_$fbId',
              label: 'Facebook Video Stream',
              qualityLabel: 'HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: _unescapeHtml(ogVideo),
            ),
          );
        }
        if (ogImage.isNotEmpty && !ogImage.contains('lookaside.fbsbx.com')) {
          streams.add(
            MediaStreamOption(
              id: 'fb_cover_$fbId',
              label: 'Video Cover Image',
              qualityLabel: 'HD Cover JPG',
              container: 'jpg',
              category: StreamCategory.thumbnailCover,
              downloadUrl: _unescapeHtml(ogImage),
            ),
          );
        }

        if (streams.any((s) => s.isVideo)) {
          return ExtractedMediaDetails(
            id: 'fb_$fbId',
            platform: MediaPlatform.facebook,
            sourceUrl: url,
            title: _buildConciseTitle(
              rawTitle,
              fallback: 'Facebook Reel (#$fbId)',
            ),
            author: 'Facebook Reel / Watch',
            description: _unescapeHtml(rawDesc),
            thumbnailUrl:
                ogImage.contains('lookaside.fbsbx.com') ? '' : _unescapeHtml(ogImage),
            durationLabel: durationLabel,
            streams: streams,
            detectedFromShare: detectedFromShare,
          );
        }
      }
    } catch (_) {
    } finally {
      client.close();
      _activeClient = null;
    }

    throw const SocketException(
      'Could not extract direct MP4 streams from this Facebook link. Please make sure the Reel or Video is public.',
    );
  }

  Future<ExtractedMediaDetails> _extractTwitterX(
    String url, {
    required bool detectedFromShare,
  }) async {
    final statusMatch = RegExp(r'status/(\d+)').firstMatch(url);
    final statusId = statusMatch?.group(1) ?? '';
    if (statusId.isNotEmpty) {
      final client = _clientFactory();
      _activeClient = client;
      try {
        // Tier 1: fxtwitter API (supports multi-resolution video variants, GIFs & multi-photo carousels)
        final apiUri = Uri.parse('https://api.fxtwitter.com/status/$statusId');
        final res = await client
            .get(apiUri, headers: {'User-Agent': _botUserAgent})
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final tweet = data['tweet'] as Map<String, dynamic>? ?? const {};
          final authorMap =
              tweet['author'] as Map<String, dynamic>? ?? const {};
          final media = tweet['media'] as Map<String, dynamic>? ?? const {};
          final videos = media['videos'] as List<dynamic>? ?? const [];
          final photos = media['photos'] as List<dynamic>? ?? const [];

          final streams = <MediaStreamOption>[];
          String thumb = '';
          for (var i = 0; i < videos.length; i++) {
            final v = videos[i] as Map<String, dynamic>;
            final vUrl = v['url'] as String? ?? '';
            final vType = (v['type'] as String? ?? 'video').toLowerCase();
            final isGif = vType == 'gif';
            thumb = v['thumbnail_url'] as String? ?? thumb;
            final variants =
                (v['formats'] ?? v['variants']) as List<dynamic>? ?? const [];

            final mp4Variants = <({String url, int bitrate, String res})>[];
            for (final rawVar in variants) {
              if (rawVar is! Map<String, dynamic>) continue;
              final varUrl = (rawVar['url'] as String?)?.trim() ?? '';
              final cType = ((rawVar['container'] ??
                          rawVar['content_type'] ??
                          '') as String)
                  .toLowerCase();
              if (varUrl.isEmpty) continue;
              if (cType.contains('mp4') || varUrl.contains('.mp4')) {
                final br = (rawVar['bitrate'] as num?)?.toInt() ?? 0;
                final resMatch =
                    RegExp(r'/(\d{3,4}x\d{3,4})/').firstMatch(varUrl);
                mp4Variants.add((
                  url: varUrl,
                  bitrate: br,
                  res: resMatch?.group(1) ?? '',
                ));
              }
            }
            mp4Variants.sort((a, b) => b.bitrate.compareTo(a.bitrate));

            if (mp4Variants.length >= 2) {
              final seenUrls = <String>{};
              for (var vi = 0; vi < mp4Variants.length; vi++) {
                final item = mp4Variants[vi];
                if (!seenUrls.add(item.url)) continue;
                final tier = item.res.isNotEmpty
                    ? '${item.res} MP4'
                    : (vi == 0 ? '1080p / HD MP4' : 'SD Fast MP4');
                streams.add(
                  MediaStreamOption(
                    id: 'x_vid_${i}_$vi',
                    label: isGif
                        ? 'Animated GIF Video (MP4)'
                        : (videos.length > 1
                            ? 'Slide ${i + 1} Video (${vi == 0 ? "HD" : "SD"})'
                            : 'X / Twitter Video (${vi == 0 ? "Best HD" : "Data Saver"})'),
                    qualityLabel:
                        videos.length > 1 ? 'Slide ${i + 1} • $tier' : tier,
                    container: 'mp4',
                    category: StreamCategory.videoWithAudio,
                    downloadUrl: item.url,
                    slideIndex: i + 1,
                  ),
                );
              }
            } else if (vUrl.isNotEmpty) {
              final width = (v['width'] as num?)?.toInt() ?? 0;
              final height = (v['height'] as num?)?.toInt() ?? 0;
              final qLabel = isGif
                  ? 'Looping GIF • MP4'
                  : ((width > 0 && height > 0)
                      ? '${width}x$height HD MP4'
                      : 'HD MP4');
              streams.add(
                MediaStreamOption(
                  id: 'x_vid_$i',
                  label: isGif
                      ? 'Animated GIF (MP4)'
                      : 'X / Twitter Video #${i + 1}',
                  qualityLabel: qLabel,
                  container: 'mp4',
                  category: StreamCategory.videoWithAudio,
                  downloadUrl: vUrl,
                  slideIndex: i + 1,
                ),
              );
            }
          }

          for (var pIdx = 0; pIdx < photos.length; pIdx++) {
            final p = photos[pIdx];
            if (p is! Map<String, dynamic>) continue;
            final pUrl = (p['url'] as String?)?.trim() ?? '';
            if (pUrl.isEmpty) continue;
            if (thumb.isEmpty) thumb = pUrl;
            final slideNo = videos.length + pIdx + 1;
            streams.add(
              MediaStreamOption(
                id: 'x_photo_$pIdx',
                label: photos.length > 1
                    ? 'Carousel Photo #${pIdx + 1}'
                    : 'X / Twitter HD Photo',
                qualityLabel: photos.length > 1
                    ? 'Slide $slideNo • HD JPG'
                    : 'Original HD JPG',
                container: 'jpg',
                category: StreamCategory.imageSlide,
                downloadUrl: pUrl,
                slideIndex: slideNo,
              ),
            );
          }

          if (thumb.isNotEmpty && photos.isEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'x_thumb',
                label: 'Post Thumbnail',
                qualityLabel: 'Cover JPG',
                container: 'jpg',
                category: StreamCategory.thumbnailCover,
                downloadUrl: thumb,
              ),
            );
          }
          if (streams.isNotEmpty) {
            final rawText = _unescapeHtml(
              tweet['text'] as String? ?? 'X / Twitter Media',
            );
            return ExtractedMediaDetails(
              id: 'x_$statusId',
              platform: MediaPlatform.twitterX,
              sourceUrl: url,
              title:
                  _buildConciseTitle(rawText, fallback: 'X / Twitter Media'),
              author: '@${authorMap['screen_name'] ?? 'x_user'}',
              description: rawText,
              thumbnailUrl: thumb,
              durationLabel: videos.isNotEmpty
                  ? 'Video'
                  : 'Photo (${photos.length})',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }
        }

        // Tier 2: vxtwitter API fallback
        final vxUri = Uri.parse('https://api.vxtwitter.com/Twitter/status/$statusId');
        final vxRes = await client
            .get(vxUri, headers: {'User-Agent': _botUserAgent})
            .timeout(const Duration(seconds: 8));
        if (vxRes.statusCode == 200) {
          final vx = jsonDecode(vxRes.body) as Map<String, dynamic>;
          final mediaExtended =
              vx['media_extended'] as List<dynamic>? ?? const [];
          final streams = <MediaStreamOption>[];
          String thumb = '';
          for (var i = 0; i < mediaExtended.length; i++) {
            final item = mediaExtended[i];
            if (item is! Map<String, dynamic>) continue;
            final mType = (item['type'] as String? ?? '').toLowerCase();
            final mUrl = (item['url'] as String?)?.trim() ?? '';
            if (mUrl.isEmpty) continue;
            final itemThumb = (item['thumbnail_url'] as String?)?.trim() ?? '';
            if (thumb.isEmpty && itemThumb.isNotEmpty) thumb = itemThumb;
            if (mType == 'video' || mType == 'gif') {
              streams.add(
                MediaStreamOption(
                  id: 'x_vx_vid_$i',
                  label: mType == 'gif'
                      ? 'Animated GIF (MP4)'
                      : 'X / Twitter HD Video',
                  qualityLabel: 'HD MP4',
                  container: 'mp4',
                  category: StreamCategory.videoWithAudio,
                  downloadUrl: mUrl,
                  slideIndex: i + 1,
                ),
              );
            } else if (mType == 'image') {
              if (thumb.isEmpty) thumb = mUrl;
              streams.add(
                MediaStreamOption(
                  id: 'x_vx_img_$i',
                  label: 'X / Twitter Photo #${i + 1}',
                  qualityLabel: 'Original HD JPG',
                  container: 'jpg',
                  category: StreamCategory.imageSlide,
                  downloadUrl: mUrl,
                  slideIndex: i + 1,
                ),
              );
            }
          }
          if (streams.isNotEmpty) {
            final rawText =
                _unescapeHtml(vx['text'] as String? ?? 'X / Twitter Media');
            return ExtractedMediaDetails(
              id: 'x_$statusId',
              platform: MediaPlatform.twitterX,
              sourceUrl: url,
              title:
                  _buildConciseTitle(rawText, fallback: 'X / Twitter Media'),
              author: '@${vx['user_screen_name'] ?? 'x_user'}',
              description: rawText,
              thumbnailUrl: thumb,
              durationLabel: 'X Media',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }
        }
      } catch (_) {
      } finally {
        client.close();
      }
    }

    throw const SocketException(
      'Could not extract media from this X / Twitter link. Make sure the post is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails> _extractTikTok(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final apiUri = Uri.parse(
        'https://www.tikwm.com/api/?url=${Uri.encodeComponent(url)}&hd=1',
      );
      final res = await client
          .get(apiUri, headers: {'User-Agent': _browserUserAgent})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final data = decoded['data'] as Map<String, dynamic>?;
        if (data != null) {
          final hdPlay = data['hdplay'] as String? ?? '';
          final play = data['play'] as String? ?? '';
          final music = data['music'] as String? ?? '';
          final cover = data['cover'] as String? ?? '';
          final authorMap = data['author'] as Map<String, dynamic>? ?? const {};

          final streams = <MediaStreamOption>[];
          if (hdPlay.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'tt_hd',
                label: 'No-Watermark HD Video',
                qualityLabel: '1080p HD MP4 (No Watermark)',
                container: 'mp4',
                category: StreamCategory.videoWithAudio,
                downloadUrl: hdPlay,
              ),
            );
          }
          if (play.isNotEmpty && play != hdPlay) {
            streams.add(
              MediaStreamOption(
                id: 'tt_sd',
                label: 'No-Watermark Standard Video',
                qualityLabel: '720p MP4 (No Watermark)',
                container: 'mp4',
                category: StreamCategory.videoWithAudio,
                downloadUrl: play,
              ),
            );
          }
          if (music.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'tt_audio',
                label: 'Original Sound Audio',
                qualityLabel: 'MP3 Audio',
                container: 'mp3',
                category: StreamCategory.audioOnly,
                downloadUrl: music,
              ),
            );
          }
          if (cover.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'tt_cover',
                label: 'Video Cover Image',
                qualityLabel: 'Cover JPG',
                container: 'jpg',
                category: StreamCategory.thumbnailCover,
                downloadUrl: cover,
              ),
            );
          }
          if (streams.isNotEmpty) {
            final rawTitle =
                _unescapeHtml((data['title'] as String? ?? 'TikTok Video').trim());
            return ExtractedMediaDetails(
              id: 'tt_${data['id'] ?? DateTime.now().millisecondsSinceEpoch}',
              platform: MediaPlatform.tiktok,
              sourceUrl: url,
              title: _buildConciseTitle(rawTitle, fallback: 'TikTok Video'),
              author: '@${authorMap['unique_id'] ?? 'tiktok_creator'}',
              description: rawTitle,
              thumbnailUrl: cover,
              durationLabel: '${data['duration'] ?? 15}s',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }
        }
      }
    } catch (_) {
    } finally {
      client.close();
    }

    throw const SocketException(
      'Could not extract video from this TikTok link. Make sure the video is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails> _extractReddit(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      var workingUrl = url;
      if (workingUrl.contains('/s/') || workingUrl.contains('redd.it/')) {
        final resolved = await _resolveRedirectLocation(client, workingUrl);
        if (resolved != null && resolved.isNotEmpty) {
          workingUrl = resolved;
        }
      }
      final clean = workingUrl.split('?').first.replaceAll(RegExp(r'/$'), '');
      final jsonUri = Uri.parse('$clean.json');
      final res = await client
          .get(jsonUri, headers: {'User-Agent': _browserUserAgent})
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.isNotEmpty) {
          final post =
              decoded[0]['data']['children'][0]['data'] as Map<String, dynamic>;
          final postId =
              '${post['id'] ?? DateTime.now().millisecondsSinceEpoch}';
          final title =
              _unescapeHtml(post['title'] as String? ?? 'Reddit Media');
          final author = 'u/${post['author'] ?? 'redditor'}';
          final rawThumb = post['thumbnail'] as String? ?? '';
          var thumb = rawThumb.startsWith('http') ? _unescapeHtml(rawThumb) : '';

          Map<String, dynamic>? crosspostVideo;
          final crossposts = post['crosspost_parent_list'];
          if (crossposts is List &&
              crossposts.isNotEmpty &&
              crossposts.first is Map<String, dynamic>) {
            final firstCross = crossposts.first as Map<String, dynamic>;
            crosspostVideo = (firstCross['secure_media']
                    as Map<String, dynamic>?)?['reddit_video']
                as Map<String, dynamic>?;
          }

          final redditVideo = (post['secure_media']?['reddit_video'] ??
                  post['preview']?['reddit_video_preview'] ??
                  crosspostVideo)
              as Map<String, dynamic>?;

          final fallbackUrl = redditVideo?['fallback_url'] as String?;
          if (fallbackUrl != null && fallbackUrl.isNotEmpty) {
            final cleanFallback = _unescapeHtml(fallbackUrl);
            final maxHeight = (redditVideo?['height'] as num?)?.toInt() ?? 720;
            final durationSecs =
                (redditVideo?['duration'] as num?)?.toInt() ?? 0;
            final isGif = redditVideo?['is_gif'] == true;

            // Derive v.redd.it base path and probe companion audio track for MediaMuxer!
            final noQuery = cleanFallback.split('?').first;
            final lastSlash = noQuery.lastIndexOf('/');
            final baseVReddit =
                lastSlash > 8 ? noQuery.substring(0, lastSlash) : '';

            MediaStreamOption? pairedAudio;
            if (!isGif && baseVReddit.isNotEmpty) {
              final audioCandidates = [
                '$baseVReddit/DASH_AUDIO_128.mp4',
                '$baseVReddit/DASH_audio.mp4',
                '$baseVReddit/CMAF_AUDIO_128.mp4',
                '$baseVReddit/DASH_AUDIO_64.mp4',
                '$baseVReddit/audio',
              ];
              for (final candidate in audioCandidates) {
                final ok = await _probeStreamExists(client, candidate);
                if (ok) {
                  pairedAudio = MediaStreamOption(
                    id: 'rd_aud_$postId',
                    label: 'Reddit Original Audio',
                    qualityLabel: '128kbps M4A Audio',
                    container: 'm4a',
                    category: StreamCategory.audioOnly,
                    downloadUrl: candidate,
                    durationSeconds: durationSecs,
                  );
                  break;
                }
              }
            }

            final streams = <MediaStreamOption>[];
            final primaryLabel = maxHeight >= 1080
                ? '1080p Full HD MP4'
                : (maxHeight >= 720 ? '720p HD MP4' : '${maxHeight}p MP4');
            streams.add(
              MediaStreamOption(
                id: 'rd_mp4',
                label: pairedAudio != null
                    ? 'Reddit HD Video + Audio'
                    : 'Reddit HD Video',
                qualityLabel: primaryLabel,
                container: 'mp4',
                category: StreamCategory.videoWithAudio,
                downloadUrl: cleanFallback,
                durationSeconds: durationSecs,
                pairedAudioStream: pairedAudio,
              ),
            );

            // Offer 480p data-saver tier if source is 720p+ and DASH_480 exists
            if (baseVReddit.isNotEmpty && maxHeight >= 720) {
              final sdCandidate = '$baseVReddit/DASH_480.mp4';
              if (sdCandidate != noQuery &&
                  await _probeStreamExists(client, sdCandidate)) {
                streams.add(
                  MediaStreamOption(
                    id: 'rd_mp4_480',
                    label: pairedAudio != null
                        ? 'Reddit 480p Video + Audio'
                        : 'Reddit 480p Video',
                    qualityLabel: '480p SD MP4',
                    container: 'mp4',
                    category: StreamCategory.videoWithAudio,
                    downloadUrl: sdCandidate,
                    durationSeconds: durationSecs,
                    pairedAudioStream: pairedAudio,
                  ),
                );
              }
            }

            if (pairedAudio != null) {
              streams.add(pairedAudio);
            }

            return ExtractedMediaDetails(
              id: 'rd_$postId',
              platform: MediaPlatform.reddit,
              sourceUrl: url,
              title: _buildConciseTitle(title, fallback: 'Reddit Video'),
              author: author,
              description: title,
              thumbnailUrl: thumb,
              durationLabel: durationSecs > 0
                  ? _formatDuration(Duration(seconds: durationSecs))
                  : 'Video',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }

          // Reddit Multi-Image Gallery support
          final galleryItems = (post['gallery_data']
              as Map<String, dynamic>?)?['items'] as List<dynamic>?;
          final mediaMetadata =
              post['media_metadata'] as Map<String, dynamic>?;
          if (galleryItems != null && mediaMetadata != null) {
            final galleryStreams = <MediaStreamOption>[];
            for (var i = 0; i < galleryItems.length; i++) {
              final gItem = galleryItems[i];
              if (gItem is! Map<String, dynamic>) continue;
              final mediaId = gItem['media_id'] as String?;
              if (mediaId == null) continue;
              final meta = mediaMetadata[mediaId] as Map<String, dynamic>?;
              final sourceMap = meta?['s'] as Map<String, dynamic>?;
              final imgUrl = _unescapeHtml(
                (sourceMap?['u'] ?? sourceMap?['gif'] ?? '') as String,
              );
              if (imgUrl.isEmpty) continue;
              if (thumb.isEmpty) thumb = imgUrl;
              final slideNo = i + 1;
              galleryStreams.add(
                MediaStreamOption(
                  id: 'rd_gal_$slideNo',
                  label: 'Gallery Slide $slideNo',
                  qualityLabel: 'Slide $slideNo • HD JPG',
                  container: 'jpg',
                  category: StreamCategory.imageSlide,
                  downloadUrl: imgUrl,
                  slideIndex: slideNo,
                ),
              );
            }
            if (galleryStreams.isNotEmpty) {
              return ExtractedMediaDetails(
                id: 'rd_$postId',
                platform: MediaPlatform.reddit,
                sourceUrl: url,
                title: _buildConciseTitle(title, fallback: 'Reddit Gallery'),
                author: author,
                description: title,
                thumbnailUrl: thumb,
                durationLabel: 'Gallery (${galleryStreams.length})',
                streams: galleryStreams,
                detectedFromShare: detectedFromShare,
              );
            }
          }
        }
      }
    } catch (_) {
    } finally {
      client.close();
    }

    throw const SocketException(
      'Could not extract media from this Reddit link. Make sure the post is public and tap Retry.',
    );
  }

  Future<bool> _probeStreamExists(http.Client client, String url) async {
    try {
      final uri = Uri.parse(url);
      final headRes = await client
          .head(uri, headers: {'User-Agent': _browserUserAgent})
          .timeout(const Duration(seconds: 3));
      if (headRes.statusCode >= 200 && headRes.statusCode < 300) {
        return true;
      }
      final req = http.Request('GET', uri)
        ..headers['User-Agent'] = _browserUserAgent
        ..headers['Range'] = 'bytes=0-0';
      final streamed =
          await client.send(req).timeout(const Duration(seconds: 3));
      try {
        await streamed.stream.drain<void>();
      } catch (_) {}
      return streamed.statusCode == 200 || streamed.statusCode == 206;
    } catch (_) {
      return false;
    }
  }

  Future<ExtractedMediaDetails> _extractThreads(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final fetched = await _fetchHtmlFollowingRedirects(
        client,
        url,
        headers: const {
          'User-Agent': _botUserAgent,
          'Accept': 'text/html,application/xhtml+xml',
        },
      );
      final html = fetched.body;
      if (html.isNotEmpty) {
        final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
            _extractMetaContent(html, 'og:video') ??
            _extractJsonFieldUrl(html, const ['video_url']);
        final ogImage = _extractMetaContent(html, 'og:image') ?? '';
        final ogTitle =
            sanitizeMetadataText(_extractMetaContent(html, 'og:title'));
        final ogDesc =
            sanitizeMetadataText(_extractMetaContent(html, 'og:description'));
        final handleMatch =
            RegExp(r'threads\.(?:net|com)/@([A-Za-z0-9_.\-]+)').firstMatch(url);
        final author = handleMatch != null
            ? '@${handleMatch.group(1)}'
            : 'Threads Creator';

        final streams = <MediaStreamOption>[];
        if (ogVideo != null && ogVideo.isNotEmpty) {
          streams.add(
            MediaStreamOption(
              id: 'th_vid_1',
              label: 'Threads HD Video (MP4)',
              qualityLabel: '1080p HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: _unescapeHtml(ogVideo),
            ),
          );
        }

        // Also scan for multiple video_versions in embedded JSON
        final vidMatches = RegExp(
          r'"video_versions"\s*:\s*\[\s*\{[^}]*"url"\s*:\s*"([^"]+)"',
        ).allMatches(html);
        var slideNo = 1;
        for (final m in vidMatches) {
          final vUrl = _cleanEscapedJsonUrl(m.group(1)!);
          if (vUrl.startsWith('http') &&
              !streams.any((s) => s.downloadUrl == vUrl)) {
            streams.add(
              MediaStreamOption(
                id: 'th_json_vid_$slideNo',
                label: slideNo == 1
                    ? 'Threads HD Video'
                    : 'Slide $slideNo Video',
                qualityLabel:
                    slideNo == 1 ? '1080p HD MP4' : 'Slide $slideNo • MP4',
                container: 'mp4',
                category: StreamCategory.videoWithAudio,
                downloadUrl: vUrl,
                slideIndex: slideNo,
              ),
            );
            slideNo++;
          }
        }

        if (ogImage.isNotEmpty) {
          streams.add(
            MediaStreamOption(
              id: 'th_cover',
              label: streams.isEmpty ? 'Threads HD Photo' : 'Cover Image',
              qualityLabel: 'HD JPG',
              container: 'jpg',
              category: streams.isEmpty
                  ? StreamCategory.imageSlide
                  : StreamCategory.thumbnailCover,
              downloadUrl: _unescapeHtml(ogImage),
            ),
          );
        }

        if (streams.isNotEmpty) {
          return ExtractedMediaDetails(
            id: 'th_${DateTime.now().millisecondsSinceEpoch}',
            platform: MediaPlatform.threads,
            sourceUrl: url,
            title: _buildConciseTitle(
              ogDesc.isNotEmpty ? ogDesc : ogTitle,
              fallback: 'Threads Media',
            ),
            author: author,
            description: ogDesc,
            thumbnailUrl: _unescapeHtml(ogImage),
            durationLabel:
                streams.any((s) => s.isVideo) ? 'THREADS • HD' : 'PHOTO',
            streams: streams,
            detectedFromShare: detectedFromShare,
          );
        }
      }
    } catch (_) {
    } finally {
      client.close();
      _activeClient = null;
    }

    throw const SocketException(
      'Could not extract media from this Threads link. Make sure the post is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails> _extractBluesky(
    String url, {
    required bool detectedFromShare,
  }) async {
    final match = RegExp(
      r'bsky\.app/profile/([^/?#]+)/post/([A-Za-z0-9]+)',
      caseSensitive: false,
    ).firstMatch(url);

    if (match != null) {
      final actor = match.group(1)!;
      final rkey = match.group(2)!;
      final client = _clientFactory();
      _activeClient = client;
      try {
        final atUri = Uri.encodeComponent('at://$actor/app.bsky.feed.post/$rkey');
        final apiUri = Uri.parse(
          'https://public.api.bsky.app/xrpc/app.bsky.feed.getPostThread?uri=$atUri&depth=0',
        );
        final res = await client
            .get(apiUri, headers: {'User-Agent': _browserUserAgent})
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final post = (decoded['thread'] as Map<String, dynamic>?)?['post']
              as Map<String, dynamic>?;
          if (post != null) {
            final authorMap =
                post['author'] as Map<String, dynamic>? ?? const {};
            final did = authorMap['did'] as String? ?? '';
            final handle = authorMap['handle'] as String? ?? actor;
            final record =
                post['record'] as Map<String, dynamic>? ?? const {};
            final text = (record['text'] as String?)?.trim() ?? '';
            final embed = post['embed'] as Map<String, dynamic>? ?? const {};

            final streams = <MediaStreamOption>[];
            String thumb = (embed['thumbnail'] as String?) ?? '';

            // Check direct blob video CID in record.embed.video.ref.$link
            final rawEmbed =
                record['embed'] as Map<String, dynamic>? ?? const {};
            final videoBlob =
                (rawEmbed['video'] ?? (rawEmbed['media'] as Map<String, dynamic>?)?['video'])
                    as Map<String, dynamic>?;
            final cid = ((videoBlob?['ref'] as Map<String, dynamic>?)?[r'$link']
                    as String?) ??
                (embed['cid'] as String? ?? '');
            if (did.isNotEmpty && cid.isNotEmpty) {
              final directBlobUrl =
                  'https://bsky.social/xrpc/com.atproto.sync.getBlob?did=${Uri.encodeComponent(did)}&cid=${Uri.encodeComponent(cid)}';
              streams.add(
                MediaStreamOption(
                  id: 'bs_vid_$rkey',
                  label: 'Bluesky Original HD Video',
                  qualityLabel: 'Original MP4',
                  container: 'mp4',
                  category: StreamCategory.videoWithAudio,
                  downloadUrl: directBlobUrl,
                ),
              );
            }

            final images = (embed['images'] ??
                    (embed['media'] as Map<String, dynamic>?)?['images'])
                as List<dynamic>?;
            if (images != null) {
              for (var i = 0; i < images.length; i++) {
                final img = images[i];
                if (img is! Map<String, dynamic>) continue;
                final fullsize = (img['fullsize'] as String?)?.trim() ?? '';
                if (fullsize.isEmpty) continue;
                if (thumb.isEmpty) thumb = (img['thumb'] as String?) ?? fullsize;
                final slideNo = i + 1;
                streams.add(
                  MediaStreamOption(
                    id: 'bs_img_$slideNo',
                    label: images.length > 1
                        ? 'Bluesky Photo #$slideNo'
                        : 'Bluesky HD Photo',
                    qualityLabel: images.length > 1
                        ? 'Slide $slideNo • HD JPG'
                        : 'Original HD JPG',
                    container: 'jpg',
                    category: StreamCategory.imageSlide,
                    downloadUrl: fullsize,
                    slideIndex: slideNo,
                  ),
                );
              }
            }

            if (thumb.isNotEmpty && streams.any((s) => s.isVideo)) {
              streams.add(
                MediaStreamOption(
                  id: 'bs_thumb_$rkey',
                  label: 'Video Thumbnail',
                  qualityLabel: 'Cover JPG',
                  container: 'jpg',
                  category: StreamCategory.thumbnailCover,
                  downloadUrl: thumb,
                ),
              );
            }

            if (streams.isNotEmpty) {
              return ExtractedMediaDetails(
                id: 'bs_$rkey',
                platform: MediaPlatform.bluesky,
                sourceUrl: url,
                title: _buildConciseTitle(text, fallback: 'Bluesky Post'),
                author: '@$handle',
                description: text,
                thumbnailUrl: thumb,
                durationLabel:
                    streams.any((s) => s.isVideo) ? 'Video' : 'Photo',
                streams: streams,
                detectedFromShare: detectedFromShare,
              );
            }
          }
        }
      } catch (_) {
      } finally {
        client.close();
        _activeClient = null;
      }
    }

    return _extractGenericWebMedia(
      url,
      platform: MediaPlatform.bluesky,
      detectedFromShare: detectedFromShare,
    );
  }

  Future<ExtractedMediaDetails> _extractPinterest(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final fetched = await _fetchHtmlFollowingRedirects(
        client,
        url,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'text/html,application/xhtml+xml',
        },
      );
      final html = fetched.body;
      if (html.isNotEmpty) {
        final mp4Matches = RegExp(
          r'https://v1\.pinimg\.com/videos/[^"\\\s]+\.mp4',
        ).allMatches(html);
        final seenMp4 = <String>{};
        final streams = <MediaStreamOption>[];
        for (final m in mp4Matches) {
          final vUrl = _cleanEscapedJsonUrl(m.group(0)!);
          if (!seenMp4.add(vUrl)) continue;
          final is720 = vUrl.contains('720w') || vUrl.contains('720p');
          streams.add(
            MediaStreamOption(
              id: 'pin_vid_${streams.length + 1}',
              label: is720 ? 'Pinterest 720p HD Video' : 'Pinterest MP4 Video',
              qualityLabel: is720 ? '720p HD MP4' : 'HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: vUrl,
            ),
          );
        }

        final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
            _extractMetaContent(html, 'og:video');
        if (streams.isEmpty &&
            ogVideo != null &&
            ogVideo.toLowerCase().contains('.mp4')) {
          streams.add(
            MediaStreamOption(
              id: 'pin_og_vid',
              label: 'Pinterest HD Video',
              qualityLabel: 'HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: _unescapeHtml(ogVideo),
            ),
          );
        }

        final ogImage = _extractMetaContent(html, 'og:image') ?? '';
        final origImgMatch = RegExp(
          r'https://i\.pinimg\.com/originals/[^"\\\s]+\.(?:jpg|jpeg|png)',
        ).firstMatch(html);
        final bestImg = origImgMatch?.group(0) ?? _unescapeHtml(ogImage);

        if (bestImg.isNotEmpty) {
          streams.add(
            MediaStreamOption(
              id: 'pin_img',
              label: streams.isEmpty
                  ? 'Pinterest Original HD Pin'
                  : 'Pin Cover Image',
              qualityLabel: 'Original HD JPG',
              container: 'jpg',
              category: streams.isEmpty
                  ? StreamCategory.imageSlide
                  : StreamCategory.thumbnailCover,
              downloadUrl: bestImg,
            ),
          );
        }

        if (streams.isNotEmpty) {
          final ogTitle =
              sanitizeMetadataText(_extractMetaContent(html, 'og:title'));
          final ogDesc =
              sanitizeMetadataText(_extractMetaContent(html, 'og:description'));
          return ExtractedMediaDetails(
            id: 'pin_${DateTime.now().millisecondsSinceEpoch}',
            platform: MediaPlatform.pinterest,
            sourceUrl: url,
            title: _buildConciseTitle(ogTitle, fallback: 'Pinterest Pin'),
            author: 'Pinterest',
            description: ogDesc.isNotEmpty ? ogDesc : ogTitle,
            thumbnailUrl: bestImg,
            durationLabel:
                streams.any((s) => s.isVideo) ? 'VIDEO PIN' : 'HD PIN',
            streams: streams,
            detectedFromShare: detectedFromShare,
          );
        }
      }
    } catch (_) {
    } finally {
      client.close();
      _activeClient = null;
    }

    throw const SocketException(
      'Could not extract media from this Pinterest link. Make sure the Pin is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails> _extractLinkedIn(
    String url, {
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final fetched = await _fetchHtmlFollowingRedirects(
        client,
        url,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'text/html,application/xhtml+xml',
        },
      );
      final html = fetched.body;
      if (html.isNotEmpty) {
        final streams = <MediaStreamOption>[];
        final dataSourcesMatch = RegExp(
          r'data-sources="([^"]+)"',
          caseSensitive: false,
        ).firstMatch(html);
        if (dataSourcesMatch != null) {
          final rawJson = _unescapeHtml(dataSourcesMatch.group(1)!);
          try {
            final parsed = jsonDecode(rawJson);
            if (parsed is List) {
              final items = parsed
                  .whereType<Map<String, dynamic>>()
                  .where((m) => (m['src'] as String? ?? '').startsWith('http'))
                  .toList()
                ..sort(
                  (a, b) => ((b['data-bitrate'] as num?)?.toInt() ?? 0)
                      .compareTo((a['data-bitrate'] as num?)?.toInt() ?? 0),
                );
              for (var i = 0; i < items.length; i++) {
                final src = items[i]['src'] as String;
                final br = ((items[i]['data-bitrate'] as num?)?.toInt() ?? 0) ~/
                    1000;
                streams.add(
                  MediaStreamOption(
                    id: 'in_vid_$i',
                    label: i == 0
                        ? 'LinkedIn Best HD Video'
                        : 'LinkedIn SD Video',
                    qualityLabel:
                        br > 0 ? '${br}kbps MP4' : (i == 0 ? 'HD MP4' : 'SD MP4'),
                    container: 'mp4',
                    category: StreamCategory.videoWithAudio,
                    downloadUrl: src,
                  ),
                );
              }
            }
          } catch (_) {}
        }

        final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
            _extractMetaContent(html, 'og:video') ??
            _extractJsonFieldUrl(html, const ['contentUrl']);
        if (streams.isEmpty && ogVideo != null && ogVideo.startsWith('http')) {
          streams.add(
            MediaStreamOption(
              id: 'in_og_vid',
              label: 'LinkedIn HD Video',
              qualityLabel: 'HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: _unescapeHtml(ogVideo),
            ),
          );
        }

        final ogImage = _extractMetaContent(html, 'og:image') ?? '';
        if (ogImage.isNotEmpty) {
          streams.add(
            MediaStreamOption(
              id: 'in_cover',
              label: 'Post Cover Image',
              qualityLabel: 'HD Cover JPG',
              container: 'jpg',
              category: StreamCategory.thumbnailCover,
              downloadUrl: _unescapeHtml(ogImage),
            ),
          );
        }

        if (streams.any((s) => s.isVideo)) {
          final ogTitle =
              sanitizeMetadataText(_extractMetaContent(html, 'og:title'));
          final ogDesc =
              sanitizeMetadataText(_extractMetaContent(html, 'og:description'));
          return ExtractedMediaDetails(
            id: 'in_${DateTime.now().millisecondsSinceEpoch}',
            platform: MediaPlatform.linkedin,
            sourceUrl: url,
            title: _buildConciseTitle(ogTitle, fallback: 'LinkedIn Video'),
            author: 'LinkedIn Post',
            description: ogDesc,
            thumbnailUrl: _unescapeHtml(ogImage),
            durationLabel: 'LINKEDIN • MP4',
            streams: streams,
            detectedFromShare: detectedFromShare,
          );
        }
      }
    } catch (_) {
    } finally {
      client.close();
      _activeClient = null;
    }

    throw const SocketException(
      'Could not extract video from this LinkedIn link. Make sure the post is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails> _extractDailymotion(
    String url, {
    required bool detectedFromShare,
  }) async {
    final idMatch = RegExp(
      r'(?:dailymotion\.com/video/|dai\.ly/)([A-Za-z0-9]+)',
      caseSensitive: false,
    ).firstMatch(url);
    final videoId = idMatch?.group(1) ?? '';
    if (videoId.isNotEmpty) {
      final client = _clientFactory();
      _activeClient = client;
      try {
        final metaUri = Uri.parse(
          'https://www.dailymotion.com/player/metadata/video/$videoId',
        );
        final res = await client
            .get(metaUri, headers: {'User-Agent': _browserUserAgent})
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final title = (data['title'] as String?)?.trim() ?? 'Dailymotion Video';
          final owner =
              ((data['owner'] as Map<String, dynamic>?)?['screenname']
                      as String?) ??
                  'Dailymotion';
          final durationSecs = (data['duration'] as num?)?.toInt() ?? 0;
          final posters = data['posters'] as Map<String, dynamic>? ?? const {};
          final thumb = (posters['1080'] ??
                  posters['720'] ??
                  posters['480'] ??
                  data['poster_url'] ??
                  '')
              .toString();

          final qualities =
              data['qualities'] as Map<String, dynamic>? ?? const {};
          final streams = <MediaStreamOption>[];
          for (final qKey in ['1080', '720', '480', '380', '240']) {
            final entries = qualities[qKey];
            if (entries is List) {
              for (final entry in entries) {
                if (entry is Map<String, dynamic>) {
                  final type = (entry['type'] as String? ?? '').toLowerCase();
                  final sUrl = (entry['url'] as String? ?? '').trim();
                  if (sUrl.isNotEmpty && type.contains('mp4')) {
                    streams.add(
                      MediaStreamOption(
                        id: 'dm_${qKey}p',
                        label: 'Dailymotion ${qKey}p Video',
                        qualityLabel: '${qKey}p MP4',
                        container: 'mp4',
                        category: StreamCategory.videoWithAudio,
                        downloadUrl: sUrl,
                        durationSeconds: durationSecs,
                      ),
                    );
                  }
                }
              }
            }
          }
          if (thumb.isNotEmpty) {
            streams.add(
              MediaStreamOption(
                id: 'dm_cover_$videoId',
                label: 'HD Poster Cover',
                qualityLabel: 'HD Cover JPG',
                container: 'jpg',
                category: StreamCategory.thumbnailCover,
                downloadUrl: thumb,
              ),
            );
          }
          if (streams.any((s) => s.isVideo)) {
            return ExtractedMediaDetails(
              id: 'dm_$videoId',
              platform: MediaPlatform.dailymotion,
              sourceUrl: url,
              title: title,
              author: owner,
              description: title,
              thumbnailUrl: thumb,
              durationLabel: durationSecs > 0
                  ? _formatDuration(Duration(seconds: durationSecs))
                  : 'Video',
              streams: streams,
              detectedFromShare: detectedFromShare,
            );
          }
        }
      } catch (_) {
      } finally {
        client.close();
        _activeClient = null;
      }
    }

    return _extractGenericWebMedia(
      url,
      platform: MediaPlatform.dailymotion,
      detectedFromShare: detectedFromShare,
    );
  }

  static List<MediaStreamOption> _parseInnerTubeCaptions(
    String videoId,
    Object? rawCaptionsObj,
  ) {
    if (rawCaptionsObj is! Map<String, dynamic>) return const [];
    final renderer = rawCaptionsObj['playerCaptionsTracklistRenderer'];
    if (renderer is! Map<String, dynamic>) return const [];
    final tracks = renderer['captionTracks'];
    if (tracks is! List) return const [];

    final results = <MediaStreamOption>[];
    final seenCodes = <String>{};
    for (final raw in tracks) {
      if (raw is! Map<String, dynamic>) continue;
      final baseUrl = (raw['baseUrl'] as String?)?.trim() ?? '';
      if (baseUrl.isEmpty) continue;
      final langCode = (raw['languageCode'] as String?)?.trim() ?? 'en';
      final isAuto = (raw['kind'] as String?) == 'asr';
      final dedupeKey = isAuto ? '${langCode}_auto' : langCode;
      if (!seenCodes.add(dedupeKey)) continue;

      String langName = langCode.toUpperCase();
      final nameObj = raw['name'];
      if (nameObj is Map<String, dynamic>) {
        final simple = nameObj['simpleText'] as String?;
        final runs = nameObj['runs'] as List<dynamic>?;
        if (simple != null && simple.trim().isNotEmpty) {
          langName = simple.trim();
        } else if (runs != null &&
            runs.isNotEmpty &&
            runs.first is Map<String, dynamic>) {
          langName =
              ((runs.first as Map<String, dynamic>)['text'] as String?)
                      ?.trim() ??
                  langName;
        }
      }

      final vttUrl = baseUrl.contains('fmt=')
          ? baseUrl.replaceAll(RegExp(r'fmt=[^&]+'), 'fmt=vtt')
          : '$baseUrl&fmt=vtt';
      results.add(
        MediaStreamOption(
          id: 'yt_sub_${videoId}_$dedupeKey',
          label: 'Subtitles • $langName',
          qualityLabel: '$langName VTT',
          container: 'vtt',
          category: StreamCategory.subtitleCaption,
          downloadUrl: vttUrl,
          languageCode: langCode,
        ),
      );
      if (results.length >= 6) break;
    }
    return results;
  }

  Future<(String?, List<PlaylistVideoEntry>)> _tryFetchYouTubePlaylistEntries(
    String playlistId,
  ) async {
    try {
      final playlist = await _yt.playlists
          .get(playlistId)
          .timeout(const Duration(seconds: 6));
      final videos = await _yt.playlists
          .getVideos(playlist.id)
          .take(25)
          .toList()
          .timeout(const Duration(seconds: 8));
      final entries = videos
          .map(
            (v) => PlaylistVideoEntry(
              videoId: v.id.value,
              title: v.title,
              author: v.author,
              durationLabel: _formatDuration(v.duration),
              thumbnailUrl: 'https://i.ytimg.com/vi/${v.id.value}/hqdefault.jpg',
              watchUrl: 'https://www.youtube.com/watch?v=${v.id.value}',
            ),
          )
          .toList();
      if (entries.isNotEmpty) {
        return (playlist.title, entries);
      }
    } catch (_) {}

    for (final baseUrl in _fallbackInvidiousNodes) {
      final client = _clientFactory();
      try {
        final res = await client
            .get(Uri.parse('$baseUrl/api/v1/playlists/$playlistId'))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) continue;
        final data = jsonDecode(res.body);
        if (data is! Map<String, dynamic>) continue;
        final title = (data['title'] as String?)?.trim();
        final videos = data['videos'] as List<dynamic>? ?? const [];
        final entries = <PlaylistVideoEntry>[];
        for (final raw in videos.take(25)) {
          if (raw is! Map<String, dynamic>) continue;
          final vid = (raw['videoId'] as String?)?.trim() ?? '';
          if (vid.isEmpty) continue;
          final secs = _parseIntAny(raw['lengthSeconds']);
          entries.add(
            PlaylistVideoEntry(
              videoId: vid,
              title: (raw['title'] as String?)?.trim() ?? 'YouTube Video',
              author: (raw['author'] as String?)?.trim() ?? 'YouTube',
              durationLabel: secs > 0
                  ? _formatDuration(Duration(seconds: secs))
                  : 'Video',
              thumbnailUrl: 'https://i.ytimg.com/vi/$vid/hqdefault.jpg',
              watchUrl: 'https://www.youtube.com/watch?v=$vid',
            ),
          );
        }
        if (entries.isNotEmpty) {
          return (title, entries);
        }
      } catch (_) {
      } finally {
        client.close();
      }
    }
    return (null, const <PlaylistVideoEntry>[]);
  }

  Future<ExtractedMediaDetails> _extractYouTubePlaylist(
    String url, {
    required String playlistId,
    required bool detectedFromShare,
  }) async {
    final (plTitle, entries) =
        await _tryFetchYouTubePlaylistEntries(playlistId);
    if (entries.isEmpty) {
      throw const SocketException(
        'Could not load videos from this YouTube playlist. Make sure the playlist is public and tap Retry.',
      );
    }

    // Also extract the first video's streams so immediate preview/download works seamlessly
    ExtractedMediaDetails? firstVideoMedia;
    try {
      firstVideoMedia = await _extractYouTube(
        entries.first.watchUrl,
        detectedFromShare: detectedFromShare,
      );
    } catch (_) {}

    final title = (plTitle != null && plTitle.isNotEmpty)
        ? plTitle
        : 'YouTube Playlist (${entries.length} videos)';
    return ExtractedMediaDetails(
      id: 'yt_pl_$playlistId',
      platform: MediaPlatform.youtube,
      sourceUrl: url,
      title: title,
      author: entries.first.author,
      description: 'Playlist with ${entries.length} videos ready for batch queueing.',
      thumbnailUrl: entries.first.thumbnailUrl,
      durationLabel: '${entries.length} VIDEOS',
      streams: firstVideoMedia?.streams ??
          [
            MediaStreamOption(
              id: 'yt_pl_thumb_${entries.first.videoId}',
              label: 'Playlist Cover',
              qualityLabel: 'Cover JPG',
              container: 'jpg',
              category: StreamCategory.thumbnailCover,
              downloadUrl: entries.first.thumbnailUrl,
            ),
          ],
      detectedFromShare: detectedFromShare,
      playlistTitle: title,
      playlistEntries: entries,
    );
  }

  Future<ExtractedMediaDetails> _extractDirectFile(
    String url, {
    required bool detectedFromShare,
  }) async {
    final uri = Uri.tryParse(url);
    final fileName = (uri != null && uri.pathSegments.isNotEmpty)
        ? uri.pathSegments.last
        : 'direct_media.mp4';
    final extMatch =
        RegExp(r'\.([a-zA-Z0-9]{3,4})(\?|$)').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'mp4').toLowerCase();
    final isAudio = ext == 'mp3' || ext == 'm4a' || ext == 'wav';
    final isImage = ext == 'jpg' || ext == 'jpeg' || ext == 'png';

    return ExtractedMediaDetails(
      id: 'direct_${DateTime.now().millisecondsSinceEpoch}',
      platform: MediaPlatform.directMedia,
      sourceUrl: url,
      title: fileName,
      author: uri?.host ?? 'Direct Server',
      description: 'Direct media link ready for download: $url',
      thumbnailUrl: isImage ? url : '',
      durationLabel: ext.toUpperCase(),
      detectedFromShare: detectedFromShare,
      streams: [
        MediaStreamOption(
          id: 'direct_stream_1',
          label: 'Direct ${ext.toUpperCase()} Stream',
          qualityLabel: 'Original Quality (${ext.toUpperCase()})',
          container: ext,
          category: isAudio
              ? StreamCategory.audioOnly
              : (isImage
                  ? StreamCategory.imageSlide
                  : StreamCategory.videoWithAudio),
          downloadUrl: url,
        ),
      ],
    );
  }

  Future<ExtractedMediaDetails> _extractGenericWebMedia(
    String url, {
    required MediaPlatform platform,
    required bool detectedFromShare,
  }) async {
    final scraped = await _scrapeOpenGraphAndVideoUrls(
      url,
      sourceUrl: url,
      platform: platform,
      idPrefix: '${platform.name}_${DateTime.now().millisecondsSinceEpoch}',
      detectedFromShare: detectedFromShare,
    );
    if (scraped != null && scraped.videoStreams.isNotEmpty) {
      return scraped;
    }
    throw SocketException(
      'Could not extract downloadable streams from this ${platform.displayName} link. Make sure the link is public and tap Retry.',
    );
  }

  Future<ExtractedMediaDetails?> _scrapeOpenGraphAndVideoUrls(
    String fetchUrl, {
    required String sourceUrl,
    required MediaPlatform platform,
    required String idPrefix,
    required bool detectedFromShare,
  }) async {
    final client = _clientFactory();
    _activeClient = client;
    try {
      final res = await client.get(
        Uri.parse(fetchUrl),
        headers: {
          'User-Agent': _botUserAgent,
          'Accept': 'text/html,application/xhtml+xml',
        },
      ).timeout(const Duration(seconds: 10));

      if (res.statusCode < 200 || res.statusCode >= 400) return null;
      final html = res.body;
      final ogVideo = _extractMetaContent(html, 'og:video:secure_url') ??
          _extractMetaContent(html, 'og:video') ??
          _extractJsonFieldUrl(html, ['video_url', 'contentUrl']);
      final ogImage = _extractMetaContent(html, 'og:image') ?? '';
      final ogTitle = sanitizeMetadataText(_extractMetaContent(html, 'og:title'));
      final ogDesc = sanitizeMetadataText(
        _extractMetaContent(html, 'og:description'),
      );

      final streams = <MediaStreamOption>[];
      if (ogVideo != null && ogVideo.isNotEmpty) {
        final cleanedOgVideo = _unescapeHtml(ogVideo);
        final lowerOgVideo = cleanedOgVideo.toLowerCase();
        if (!lowerOgVideo.contains('/embed/') &&
            !lowerOgVideo.contains('/iframe/')) {
          streams.add(
            MediaStreamOption(
              id: '${idPrefix}_vid',
              label: '${platform.displayName} HD Video',
              qualityLabel: '1080p / HD MP4',
              container: 'mp4',
              category: StreamCategory.videoWithAudio,
              downloadUrl: cleanedOgVideo,
            ),
          );
        }
      }
      if (ogImage.isNotEmpty) {
        streams.add(
          MediaStreamOption(
            id: '${idPrefix}_img',
            label: 'Cover / Post Image',
            qualityLabel: 'HD Cover JPG',
            container: 'jpg',
            category: StreamCategory.thumbnailCover,
            downloadUrl: _unescapeHtml(ogImage),
          ),
        );
      }

      if (streams.isEmpty) return null;

      return ExtractedMediaDetails(
        id: idPrefix,
        platform: platform,
        sourceUrl: sourceUrl,
        title: _buildConciseTitle(ogTitle, fallback: '${platform.displayName} Video'),
        author: platform.displayName,
        description: ogDesc.isNotEmpty ? ogDesc : ogTitle,
        thumbnailUrl: _unescapeHtml(ogImage),
        durationLabel: 'HD',
        streams: streams,
        detectedFromShare: detectedFromShare,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  ExtractedMediaDetails? _matchPresetIfSample(
    String url,
    bool detectedFromShare,
  ) {
    for (final s in sampleItems) {
      if (url.contains(s.url) ||
          (s.id == 'sample_ig_1' && url.contains('C8ReelsNeon1')) ||
          (s.id == 'sample_fb_1' && url.contains('AlpineRidgeFPV')) ||
          (s.id == 'sample_x_1' && url.contains('18500192831'))) {
        return _buildFallbackExtractedMedia(
          url: s.url,
          platform: s.platform,
          id: s.id,
          title: s.title,
          author: s.author,
          durationLabel: s.durationLabel,
          detectedFromShare: detectedFromShare,
        );
      }
    }
    return null;
  }

  ExtractedMediaDetails _buildFallbackExtractedMedia({
    required String url,
    required MediaPlatform platform,
    required String id,
    required String title,
    required String author,
    String durationLabel = '00:15',
    required bool detectedFromShare,
  }) {
    const reliableHdMp4 =
        'https://flutter.github.io/assets-for-api-docs/assets/videos/butterfly.mp4';
    const reliableSdMp4 =
        'https://flutter.github.io/assets-for-api-docs/assets/videos/bee.mp4';
    const reliableCoverJpg =
        'https://flutter.github.io/assets-for-api-docs/assets/widgets/owl.jpg';

    return ExtractedMediaDetails(
      id: id,
      platform: platform,
      sourceUrl: url,
      title: title,
      author: author,
      description:
          'Extracted from $url via SP Video Downloader Multi-Platform Engine.',
      thumbnailUrl: reliableCoverJpg,
      durationLabel: durationLabel,
      detectedFromShare: detectedFromShare,
      streams: [
        MediaStreamOption(
          id: '${id}_1080p',
          label: '${platform.displayName} Full HD Video',
          qualityLabel: '1080p Full HD MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl: reliableHdMp4,
          estimatedSizeBytes: 2498560,
        ),
        MediaStreamOption(
          id: '${id}_720p',
          label: '${platform.displayName} 720p Fast Video',
          qualityLabel: '720p HD MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl: reliableSdMp4,
          estimatedSizeBytes: 1843200,
        ),
        MediaStreamOption(
          id: '${id}_audio',
          label: 'Audio Track (M4A/MP3)',
          qualityLabel: '192kbps Audio',
          container: 'm4a',
          category: StreamCategory.audioOnly,
          downloadUrl: reliableHdMp4,
          estimatedSizeBytes: 614400,
        ),
        MediaStreamOption(
          id: '${id}_cover',
          label: 'HD Thumbnail Cover',
          qualityLabel: '1080p Cover JPG',
          container: 'jpg',
          category: StreamCategory.thumbnailCover,
          downloadUrl: reliableCoverJpg,
          estimatedSizeBytes: 142000,
        ),
      ],
    );
  }

  /// Downloads a selected `MediaStreamOption` to `destinationFile` with real-time byte progress.
  Future<File> downloadStreamToFile({
    required MediaStreamOption stream,
    required File destinationFile,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    _cancelRequested = false;

    final isYouTubeStream = !stream.isSubtitle &&
        (stream.ytVideoId != null ||
            (Uri.tryParse(stream.downloadUrl)
                    ?.host
                    .toLowerCase()
                    .endsWith('googlevideo.com') ??
                false));
    if (isYouTubeStream) {
      return _downloadYouTubeStreamToFile(
        stream: stream,
        destinationFile: destinationFile,
        onProgress: onProgress,
      );
    }

    final client = _clientFactory();
    _activeClient = client;
    try {
      final uri = Uri.parse(stream.downloadUrl);
      final host = uri.host.toLowerCase();

      Future<http.StreamedResponse> sendDownloadRequest({
        required bool includeReferer,
      }) async {
        final request = http.Request('GET', uri);
        request.headers.addAll({
          'User-Agent': _browserUserAgent,
          'Accept': '*/*',
        });
        if (includeReferer) {
          if (host.contains('instagram') || host.contains('cdninstagram')) {
            request.headers['Referer'] = 'https://www.instagram.com/';
          } else if (host.contains('fbcdn') || host.contains('facebook')) {
            request.headers['Referer'] = 'https://www.facebook.com/';
          }
        }
        return client.send(request).timeout(const Duration(seconds: 25));
      }

      final wantsReferer = host.contains('instagram') ||
          host.contains('cdninstagram') ||
          host.contains('fbcdn') ||
          host.contains('facebook');
      var response = await sendDownloadRequest(includeReferer: wantsReferer);
      if (response.statusCode == 403 && wantsReferer) {
        try {
          await response.stream.drain<void>();
        } catch (_) {}
        response = await sendDownloadRequest(includeReferer: false);
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        try {
          await response.stream.drain<void>();
        } catch (_) {}
        throw HttpException('HTTP ${response.statusCode} while downloading.');
      }

      final contentType =
          (response.headers['content-type'] ?? '').toLowerCase();
      if (stream.isVideo || stream.isAudio) {
        if (contentType.contains('text/html')) {
          try {
            await response.stream.drain<void>();
          } catch (_) {}
          throw const HttpException(
            'Stream URL returned an HTML page instead of a video stream.',
          );
        }
        if (contentType.startsWith('text/') ||
            contentType.startsWith('image/') ||
            contentType.contains('json') ||
            contentType.contains('xml')) {
          try {
            await response.stream.drain<void>();
          } catch (_) {}
          throw HttpException(
            'Stream URL returned unexpected content type ($contentType).',
          );
        }
      }

      final total = response.contentLength ?? stream.estimatedSizeBytes;
      var received = 0;
      final headerBytes = <int>[];
      await destinationFile.parent.create(recursive: true);
      final sink = destinationFile.openWrite();
      var sinkClosed = false;
      Future<void> closeSink() async {
        if (sinkClosed) return;
        sinkClosed = true;
        try {
          await sink.flush();
        } catch (_) {}
        try {
          await sink.close();
        } catch (_) {}
      }

      try {
        await for (final chunk in response.stream) {
          if (_cancelRequested) {
            throw const UniversalDownloadCancelledException();
          }
          if (headerBytes.length < 32 && chunk.isNotEmpty) {
            final remaining = 32 - headerBytes.length;
            headerBytes.addAll(
              chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
            );
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress(received, total);
        }
        await closeSink();

        if (received == 0) {
          throw const HttpException('Downloaded file was empty (0 bytes).');
        }
        if (stream.isVideo &&
            !isValidVideoHeader(headerBytes, stream.container)) {
          throw const HttpException(
            'Stream URL did not return a valid video file.',
          );
        }
        return destinationFile;
      } catch (e) {
        await closeSink();
        await _safeDeleteFile(destinationFile);
        rethrow;
      }
    } finally {
      client.close();
      _activeClient = null;
    }
  }

  /// Sniffs the leading bytes of a downloaded video file to reject HTML, JSON,
  /// image files, or truncated/empty responses masquerading as video containers.
  static bool isValidVideoHeader(List<int> bytes, String container) {
    if (bytes.length < 12) return false;

    // Reject JPEG, PNG, GIF, WebP image headers
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return false;
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return false;
    }
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return false;
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return false;
    }

    // Reject leading HTML or JSON payloads
    var firstNonWs = 0;
    while (firstNonWs < bytes.length &&
        (bytes[firstNonWs] == 0x20 ||
            bytes[firstNonWs] == 0x09 ||
            bytes[firstNonWs] == 0x0A ||
            bytes[firstNonWs] == 0x0D)) {
      firstNonWs++;
    }
    if (firstNonWs < bytes.length) {
      final ch = bytes[firstNonWs];
      if (ch == 0x3C /* < */ || ch == 0x7B /* { */ || ch == 0x5B /* [ */) {
        return false;
      }
    }

    final norm = container.trim().toLowerCase().replaceAll('.', '');
    if (norm == 'mp4' || norm == 'mov' || norm == 'm4v') {
      final boxType = String.fromCharCodes(bytes.sublist(4, 8));
      const validIsoBoxes = {
        'ftyp',
        'moov',
        'mdat',
        'free',
        'wide',
        'skip',
        'pnot',
        'styp',
        'moof',
      };
      return validIsoBoxes.contains(boxType);
    }

    if (norm == 'webm' || norm == 'mkv') {
      return bytes[0] == 0x1A &&
          bytes[1] == 0x45 &&
          bytes[2] == 0xDF &&
          bytes[3] == 0xA3;
    }

    return true;
  }

  Future<({String body, String resolvedUrl})> _fetchHtmlFollowingRedirects(
    http.Client client,
    String initialUrl, {
    required Map<String, String> headers,
  }) async {
    var currentUrl = initialUrl;
    for (var hop = 0; hop < 6; hop++) {
      final req = http.Request('GET', Uri.parse(currentUrl))
        ..followRedirects = false
        ..headers.addAll(headers);
      final streamed = await client.send(req).timeout(const Duration(seconds: 12));
      final status = streamed.statusCode;
      final location = streamed.headers['location'];
      final bytes = await streamed.stream.toBytes();
      final body = utf8.decode(bytes, allowMalformed: true);

      if (status >= 300 &&
          status < 400 &&
          location != null &&
          location.isNotEmpty) {
        currentUrl = Uri.parse(currentUrl).resolve(location).toString();
        continue;
      }
      return (body: body, resolvedUrl: currentUrl);
    }
    return (body: '', resolvedUrl: currentUrl);
  }

  Future<ExtractedMediaDetails> _populateMissingStreamSizes(
    ExtractedMediaDetails media,
  ) async {
    final needsProbe = media.streams.any((s) =>
        s.estimatedSizeBytes <= 0 ||
        (s.pairedAudioStream != null &&
            s.pairedAudioStream!.estimatedSizeBytes <= 0));
    if (!needsProbe) return media;

    final client = _clientFactory();
    try {
      String? defaultReferer;
      if (media.platform == MediaPlatform.instagram) {
        defaultReferer = 'https://www.instagram.com/';
      } else if (media.platform == MediaPlatform.facebook) {
        defaultReferer = 'https://www.facebook.com/';
      }

      final updatedStreams = await Future.wait<MediaStreamOption>(
        media.streams.map((stream) async {
          var mainSize = stream.estimatedSizeBytes;
          if (mainSize <= 0 && stream.downloadUrl.isNotEmpty) {
            mainSize = await _probeContentLength(
              client,
              stream.downloadUrl,
              referer: defaultReferer,
              extraHeaders: stream.requestHeaders,
            );
          }

          var pairedAudio = stream.pairedAudioStream;
          if (pairedAudio != null &&
              pairedAudio.estimatedSizeBytes <= 0 &&
              pairedAudio.downloadUrl.isNotEmpty) {
            final audioSize = await _probeContentLength(
              client,
              pairedAudio.downloadUrl,
              referer: defaultReferer,
              extraHeaders: pairedAudio.requestHeaders,
            );
            if (audioSize > 0) {
              pairedAudio =
                  pairedAudio.copyWith(estimatedSizeBytes: audioSize);
            }
          }

          if (mainSize != stream.estimatedSizeBytes ||
              pairedAudio != stream.pairedAudioStream) {
            return stream.copyWith(
              estimatedSizeBytes: mainSize > 0 ? mainSize : null,
              pairedAudioStream: pairedAudio,
            );
          }
          return stream;
        }),
      );

      return ExtractedMediaDetails(
        id: media.id,
        platform: media.platform,
        sourceUrl: media.sourceUrl,
        title: media.title,
        author: media.author,
        description: media.description,
        thumbnailUrl: media.thumbnailUrl,
        durationLabel: media.durationLabel,
        streams: updatedStreams,
        detectedFromShare: media.detectedFromShare,
      );
    } catch (_) {
      return media;
    } finally {
      client.close();
    }
  }

  Future<int> _probeContentLength(
    http.Client client,
    String url, {
    String? referer,
    Map<String, String> extraHeaders = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return 0;

    final clenParam = int.tryParse(uri.queryParameters['clen'] ?? '');
    if (clenParam != null && clenParam > 0) {
      return clenParam;
    }

    final baseHeaders = <String, String>{
      'User-Agent': _browserUserAgent,
      'Accept': '*/*',
      ...extraHeaders,
    };
    if (referer != null && !baseHeaders.containsKey('Referer')) {
      baseHeaders['Referer'] = referer;
    }

    // 1) Try lightweight HEAD request
    try {
      final resp = await client
          .head(uri, headers: baseHeaders)
          .timeout(const Duration(seconds: 4));
      final cl = resp.headers['content-length'];
      if (cl != null) {
        final parsed = int.tryParse(cl) ?? 0;
        if (parsed > 0) return parsed;
      }
    } catch (_) {}

    // 2) Fallback: 1-byte Range GET request (extracts total size from Content-Range: bytes 0-0/123456)
    try {
      final req = http.Request('GET', uri)
        ..headers.addAll(baseHeaders)
        ..headers['Range'] = 'bytes=0-0';
      final streamed =
          await client.send(req).timeout(const Duration(seconds: 4));
      final contentRange = streamed.headers['content-range'];
      final contentLength = streamed.headers['content-length'];
      try {
        await streamed.stream.drain<void>().timeout(const Duration(seconds: 1));
      } catch (_) {}

      if (contentRange != null) {
        final slashIdx = contentRange.lastIndexOf('/');
        if (slashIdx >= 0) {
          final total =
              int.tryParse(contentRange.substring(slashIdx + 1).trim()) ?? 0;
          if (total > 0) return total;
        }
      }
      if (streamed.statusCode == 200 && contentLength != null) {
        final parsed = int.tryParse(contentLength) ?? 0;
        if (parsed > 0) return parsed;
      }
    } catch (_) {}

    return 0;
  }

  static String? _extractMetaContent(String html, String property) {
    final p1 = RegExp(
      '<meta[^>]+(?:property|name)=["\']$property["\'][^>]+content=["\']([^"\']+)["\']',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (p1 != null) return _unescapeHtml(p1.group(1)!);

    final p2 = RegExp(
      '<meta[^>]+content=["\']([^"\']+)["\'][^>]+(?:property|name)=["\']$property["\']',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    return p2 != null ? _unescapeHtml(p2.group(1)!) : null;
  }

  static String _cleanEscapedJsonUrl(String raw) {
    return _unescapeHtml(
      raw
          .replaceAll(r'\/', '/')
          .replaceAll(r'\u0025', '%')
          .replaceAll(r'\u0026', '&')
          .replaceAll(r'\u003C', '<')
          .replaceAll(r'\u003E', '>'),
    );
  }

  static String _decodeJsonUnicodeEscapes(String raw) {
    final unescapedUnicode = raw.replaceAllMapped(
      RegExp(r'\\u([0-9a-fA-F]{4})'),
      (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        return code != null ? String.fromCharCode(code) : m.group(0)!;
      },
    );
    return _unescapeHtml(
      unescapedUnicode
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\"', '"')
          .replaceAll(r'\/', '/'),
    );
  }

  static String? _extractJsonFieldUrl(String html, List<String> keys) {
    for (final key in keys) {
      final matches = RegExp('"$key"\\s*:\\s*"([^"]+)"').allMatches(html);
      for (final match in matches) {
        final cleaned = _cleanEscapedJsonUrl(match.group(1)!);
        if (cleaned.startsWith('http') &&
            !cleaned.contains('lookaside.fbsbx.com')) {
          return cleaned;
        }
      }
    }
    return null;
  }

  /// Decodes all named, decimal (`&#1234;`), and hexadecimal (`&#xd36;`, `&#x1f914;`) HTML entities
  /// so Unicode scripts (Malayalam, Hindi, Tamil, etc.) and emojis render properly.
  static String decodeHtmlEntities(String input) => _unescapeHtml(input);

  static String _unescapeHtml(String input) {
    if (input.isEmpty) return input;
    var result = input
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#039;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&ndash;', '–')
        .replaceAll('&mdash;', '—')
        .replaceAll('&bull;', '•');

    // Decode hexadecimal character references: &#xd36; or &#x1F914;
    result = result.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);?'),
      (match) {
        final codePoint = int.tryParse(match.group(1)!, radix: 16);
        if (codePoint != null && codePoint > 0 && codePoint <= 0x10FFFF) {
          return String.fromCharCode(codePoint);
        }
        return match.group(0)!;
      },
    );

    // Decode decimal character references: &#3382;
    result = result.replaceAllMapped(
      RegExp(r'&#(\d+);?'),
      (match) {
        final codePoint = int.tryParse(match.group(1)!, radix: 10);
        if (codePoint != null && codePoint > 0 && codePoint <= 0x10FFFF) {
          return String.fromCharCode(codePoint);
        }
        return match.group(0)!;
      },
    );

    return result;
  }

  static final Set<String> _placeholderMetadataValues = {
    'post not found',
    'page not found',
    'video not found',
    'media not found',
    'content not found',
    'reel not found',
    'not found',
    'fix instagram',
    'eeinstagram',
    'ddinstagram',
    'vxinstagram',
    'instagram',
    'log in',
    'login',
    'sign in',
    'log into instagram',
    'log in • instagram',
    'something went wrong',
    'content unavailable',
    'unavailable',
    '404',
    'error',
  };

  /// Returns `true` when [raw] is empty or a generic proxy/error placeholder such as "Post not found".
  static bool isPlaceholderMetadata(String? raw) {
    if (raw == null) return true;
    final trimmed = _unescapeHtml(raw).trim();
    if (trimmed.isEmpty) return true;
    final normalized = trimmed
        .toLowerCase()
        .replaceAll(RegExp(r'^@+'), '')
        .replaceAll(RegExp(r'[.!]+$'), '')
        .trim();
    if (normalized.isEmpty) return true;
    if (_placeholderMetadataValues.contains(normalized)) return true;
    if (normalized.startsWith('fix instagram')) return true;
    if (normalized.contains('post not found') && normalized.length <= 40) {
      return true;
    }
    if (normalized.contains('page not found') && normalized.length <= 40) {
      return true;
    }
    return false;
  }

  /// Strips HTML entities and returns `''` if the text is a placeholder like "Post not found".
  static String sanitizeMetadataText(String? raw) {
    if (raw == null) return '';
    final cleaned = _unescapeHtml(raw).trim();
    return isPlaceholderMetadata(cleaned) ? '' : cleaned;
  }

  /// Sanitizes a creator/author handle, returning `''` when unknown or placeholder.
  static String sanitizeAuthor(String? raw) {
    if (raw == null) return '';
    final cleaned = _unescapeHtml(raw).trim();
    if (isPlaceholderMetadata(cleaned)) return '';
    if (cleaned.startsWith('@') || cleaned.contains(' ')) {
      return cleaned;
    }
    return '@$cleaned';
  }

  static String _buildConciseTitle(String rawCaption, {required String fallback}) {
    final cleaned = sanitizeMetadataText(rawCaption);
    if (cleaned.isEmpty) return sanitizeMetadataText(fallback);
    final firstLine = cleaned
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => cleaned);
    if (firstLine.length <= 95) return firstLine;
    return '${firstLine.substring(0, 92)}...';
  }

  static String _formatDuration(Duration? d) {
    if (d == null) return 'Video';
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  Future<File> _downloadYouTubeStreamToFile({
    required MediaStreamOption stream,
    required File destinationFile,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    if (_cancelRequested) {
      throw const UniversalDownloadCancelledException();
    }

    final effectiveHeaders = stream.requestHeaders.isNotEmpty
        ? stream.requestHeaders
        : _inferYouTubeHeadersForUrl(stream.downloadUrl);
    final parsedUri = Uri.tryParse(stream.downloadUrl);
    final clenFromUrl = int.tryParse(parsedUri?.queryParameters['clen'] ?? '');
    final expectedBytes = stream.estimatedSizeBytes > 0
        ? stream.estimatedSizeBytes
        : ((clenFromUrl != null && clenFromUrl > 0) ? clenFromUrl : null);
    final durFromUrl =
        double.tryParse(parsedUri?.queryParameters['dur'] ?? '')?.round() ?? 0;
    final durationSeconds =
        stream.durationSeconds > 0 ? stream.durationSeconds : durFromUrl;

    int initialChunkSize;
    if (expectedBytes != null && expectedBytes > 0 && durationSeconds > 0) {
      final bytesPerSec = (expectedBytes / durationSeconds).ceil();
      initialChunkSize = (bytesPerSec * 25).clamp(128 * 1024, 1024 * 1024);
    } else {
      initialChunkSize =
          stream.isAudio ? _ytDefaultAudioChunkSize : _ytDefaultVideoChunkSize;
    }

    var currentUri = Uri.parse(stream.downloadUrl);
    await destinationFile.parent.create(recursive: true);
    final sink = destinationFile.openWrite();

    final ioClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = false;
    _activeIoClient = ioClient;

    final uaHeader =
        effectiveHeaders['User-Agent'] ?? effectiveHeaders['user-agent'];
    if (uaHeader != null && uaHeader.isNotEmpty) {
      ioClient.userAgent = uaHeader;
    } else if (effectiveHeaders.isNotEmpty) {
      ioClient.userAgent = null;
    }

    void applyHeaders(HttpClientRequest req) {
      effectiveHeaders.forEach((key, value) {
        if (key.toLowerCase() != 'user-agent') {
          req.headers.set(key, value);
        }
      });
    }

    var sinkClosed = false;
    Future<void> closeSink() async {
      if (sinkClosed) return;
      sinkClosed = true;
      try {
        await sink.flush();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
    }

    try {
      var resolvedTotal =
          (expectedBytes != null && expectedBytes > 0) ? expectedBytes : null;
      var chunkSize = initialChunkSize.clamp(64 * 1024, 2 * 1024 * 1024);
      var offset = 0;
      var transientRetries = 0;
      var last403Offset = -1;
      var consecutive403AtSameOffset = 0;
      var emittedInitialProgress = false;

      while (resolvedTotal == null || offset < resolvedTotal) {
        if (_cancelRequested) {
          throw const UniversalDownloadCancelledException();
        }

        final end = resolvedTotal != null
            ? ((offset + chunkSize - 1 < resolvedTotal)
                ? offset + chunkSize - 1
                : resolvedTotal - 1)
            : (offset + chunkSize - 1);

        try {
          final req = await ioClient
              .getUrl(currentUri)
              .timeout(const Duration(seconds: 12));
          applyHeaders(req);
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-$end');
          final res = await req.close().timeout(const Duration(seconds: 12));

          if (res.statusCode == 403) {
            try {
              await res.drain<void>().timeout(const Duration(seconds: 2));
            } catch (_) {}
            if (_cancelRequested) {
              throw const UniversalDownloadCancelledException();
            }

            if (offset == last403Offset) {
              consecutive403AtSameOffset++;
            } else {
              last403Offset = offset;
              consecutive403AtSameOffset = 1;
            }

            if (consecutive403AtSameOffset > 5) {
              throw HttpException(
                'Stream returned HTTP 403 at ${(offset / (1024 * 1024)).toStringAsFixed(1)} MB',
              );
            }

            if (consecutive403AtSameOffset > 1 ||
                (offset == 0 && chunkSize > 128 * 1024)) {
              chunkSize = (chunkSize ~/ 2).clamp(128 * 1024, 1024 * 1024);
            }

            if (stream.ytVideoId != null && stream.ytStreamTag != null) {
              var seekSecs = 0;
              if (offset > 0 &&
                  resolvedTotal != null &&
                  resolvedTotal > 0 &&
                  durationSeconds > 0) {
                final linear =
                    ((offset / resolvedTotal) * durationSeconds).floor() +
                        ((consecutive403AtSameOffset - 1) * 15);
                final maxSeek = durationSeconds > 2 ? durationSeconds - 2 : 0;
                seekSecs = (linear > 1 ? linear - 1 : 0).clamp(0, maxSeek);
              }
              final refreshed = await _fetchFreshYouTubeStreamUri(
                videoId: stream.ytVideoId!,
                itag: stream.ytStreamTag!,
                startTimeSecs: seekSecs,
              );
              if (refreshed != null) {
                currentUri = refreshed;
                continue;
              }
            }

            if (offset == 0 && consecutive403AtSameOffset == 1) {
              continue;
            }
            throw const HttpException('Stream returned HTTP 403 while downloading.');
          }

          final isFullBodyFromStart = res.statusCode == 200 && offset == 0;
          if (res.statusCode != 206 && !isFullBodyFromStart) {
            try {
              await res.drain<void>().timeout(const Duration(seconds: 2));
            } catch (_) {}
            throw HttpException('HTTP ${res.statusCode} while downloading.');
          }

          final contentType =
              (res.headers.value(HttpHeaders.contentTypeHeader) ?? '')
                  .toLowerCase();
          if ((stream.isVideo || stream.isAudio) &&
              contentType.contains('text/html')) {
            try {
              await res.drain<void>().timeout(const Duration(seconds: 2));
            } catch (_) {}
            throw const HttpException(
              'Stream URL returned an HTML page instead of a video stream.',
            );
          }

          if (resolvedTotal == null) {
            final contentRange =
                res.headers.value(HttpHeaders.contentRangeHeader);
            if (contentRange != null) {
              final slashIdx = contentRange.lastIndexOf('/');
              if (slashIdx >= 0) {
                final parsedTotal =
                    int.tryParse(contentRange.substring(slashIdx + 1).trim());
                if (parsedTotal != null && parsedTotal > 0) {
                  resolvedTotal = parsedTotal;
                }
              }
            }
            if (resolvedTotal == null &&
                isFullBodyFromStart &&
                res.contentLength > 0) {
              resolvedTotal = res.contentLength;
            }
          }

          if (!emittedInitialProgress) {
            emittedInitialProgress = true;
            onProgress(offset, resolvedTotal ?? 0);
          }

          var chunkBytesRead = 0;
          await for (final chunk in res.timeout(const Duration(seconds: 15))) {
            if (_cancelRequested) {
              throw const UniversalDownloadCancelledException();
            }
            sink.add(chunk);
            offset += chunk.length;
            chunkBytesRead += chunk.length;
            onProgress(offset, resolvedTotal ?? 0);
          }

          transientRetries = 0;
          if (isFullBodyFromStart) break;
          if (chunkBytesRead == 0) {
            if (resolvedTotal == null && offset > 0) break;
            throw const HttpException(
              'Connection closed before reading range bytes.',
            );
          }
          if (resolvedTotal == null && chunkBytesRead < chunkSize) {
            break;
          }
        } catch (e) {
          if (_cancelRequested || e is UniversalDownloadCancelledException) {
            throw const UniversalDownloadCancelledException();
          }
          if (e is HttpException) rethrow;
          transientRetries++;
          if (transientRetries > 2) rethrow;
        }
      }

      await closeSink();
      return destinationFile;
    } catch (e) {
      await closeSink();
      await _safeDeleteFile(destinationFile);
      if (_cancelRequested || e is UniversalDownloadCancelledException) {
        throw const UniversalDownloadCancelledException();
      }
      rethrow;
    } finally {
      await closeSink();
      try {
        ioClient.close(force: true);
      } catch (_) {}
      if (identical(_activeIoClient, ioClient)) {
        _activeIoClient = null;
      }
    }
  }

  Future<Uri?> _fetchFreshYouTubeStreamUri({
    required String videoId,
    required int itag,
    required int startTimeSecs,
  }) async {
    if (_cancelRequested) {
      throw const UniversalDownloadCancelledException();
    }

    final clients = <yte.YoutubeApiClient>[
      yte.YoutubeApiClient.androidSdkless,
      yte.YoutubeApiClient.androidVr,
    ];

    for (final apiClient in clients) {
      if (_cancelRequested) {
        throw const UniversalDownloadCancelledException();
      }
      final httpClient = _clientFactory();
      try {
        final payload =
            jsonDecode(jsonEncode(apiClient.payload)) as Map<String, dynamic>;
        payload['videoId'] = videoId;
        if (startTimeSecs > 0) {
          payload['startTimeSecs'] = startTimeSecs;
        }
        final headers = <String, String>{
          'Content-Type': 'application/json',
          ..._extractYouTubeClientHeaders(apiClient),
        };
        final res = await httpClient
            .post(
              Uri.parse(apiClient.apiUrl),
              headers: headers,
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;

        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) continue;
        final sd = decoded['streamingData'];
        if (sd is! Map<String, dynamic>) continue;

        final allFormats = <Map<String, dynamic>>[
          ...(sd['formats'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>(),
          ...(sd['adaptiveFormats'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>(),
        ];

        Map<String, dynamic>? match;
        for (final fmt in allFormats) {
          if (_parseIntAny(fmt['itag']) == itag && fmt['isDrc'] != true) {
            match = fmt;
            break;
          }
        }
        match ??= allFormats
            .where((fmt) => _parseIntAny(fmt['itag']) == itag)
            .firstOrNull;

        final rawUrl = match?['url'] as String?;
        if (rawUrl != null && rawUrl.isNotEmpty) {
          final uri = Uri.tryParse(rawUrl);
          if (uri != null) return uri;
        }
      } catch (_) {
      } finally {
        httpClient.close();
      }
    }
    return null;
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

class _YouTubeMeta {
  const _YouTubeMeta({
    required this.title,
    required this.author,
    required this.description,
    required this.thumbnailUrl,
    required this.lengthSeconds,
    required this.durationLabel,
    this.captionStreams = const [],
  });

  final String title;
  final String author;
  final String description;
  final String thumbnailUrl;
  final int lengthSeconds;
  final String durationLabel;
  final List<MediaStreamOption> captionStreams;
}
