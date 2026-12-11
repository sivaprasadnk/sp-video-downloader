import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:universal_video_downloader_mobile/data/services/app_update_service.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_extractor_service.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_storage_service.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/main.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';
import 'package:universal_video_downloader_mobile/ui/views/media_preview_dialog.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yte;

class _FakeAppUpdateService extends AppUpdateService {
  AppUpdateCandidate? candidateToReturn;
  int openReviewCalls = 0;
  bool openReviewResult = true;

  @override
  Future<AppVersionInfo> getCurrentVersionInfo() async {
    return AppVersionInfo.fallback;
  }

  @override
  Future<AppUpdateCandidate?> checkForUpdate({
    required AppVersionInfo current,
  }) async {
    return candidateToReturn;
  }

  @override
  Future<bool> openPlayStoreReview({
    required AppVersionInfo current,
  }) async {
    openReviewCalls++;
    return openReviewResult;
  }
}

class _FakeUniversalStorageService extends UniversalStorageService {
  _FakeUniversalStorageService(this._records);

  final List<SavedUniversalMediaRecord> _records;
  final List<({SavedUniversalMediaRecord record, bool includeCaption, String? shareText})>
      shareCalls = [];
  WhatsAppStatusFolderSnapshot whatsappSnapshot =
      const WhatsAppStatusFolderSnapshot(
    hasAccess: true,
    requiresSafGrant: false,
    items: [],
  );
  final List<String> requestedWhatsAppVariants = [];
  List<WhatsAppStatusMediaItem>? itemsOnGrant;
  final Map<String, String> videoThumbnailsByVideoPath = {};
  final List<String> generatedThumbRequests = [];
  final List<WhatsAppStatusMediaItem> savedWhatsAppItems = [];
  final List<WhatsAppStatusMediaItem> sharedWhatsAppItems = [];
  StudioPreferences persistedPrefs = const StudioPreferences();
  List<RecentExtractionRecord> persistedHistory = [];
  bool fakeIsWifiConnected = true;

  @override
  Future<Directory> getTempWorkDirectory() async => Directory.systemTemp;

  @override
  Future<StudioPreferences> loadPreferences() async => persistedPrefs;

  @override
  Future<void> savePreferences(StudioPreferences prefs) async {
    persistedPrefs = prefs;
  }

  @override
  Future<List<RecentExtractionRecord>> loadExtractionHistory() async =>
      List.of(persistedHistory);

  @override
  Future<void> saveExtractionHistory(
    List<RecentExtractionRecord> history,
  ) async {
    persistedHistory = List.of(history);
  }

  @override
  Future<bool> isWifiConnected() async => fakeIsWifiConnected;

  @override
  Future<List<SavedUniversalMediaRecord>> loadSavedRecords() async =>
      List.of(_records);

  @override
  Future<List<SavedUniversalMediaRecord>> deleteRecordsBatch(
    Set<String> recordIds,
  ) async {
    _records.removeWhere((r) => recordIds.contains(r.id));
    return List.of(_records);
  }

  @override
  Future<List<SavedUniversalMediaRecord>> toggleRecordFavorite(
    String recordId,
  ) async {
    for (var i = 0; i < _records.length; i++) {
      if (_records[i].id == recordId) {
        _records[i] = _records[i].copyWith(isFavorite: !_records[i].isFavorite);
      }
    }
    return List.of(_records);
  }

  @override
  Future<List<SavedUniversalMediaRecord>> renameRecord(
    String recordId,
    String newTitle,
  ) async {
    for (var i = 0; i < _records.length; i++) {
      if (_records[i].id == recordId) {
        _records[i] = _records[i].copyWith(title: newTitle.trim());
      }
    }
    return List.of(_records);
  }

  @override
  Future<List<SavedUniversalMediaRecord>> setRecordsVaulted(
    Set<String> recordIds, {
    required bool toVault,
  }) async {
    for (var i = 0; i < _records.length; i++) {
      if (recordIds.contains(_records[i].id)) {
        _records[i] = _records[i].copyWith(
          isVaulted: toVault,
          savedToGallery: toVault ? false : _records[i].savedToGallery,
        );
      }
    }
    return List.of(_records);
  }

  @override
  Future<SavedUniversalMediaRecord?> extractAudioFromSavedVideo(
    SavedUniversalMediaRecord videoRecord,
  ) async {
    final created = SavedUniversalMediaRecord(
      id: '${videoRecord.id}_aud',
      platform: videoRecord.platform,
      title: '${videoRecord.title} (Audio)',
      author: videoRecord.author,
      qualityLabel: 'Extracted HQ M4A',
      container: 'M4A',
      filePath: '${videoRecord.filePath}.m4a',
      thumbnailUrl: videoRecord.thumbnailUrl,
      savedAt: DateTime(2026, 12, 10),
      sizeBytes: 512000,
      savedToGallery: false,
      sourceUrl: videoRecord.sourceUrl,
      caption: videoRecord.caption,
      isVaulted: videoRecord.isVaulted,
    );
    _records.insert(0, created);
    return created;
  }

  @override
  Future<SavedUniversalMediaRecord?> trimSavedVideoClip(
    SavedUniversalMediaRecord videoRecord, {
    required int startMs,
    required int endMs,
    String? clipSuffix,
    bool saveToGallery = true,
  }) async {
    final durSec = ((endMs - startMs) / 1000).round();
    final suffix = clipSuffix ?? 'Clip ${durSec}s';
    final created = SavedUniversalMediaRecord(
      id: '${videoRecord.id}_trim_${startMs}_$endMs',
      platform: videoRecord.platform,
      title: '${videoRecord.title} ($suffix)',
      author: videoRecord.author,
      qualityLabel: '$suffix • ${videoRecord.container}',
      container: videoRecord.container,
      filePath: '${videoRecord.filePath}_trim.mp4',
      thumbnailUrl: videoRecord.thumbnailUrl,
      savedAt: DateTime(2026, 12, 10),
      sizeBytes: 1024000,
      savedToGallery: saveToGallery,
      sourceUrl: videoRecord.sourceUrl,
      caption: videoRecord.caption,
      isVaulted: videoRecord.isVaulted,
    );
    _records.insert(0, created);
    return created;
  }

  @override
  Future<int> getLocalVideoDurationMs(String videoPath) async => 65000;

  @override
  Future<void> shareSavedRecord(
    SavedUniversalMediaRecord record, {
    bool includeCaption = true,
  }) async {
    shareCalls.add((
      record: record,
      includeCaption: includeCaption,
      shareText: UniversalStorageService.buildShareText(
        record,
        includeCaption: includeCaption,
      ),
    ));
  }

  @override
  Future<WhatsAppStatusFolderSnapshot> getWhatsAppStatuses() async =>
      whatsappSnapshot;

  @override
  Future<bool> requestWhatsAppStatusAccess({
    String variant = 'auto',
  }) async {
    requestedWhatsAppVariants.add(variant);
    whatsappSnapshot = WhatsAppStatusFolderSnapshot(
      hasAccess: true,
      requiresSafGrant: false,
      items: itemsOnGrant ?? whatsappSnapshot.items,
    );
    return true;
  }

  @override
  Future<String?> generateVideoThumbnail(String videoPath) async {
    generatedThumbRequests.add(videoPath);
    return videoThumbnailsByVideoPath[videoPath];
  }

  @override
  Future<SavedUniversalMediaRecord> saveWhatsAppStatusItem(
    WhatsAppStatusMediaItem statusItem,
  ) async {
    savedWhatsAppItems.add(statusItem);
    final thumb = statusItem.thumbnailPath.isNotEmpty
        ? statusItem.thumbnailPath
        : (videoThumbnailsByVideoPath[statusItem.filePath] ?? '');
    final rec = SavedUniversalMediaRecord(
      id: '${statusItem.id}_12345',
      platform: MediaPlatform.whatsapp,
      title: statusItem.displayTitle,
      author: '@${statusItem.sourceApp}',
      qualityLabel: statusItem.qualityLabel,
      container: statusItem.container,
      filePath: statusItem.filePath,
      thumbnailUrl: thumb,
      savedAt: DateTime(2026, 11, 29),
      sizeBytes: statusItem.sizeBytes,
      savedToGallery: true,
      sourceUrl: '',
      caption: '',
    );
    _records.insert(0, rec);
    return rec;
  }

  @override
  Future<void> shareWhatsAppStatusItem(WhatsAppStatusMediaItem item) async {
    sharedWhatsAppItems.add(item);
  }

  @override
  Future<SavedUniversalMediaRecord> persistDownloadedFile({
    required File tempFile,
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    bool saveToGallery = true,
  }) async {
    final rec = SavedUniversalMediaRecord(
      id: 'saved_${media.id}_${stream.id}',
      platform: media.platform,
      title: media.title,
      author: media.author,
      qualityLabel: stream.qualityLabel,
      container: stream.container.toUpperCase(),
      filePath: tempFile.path,
      thumbnailUrl: media.thumbnailUrl,
      savedAt: DateTime(2026, 11, 29),
      sizeBytes: 1048576,
      savedToGallery: saveToGallery,
      sourceUrl: media.sourceUrl,
      caption: media.description,
    );
    _records.insert(0, rec);
    return rec;
  }
}

class _FailingDownloadExtractorService extends UniversalExtractorService {
  final Map<String, int> attemptsByStreamId = {};

