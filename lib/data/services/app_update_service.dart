import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

enum AppUpdateSource { playStore, githubRelease }

@immutable
class AppVersionInfo {
  const AppVersionInfo({
    required this.appName,
    required this.packageName,
    required this.version,
    required this.buildNumber,
  });

  final String appName;
  final String packageName;
  final String version;
  final String buildNumber;

  String get displayLabel => 'v$version (Build $buildNumber)';

  static const AppVersionInfo fallback = AppVersionInfo(
    appName: 'SP Video Downloader',
    packageName: 'dev.sivaprasadnk.universal_video_downloader_mobile',
    version: '1.0.6',
    buildNumber: '9',
  );
}

@immutable
class AppUpdateCandidate {
  const AppUpdateCandidate({
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.source,
    this.supportsImmediatePlayUpdate = false,
    this.supportsFlexiblePlayUpdate = false,
  });

  final String latestVersion;
  final int latestBuildNumber;
  final String downloadUrl;
  final String releaseNotes;
  final AppUpdateSource source;
  final bool supportsImmediatePlayUpdate;
  final bool supportsFlexiblePlayUpdate;
}

class AppUpdateService {
  AppUpdateService({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const String _githubReleasesApi =
      'https://api.github.com/repos/sivaprasadnk/sp-video-downloader/releases/latest';
  static const String _fallbackDownloadPage =
      'https://github.com/sivaprasadnk/sp-video-downloader/releases';

  Future<AppVersionInfo> getCurrentVersionInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return AppVersionInfo(
        appName: info.appName.isNotEmpty
            ? info.appName
            : AppVersionInfo.fallback.appName,
        packageName: info.packageName.isNotEmpty
            ? info.packageName
            : AppVersionInfo.fallback.packageName,
        version: info.version.isNotEmpty
            ? info.version
            : AppVersionInfo.fallback.version,
        buildNumber: info.buildNumber.isNotEmpty
            ? info.buildNumber
            : AppVersionInfo.fallback.buildNumber,
      );
    } catch (_) {
      return AppVersionInfo.fallback;
    }
  }

  Future<AppUpdateCandidate?> checkForUpdate({
    required AppVersionInfo current,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final playInfo = await InAppUpdate.checkForUpdate().timeout(
          const Duration(seconds: 5),
        );
        if (playInfo.updateAvailability == UpdateAvailability.updateAvailable) {
          final code = playInfo.availableVersionCode ?? 0;
          return AppUpdateCandidate(
            latestVersion: code > 0 ? '1.0.$code' : 'New Release',
            latestBuildNumber: code,
            downloadUrl:
                'https://play.google.com/store/apps/details?id=${current.packageName}',
            releaseNotes:
                'A newer version of SP Video Downloader is available on Google Play.',
            source: AppUpdateSource.playStore,
            supportsImmediatePlayUpdate: playInfo.immediateUpdateAllowed,
            supportsFlexiblePlayUpdate: playInfo.flexibleUpdateAllowed,
          );
        }
      } catch (_) {
        // Fall back to GitHub Releases check when side-loaded or Play Store unavailable.
      }
    }

    try {
      final response = await _http
          .get(
            Uri.parse(_githubReleasesApi),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'UniversalVideoDownloaderMobile/1.0.6',
            },
          )
          .timeout(const Duration(seconds: 7));

      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) return null;

      final rawTag = (data['tag_name'] as String?) ?? '';
      final lowerTag = rawTag.toLowerCase();
      if (!lowerTag.contains('universal') &&
          !lowerTag.contains('sp-video') &&
          !lowerTag.contains('video_saver') &&
          !rawTag.startsWith('v')) {
        return null;
      }

      final cleanVersion = rawTag
          .replaceAll(RegExp(r'^[^0-9]*'), '')
          .split('+')
          .first
          .trim();
      if (cleanVersion.isEmpty) return null;

      if (!_isRemoteVersionNewer(cleanVersion, current.version)) {
        return null;
      }

      String downloadUrl =
          (data['html_url'] as String?) ?? _fallbackDownloadPage;
      final assets = data['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is Map<String, dynamic>) {
            final name = ((asset['name'] as String?) ?? '').toLowerCase();
            final browserUrl = asset['browser_download_url'] as String?;
            if (browserUrl != null &&
                name.endsWith('.apk') &&
                (name.contains('universal') ||
                    name.contains('sp-video') ||
                    name.contains('video_saver'))) {
              downloadUrl = browserUrl;
              break;
            }
          }
        }
      }

      return AppUpdateCandidate(
        latestVersion: cleanVersion,
        latestBuildNumber: (int.tryParse(current.buildNumber) ?? 1) + 1,
        downloadUrl: downloadUrl,
        releaseNotes:
            ((data['body'] as String?)?.trim().isNotEmpty ?? false)
                ? (data['body'] as String).trim()
                : 'Performance improvements and updated multi-platform media extraction.',
        source: AppUpdateSource.githubRelease,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> triggerUpdateDownload(AppUpdateCandidate candidate) async {
    if (!kIsWeb &&
        Platform.isAndroid &&
        candidate.source == AppUpdateSource.playStore) {
      try {
        if (candidate.supportsImmediatePlayUpdate) {
          await InAppUpdate.performImmediateUpdate();
          return true;
        }
        if (candidate.supportsFlexiblePlayUpdate) {
          await InAppUpdate.startFlexibleUpdate();
          await InAppUpdate.completeFlexibleUpdate();
          return true;
        }
      } catch (_) {
        // Fall through to external link launch.
      }
    }

    final uri = Uri.tryParse(candidate.downloadUrl);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<bool> openPlayStoreReview({
    required AppVersionInfo current,
  }) async {
    final pkg = current.packageName.isNotEmpty
        ? current.packageName
        : AppVersionInfo.fallback.packageName;

    if (!kIsWeb && Platform.isAndroid) {
      final marketUri = Uri.parse('market://details?id=$pkg');
      try {
        final launchedMarket = await launchUrl(
          marketUri,
          mode: LaunchMode.externalApplication,
        );
        if (launchedMarket) return true;
      } catch (_) {
        // Fall through to HTTPS Play Store URL.
      }
    }

    final webPlayUri = Uri.parse(
      'https://play.google.com/store/apps/details?id=$pkg&showAllReviews=true',
    );
    try {
      return await launchUrl(webPlayUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  bool _isRemoteVersionNewer(String remote, String local) {
    final rParts = remote
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final lParts = local
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();

    final maxLen =
        rParts.length > lParts.length ? rParts.length : lParts.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }
    return false;
  }
}