  @override
  Future<File> downloadStreamToFile({
    required MediaStreamOption stream,
    required File destinationFile,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    attemptsByStreamId[stream.id] = (attemptsByStreamId[stream.id] ?? 0) + 1;
    throw const HttpException(
      'Stream URL returned an HTML page instead of a video stream.',
    );
  }
}

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  group('UniversalExtractorService URL & Platform Detection tests', () {
    test('extracts clean URLs from shared text and identifies platforms', () {
      final ytShared =
          'Watch this awesome 4K video! https://youtu.be/aqz-KE-bpKQ?si=1234';
      final extractedYt =
          UniversalExtractorService.extractUrlFromSharedText(ytShared);
      expect(extractedYt, 'https://youtu.be/aqz-KE-bpKQ?si=1234');
      expect(
        UniversalExtractorService.detectPlatform(ytShared),
        MediaPlatform.youtube,
      );

      expect(
        UniversalExtractorService.detectPlatform(
          'Check out this Reel https://www.instagram.com/reel/C8ReelsNeon1/',
        ),
        MediaPlatform.instagram,
      );

      expect(
        UniversalExtractorService.detectPlatform(
          'https://fb.watch/AlpineRidgeFPV/',
        ),
        MediaPlatform.facebook,
      );

      expect(
        UniversalExtractorService.detectPlatform(
          'https://x.com/space_station/status/18500192831',
        ),
        MediaPlatform.twitterX,
      );

      expect(
        UniversalExtractorService.detectPlatform(
          'https://www.tiktok.com/@user/video/123456',
        ),
        MediaPlatform.tiktok,
      );

      final decoded = UniversalExtractorService.decodeHtmlEntities(
        'Gokul V K on Instagram: &quot;&#xd36;&#xd2c;&#xd30;&#xd3f;&#xd2e;&#xd32; &#x1f914;&#x1f64f;&quot;',
      );
      expect(decoded, 'Gokul V K on Instagram: "ശബരിമല 🤔🙏"');
    });

    test(
        'extractUrlFromSharedText returns null for non-URLs and cleans valid URLs',
        () {
      expect(UniversalExtractorService.extractUrlFromSharedText(''), isNull);
      expect(UniversalExtractorService.extractUrlFromSharedText('   '), isNull);
      expect(
        UniversalExtractorService.extractUrlFromSharedText('hello world'),
        isNull,
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText('https://'),
        isNull,
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText('https://.'),
        isNull,
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText('https://notadomain'),
        isNull,
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText(
          'spvideosaver://open?url=not-a-url',
        ),
        isNull,
      );

      expect(
        UniversalExtractorService.extractUrlFromSharedText(
          'https://youtu.be/aqz-KE-bpKQ?si=1234',
        ),
        'https://youtu.be/aqz-KE-bpKQ?si=1234',
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText(
          'http://localhost:8080/video.mp4',
        ),
        'http://localhost:8080/video.mp4',
      );
      expect(
        UniversalExtractorService.extractUrlFromSharedText(
          'spvideosaver://open?url=https://youtu.be/aqz-KE-bpKQ',
        ),
        'https://youtu.be/aqz-KE-bpKQ',
      );
    });

    test(
        'never returns placeholder owl/butterfly media when Instagram extraction fails',
        () async {
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient(
          (request) async => http.Response('Service Unavailable', 503),
        ),
      );

      await expectLater(
        () => extractor.extractMedia(
          'https://www.instagram.com/reel/DgNrVmJNgqk/',
          detectedFromShare: true,
        ),
        throwsA(isA<SocketException>()),
      );
    });

    test(
        'handleIncomingSharedLink retries transient failure and resolves real Instagram stream',
        () async {
      var attempt = 0;
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('eeinstagram.com/reel/DgNrVmJNgqk/')) {
            attempt++;
            if (attempt == 1) {
              throw const SocketException('Background network thaw');
            }
            return http.Response(
              '<meta property="twitter:title" content="@real_creator">'
              '<meta property="og:description" content="Actual Shared Reel">',
              200,
            );
          }
          if (url.contains('eeinstagram.com/videos/DgNrVmJNgqk/1')) {
            if (attempt <= 1) {
              throw const SocketException('Background network thaw');
            }
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://cdn.example.com/real_reel.mp4',
                'x-video-width': '1080',
                'x-video-height': '1920',
              },
            );
          }
          if (url.contains('eeinstagram.com/images/DgNrVmJNgqk/1')) {
            if (attempt <= 1) {
              throw const SocketException('Background network thaw');
            }
            return http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.com/real_cover.jpg'},
            );
          }
          return http.Response('', 500);
        }),
      );

      final vm = UniversalDownloaderViewModel(
        extractorService: extractor,
        updateService: _FakeAppUpdateService(),
        shareRetryDelay: Duration.zero,
      );

      await vm.handleIncomingSharedLink(
        'https://www.instagram.com/reel/DgNrVmJNgqk/?igsh=abc',
      );

      expect(vm.errorMessage, isNull);
      expect(vm.currentMedia, isNotNull);
      expect(vm.currentMedia!.author, '@real_creator');
      expect(vm.currentMedia!.thumbnailUrl, 'https://cdn.example.com/real_cover.jpg');
      expect(
        vm.currentMedia!.videoStreams.first.downloadUrl,
        'https://cdn.example.com/real_reel.mp4',
      );
      expect(attempt, greaterThanOrEqualTo(2));
    });

    testWidgets(
        'hides Post not found title, author, and caption when metadata is unavailable',
        (WidgetTester tester) async {
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('eeinstagram.com/reel/MissingMeta1/')) {
            return http.Response(
              '<meta name="twitter:title" content="Post not found"/>'
              '<meta property="og:description" content="Post not found"/>',
              200,
            );
          }
          if (url.contains('eeinstagram.com/videos/MissingMeta1/1')) {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://cdn.example.com/reel.mp4',
                'x-video-width': '1080',
                'x-video-height': '1920',
              },
            );
          }
          if (url.contains('eeinstagram.com/images/MissingMeta1/1')) {
            return http.Response('', 404);
          }
          return http.Response('', 500);
        }),
      );

      final vm = UniversalDownloaderViewModel(
        extractorService: extractor,
        updateService: _FakeAppUpdateService(),
      );
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.handleIncomingSharedLink(
        'https://www.instagram.com/reel/MissingMeta1/',
      );
      await tester.pumpAndSettle();

      expect(find.text('INSTAGRAM'), findsOneWidget);
      expect(find.text('1080x1920 HD MP4'), findsWidgets);
      expect(find.textContaining('Post not found'), findsNothing);
      expect(find.text('Caption / Description'), findsNothing);
      expect(find.text('@instagram'), findsNothing);
    });
  });

  testWidgets(
      'UniversalVideoDownloaderApp detects shared link and displays streams',
      (WidgetTester tester) async {
    final vm = UniversalDownloaderViewModel(
      updateService: _FakeAppUpdateService(),
    );
    await tester.pumpWidget(
      UniversalVideoDownloaderApp(
        viewModel: vm,
        enableLaunchSideEffects: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SP Video Downloader'), findsOneWidget);
    expect(find.text('Quick Test Presets'), findsNothing);

    await vm.handleIncomingSharedLink(
      'Check out this Facebook video https://fb.watch/AlpineRidgeFPV/',
    );
    await tester.pumpAndSettle();

    expect(find.text('DETECTED VIA SHARE'), findsOneWidget);
    expect(find.text('FACEBOOK'), findsOneWidget);
  });

  group('Studio UI responsiveness, Drawer & Updates on compact 360x780 viewport',
      () {
    void useCompactViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    testWidgets(
        'renders full app name without presets, live platform badge, and tabs without overflow',
        (WidgetTester tester) async {
      useCompactViewport(tester);
      final vm = UniversalDownloaderViewModel(
        updateService: _FakeAppUpdateService(),
      );
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SP Video Downloader'), findsOneWidget);
      expect(find.text('Quick Test Presets'), findsNothing);

      // Type a YouTube URL and verify live platform badge updates
      await tester.enterText(
        find.byKey(const ValueKey('url_input_field')),
        'https://www.youtube.com/watch?v=aqz-KE-bpKQ',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live_platform_badge')), findsOneWidget);
      expect(find.text('YouTube'), findsWidgets);

      // Extract sample Facebook stream and verify card & share prompt render without overflow
      await vm.handleIncomingSharedLink('https://fb.watch/AlpineRidgeFPV/');
      await tester.pumpAndSettle();
      expect(find.text('FACEBOOK'), findsOneWidget);
      expect(find.text('DETECTED VIA SHARE'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('shared_dialog_no_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shared_dialog_close_btn')));
      await tester.pumpAndSettle();

      // Switch to Saved Library tab and verify empty state & CTA
      await tester.tap(find.text('Saved Library'));
      await tester.pumpAndSettle();
      expect(find.text('No Downloaded Files Yet'), findsOneWidget);
      expect(find.text('Go to Detect & Download'), findsOneWidget);

      await tester.tap(find.text('Go to Detect & Download'));
      await tester.pumpAndSettle();
      expect(find.text('Universal Video / Audio Link'), findsOneWidget);
    });

    testWidgets(
        'drawer shows menu items, pinned version, theme toggle, settings sheet, and update check',
        (WidgetTester tester) async {
      useCompactViewport(tester);
      final fakeUpdates = _FakeAppUpdateService();
      final vm = UniversalDownloaderViewModel(updateService: fakeUpdates);
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      // Open Drawer from leading AppBar menu button
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();

      // Version is pinned at bottom of Drawer
      expect(find.byKey(const ValueKey('drawer_version_label')), findsOneWidget);
      expect(find.text('v1.0.6 (Build 9)'), findsOneWidget);

      // Toggle Appearance in Drawer
      expect(vm.isDarkMode, isTrue);
      final themeTile = find.byKey(const ValueKey('drawer_theme_tile'));
      await tester.ensureVisible(themeTile);
      await tester.pumpAndSettle();
      await tester.tap(themeTile);
      await tester.pumpAndSettle();
      expect(vm.isDarkMode, isFalse);

      // Check for Updates (up-to-date path closes drawer and shows SnackBar)
      final updateTile = find.byKey(const ValueKey('drawer_update_tile'));
      await tester.ensureVisible(updateTile);
      await tester.pumpAndSettle();
      await tester.tap(updateTile);
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text('You are on the latest version (v1.0.6 (Build 9)).'),
        findsOneWidget,
      );

      // Re-open Drawer and verify updated subtitle
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('You are up to date (v1.0.6 (Build 9))'),
        findsOneWidget,
      );

      // Check for Updates (update available dialog path closes drawer and shows dialog)
      fakeUpdates.candidateToReturn = const AppUpdateCandidate(
        latestVersion: '1.1.0',
        latestBuildNumber: 2,
        downloadUrl: 'https://github.com/sivaprasadnk/portfolio_webapp/releases',
        releaseNotes: 'Improved drawer navigation and faster stream parsing.',
        source: AppUpdateSource.githubRelease,
      );
      await tester.ensureVisible(updateTile);
      await tester.pumpAndSettle();
      await tester.tap(updateTile);
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.byKey(const ValueKey('update_available_dialog')), findsOneWidget);
      expect(find.text('Update Available (v1.1.0)'), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      // Re-open Drawer and open Settings Sheet (when enabled in drawer)
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();
      final settingsTile = find.byKey(const ValueKey('drawer_settings_tile'));
      if (settingsTile.evaluate().isNotEmpty) {
        await tester.tap(settingsTile);
        await tester.pumpAndSettle();

        expect(find.text('Share-to-App & Detection Settings'), findsOneWidget);
        expect(find.text('Material 3 Appearance'), findsOneWidget);

        final darkOption = find.byKey(const ValueKey('settings_theme_dark'));
        await tester.ensureVisible(darkOption);
        await tester.pumpAndSettle();
        await tester.tap(darkOption);
        await tester.pumpAndSettle();
        expect(vm.isDarkMode, isTrue);

        final switches = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Switch),
        );
        expect(switches, findsNWidgets(4));

        await tester.ensureVisible(switches.at(0));
        await tester.pumpAndSettle();
        await tester.tap(switches.at(0));
        await tester.pumpAndSettle();
        expect(vm.autoDownloadOnShare, isTrue);

        await tester.ensureVisible(switches.at(1));
        await tester.pumpAndSettle();
        await tester.tap(switches.at(1));
        await tester.pumpAndSettle();
        expect(vm.autoDetectClipboard, isFalse);

        await tester.ensureVisible(switches.at(2));
        await tester.pumpAndSettle();
        await tester.tap(switches.at(2));
        await tester.pumpAndSettle();
        expect(vm.autoSaveToGallery, isFalse);

        await tester.ensureVisible(switches.at(3));
        await tester.pumpAndSettle();
        await tester.tap(switches.at(3));
        await tester.pumpAndSettle();
        expect(vm.wifiOnlyDownloads, isTrue);
      }
    });
  });

  group('Paste button clipboard URL validation', () {
    void mockClipboard(WidgetTester tester, String? Function() readClipboard) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            final value = readClipboard();
            return value == null ? null : <String, dynamic>{'text': value};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
    }

    testWidgets(
        'shows SnackBar alert only without pasting or showing UI error when clipboard has non-URL text',
        (WidgetTester tester) async {
      String? clipboardText = 'not a url at all';
      mockClipboard(tester, () => clipboardText);

      final vm = UniversalDownloaderViewModel(
        updateService: _FakeAppUpdateService(),
      );
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      final urlFieldFinder = find.byKey(const ValueKey('url_input_field'));
      final pasteButtonFinder = find.text('Paste');

      // Case 1: Empty field stays empty
      await tester.ensureVisible(pasteButtonFinder);
      await tester.tap(pasteButtonFinder);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(urlFieldFinder).controller?.text,
        isEmpty,
      );
      expect(vm.errorMessage, isNull);
      expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text('Clipboard does not contain a valid URL.'),
        findsOneWidget,
      );

      // Case 2: Pre-populated field stays unchanged
      const existingText = 'https://existing.example.com/video';
      await tester.enterText(urlFieldFinder, existingText);
      await tester.pumpAndSettle();

      await tester.ensureVisible(pasteButtonFinder);
      await tester.tap(pasteButtonFinder);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(urlFieldFinder).controller?.text,
        existingText,
      );
      expect(vm.errorMessage, isNull);
      expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
      expect(
        find.text('Clipboard does not contain a valid URL.'),
        findsOneWidget,
      );
    });

    testWidgets(
        'shows SnackBar alert without modifying TextField or errorMessage when clipboard is empty',
        (WidgetTester tester) async {
      mockClipboard(tester, () => null);

      final vm = UniversalDownloaderViewModel(
        updateService: _FakeAppUpdateService(),
      );
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      final urlFieldFinder = find.byKey(const ValueKey('url_input_field'));
      await tester.ensureVisible(find.text('Paste'));
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(urlFieldFinder).controller?.text,
        isEmpty,
      );
      expect(vm.errorMessage, isNull);
      expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
      expect(
        find.text('Clipboard does not contain a valid URL.'),
        findsOneWidget,
      );
    });

    testWidgets(
        'pastes cleaned URL into TextField and extracts media when clipboard contains a valid URL',
        (WidgetTester tester) async {
      mockClipboard(
        tester,
        () => 'Check out https://fb.watch/AlpineRidgeFPV/',
      );

      final vm = UniversalDownloaderViewModel(
        updateService: _FakeAppUpdateService(),
      );
      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      final urlFieldFinder = find.byKey(const ValueKey('url_input_field'));
      await tester.ensureVisible(find.text('Paste'));
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(urlFieldFinder).controller?.text,
        'https://fb.watch/AlpineRidgeFPV/',
      );
      expect(vm.errorMessage, isNull);
      expect(find.text('FACEBOOK'), findsOneWidget);
    });
  });

  group('Saved Library tile layout', () {
    testWidgets(
        'stacks platform badge on top right and shows complete subtitle without truncation on compact 360x780 viewport',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final sampleRecord = SavedUniversalMediaRecord(
        id: 'rec_1',
        platform: MediaPlatform.instagram,
        title: "Must Try Kochi's Trending Roasted Cashew Shake",
        author: '@kochi_food',
        qualityLabel: '720x1280 HD MP4',
        container: 'mp4',
        filePath: '/tmp/sample.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 11, 29),
        sizeBytes: 3460300,
        savedToGallery: true,
        sourceUrl: 'https://www.instagram.com/reel/abc/',
      );

      final vm = UniversalDownloaderViewModel(
        storageService: _FakeUniversalStorageService([sampleRecord]),
        updateService: _FakeAppUpdateService(),
      );
      await tester.runAsync(() => vm.initialize(onSharedLinkReceived: (_) {}));

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Saved Library'));
      await tester.pumpAndSettle();

      final badgeFinder = find.byKey(const ValueKey('saved_record_platform_rec_1'));
      expect(badgeFinder, findsOneWidget);
      expect(
        find.descendant(of: badgeFinder, matching: find.text('Instagram')),
        findsOneWidget,
      );

      final subtitleFinder =
          find.byKey(const ValueKey('saved_record_subtitle_rec_1'));
      expect(subtitleFinder, findsOneWidget);
      final subtitleText = tester.widget<Text>(subtitleFinder);
      expect(subtitleText.data, '720x1280 HD MP4 • 3.3 MB • Gallery');
      expect(subtitleText.maxLines, isNull);
      expect(subtitleText.overflow, isNull);
      expect(subtitleText.data!.contains('Instagram'), isFalse);

      final badgeRect = tester.getRect(badgeFinder);
      final playRect = tester.getRect(find.byTooltip('Play'));
      expect(badgeRect.overlaps(playRect), isFalse);
      expect(badgeRect.bottom, lessThanOrEqualTo(playRect.top));
    });
  });

  group('Per-stream inline download errors', () {
    testWidgets(
        'renders download errors below each failing stream tile instead of top banner and supports per-stream Retry',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final extractor = _FailingDownloadExtractorService();
      final vm = UniversalDownloaderViewModel(
        extractorService: extractor,
        storageService: _FakeUniversalStorageService(const []),
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.extractFromUrl('https://fb.watch/AlpineRidgeFPV/');
      await tester.pumpAndSettle();

      final streams = vm.currentMedia!.streams;
      expect(streams.length, greaterThanOrEqualTo(2));
      final firstStreamId = streams[0].id;
      final secondStreamId = streams[1].id;

      final verticalScrollable = find.byType(Scrollable).first;
      final firstSaveBtn = find.byKey(ValueKey('download_btn_$firstStreamId'));
      await tester.scrollUntilVisible(
        firstSaveBtn,
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(firstSaveBtn);
      await tester.pumpAndSettle();

      // Error must not appear in the top-level banner
      expect(vm.errorMessage, isNull);
      expect(find.byKey(const ValueKey('top_error_banner')), findsNothing);

      // Error appears directly below the first stream tile
      final firstErrorFinder =
          find.byKey(ValueKey('stream_error_$firstStreamId'));
      expect(firstErrorFinder, findsOneWidget);
      expect(
        find.descendant(
          of: firstErrorFinder,
          matching: find.textContaining(
            'Stream URL returned an HTML page instead of a video stream.',
          ),
        ),
        findsOneWidget,
      );

      final firstTileRect =
          tester.getRect(find.byKey(ValueKey('tile_$firstStreamId')));
      final firstErrorRect = tester.getRect(firstErrorFinder);
      expect(firstErrorRect.top, greaterThanOrEqualTo(firstTileRect.bottom));

      // Second stream shows no error yet
      expect(
        find.byKey(ValueKey('stream_error_$secondStreamId')),
        findsNothing,
      );

      // Fail second stream too and verify both inline errors render below their own tiles
      final secondSaveBtn = find.byKey(ValueKey('download_btn_$secondStreamId'));
      await tester.scrollUntilVisible(
        secondSaveBtn,
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(secondSaveBtn);
      await tester.pumpAndSettle();

      final secondErrorFinder =
          find.byKey(ValueKey('stream_error_$secondStreamId'));
      expect(firstErrorFinder, findsOneWidget);
      expect(secondErrorFinder, findsOneWidget);
      final secondTileRect =
          tester.getRect(find.byKey(ValueKey('tile_$secondStreamId')));
      final secondErrorRect = tester.getRect(secondErrorFinder);
      expect(secondErrorRect.top, greaterThanOrEqualTo(secondTileRect.bottom));

      // Tapping Retry on the first stream retries only that stream
      expect(extractor.attemptsByStreamId[firstStreamId], 1);
      final retryFirstBtn =
          find.byKey(ValueKey('retry_stream_$firstStreamId'));
      await tester.scrollUntilVisible(
        retryFirstBtn,
        -200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(retryFirstBtn);
      await tester.pumpAndSettle();
      expect(extractor.attemptsByStreamId[firstStreamId], 2);
      expect(extractor.attemptsByStreamId[secondStreamId], 1);
    });
  });

  group('YouTube ID parsing, extraction fallback & chunked Range download', () {
    test('parseYouTubeVideoId handles Shorts, watch, youtu.be, live, embed & invalid inputs', () {
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'https://youtube.com/shorts/UMQi3xE1234?feature=share',
        ),
        'UMQi3xE1234',
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'https://www.youtube.com/watch?v=aqz-KE-bpKQ&t=12s',
        ),
        'aqz-KE-bpKQ',
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'Watch this! https://youtu.be/jNQXAC9IVRw?si=abc',
        ),
        'jNQXAC9IVRw',
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'https://www.youtube.com/live/5qap5aO4i9A',
        ),
        '5qap5aO4i9A',
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'https://www.youtube.com/embed/dQw4w9WgXcQ',
        ),
        'dQw4w9WgXcQ',
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId(
          'https://www.youtube.com/channel/UC123',
        ),
        isNull,
      );
      expect(
        UniversalExtractorService.parseYouTubeVideoId('not a youtube link'),
        isNull,
      );
    });

    test(
        'extractMedia throws SocketException instead of returning fake /embed/ HTML stream when YouTube engines fail',
        () async {
      final failingYt = yte.YoutubeExplode(
        httpClient: yte.YoutubeHttpClient(
          MockClient((_) async => http.Response('Service Unavailable', 503)),
        ),
      );
      addTearDown(failingYt.close);

      final extractor = UniversalExtractorService(
        youtubeExplode: failingYt,
        clientFactory: () => MockClient((request) async {
          if (request.url.host.contains('youtube.com')) {
            return http.Response(
              '<meta property="og:video" content="https://www.youtube.com/embed/UMQi3xE1234">',
              200,
            );
          }
          return http.Response('Service Unavailable', 503);
        }),
      );

      await expectLater(
        () => extractor.extractMedia(
          'https://youtube.com/shorts/UMQi3xE1234?feature=share',
        ),
        throwsA(isA<SocketException>()),
      );
    });

    test(
        'downloadStreamToFile downloads multi-chunk YouTube Range stream with client headers and deletes file on HTML error',
        () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(300 * 1024, (i) => i % 251);
        final seenUserAgents = <String?>[];
        final seenRanges = <String?>[];
        var serveHtml = false;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          seenUserAgents.add(req.headers.value(HttpHeaders.userAgentHeader));
          seenRanges.add(req.headers.value(HttpHeaders.rangeHeader));

          if (serveHtml) {
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.html;
            req.response.write('<html><body>Not a video</body></html>');
            await req.response.close();
            return;
          }

          final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
          if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
            final parts = rangeHeader.substring(6).split('-');
            final start = int.parse(parts[0]);
            final requestedEnd = int.parse(parts[1]);
            final end = requestedEnd < payload.length
                ? requestedEnd
                : payload.length - 1;
            final slice = payload.sublist(start, end + 1);
            req.response.statusCode = 206;
            req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${payload.length}',
            );
            req.response.contentLength = slice.length;
            req.response.add(slice);
            await req.response.close();
            return;
          }

          req.response.statusCode = 200;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
        });

        final tempDir =
            await Directory.systemTemp.createTemp('yt_range_download_test_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        const customUa =
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
        final stream = MediaStreamOption(
          id: 'yt_mux_18',
          label: 'Video (360p)',
          qualityLabel: '360p MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl:
              'http://127.0.0.1:${server.port}/videoplayback?c=ANDROID',
          estimatedSizeBytes: payload.length,
          ytVideoId: 'UMQi3xE1234',
          ytStreamTag: 18,
          requestHeaders: const {'User-Agent': customUa},
          durationSeconds: 300,
        );

        final extractor = UniversalExtractorService();
        final destFile = File('${tempDir.path}/out.mp4');
        final progressEvents = <(int, int)>[];

        await extractor.downloadStreamToFile(
          stream: stream,
          destinationFile: destFile,
          onProgress: (rec, tot) => progressEvents.add((rec, tot)),
        );

        expect(seenRanges.length, 3);
        expect(seenUserAgents, everyElement(customUa));
        expect(await destFile.readAsBytes(), payload);
        expect(progressEvents.last, (payload.length, payload.length));

        // HTML response rejects stream and removes partial file
        serveHtml = true;
        final htmlFailFile = File('${tempDir.path}/html_fail.mp4');
        await expectLater(
          () => extractor.downloadStreamToFile(
            stream: stream,
            destinationFile: htmlFailFile,
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('HTML page'),
            ),
          ),
        );
        expect(await htmlFailFile.exists(), isFalse);
      }, _RealHttpOverrides());
    });
  });

  group('Instagram playback & storage hardening', () {
    test(
        'sanitizeFileName emits pure ASCII without emojis, #, %, spaces, or split UTF-16 surrogates',
        () {
      final storage = UniversalStorageService();
      final asciiRegex = RegExp(r'^[A-Za-z0-9._-]+$');

      final igCaption =
          'IG_New Unlimited Spot In Kochi - 100% Tasty #kochi #food 🔥😋📍🔥😋📍🔥😋_941x1672 HD MP4';
      final cleaned = storage.sanitizeFileName(igCaption);
      expect(cleaned.length, lessThanOrEqualTo(64));
      expect(asciiRegex.hasMatch(cleaned), isTrue);
      expect(cleaned.contains('#'), isFalse);
      expect(cleaned.contains('%'), isFalse);
      expect(cleaned.contains(' '), isFalse);

      final malayalamOnly = storage.sanitizeFileName('തൃക്കാർത്തിക 🔥😋');
      expect(malayalamOnly, 'sp_video_downloader_media');
    });

    test('isSafeAsciiPlaybackPath distinguishes clean ASCII paths from unsafe paths', () {
      expect(
        UniversalMediaPreviewDialog.isSafeAsciiPlaybackPath(
          '/data/user/0/app/IG_New_Spot_12345.mp4',
        ),
        isTrue,
      );
      expect(
        UniversalMediaPreviewDialog.isSafeAsciiPlaybackPath(
          '/data/user/0/app/IG_New Unlimited Spot #kochi 🔥_12345.mp4',
        ),
        isFalse,
      );
      expect(
        UniversalMediaPreviewDialog.isSafeAsciiPlaybackPath(
          '/data/user/0/app/YT_തൃക്കാർത്തിക_12345.mp4',
        ),
        isFalse,
      );
    });

    test('isValidVideoHeader validates MP4/WebM headers and rejects JPEG/PNG/HTML/JSON/empty', () {
      final validMp4 = [
        0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, // ....ftyp
        0x69, 0x73, 0x6F, 0x6D, 0x00, 0x00, 0x02, 0x00, // isom....
      ];
      final validWebm = [
        0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81,
        0x01, 0x42, 0xF7, 0x81,
      ];
      final jpegBytes = [
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46,
        0x49, 0x46, 0x00, 0x01,
      ];
      final htmlBytes = '<!DOCTYPE html><html></html>'.codeUnits;
      final jsonBytes = '{"error":"expired"}'.codeUnits;

      expect(UniversalExtractorService.isValidVideoHeader(validMp4, 'mp4'), isTrue);
      expect(UniversalExtractorService.isValidVideoHeader(validWebm, 'webm'), isTrue);
      expect(UniversalExtractorService.isValidVideoHeader(jpegBytes, 'mp4'), isFalse);
      expect(UniversalExtractorService.isValidVideoHeader(htmlBytes, 'mp4'), isFalse);
      expect(UniversalExtractorService.isValidVideoHeader(jsonBytes, 'mp4'), isFalse);
      expect(UniversalExtractorService.isValidVideoHeader(const [], 'mp4'), isFalse);
    });

    test(
        'downloadStreamToFile rejects 0-byte, 302, and JPEG-as-MP4 Instagram downloads and retries 403 without Referer',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('ig_download_validation_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      const igStream = MediaStreamOption(
        id: 'ig_ee_vid_1',
        label: 'HD Reel Video (MP4 + Audio)',
        qualityLabel: '941x1672 HD MP4',
        container: 'mp4',
        category: StreamCategory.videoWithAudio,
        downloadUrl: 'https://scontent.cdninstagram.com/reel_test.mp4',
      );

      // 1) 0-byte response -> throws and cleans up file
      final zeroExtractor = UniversalExtractorService(
        clientFactory: () => MockClient(
          (_) async => http.Response.bytes(
            const [],
            200,
            headers: {'content-type': 'video/mp4'},
          ),
        ),
      );
      final zeroFile = File('${tempDir.path}/zero.mp4');
      await expectLater(
        () => zeroExtractor.downloadStreamToFile(
          stream: igStream,
          destinationFile: zeroFile,
          onProgress: (_, _) {},
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await zeroFile.exists(), isFalse);

      // 2) Unfollowed 302 response -> throws
      final redirectExtractor = UniversalExtractorService(
        clientFactory: () => MockClient(
          (_) async => http.Response('', 302, headers: {'location': '/other'}),
        ),
      );
      final redirectFile = File('${tempDir.path}/redirect.mp4');
      await expectLater(
        () => redirectExtractor.downloadStreamToFile(
          stream: igStream,
          destinationFile: redirectFile,
          onProgress: (_, _) {},
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await redirectFile.exists(), isFalse);

      // 3) JPEG bytes masquerading as video/mp4 -> throws and cleans up file
      final jpegExtractor = UniversalExtractorService(
        clientFactory: () => MockClient(
          (_) async => http.Response.bytes(
            const [
              0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46,
              0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x48,
            ],
            200,
            headers: {'content-type': 'application/octet-stream'},
          ),
        ),
      );
      final jpegFile = File('${tempDir.path}/fake_jpeg.mp4');
      await expectLater(
        () => jpegExtractor.downloadStreamToFile(
          stream: igStream,
          destinationFile: jpegFile,
          onProgress: (_, _) {},
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await jpegFile.exists(), isFalse);

      // 4) 403 when Referer is sent -> retries without Referer and succeeds with valid MP4
      final validMp4Bytes = <int>[
        0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70,
        0x69, 0x73, 0x6F, 0x6D, 0x00, 0x00, 0x02, 0x00,
      ];
      var callCount = 0;
      final retryExtractor = UniversalExtractorService(
        clientFactory: () => MockClient((req) async {
          callCount++;
          if (req.headers.containsKey('Referer')) {
            return http.Response('Forbidden', 403);
          }
          return http.Response.bytes(
            validMp4Bytes,
            200,
            headers: {'content-type': 'video/mp4'},
          );
        }),
      );
      final okFile = File('${tempDir.path}/valid_ig.mp4');
      await retryExtractor.downloadStreamToFile(
        stream: igStream,
        destinationFile: okFile,
        onProgress: (_, _) {},
      );
      expect(callCount, 2);
      expect(await okFile.readAsBytes(), validMp4Bytes);
    });
  });

  group('Multi-quality YouTube pairing & native muxing', () {
    test(
        'selectBestYouTubeVideoStreams picks best compatible codec per quality, pairs audio, and gates AV1',
        () {
      const m4aAudio = MediaStreamOption(
        id: 'yt_aud_140',
        label: 'Audio (128kbps)',
        qualityLabel: '128kbps HQ Audio',
        container: 'm4a',
        category: StreamCategory.audioOnly,
        downloadUrl: 'https://example.com/audio.m4a',
        estimatedSizeBytes: 1000000,
      );
      const webmAudio = MediaStreamOption(
        id: 'yt_aud_251',
        label: 'Audio (160kbps)',
        qualityLabel: '160kbps HQ Audio',
        container: 'webm',
        category: StreamCategory.audioOnly,
        downloadUrl: 'https://example.com/audio.webm',
        estimatedSizeBytes: 1200000,
      );

      MediaStreamOption makeOpt(String id, String q, String container, int bytes) =>
          MediaStreamOption(
            id: id,
            label: 'HD Video + Audio ($q)',
            qualityLabel: '$q ${container.toUpperCase()}',
            container: container,
            category: StreamCategory.videoWithAudio,
            downloadUrl: 'https://example.com/$id.$container',
            estimatedSizeBytes: bytes,
          );

      final candidates = [
        (
          option: makeOpt('yt_mux_18', '360p', 'mp4', 5000000),
          height: 360,
          fps: 30,
          bitrate: 500000,
          codec: 'avc1.42001E',
          isDirectMuxed: true,
        ),
        (
          option: makeOpt('yt_vid_136', '720p', 'mp4', 12000000),
          height: 720,
          fps: 30,
          bitrate: 1500000,
          codec: 'avc1.4d401f',
          isDirectMuxed: false,
        ),
        (
          option: makeOpt('yt_vid_137', '1080p', 'mp4', 25000000),
          height: 1080,
          fps: 30,
          bitrate: 3000000,
          codec: 'avc1.640028',
          isDirectMuxed: false,
        ),
        (
          option: makeOpt('yt_vid_248', '1080p', 'webm', 20000000),
          height: 1080,
          fps: 30,
          bitrate: 2400000,
          codec: 'vp9',
          isDirectMuxed: false,
        ),
        (
          option: makeOpt('yt_vid_401', '2160p', 'mp4', 60000000),
          height: 2160,
          fps: 30,
          bitrate: 8000000,
          codec: 'av01.0.12M.08',
          isDirectMuxed: false,
        ),
        (
          option: makeOpt('yt_vid_313', '2160p', 'webm', 55000000),
          height: 2160,
          fps: 30,
          bitrate: 7000000,
          codec: 'vp9',
          isDirectMuxed: false,
        ),
      ];

      // Android 14+ (AV1 muxing allowed): prefers AV1 MP4 at 2160p, H.264 MP4 at 1080p/720p, direct muxed at 360p
      final withAv1 = UniversalExtractorService.selectBestYouTubeVideoStreams(
        candidates: candidates,
        bestM4aAudio: m4aAudio,
        bestWebmAudio: webmAudio,
        allowAv1Mux: true,
      );
      expect(
        withAv1.map((s) => s.id).toList(),
        ['yt_vid_401', 'yt_vid_137', 'yt_vid_136', 'yt_mux_18'],
      );
      expect(withAv1[0].pairedAudioStream?.id, 'yt_aud_140');
      expect(withAv1[1].pairedAudioStream?.id, 'yt_aud_140');
      expect(withAv1[1].totalEstimatedSizeBytes, 26000000);
      expect(withAv1[3].pairedAudioStream, isNull);

      // Android < 14 (AV1 muxing blocked): falls back to VP9 WebM + WebM audio at 2160p
      final withoutAv1 =
          UniversalExtractorService.selectBestYouTubeVideoStreams(
        candidates: candidates,
        bestM4aAudio: m4aAudio,
        bestWebmAudio: webmAudio,
        allowAv1Mux: false,
      );
      expect(
        withoutAv1.map((s) => s.id).toList(),
        ['yt_vid_313', 'yt_vid_137', 'yt_vid_136', 'yt_mux_18'],
      );
      expect(withoutAv1[0].pairedAudioStream?.id, 'yt_aud_251');
      expect(withoutAv1[0].container, 'webm');
    });

    test(
        'downloadStream downloads paired video & audio, invokes muxVideoAndAudio, persists, and cleans part files',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('yt_mux_vm_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final downloadedStreamIds = <String>[];
      String? muxedVideoPath;
      String? muxedAudioPath;
      String? muxedOutputPath;

      final extractor = _PairedStubExtractorService(
        onDownload: (stream, dest, onProgress) async {
          downloadedStreamIds.add(stream.id);
          await dest.writeAsBytes(List<int>.filled(64, 1));
          onProgress(64, 64);
          return dest;
        },
      );
      final storage = _MuxingFakeStorageService(
        workDir: tempDir,
        onMux: (v, a, out, container) async {
          muxedVideoPath = v;
          muxedAudioPath = a;
          muxedOutputPath = out;
          await File(out).writeAsBytes(List<int>.filled(128, 2));
          return true;
        },
      );

      final vm = UniversalDownloaderViewModel(
        extractorService: extractor,
        storageService: storage,
        updateService: _FakeAppUpdateService(),
      );

      await vm.extractFromUrl('https://www.youtube.com/watch?v=paired12345');
      expect(vm.currentMedia, isNotNull);
      final hdStream = vm.currentMedia!.videoStreams.first;
      expect(hdStream.requiresAudioMux, isTrue);

      await vm.downloadStream(hdStream);

      expect(vm.errorForStream(hdStream.id), isNull);
      expect(vm.lastSavedStreamId, hdStream.id);
      expect(downloadedStreamIds, ['yt_vid_137', 'yt_aud_140']);
      expect(muxedVideoPath, isNotNull);
      expect(muxedAudioPath, isNotNull);
      expect(muxedOutputPath, isNotNull);
      // Temporary part files must be cleaned up after muxing
      expect(await File(muxedVideoPath!).exists(), isFalse);
      expect(await File(muxedAudioPath!).exists(), isFalse);
    });
  });

  group('Share caption prompt & platform-free caption formatting', () {
    test('buildShareText omits platform type when includeCaption is true and returns null when false', () {
      final record = SavedUniversalMediaRecord(
        id: 'rec_share_1',
        platform: MediaPlatform.instagram,
        title: 'Must Try Kochi Roasted Cashew Shake',
        caption: 'Must Try Kochi Roasted Cashew Shake #kochi #foodie',
        author: '@kochi_food',
        qualityLabel: '720x1280 HD MP4',
        container: 'MP4',
        filePath: '/tmp/sample.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 11, 29),
        sizeBytes: 3460300,
        savedToGallery: true,
        sourceUrl: 'https://www.instagram.com/reel/abc/',
      );

      final withCaption = UniversalStorageService.buildShareText(
        record,
        includeCaption: true,
      );
      expect(withCaption, 'Must Try Kochi Roasted Cashew Shake #kochi #foodie');
      expect(withCaption!.contains('Instagram'), isFalse);
      expect(withCaption.contains('(Instagram)'), isFalse);

      final withoutCaption = UniversalStorageService.buildShareText(
        record,
        includeCaption: false,
      );
      expect(withoutCaption, isNull);
    });

    testWidgets(
        'tapping Share asks whether to add caption and shares with or without caption (omitting platform type)',
        (WidgetTester tester) async {
      final sampleRecord = SavedUniversalMediaRecord(
        id: 'rec_share_ui',
        platform: MediaPlatform.instagram,
        title: 'Must Try Kochi Roasted Cashew Shake',
        caption: 'Must Try Kochi Roasted Cashew Shake #kochi',
        author: '@kochi_food',
        qualityLabel: '720x1280 HD MP4',
        container: 'MP4',
        filePath: '/tmp/sample.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 11, 29),
        sizeBytes: 3460300,
        savedToGallery: true,
        sourceUrl: 'https://www.instagram.com/reel/abc/',
      );

      final fakeStorage = _FakeUniversalStorageService([sampleRecord]);
      final vm = UniversalDownloaderViewModel(
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );
      await tester.runAsync(() => vm.initialize(onSharedLinkReceived: (_) {}));

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Saved Library'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byTooltip('Share Latest File'));
      await tester.pumpAndSettle();

      // 1) Tap Share on the featured saved card -> dialog opens with caption preview (no platform label)
      await tester.tap(find.byTooltip('Share Latest File'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('share_caption_dialog')), findsOneWidget);
      expect(
        find.text('Do you want to add the caption while sharing?'),
        findsOneWidget,
      );
      final previewFinder = find.byKey(const ValueKey('share_caption_preview'));
      expect(previewFinder, findsOneWidget);
      final previewText = tester
          .widget<Text>(
            find.descendant(of: previewFinder, matching: find.byType(Text)),
          )
          .data!;
      expect(previewText, 'Must Try Kochi Roasted Cashew Shake #kochi');
      expect(previewText.contains('Instagram'), isFalse);

      // Tap "Add Caption" -> shares with includeCaption: true and platform-free caption
      await tester.tap(find.byKey(const ValueKey('share_with_caption_btn')));
      await tester.pumpAndSettle();
      expect(fakeStorage.shareCalls.length, 1);
      expect(fakeStorage.shareCalls.last.includeCaption, isTrue);
      expect(
        fakeStorage.shareCalls.last.shareText,
        'Must Try Kochi Roasted Cashew Shake #kochi',
      );

      // 2) Tap Share again -> tap "Without Caption" -> shares with includeCaption: false (null text)
      await tester.tap(find.byTooltip('Share Latest File'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share_without_caption_btn')));
      await tester.pumpAndSettle();
      expect(fakeStorage.shareCalls.length, 2);
      expect(fakeStorage.shareCalls.last.includeCaption, isFalse);
      expect(fakeStorage.shareCalls.last.shareText, isNull);

      // 3) Tap Share again -> tap "Cancel" -> does not share
      await tester.tap(find.byTooltip('Share Latest File'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share_cancel_btn')));
      await tester.pumpAndSettle();
      expect(fakeStorage.shareCalls.length, 2);
    });
  });

  group('WhatsApp Status Saver drawer menu & screen', () {
    testWidgets(
        'drawer shows Download WhatsApp Status menu, opens screen, filters, and saves status',
        (tester) async {
      final statusVideo = WhatsAppStatusMediaItem(
        id: 'wa_status_vid_1',
        fileName: 'friend_status_video.mp4',
        filePath: '/tmp/friend_status_video.mp4',
        container: 'MP4',
        isVideo: true,
        sizeBytes: 2621440,
        modifiedAt: DateTime(2026, 11, 29, 18, 30),
        sourceApp: 'WhatsApp',
      );
      final statusPhoto = WhatsAppStatusMediaItem(
        id: 'wa_status_img_2',
        fileName: 'friend_status_photo.jpg',
        filePath: '/tmp/friend_status_photo.jpg',
        container: 'JPG',
        isVideo: false,
        sizeBytes: 420000,
        modifiedAt: DateTime(2026, 11, 29, 18, 15),
        sourceApp: 'WhatsApp',
      );

      final fakeStorage = _FakeUniversalStorageService([])
        ..whatsappSnapshot = WhatsAppStatusFolderSnapshot(
          hasAccess: true,
          requiresSafGrant: false,
          items: [statusVideo, statusPhoto],
        );

      final vm = UniversalDownloaderViewModel(
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );
      await tester.runAsync(() => vm.initialize(onSharedLinkReceived: (_) {}));

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      // Open drawer and verify "Download WhatsApp Status" menu item is present
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();

      final waTile = find.byKey(const ValueKey('drawer_whatsapp_status_tile'));
      expect(waTile, findsOneWidget);
      expect(find.text('Download WhatsApp Status'), findsOneWidget);

      // Tap menu item to navigate to WhatsAppStatusScreen
      await tester.tap(waTile);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('whatsapp_status_screen')), findsOneWidget);
      expect(find.text('All Statuses (2)'), findsOneWidget);
      expect(find.text('Videos (1)'), findsOneWidget);
      expect(find.text('Photos (1)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('wa_status_card_wa_status_vid_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wa_status_card_wa_status_img_2')),
        findsOneWidget,
      );

      // Tap Download on the video status card
      await tester.ensureVisible(
        find.byKey(const ValueKey('wa_save_btn_wa_status_vid_1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wa_save_btn_wa_status_vid_1')));
      await tester.pumpAndSettle();

      expect(fakeStorage.savedWhatsAppItems.length, 1);
      expect(fakeStorage.savedWhatsAppItems.first.id, 'wa_status_vid_1');
      expect(find.text('Saved'), findsOneWidget);

      // Filter by Photos (1)
      await tester.tap(find.byKey(const ValueKey('wa_filter_photos')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('wa_status_card_wa_status_vid_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('wa_status_card_wa_status_img_2')),
        findsOneWidget,
      );
    });

    testWidgets(
        'automatically requests access and lists WhatsApp statuses without tapping folder button, and renders video thumbnails',
        (tester) async {
      // Valid 1x1 PNG bytes for Image.file rendering
      const png1x1 = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ];

      late Directory tempDir;
      late File cachedThumbFile;
      late File generatedThumbFile;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('wa_thumb_test_');
        cachedThumbFile = File('${tempDir.path}/cached_vid_thumb.png');
        generatedThumbFile = File('${tempDir.path}/generated_vid_thumb.png');
        await cachedThumbFile.writeAsBytes(png1x1);
        await generatedThumbFile.writeAsBytes(png1x1);
      });
      addTearDown(() async {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final vidWithCachedThumb = WhatsAppStatusMediaItem(
        id: 'wa_vid_cached',
        fileName: 'status_1.mp4',
        filePath: '${tempDir.path}/status_1.mp4',
        container: 'MP4',
        isVideo: true,
        sizeBytes: 1572864,
        modifiedAt: DateTime(2026, 12, 4, 15, 0),
        thumbnailPath: cachedThumbFile.path,
      );
      final vidNeedsLazyThumb = WhatsAppStatusMediaItem(
        id: 'wa_vid_lazy',
        fileName: 'status_2.mp4',
        filePath: '${tempDir.path}/status_2.mp4',
        container: 'MP4',
        isVideo: true,
        sizeBytes: 2097152,
        modifiedAt: DateTime(2026, 12, 4, 14, 0),
      );

      final fakeStorage = _FakeUniversalStorageService([])
        ..whatsappSnapshot = const WhatsAppStatusFolderSnapshot(
          hasAccess: false,
          requiresSafGrant: true,
          items: [],
        )
        ..itemsOnGrant = [vidWithCachedThumb, vidNeedsLazyThumb]
        ..videoThumbnailsByVideoPath['${tempDir.path}/status_2.mp4'] =
            generatedThumbFile.path;

      final vm = UniversalDownloaderViewModel(
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );
      await tester.runAsync(() => vm.initialize(onSharedLinkReceived: (_) {}));

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Download WhatsApp Status from drawer
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_whatsapp_status_tile')));
      await tester.pumpAndSettle();

      // Permission was automatically requested ('auto') and files are listed automatically
      expect(fakeStorage.requestedWhatsAppVariants, ['auto']);
      expect(find.byKey(const ValueKey('wa_grant_access_btn')), findsNothing);
      expect(find.text('All Statuses (2)'), findsOneWidget);
      expect(find.text('Videos (2)'), findsOneWidget);

      // Both video cards render Image.file video thumbnails
      expect(
        find.byKey(ValueKey('local_thumb_${cachedThumbFile.path}')),
        findsOneWidget,
      );
      expect(
        fakeStorage.generatedThumbRequests,
        contains('${tempDir.path}/status_2.mp4'),
      );
      expect(
        find.byKey(ValueKey('local_thumb_${generatedThumbFile.path}')),
        findsOneWidget,
      );

      // Save the video status and verify Saved Library also renders its video thumbnail
      final lazySaveBtn = find.byKey(const ValueKey('wa_save_btn_wa_vid_lazy'));
      await tester.ensureVisible(lazySaveBtn);
      await tester.pumpAndSettle();
      await tester.tap(lazySaveBtn);
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Saved Library'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(ValueKey('local_thumb_${generatedThumbFile.path}')),
        findsWidgets,
      );
    });
  });

  group('Shared video highest-quality prompt dialog & Saved Library transition',
      () {
    testWidgets(
        'when video is shared, asks to download in highest quality; Yes downloads, shows success snackbar, closes dialog, and opens Saved Library',
        (tester) async {
      final downloadedStreamIds = <String>[];
      final fakeExtractor = _SharedPromptStubExtractorService(
        onDownload: (stream, destinationFile) async {
          downloadedStreamIds.add(stream.id);
          return destinationFile;
        },
      );
      final fakeStorage = _FakeUniversalStorageService([]);
      final vm = UniversalDownloaderViewModel(
        extractorService: fakeExtractor,
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.handleIncomingSharedLink(
        'https://www.instagram.com/reel/SharedHQ1/',
      );
      await tester.pumpAndSettle();

      // Dialog is shown asking to download in highest quality available
      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsOneWidget,
      );
      expect(find.text('Download in Highest Quality?'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shared_dialog_highest_stream_card')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shared_dialog_highest_stream_card')),
          matching: find.text('1080p Full HD MP4'),
        ),
        findsOneWidget,
      );

      // Tap "Yes, Download"
      await tester.tap(find.byKey(const ValueKey('shared_dialog_yes_btn')));
      await tester.pumpAndSettle();

      // Highest quality stream was downloaded, dialog closed, success snackbar shown, and Saved Library screen opened
      expect(downloadedStreamIds, ['stream_1080p']);
      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shared_download_success_snackbar')),
        findsOneWidget,
      );
      expect(find.text('OFFLINE PLAYER'), findsOneWidget);
    });

    testWidgets(
        'when No is tapped on shared prompt, shows list of available options, downloads selected option, closes dialog, and opens Saved Library',
        (tester) async {
      final downloadedStreamIds = <String>[];
      final fakeExtractor = _SharedPromptStubExtractorService(
        onDownload: (stream, destinationFile) async {
          downloadedStreamIds.add(stream.id);
          return destinationFile;
        },
      );
      final fakeStorage = _FakeUniversalStorageService([]);
      final vm = UniversalDownloaderViewModel(
        extractorService: fakeExtractor,
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.handleIncomingSharedLink(
        'https://www.instagram.com/reel/SharedOptions2/',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsOneWidget,
      );

      // Tap "No" -> dialog switches to list of available options
      await tester.tap(find.byKey(const ValueKey('shared_dialog_no_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Choose Download Quality'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shared_dialog_option_stream_1080p')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shared_dialog_option_stream_720p')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shared_dialog_option_stream_audio')),
        findsOneWidget,
      );

      // Tap 720p option -> downloads 720p, closes dialog, shows snackbar, and opens Saved Library
      await tester.tap(
        find.byKey(const ValueKey('shared_dialog_option_stream_720p')),
      );
      await tester.pumpAndSettle();

      expect(downloadedStreamIds, ['stream_720p']);
      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shared_download_success_snackbar')),
        findsOneWidget,
      );
      expect(find.text('OFFLINE PLAYER'), findsOneWidget);
    });

    testWidgets(
        'when shared download fails, closes dialog and shows failure snackbar',
        (tester) async {
      final fakeExtractor = _SharedPromptStubExtractorService(
        onDownload: (stream, destinationFile) async {
          throw const HttpException('CDN connection timed out');
        },
      );
      final fakeStorage = _FakeUniversalStorageService([]);
      final vm = UniversalDownloaderViewModel(
        extractorService: fakeExtractor,
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.handleIncomingSharedLink(
        'https://www.instagram.com/reel/SharedFail3/',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('shared_dialog_yes_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('shared_video_quality_dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shared_download_error_snackbar')),
        findsOneWidget,
      );
      expect(find.textContaining('CDN connection timed out'), findsWidgets);
    });
  });

  group('Stream list size probing, unclipped subtitle, and icon-only download button',
      () {
    test(
        'extractMedia probes Content-Length / Content-Range so Instagram video & image streams report accurate file sizes',
        () async {
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('eeinstagram.com/reel/SizeProbe1/')) {
            return http.Response(
              '<meta property="twitter:title" content="@animegainzofficial">'
              '<meta property="og:description" content="Isometric Holds Will Change Your Life">',
              200,
            );
          }
          if (url.contains('eeinstagram.com/videos/SizeProbe1/1')) {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://cdn.example.com/reel_video.mp4',
                'x-video-width': '360',
                'x-video-height': '640',
              },
            );
          }
          if (url.contains('eeinstagram.com/images/SizeProbe1/1')) {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.com/reel_cover.jpg'},
            );
          }
          if (url == 'https://cdn.example.com/reel_video.mp4' &&
              request.method == 'HEAD') {
            return http.Response(
              '',
              200,
              headers: {'content-length': '4718592'}, // 4.5 MB
            );
          }
          if (url == 'https://cdn.example.com/reel_cover.jpg' &&
              request.method == 'HEAD') {
            return http.Response(
              '',
              200,
              headers: {'content-length': '184320'}, // 180 KB
            );
          }
          return http.Response('', 404);
        }),
      );

      final media = await extractor.extractMedia(
        'https://www.instagram.com/reel/SizeProbe1/',
      );

      expect(media.videoStreams.length, 1);
      expect(media.videoStreams.first.estimatedSizeBytes, 4718592);
      expect(media.videoStreams.first.sizeOnlyLabel, '4.5 MB');
      expect(media.videoStreams.first.formattedSize, '4.5 MB • MP4');

      expect(media.imageAndCoverStreams.length, 1);
      expect(media.imageAndCoverStreams.first.estimatedSizeBytes, 184320);
      expect(media.imageAndCoverStreams.first.sizeOnlyLabel, '180 KB');
      expect(media.imageAndCoverStreams.first.formattedSize, '180 KB • JPG');
    });

    testWidgets(
        'stream option tiles show file size, render full subtitle without maxLines/ellipsis clipping, and use icon-only download button without Save text on compact 360x780 viewport',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('eeinstagram.com/reel/CompactTile1/')) {
            return http.Response(
              '<meta property="twitter:title" content="@animegainzofficial">'
              '<meta property="og:description" content="Isometric Holds Will Change Your Life">',
              200,
            );
          }
          if (url.contains('eeinstagram.com/videos/CompactTile1/1')) {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://cdn.example.com/reel_video.mp4',
                'x-video-width': '360',
                'x-video-height': '640',
              },
            );
          }
          if (url.contains('eeinstagram.com/images/CompactTile1/1')) {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.com/reel_cover.jpg'},
            );
          }
          if (url == 'https://cdn.example.com/reel_video.mp4') {
            return http.Response(
              '',
              200,
              headers: {'content-length': '4718592'}, // 4.5 MB
            );
          }
          if (url == 'https://cdn.example.com/reel_cover.jpg') {
            return http.Response(
              '',
              200,
              headers: {'content-length': '184320'}, // 180 KB
            );
          }
          return http.Response('', 404);
        }),
      );

      final vm = UniversalDownloaderViewModel(
        extractorService: extractor,
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.extractFromUrl('https://www.instagram.com/reel/CompactTile1/');
      await tester.pumpAndSettle();

      // 1) Size badges and formatted sizes are displayed
      expect(find.text('4.5 MB'), findsOneWidget);
      expect(find.text('180 KB'), findsOneWidget);

      // 2) Full subtitle is rendered with no maxLines or ellipsis truncation
      final videoSubtitleFinder =
          find.byKey(const ValueKey('stream_subtitle_ig_ee_vid_1'));
      expect(videoSubtitleFinder, findsOneWidget);
      final videoSubtitleWidget = tester.widget<Text>(videoSubtitleFinder);
      expect(
        videoSubtitleWidget.data,
        'HD Reel Video (MP4 + Audio) • 4.5 MB • MP4',
      );
      expect(videoSubtitleWidget.maxLines, isNull);
      expect(videoSubtitleWidget.overflow, isNull);

      // 3) Download button has no 'Save' text label inside it (icon-only)
      final downloadBtnFinder =
          find.byKey(const ValueKey('download_btn_ig_ee_vid_1'));
      expect(downloadBtnFinder, findsOneWidget);
      expect(
        find.descendant(of: downloadBtnFinder, matching: find.text('Save')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Background download service progress & tap-to-open notification', () {
    testWidgets(
        'streams native background download percent updates, saves video, and opens Saved Library preview when notification is tapped',
        (tester) async {
      final bgStorage = _BackgroundServiceFakeStorageService();
      final stubExtractor = _SharedPromptStubExtractorService(
        onDownload: (_, dest) async => dest,
      );
      final vm = UniversalDownloaderViewModel(
        extractorService: stubExtractor,
        storageService: bgStorage,
        updateService: _FakeAppUpdateService(),
      );

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      await vm.extractFromUrl('https://www.instagram.com/reel/LargeBgVideo1/');
      await tester.pumpAndSettle();

      final stream = vm.currentMedia!.videoStreams.first;
      final downloadFuture = vm.downloadStream(stream);
      await tester.pump();

      expect(bgStorage.startedStreams.map((s) => s.id), [stream.id]);

      // Emit 45% background notification/service progress
      bgStorage.emitEvent({
        'mediaId': vm.currentMedia!.id,
        'streamId': stream.id,
        'streamLabel': '${stream.label} (${stream.qualityLabel})',
        'phase': 'downloading',
        'receivedBytes': 47185920,
        'totalBytes': 104857600,
      });
      await tester.pump();

      expect(vm.activeDownload, isNotNull);
      expect(vm.activeDownload!.stageLabel, contains('45%'));

      // Complete background download and persist record
      final completedRec = SavedUniversalMediaRecord(
        id: 'bg_saved_rec_1',
        platform: MediaPlatform.instagram,
        title: 'Large Background Video',
        author: '@creator',
        qualityLabel: stream.qualityLabel,
        container: 'MP4',
        filePath: '/tmp/large_bg_video.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 12, 4, 17, 25),
        sizeBytes: 104857600,
        savedToGallery: true,
        sourceUrl: 'https://www.instagram.com/reel/LargeBgVideo1/',
      );
      bgStorage._records.insert(0, completedRec);
      bgStorage.emitEvent({
        'mediaId': vm.currentMedia!.id,
        'streamId': stream.id,
        'streamLabel': '${stream.label} (${stream.qualityLabel})',
        'phase': 'completed',
        'receivedBytes': 104857600,
        'totalBytes': 104857600,
        'recordJson': jsonEncode(completedRec.toJson()),
      });

      final ok = await downloadFuture;
      await tester.pumpAndSettle();

      expect(ok, isTrue);
      expect(vm.activeDownload, isNull);
      expect(vm.lastSavedRecord?.id, 'bg_saved_rec_1');

      // Simulate tapping the "Download Complete — Tap to open & play" notification
      await vm.openSavedRecordById('bg_saved_rec_1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('OFFLINE PLAYER'), findsOneWidget);
      expect(find.byType(UniversalMediaPreviewDialog), findsOneWidget);
    });
  });

  group('Rate App drawer menu & Play Store review confirmation', () {
    testWidgets(
        'drawer shows Rate App menu, asks for confirmation first, cancels on Not Now, and opens Play Store review on Add Review',
        (tester) async {
      final fakeUpdates = _FakeAppUpdateService();
      final vm = UniversalDownloaderViewModel(updateService: fakeUpdates);

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      // 1) Open Drawer and verify Rate App menu item
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();

      final rateTile = find.byKey(const ValueKey('drawer_rate_app_tile'));
      await tester.ensureVisible(rateTile);
      await tester.pumpAndSettle();
      expect(rateTile, findsOneWidget);
      expect(find.text('Rate App'), findsOneWidget);
      expect(find.text('Leave a review on Google Play'), findsOneWidget);

      // 2) Tap Rate App -> closes drawer and opens confirmation dialog without launching Play Store yet
      await tester.tap(rateTile);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(
        find.byKey(const ValueKey('rate_app_confirm_dialog')),
        findsOneWidget,
      );
      expect(find.text('Rate SP Video Downloader?'), findsOneWidget);
      expect(fakeUpdates.openReviewCalls, 0);

      // 3) Tap "Not Now" -> closes confirmation dialog without launching Play Store
      await tester.tap(find.byKey(const ValueKey('rate_app_cancel_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('rate_app_confirm_dialog')),
        findsNothing,
      );
      expect(fakeUpdates.openReviewCalls, 0);

      // 4) Open Drawer again -> tap Rate App -> tap "Add Review" -> launches Play Store review
      await tester.tap(find.byKey(const ValueKey('appbar_menu_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(rateTile);
      await tester.pumpAndSettle();
      await tester.tap(rateTile);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('rate_app_confirm_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('rate_app_confirm_dialog')),
        findsNothing,
      );
      expect(fakeUpdates.openReviewCalls, 1);
    });
  });

  group('New Platform Extractors, Reddit Audio Muxing & YouTube Playlist/Subtitles', () {
    test('detects Threads, Bluesky, Pinterest, LinkedIn, Dailymotion & YouTube Playlist IDs', () {
      expect(
        UniversalExtractorService.detectPlatform(
          'https://www.threads.net/@zuck/post/C9abc123',
        ),
        MediaPlatform.threads,
      );
      expect(
        UniversalExtractorService.detectPlatform(
          'https://bsky.app/profile/alice.bsky.social/post/3lbxyz',
        ),
        MediaPlatform.bluesky,
      );
      expect(
        UniversalExtractorService.detectPlatform('https://pin.it/4abcXYZ'),
        MediaPlatform.pinterest,
      );
      expect(
        UniversalExtractorService.detectPlatform(
          'https://www.linkedin.com/posts/dev_flutter-activity-12345',
        ),
        MediaPlatform.linkedin,
      );
      expect(
        UniversalExtractorService.detectPlatform('https://dai.ly/x8abcde'),
        MediaPlatform.dailymotion,
      );

      expect(
        UniversalExtractorService.parseYouTubePlaylistId(
          'https://www.youtube.com/playlist?list=PL1234567890abcdef',
        ),
        'PL1234567890abcdef',
      );
      expect(
        UniversalExtractorService.parseYouTubePlaylistId(
          'https://www.youtube.com/watch?v=aqz-KE-bpKQ&list=RD123456789012',
        ),
        isNull,
      );
    });

    test('Reddit extractor probes companion DASH_AUDIO_128.mp4 and pairs audio for muxing', () async {
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((req) async {
          final url = req.url.toString();
          if (url.endsWith('.json')) {
            return http.Response(
              jsonEncode([
                {
                  'data': {
                    'children': [
                      {
                        'data': {
                          'id': 'rd999',
                          'title': 'Epic Drone Dive With Sound',
                          'author': 'fpv_pilot',
                          'thumbnail': 'https://b.thumbs.redditmedia.com/t.jpg',
                          'secure_media': {
                            'reddit_video': {
                              'fallback_url':
                                  'https://v.redd.it/vid777/DASH_1080.mp4?source=fallback',
                              'height': 1080,
                              'duration': 42,
                              'is_gif': false,
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              ]),
              200,
            );
          }
          if (url == 'https://v.redd.it/vid777/DASH_AUDIO_128.mp4') {
            return http.Response('', 200, headers: {'content-length': '512000'});
          }
          if (url == 'https://v.redd.it/vid777/DASH_480.mp4') {
            return http.Response('', 200, headers: {'content-length': '2048000'});
          }
          if (url.contains('DASH_1080.mp4')) {
            return http.Response('', 200, headers: {'content-length': '8388608'});
          }
          return http.Response('', 404);
        }),
      );

      final media = await extractor.extractMedia(
        'https://www.reddit.com/r/fpv/comments/rd999/epic_drone_dive/',
      );
      expect(media.platform, MediaPlatform.reddit);
      expect(media.videoStreams.length, 2);
      expect(media.videoStreams.first.requiresAudioMux, isTrue);
      expect(
        media.videoStreams.first.pairedAudioStream?.downloadUrl,
        'https://v.redd.it/vid777/DASH_AUDIO_128.mp4',
      );
      expect(media.audioStreams.length, 1);
    });

    test('X / Twitter extractor parses multi-bitrate MP4 variants and photo carousels', () async {
      final extractor = UniversalExtractorService(
        clientFactory: () => MockClient((req) async {
          if (req.url.host == 'api.fxtwitter.com') {
            return http.Response(
              jsonEncode({
                'tweet': {
                  'text': 'Multi-photo & HD video thread!',
                  'author': {'screen_name': 'tech_creator'},
                  'media': {
                    'videos': [
                      {
                        'url': 'https://video.twimg.com/vid/1080.mp4',
                        'thumbnail_url': 'https://pbs.twimg.com/thumb.jpg',
                        'formats': [
                          {
                            'url': 'https://video.twimg.com/ext_tw_video/1/pu/vid/1280x720/hd.mp4',
                            'bitrate': 2176000,
                            'container': 'mp4',
                          },
                          {
                            'url': 'https://video.twimg.com/ext_tw_video/1/pu/vid/640x360/sd.mp4',
                            'bitrate': 832000,
                            'container': 'mp4',
                          },
                        ],
                      },
                    ],
                    'photos': [
                      {'url': 'https://pbs.twimg.com/media/slide1.jpg'},
                      {'url': 'https://pbs.twimg.com/media/slide2.jpg'},
                    ],
                  },
                },
              }),
              200,
            );
          }
          return http.Response('', 200);
        }),
      );

      final media = await extractor.extractMedia(
        'https://x.com/tech_creator/status/9988776655',
      );
      expect(media.platform, MediaPlatform.twitterX);
      expect(media.videoStreams.length, 2);
      expect(media.imageAndCoverStreams.length, 2);
      expect(media.carouselBatchStreams.length, 3);
    });
  });

  group('Persistent Settings, Download Queue, Library Search/Vault & Media Tools', () {
    test('persists preferences, enforces Wi-Fi Only check, and queues concurrent downloads', () async {
      final fakeStorage = _FakeUniversalStorageService([]);
      final completer1 = Completer<void>();
      final startedIds = <String>[];

      final slowExtractor = _ControllableQueueExtractorService(
        onStartDownload: (stream, dest) async {
          startedIds.add(stream.id);
          if (stream.id == 'stream_1080p') {
            await completer1.future;
          }
          await dest.writeAsBytes(List<int>.filled(32, 1));
          return dest;
        },
      );

      final vm = UniversalDownloaderViewModel(
        extractorService: slowExtractor,
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );
      await vm.initialize(onSharedLinkReceived: (_) {});

      // Preferences persist to storage
      vm.setPreferredQuality(AutoDownloadQuality.hd720p);
      vm.setWifiOnlyDownloads(true);
      expect(fakeStorage.persistedPrefs.preferredQuality, AutoDownloadQuality.hd720p);
      expect(fakeStorage.persistedPrefs.wifiOnlyDownloads, isTrue);

      await vm.extractFromUrl('https://www.instagram.com/reel/QueueTest1/');
      expect(vm.extractionHistory.length, 1);

      // Wi-Fi disconnected -> blocks download with helpful per-stream error
      fakeStorage.fakeIsWifiConnected = false;
      final blocked = await vm.downloadStream(vm.currentMedia!.videoStreams.first);
      expect(blocked, isFalse);
      expect(
        vm.errorForStream('stream_1080p'),
        contains('Wi-Fi Only mode is active'),
      );

      // Reconnect Wi-Fi -> start first download and enqueue second download concurrently
      fakeStorage.fakeIsWifiConnected = true;
      final dl1 = vm.downloadStream(vm.currentMedia!.streams[0]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(vm.isBusyWithDownload, isTrue);

      final dl2 = vm.downloadStream(vm.currentMedia!.streams[1]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(vm.downloadQueue.length, 1);
      expect(vm.isStreamQueued('stream_720p'), isTrue);

      completer1.complete();
      final results = await Future.wait([dl1, dl2]);
      expect(results, [true, true]);
      expect(startedIds, ['stream_1080p', 'stream_720p']);
      expect(vm.savedRecords.length, 2);
    });

    testWidgets(
        'Saved Library supports Search, Private Vault PIN lock, Favorites, and Lossless Audio Extraction tool',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final rec1 = SavedUniversalMediaRecord(
        id: 'lib_vid_1',
        platform: MediaPlatform.youtube,
        title: 'Flutter 4K Architecture Guide',
        author: '@flutterdev',
        qualityLabel: '1080p MP4',
        container: 'MP4',
        filePath: '/tmp/flutter_guide.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 12, 9),
        sizeBytes: 10485760,
        savedToGallery: true,
        sourceUrl: 'https://youtu.be/abc12345678',
      );
      final rec2 = SavedUniversalMediaRecord(
        id: 'lib_vid_2',
        platform: MediaPlatform.instagram,
        title: 'Kochi Street Food Tour',
        author: '@foodie',
        qualityLabel: '720p MP4',
        container: 'MP4',
        filePath: '/tmp/kochi_food.mp4',
        thumbnailUrl: '',
        savedAt: DateTime(2026, 12, 8),
        sizeBytes: 4194304,
        savedToGallery: true,
        sourceUrl: 'https://instagram.com/reel/xyz/',
      );

      final fakeStorage = _FakeUniversalStorageService([rec1, rec2]);
      final vm = UniversalDownloaderViewModel(
        storageService: fakeStorage,
        updateService: _FakeAppUpdateService(),
      );
      await tester.runAsync(() => vm.initialize(onSharedLinkReceived: (_) {}));

      await tester.pumpWidget(
        UniversalVideoDownloaderApp(
          viewModel: vm,
          enableLaunchSideEffects: false,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Saved Library
      await tester.tap(find.text('Saved Library'));
      await tester.pumpAndSettle();

      expect(find.text('Flutter 4K Architecture Guide'), findsWidgets);
      expect(find.text('Kochi Street Food Tour'), findsOneWidget);

      // 1) Search filters Saved Library
      await tester.enterText(
        find.byKey(const ValueKey('library_search_field')),
        'Kochi',
      );
      await tester.pumpAndSettle();
      expect(find.text('Kochi Street Food Tour'), findsOneWidget);
      expect(find.text('Flutter 4K Architecture Guide'), findsNothing);

      // Clear search
      await tester.enterText(
        find.byKey(const ValueKey('library_search_field')),
        '',
      );
      await tester.pumpAndSettle();

      // 2) Open Tools menu on rec1 -> Extract Audio (Lossless M4A)
      final toolsBtn = find.byKey(const ValueKey('saved_record_tools_lib_vid_1'));
      await tester.ensureVisible(toolsBtn);
      await tester.pumpAndSettle();
      await tester.tap(toolsBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('tool_extract_audio_tile')));
      await tester.pumpAndSettle();
      expect(
        find.text('Flutter 4K Architecture Guide (Audio)'),
        findsWidgets,
      );

      // 3) Set Vault PIN, move rec2 to Private Vault, and unlock Vault with PIN
      vm.setVaultPin('2580');
      vm.lockVault();
      await tester.pumpAndSettle();

      await vm.moveRecordVaultState(rec2, toVault: true);
      await tester.pumpAndSettle();
      // Vaulted item is hidden from public Saved Library
      expect(find.text('Kochi Street Food Tour'), findsNothing);
      expect(vm.vaultedRecordCount, 1);

      // Tap Private Vault lock button -> asks for PIN
      final vaultBtn = find.byKey(const ValueKey('library_vault_btn'));
      await tester.ensureVisible(vaultBtn);
      await tester.pumpAndSettle();
      await tester.tap(vaultBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unlock_vault_dialog')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('unlock_vault_pin_field')),
        '2580',
      );
      await tester.tap(find.byKey(const ValueKey('unlock_vault_confirm_btn')));
      await tester.pumpAndSettle();

      expect(vm.isViewingVault, isTrue);
      expect(find.text('Private Vault'), findsOneWidget);
      expect(find.text('Kochi Street Food Tour'), findsWidgets);
    });
  });
}

class _BackgroundServiceFakeStorageService extends _FakeUniversalStorageService {
  _BackgroundServiceFakeStorageService() : super([]);

  void Function(Map<String, dynamic> event)? _handler;
  final List<MediaStreamOption> startedStreams = [];

  @override
  bool get supportsNativeBackgroundDownload => true;

  @override
  void setBackgroundDownloadEventHandler(
    void Function(Map<String, dynamic> event)? handler,
  ) {
    _handler = handler;
  }

  @override
  Future<bool> startNativeBackgroundDownload({
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    bool saveToGallery = true,
  }) async {
    startedStreams.add(stream);
    return true;
  }

  void emitEvent(Map<String, dynamic> event) {
    _handler?.call(event);
  }
}

class _PairedStubExtractorService extends UniversalExtractorService {
  _PairedStubExtractorService({required this.onDownload});

  final Future<File> Function(
    MediaStreamOption stream,
    File destinationFile,
    void Function(int received, int total) onProgress,
  ) onDownload;

  @override
  Future<ExtractedMediaDetails> extractMedia(
    String rawInput, {
    bool detectedFromShare = false,
    bool allowAv1Mux = true,
  }) async {
    const audio = MediaStreamOption(
      id: 'yt_aud_140',
      label: 'Audio (128kbps)',
      qualityLabel: '128kbps HQ Audio',
      container: 'm4a',
      category: StreamCategory.audioOnly,
      downloadUrl: 'https://example.com/audio.m4a',
      estimatedSizeBytes: 64,
    );
    return ExtractedMediaDetails(
      id: 'yt_paired12345',
      platform: MediaPlatform.youtube,
      sourceUrl: rawInput,
      title: 'Paired HD Sample',
      author: 'Creator',
      description: '',
      thumbnailUrl: '',
      durationLabel: '01:00',
      streams: [
        const MediaStreamOption(
          id: 'yt_vid_137',
          label: 'HD Video + Audio (1080p)',
          qualityLabel: '1080p MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl: 'https://example.com/video_1080p.mp4',
          estimatedSizeBytes: 64,
          pairedAudioStream: audio,
        ),
        audio,
      ],
    );
  }

  @override
  Future<File> downloadStreamToFile({
    required MediaStreamOption stream,
    required File destinationFile,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) {
    return onDownload(stream, destinationFile, onProgress);
  }
}

class _MuxingFakeStorageService extends UniversalStorageService {
  _MuxingFakeStorageService({
    required this.workDir,
    required this.onMux,
  });

  final Directory workDir;
  final Future<bool> Function(
    String videoPath,
    String audioPath,
    String outputPath,
    String container,
  ) onMux;
  final List<SavedUniversalMediaRecord> _saved = [];

  @override
  Future<Directory> getTempWorkDirectory() async => workDir;

  @override
  Future<bool> supportsAv1Muxing() async => false;

  @override
  Future<bool> muxVideoAndAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    required String container,
  }) {
    return onMux(videoPath, audioPath, outputPath, container);
  }

  @override
  Future<SavedUniversalMediaRecord> persistDownloadedFile({
    required File tempFile,
    required ExtractedMediaDetails media,
    required MediaStreamOption stream,
    bool saveToGallery = true,
  }) async {
    final record = SavedUniversalMediaRecord(
      id: 'saved_${stream.id}',
      platform: media.platform,
      title: media.title,
      author: media.author,
      qualityLabel: stream.qualityLabel,
      container: stream.container.toUpperCase(),
      filePath: tempFile.path,
      thumbnailUrl: media.thumbnailUrl,
      savedAt: DateTime(2026, 11, 29),
      sizeBytes: await tempFile.length(),
      savedToGallery: saveToGallery,
      sourceUrl: media.sourceUrl,
    );
    _saved.insert(0, record);
    return record;
  }

  @override
  Future<List<SavedUniversalMediaRecord>> loadSavedRecords() async =>
      List.of(_saved);
}

class _SharedPromptStubExtractorService extends UniversalExtractorService {
  _SharedPromptStubExtractorService({required this.onDownload});

  final Future<File> Function(
    MediaStreamOption stream,
    File destinationFile,
  ) onDownload;

  @override
  Future<ExtractedMediaDetails> extractMedia(
    String rawInput, {
    bool detectedFromShare = false,
    bool allowAv1Mux = true,
  }) async {
    return ExtractedMediaDetails(
      id: 'shared_test_media_1',
      platform: MediaPlatform.instagram,
      sourceUrl: rawInput,
      title: 'Shared Test Video Reel',
      author: '@creator',
      description: 'Shared Test Video Reel #test',
      thumbnailUrl: '',
      durationLabel: '00:30',
      detectedFromShare: detectedFromShare,
      streams: const [
        MediaStreamOption(
          id: 'stream_1080p',
          label: 'Video + Audio (1080p)',
          qualityLabel: '1080p Full HD MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl: 'https://example.com/1080p.mp4',
          estimatedSizeBytes: 5242880,
        ),
        MediaStreamOption(
          id: 'stream_720p',
          label: 'Video + Audio (720p)',
          qualityLabel: '720p HD MP4',
          container: 'mp4',
          category: StreamCategory.videoWithAudio,
          downloadUrl: 'https://example.com/720p.mp4',
          estimatedSizeBytes: 2621440,
        ),
        MediaStreamOption(
          id: 'stream_audio',
          label: 'Audio Track (M4A)',
          qualityLabel: '128kbps M4A Audio',
          container: 'm4a',
          category: StreamCategory.audioOnly,
          downloadUrl: 'https://example.com/audio.m4a',
          estimatedSizeBytes: 524288,
        ),
      ],
    );
  }

  @override
  Future<File> downloadStreamToFile({
    required MediaStreamOption stream,
    required File destinationFile,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) {
    return onDownload(stream, destinationFile);
  }
}

class _ControllableQueueExtractorService extends _SharedPromptStubExtractorService {
  _ControllableQueueExtractorService({required this.onStartDownload})
      : super(onDownload: onStartDownload);

  final Future<File> Function(
    MediaStreamOption stream,
    File destinationFile,
  ) onStartDownload;
}
