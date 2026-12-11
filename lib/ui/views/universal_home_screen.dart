import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:universal_video_downloader_mobile/data/services/universal_extractor_service.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';
import 'package:universal_video_downloader_mobile/ui/views/media_preview_dialog.dart';
import 'package:universal_video_downloader_mobile/ui/views/whatsapp_status_screen.dart';
import 'package:universal_video_downloader_mobile/ui/views/widgets/local_media_thumbnail.dart';
import 'package:universal_video_downloader_mobile/ui/views/widgets/settings_bottom_sheet.dart';
import 'package:universal_video_downloader_mobile/ui/views/widgets/studio_drawer.dart';

enum _StreamFilterCategory {
  all('All Streams'),
  video('Video + Audio'),
  audio('Audio Only'),
  image('Images'),
  subtitles('Subtitles');

  const _StreamFilterCategory(this.label);
  final String label;
}

class UniversalHomeScreen extends StatefulWidget {
  const UniversalHomeScreen({
    super.key,
    required this.viewModel,
    this.enableLaunchSideEffects = true,
  });

  final UniversalDownloaderViewModel viewModel;
  final bool enableLaunchSideEffects;

  @override
  State<UniversalHomeScreen> createState() => _UniversalHomeScreenState();
}

class _UniversalHomeScreenState extends State<UniversalHomeScreen>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _librarySearchController = TextEditingController();
  int _selectedTabIndex = 0;
  MediaPlatform? _liveTypedPlatform;
  bool _hasUrlText = false;
  _StreamFilterCategory _selectedStreamFilter = _StreamFilterCategory.all;
  String? _lastMediaId;
  int _lastHandledSharePromptNonce = 0;
  int _lastHandledOpenRecordNonce = 0;
  bool _isSharePromptDialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _urlController.addListener(_onUrlChanged);
    widget.viewModel.addListener(_onViewModelChanged);
    _lastMediaId = widget.viewModel.currentMedia?.id;
    if (widget.enableLaunchSideEffects) {
      widget.viewModel.initialize(
        onSharedLinkReceived: (sharedUrl) {
          _urlController.text = sharedUrl;
          if (mounted) {
            setState(() => _selectedTabIndex = 0);
          }
        },
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkPendingOpenSavedRecord();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.viewModel.removeListener(_onViewModelChanged);
    _urlController.removeListener(_onUrlChanged);
    _urlController.dispose();
    _librarySearchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.enableLaunchSideEffects) {
      widget.viewModel.checkClipboardForMediaUrl();
    }
  }

  void _onViewModelChanged() {
    final currentId = widget.viewModel.currentMedia?.id;
    if (currentId != _lastMediaId) {
      _lastMediaId = currentId;
      if (mounted) {
        setState(() {
          _selectedStreamFilter = _StreamFilterCategory.all;
        });
      }
    }

    _checkPendingOpenSavedRecord();

    final vm = widget.viewModel;
    final pendingMedia = vm.pendingSharedMediaForPrompt;
    final promptNonce = vm.sharePromptNonce;
    if (pendingMedia != null &&
        promptNonce != _lastHandledSharePromptNonce &&
        !_isSharePromptDialogOpen &&
        mounted) {
      _lastHandledSharePromptNonce = promptNonce;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showSharedVideoQualityPromptDialog(context, vm, pendingMedia);
      });
    }
  }

  void _checkPendingOpenSavedRecord() {
    final vm = widget.viewModel;
    final pendingRec = vm.pendingOpenSavedRecord;
    final openNonce = vm.openSavedRecordNonce;
    if (pendingRec != null &&
        openNonce != _lastHandledOpenRecordNonce &&
        mounted) {
      _lastHandledOpenRecordNonce = openNonce;
      vm.clearPendingOpenSavedRecord();
      setState(() => _selectedTabIndex = 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _openSavedPreview(context, vm, pendingRec);
      });
    }
  }

  void _onUrlChanged() {
    final text = _urlController.text.trim();
    final hasText = text.isNotEmpty;
    final nextPlatform =
        hasText ? UniversalExtractorService.detectPlatform(text) : null;
    if (nextPlatform != _liveTypedPlatform || hasText != _hasUrlText) {
      setState(() {
        _liveTypedPlatform = nextPlatform;
        _hasUrlText = hasText;
      });
    }
  }

  Future<void> _pasteFromClipboardAndExtract() async {
    var text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } catch (_) {
      text = '';
    }

    final extractedUrl =
        UniversalExtractorService.extractUrlFromSharedText(text);
    if (extractedUrl == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Clipboard does not contain a valid URL.'),
            ),
          );
      }
      return;
    }

    _urlController.text = extractedUrl;
    await widget.viewModel.extractFromUrl(extractedUrl);
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    final palette = StudioPalette.of(context);

    return StudioBackdrop(
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: Colors.transparent,
        drawer: StudioNavigationDrawer(
          viewModel: vm,
          selectedTabIndex: _selectedTabIndex,
          onSelectTab: (idx) => setState(() => _selectedTabIndex = idx),
          onOpenSettings: () => showStudioSettingsSheet(context, vm),
          onCheckForUpdates: () => _handleCheckForUpdates(context, vm),
          onRateApp: () => _handleRateApp(context, vm),
          onOpenVault: () => _handleOpenPrivateVault(context, vm),
          onOpenWhatsAppStatus: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WhatsAppStatusScreen(viewModel: vm),
              ),
            );
          },
        ),
        appBar: AppBar(
          leadingWidth: 52,
          titleSpacing: 4,
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Center(
                child: StudioIconAction(
                  key: const ValueKey('appbar_settings_btn'),
                  icon: Icons.tune_rounded,
                  tooltip: 'Settings',
                  size: 36,
                  onTap: () => showStudioSettingsSheet(context, vm),
                ),
              ),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: palette.border),
          ),
          leading: Builder(
            builder: (btnContext) => Center(
              child: StudioIconAction(
                key: const ValueKey('appbar_menu_btn'),
                icon: Icons.menu_rounded,
                tooltip: 'Open Menu',
                size: 36,
                onTap: () => Scaffold.of(btnContext).openDrawer(),
              ),
            ),
          ),
          title: Row(
            children: [
              const StudioBrandLogo(size: 34),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'SP Video Downloader',
                        maxLines: 1,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16.5,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      'Universal Media Saver',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
        body: IndexedStack(
          index: _selectedTabIndex,
          children: [
            _buildDownloaderStudioTab(context, vm, palette),
            _buildSavedLibraryTab(context, vm, palette),
          ],
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border(top: BorderSide(color: palette.border)),
          ),
          child: NavigationBar(
            selectedIndex: _selectedTabIndex,
            onDestinationSelected: (idx) =>
                setState(() => _selectedTabIndex = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.bolt_outlined),
                selectedIcon: Icon(Icons.bolt_rounded),
                label: 'Detect & Download',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: vm.savedRecords.isNotEmpty,
                  backgroundColor: palette.danger,
                  label: Text('${vm.savedRecords.length}'),
                  child: const Icon(Icons.video_library_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: vm.savedRecords.isNotEmpty,
                  backgroundColor: palette.danger,
                  label: Text('${vm.savedRecords.length}'),
                  child: const Icon(Icons.video_library_rounded),
                ),
                label: 'Saved Library',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDownloaderStudioTab(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    return ListView(
      cacheExtent: 1000,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        _buildShareToAppBanner(vm, palette),
        const SizedBox(height: 12),

        if (vm.detectedClipboardUrl != null) ...[
          _buildClipboardDetectedBanner(
            context,
            vm,
            vm.detectedClipboardUrl!,
            palette,
          ),
          const SizedBox(height: 12),
        ],

        _buildUrlInputCard(vm, palette),

        if (vm.isExtracting) ...[
          const SizedBox(height: 12),
          _buildExtractingBanner(vm, palette),
        ],

        if (vm.errorMessage != null) ...[
          const SizedBox(height: 12),
          _buildFeedbackBanner(
            key: const ValueKey('top_error_banner'),
            palette: palette,
            color: palette.danger,
            icon: Icons.error_outline_rounded,
            message: vm.errorMessage!,
            onRetry: vm.isExtracting
                ? null
                : () => vm.extractFromUrl(_urlController.text),
          ),
        ],

        if (vm.statusMessage != null && vm.lastSavedRecord == null) ...[
          const SizedBox(height: 12),
          _buildFeedbackBanner(
            palette: palette,
            color: palette.emerald,
            icon: Icons.check_circle_outline_rounded,
            message: vm.statusMessage!,
          ),
        ],

        if (vm.downloadQueue.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildDownloadQueueCard(context, vm, palette),
        ],

        if (vm.currentMedia != null) ...[
          const SizedBox(height: 14),
          _buildExtractedMediaCard(context, vm, vm.currentMedia!, palette),
        ],

        if (vm.extractionHistory.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildRecentExtractionsSection(context, vm, palette),
        ],
      ],
    );
  }

  Widget _buildShareToAppBanner(
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette.isDark
              ? [const Color(0xFF1A1D3D), const Color(0xFF111827)]
              : [const Color(0xFFEEF2FF), const Color(0xFFFDF2F8)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.primary.withValues(alpha: 0.40)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: 0.16),
              shape: BoxShape.circle,
              border: Border.all(
                color: palette.primary.withValues(alpha: 0.35),
              ),
            ),
            child: Icon(
              Icons.share_rounded,
              size: 18,
              color: palette.primary,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Instant Share-to-App Detection Active',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'Share any video from YouTube, Instagram, Facebook, X, or TikTok to auto-extract.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.25,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: 0.88,
                child: Switch(
                  value: vm.autoDownloadOnShare,
                  onChanged: vm.setAutoDownloadOnShare,
                ),
              ),
              Text(
                '1-Tap Auto DL',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: palette.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildClipboardDetectedBanner(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    String clipboardUrl,
    StudioPalette palette,
  ) {
    final platform = UniversalExtractorService.detectPlatform(clipboardUrl);
    final accent = Color(platform.accentColorValue);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: palette.isDark ? 0.14 : 0.09),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: accent.withValues(alpha: 0.65)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.content_paste_search_rounded,
              color: accent,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Detected ${platform.displayName} Link on Clipboard',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: palette.textPrimary,
                  ),
                ),
                Text(
                  clipboardUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              backgroundColor: accent.withValues(alpha: 0.2),
              foregroundColor: accent,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: () {
              _urlController.text = clipboardUrl;
              vm.extractFromUrl(clipboardUrl, detectedFromShare: true);
            },
            child: const Text(
              'Extract',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            onPressed: vm.dismissClipboardBanner,
            icon: Icon(Icons.close_rounded, size: 18, color: palette.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildUrlInputCard(
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    final platformAccent = _liveTypedPlatform != null
        ? Color(_liveTypedPlatform!.accentColorValue)
        : null;

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: platformAccent != null
              ? platformAccent.withValues(alpha: 0.55)
              : palette.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Universal Video / Audio Link',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15.5,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: _liveTypedPlatform != null
                    ? Container(
                        key: ValueKey('live_platform_badge_${_liveTypedPlatform!.name}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: platformAccent!.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: platformAccent.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: platformAccent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              key: const ValueKey('live_platform_badge'),
                              _liveTypedPlatform!.displayName,
                              style: TextStyle(
                                color: platformAccent,
                                fontWeight: FontWeight.w800,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Container(
                        key: const ValueKey('default_formats_chip'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: palette.border),
                        ),
                        child: Text(
                          'MP4 / WebM / M4A',
                          style: TextStyle(
                            color: palette.textMuted,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          TextField(
            key: const ValueKey('url_input_field'),
            controller: _urlController,
            onSubmitted: (val) => vm.extractFromUrl(val),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
            decoration: InputDecoration(
              hintText:
                  'Paste YouTube, Instagram, Facebook, X, TikTok or .mp4 URL...',
              prefixIcon: Icon(
                Icons.link_rounded,
                color: platformAccent ?? palette.primary,
              ),
              suffixIcon: _hasUrlText
                  ? IconButton(
                      tooltip: 'Clear URL',
                      onPressed: () {
                        _urlController.clear();
                        setState(() {
                          _liveTypedPlatform = null;
                          _hasUrlText = false;
                        });
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 19,
                        color: palette.textMuted,
                      ),
                    )
                  : null,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: platformAccent != null
                      ? platformAccent.withValues(alpha: 0.5)
                      : palette.border,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: platformAccent ?? palette.primary,
                  width: 1.6,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _GradientActionButton(
                  gradient: palette.primaryGradient,
                  isLoading: vm.isExtracting,
                  icon: Icons.radar_rounded,
                  label: vm.isExtracting
                      ? 'Detecting Streams...'
                      : 'Detect & Extract Media',
                  onTap: vm.isExtracting
                      ? null
                      : () => vm.extractFromUrl(_urlController.text),
                ),
              ),
              const SizedBox(width: 9),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.textPrimary,
                  backgroundColor: palette.surfaceElevated,
                  side: BorderSide(color: palette.border),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: _pasteFromClipboardAndExtract,
                icon: Icon(
                  Icons.content_paste_go_rounded,
                  size: 17,
                  color: palette.cyan,
                ),
                label: const Text(
                  'Paste',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
          if (vm.currentMedia == null && !vm.isExtracting) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  MediaPlatform.youtube,
                  MediaPlatform.instagram,
                  MediaPlatform.facebook,
                  MediaPlatform.twitterX,
                  MediaPlatform.tiktok,
                  MediaPlatform.reddit,
                  MediaPlatform.threads,
                  MediaPlatform.bluesky,
                  MediaPlatform.pinterest,
                  MediaPlatform.linkedin,
                  MediaPlatform.dailymotion,
                  MediaPlatform.directMedia,
                ].map((platform) {
                  final color = Color(platform.accentColorValue);
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: color.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Text(
                        platform.displayName,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExtractingBanner(
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.primary.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: palette.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Analyzing link & discovering HD streams...',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: palette.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: vm.cancelActiveOperation,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: palette.danger,
            ),
            child: const Text(
              'Cancel',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackBanner({
    Key? key,
    required StudioPalette palette,
    required Color color,
    required IconData icon,
    required String message,
    VoidCallback? onRetry,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: palette.isDark ? 0.14 : 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: palette.textPrimary,
              ),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: color,
              ),
              child: const Text(
                'Retry',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _handleCheckForUpdates(
    BuildContext context,
    UniversalDownloaderViewModel vm,
  ) async {
    final candidate = await vm.checkForUpdates();
    if (!context.mounted) return;

    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      _scaffoldKey.currentState?.closeDrawer();
    }

    if (candidate != null) {
      final palette = StudioPalette.of(context);
      await showDialog<void>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          key: const ValueKey('update_available_dialog'),
          title: Row(
            children: [
              const StudioBrandLogo(size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Update Available (v${candidate.latestVersion})',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            candidate.releaseNotes,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.35,
              color: palette.textMuted,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Later'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: palette.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                vm.downloadAvailableUpdate(candidate);
              },
              icon: const Icon(Icons.system_update_alt_rounded, size: 18),
              label: const Text('Download Update'),
            ),
          ],
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'You are on the latest version (${vm.appVersionInfo.displayLabel}).',
          ),
        ),
      );
  }

  Future<void> _handleRateApp(
    BuildContext context,
    UniversalDownloaderViewModel vm,
  ) async {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      _scaffoldKey.currentState?.closeDrawer();
    }

    final palette = StudioPalette.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        key: const ValueKey('rate_app_confirm_dialog'),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.amber.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.amber.withValues(alpha: 0.45),
                ),
              ),
              child: Icon(
                Icons.star_rounded,
                color: palette.amber,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Rate SP Video Downloader?',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                5,
                (_) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Icon(
                    Icons.star_rounded,
                    color: palette.amber,
                    size: 26,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Enjoying fast HD downloads and status saving? Would you like to open Google Play Store to add a review?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.38,
                color: palette.textMuted,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('rate_app_cancel_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Not Now'),
          ),
          FilledButton.icon(
            key: const ValueKey('rate_app_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: palette.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            icon: const Icon(Icons.rate_review_rounded, size: 18),
            label: const Text('Add Review'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final opened = await vm.openPlayStoreReview();
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not open Google Play Store right now.'),
          ),
        );
    }
  }

  void _openStreamPreview(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    ExtractedMediaDetails media,
    MediaStreamOption stream,
  ) {
    showDialog<void>(
      context: context,
      builder: (_) => UniversalMediaPreviewDialog(
        media: media,
        stream: stream,
        onDownloadStream:
            vm.isBusyWithDownload ? null : () => vm.downloadStream(stream),
      ),
    );
  }

  Widget _buildStreamOptionTile(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    ExtractedMediaDetails media,
    MediaStreamOption stream,
    Color accent,
    StudioPalette palette,
  ) {
    final tileId = stream.id;
    final isThisDownloading = vm.activeDownloadStreamId == tileId;
    final isQueued = vm.isStreamQueued(tileId);
    final isThisSaved =
        vm.lastSavedStreamId == tileId && vm.lastSavedRecord != null;
    final streamError = vm.errorForStream(tileId);
    final hasStreamError = streamError != null && !isThisDownloading;

    final modeColor = stream.isAudio
        ? palette.secondary
        : (stream.isSubtitle
            ? palette.cyan
            : (stream.isImage ? palette.amber : palette.emerald));
    final modeText = stream.isAudio
        ? 'Audio'
        : (stream.isSubtitle
            ? 'Subtitles'
            : (stream.isImage ? 'Image' : 'Video + Audio'));
    final upperQ = stream.qualityLabel.toUpperCase();
    final tierLabel = upperQ.contains('2160') || upperQ.contains('4K')
        ? '4K UHD'
        : (upperQ.contains('1080') || upperQ.contains('FULL HD')
            ? 'FULL HD'
            : (stream.isAudio
                ? 'HQ AUDIO'
                : (stream.isSubtitle
                    ? 'CAPTIONS'
                    : (stream.isImage ? 'COVER' : 'HD'))));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: ValueKey('tile_$tileId'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isThisDownloading
                  ? accent
                  : (hasStreamError
                      ? palette.danger.withValues(alpha: 0.70)
                      : (isThisSaved
                          ? palette.emerald.withValues(alpha: 0.75)
                          : palette.border)),
              width: (isThisDownloading || isThisSaved || hasStreamError)
                  ? 1.5
                  : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => _openStreamPreview(context, vm, media, stream),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            stream.isAudio
                                ? Icons.headphones_rounded
                                : (stream.isSubtitle
                                    ? Icons.subtitles_rounded
                                    : (stream.isImage
                                        ? Icons.image_outlined
                                        : Icons.play_arrow_rounded)),
                            color: accent,
                            size: 18,
                          ),
                          Text(
                            stream.container.toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () =>
                          _openStreamPreview(context, vm, media, stream),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 5,
                            runSpacing: 3,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                stream.qualityLabel,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.textPrimary,
                                ),
                              ),
                              _MiniBadge(label: tierLabel, color: accent),
                              _MiniBadge(label: modeText, color: modeColor),
                              if (stream.sizeOnlyLabel != null)
                                _MiniBadge(
                                  label: stream.sizeOnlyLabel!,
                                  color: palette.cyan,
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            key: ValueKey('stream_subtitle_$tileId'),
                            '${stream.label} • ${stream.formattedSize}',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.25,
                              fontWeight: FontWeight.w600,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!isThisDownloading) ...[
                    const SizedBox(width: 6),
                    StudioIconAction(
                      key: ValueKey('preview_btn_$tileId'),
                      icon: stream.isImage
                          ? Icons.visibility_rounded
                          : Icons.play_arrow_rounded,
                      tooltip: stream.isImage ? 'View Image' : 'Play Stream',
                      size: 36,
                      iconColor: palette.textPrimary,
                      onTap: () =>
                          _openStreamPreview(context, vm, media, stream),
                    ),
                    const SizedBox(width: 6),
                    if (isThisSaved)
                      Tooltip(
                        message: 'Saved',
                        child: Container(
                          key: ValueKey('download_btn_$tileId'),
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: palette.emerald.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: palette.emerald.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: palette.emerald,
                          ),
                        ),
                      )
                    else if (isQueued)
                      Tooltip(
                        message: 'Queued for Download',
                        child: Container(
                          key: ValueKey('download_btn_$tileId'),
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: palette.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: palette.amber.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Icon(
                            Icons.schedule_rounded,
                            size: 18,
                            color: palette.amber,
                          ),
                        ),
                      )
                    else
                      Tooltip(
                        message: vm.isBusyWithDownload ? 'Add to Queue' : 'Save',
                        child: Material(
                          color: accent,
                          borderRadius: BorderRadius.circular(11),
                          child: InkWell(
                            key: ValueKey('download_btn_$tileId'),
                            borderRadius: BorderRadius.circular(11),
                            onTap: () => vm.downloadStream(stream),
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: Icon(
                                vm.isBusyWithDownload
                                    ? Icons.playlist_add_rounded
                                    : Icons.download_rounded,
                                size: 19,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
              if (isThisDownloading && vm.activeDownload != null) ...[
                const SizedBox(height: 11),
                _InlineTileProgressBar(
                  tileId: tileId,
                  progress: vm.activeDownload!.fraction,
                  stageLabel: vm.activeDownload!.stageLabel,
                  accent: accent,
                  palette: palette,
                  onCancel: vm.cancelActiveOperation,
                ),
              ],
            ],
          ),
        ),
        if (isThisSaved && !isThisDownloading) ...[
          const SizedBox(height: 6),
          Container(
            key: ValueKey('saved_status_$tileId'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: palette.emerald.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: palette.emerald.withValues(alpha: 0.50),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: palette.emerald,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    vm.statusMessage ??
                        'Saved (${vm.lastSavedRecord!.formattedSize})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Play Saved File',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => UniversalMediaPreviewDialog(
                        record: vm.lastSavedRecord!,
                        onShare: () =>
                            _promptAndShareRecord(context, vm, vm.lastSavedRecord!),
                      ),
                    );
                  },
                  icon: Icon(
                    Icons.play_circle_fill_rounded,
                    color: palette.emerald,
                    size: 22,
                  ),
                ),
                IconButton(
                  tooltip: 'Share File',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      _promptAndShareRecord(context, vm, vm.lastSavedRecord!),
                  icon: Icon(
                    Icons.share_rounded,
                    size: 19,
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (hasStreamError) ...[
          const SizedBox(height: 6),
          Container(
            key: ValueKey('stream_error_$tileId'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.danger.withValues(
                alpha: palette.isDark ? 0.14 : 0.09,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: palette.danger.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: palette.danger,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    streamError,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      height: 1.25,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  key: ValueKey('retry_stream_$tileId'),
                  onPressed: vm.isBusyWithDownload
                      ? null
                      : () => vm.downloadStream(stream),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: palette.danger,
                  ),
                  child: const Text(
                    'Retry',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildExtractedMediaCard(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    ExtractedMediaDetails media,
    StudioPalette palette,
  ) {
    final accent = Color(media.platform.accentColorValue);
    final directMuxedVideo = media.videoStreams
        .where((s) => !s.requiresAudioMux)
        .firstOrNull;
    final primaryPlayableStream = directMuxedVideo ??
        (media.videoStreams.isNotEmpty
            ? media.videoStreams.first
            : (media.audioStreams.isNotEmpty
                ? media.audioStreams.first
                : (media.streams.isNotEmpty ? media.streams.first : null)));

    final showVideo = _selectedStreamFilter == _StreamFilterCategory.all ||
        _selectedStreamFilter == _StreamFilterCategory.video;
    final showAudio = _selectedStreamFilter == _StreamFilterCategory.all ||
        _selectedStreamFilter == _StreamFilterCategory.audio;
    final showImage = _selectedStreamFilter == _StreamFilterCategory.all ||
        _selectedStreamFilter == _StreamFilterCategory.image;
    final showSubtitles = _selectedStreamFilter == _StreamFilterCategory.all ||
        _selectedStreamFilter == _StreamFilterCategory.subtitles;

    final filterEntries = <(_StreamFilterCategory, int)>[
      (_StreamFilterCategory.all, media.streams.length),
      if (media.videoStreams.isNotEmpty)
        (_StreamFilterCategory.video, media.videoStreams.length),
      if (media.audioStreams.isNotEmpty)
        (_StreamFilterCategory.audio, media.audioStreams.length),
      if (media.imageAndCoverStreams.isNotEmpty)
        (_StreamFilterCategory.image, media.imageAndCoverStreams.length),
      if (media.subtitleStreams.isNotEmpty)
        (_StreamFilterCategory.subtitles, media.subtitleStreams.length),
    ];
    final carouselSlides = media.carouselBatchStreams;

    final cleanTitle =
        UniversalExtractorService.sanitizeMetadataText(media.title);
    final cleanAuthor = UniversalExtractorService.sanitizeAuthor(media.author);
    final cleanDesc =
        UniversalExtractorService.sanitizeMetadataText(media.description);

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 16:9 Hero Thumbnail Header
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: GestureDetector(
              onTap: primaryPlayableStream == null
                  ? null
                  : () => _openStreamPreview(
                        context,
                        vm,
                        media,
                        primaryPlayableStream,
                      ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (media.thumbnailUrl.isNotEmpty)
                        Image.network(
                          media.thumbnailUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              _HeroFallbackCanvas(accent: accent),
                        )
                      else
                        _HeroFallbackCanvas(accent: accent),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.45),
                              Colors.black.withValues(alpha: 0.12),
                              Colors.black.withValues(alpha: 0.65),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 10,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                media.platform.displayName.toUpperCase(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 10.5,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                            if (media.detectedFromShare)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.emerald,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.share_rounded,
                                      size: 11,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'DETECTED VIA SHARE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Center(
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.45),
                              width: 1.5,
                            ),
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            media.durationLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (cleanTitle.isNotEmpty)
                  Text(
                    cleanTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      height: 1.22,
                      color: palette.textPrimary,
                    ),
                  ),
                if (cleanTitle.isNotEmpty && cleanAuthor.isNotEmpty)
                  const SizedBox(height: 5),
                if (cleanAuthor.isNotEmpty)
                  Row(
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: accent,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          cleanAuthor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),

                if (filterEntries.length > 2) ...[
                  if (cleanTitle.isNotEmpty || cleanAuthor.isNotEmpty)
                    const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: filterEntries.map((entry) {
                        final category = entry.$1;
                        final count = entry.$2;
                        final selected = _selectedStreamFilter == category;
                        return Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(
                              () => _selectedStreamFilter = category,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? accent
                                    : palette.surfaceElevated,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: selected ? accent : palette.border,
                                ),
                              ),
                              child: Text(
                                '${category.label} ($count)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: selected
                                      ? Colors.white
                                      : palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],

                if (filterEntries.length <= 2 &&
                    (cleanTitle.isNotEmpty || cleanAuthor.isNotEmpty))
                  const SizedBox(height: 14)
                else if (filterEntries.length > 2)
                  const SizedBox(height: 14),

                if (carouselSlides.length >= 2) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('carousel_download_all_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent.withValues(alpha: 0.16),
                        foregroundColor: accent,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: accent.withValues(alpha: 0.45)),
                        ),
                      ),
                      onPressed: () async {
                        final count =
                            await vm.downloadAllCarouselSlides(media);
                        if (!context.mounted || count <= 0) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(
                                'Queued all $count carousel slides for download!',
                              ),
                            ),
                          );
                      },
                      icon: const Icon(Icons.collections_rounded, size: 18),
                      label: Text(
                        'Save All ${carouselSlides.length} Carousel Slides',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                if (media.isPlaylist) ...[
                  _buildPlaylistBatchSection(context, vm, media, accent, palette),
                  const SizedBox(height: 12),
                ],

                if (showVideo && media.videoStreams.isNotEmpty) ...[
                  _SectionLabel(
                    title: 'Video + Audio Streams (MP4)',
                    color: palette.textMuted,
                  ),
                  const SizedBox(height: 8),
                  ...media.videoStreams.map(
                    (s) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _buildStreamOptionTile(
                        context,
                        vm,
                        media,
                        s,
                        accent,
                        palette,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],

                if (showAudio && media.audioStreams.isNotEmpty) ...[
                  _SectionLabel(
                    title: 'Audio Tracks (M4A / MP3)',
                    color: palette.textMuted,
                  ),
                  const SizedBox(height: 8),
                  ...media.audioStreams.map(
                    (s) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _buildStreamOptionTile(
                        context,
                        vm,
                        media,
                        s,
                        accent,
                        palette,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],

                if (showImage && media.imageAndCoverStreams.isNotEmpty) ...[
                  _SectionLabel(
                    title: 'Covers & Carousel Photos',
                    color: palette.textMuted,
                  ),
                  const SizedBox(height: 8),
                  ...media.imageAndCoverStreams.map(
                    (s) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _buildStreamOptionTile(
                        context,
                        vm,
                        media,
                        s,
                        accent,
                        palette,
                      ),
                    ),
                  ),
                ],

                if (showSubtitles && media.subtitleStreams.isNotEmpty) ...[
                  _SectionLabel(
                    title: 'Subtitles & Captions (VTT / SRT)',
                    color: palette.textMuted,
                  ),
                  const SizedBox(height: 8),
                  ...media.subtitleStreams.map(
                    (s) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _buildStreamOptionTile(
                        context,
                        vm,
                        media,
                        s,
                        accent,
                        palette,
                      ),
                    ),
                  ),
                ],

                if (cleanDesc.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Caption / Description',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                              ),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: cleanDesc),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content:
                                        Text('Copied caption to clipboard!'),
                                  ),
                                );
                              },
                              icon: Icon(
                                Icons.copy_rounded,
                                size: 13.5,
                                color: palette.primary,
                              ),
                              label: Text(
                                'Copy',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          cleanDesc,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedLibraryTab(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    final records = vm.filteredSavedRecords;
    final sourcePool = vm.isViewingVault ? vm.vaultedRecords : vm.savedRecords;
    final totalBytes = sourcePool.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );
    final hasAnyInCurrentSpace = sourcePool.isNotEmpty;

    return ListView(
      cacheExtent: 1000,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (vm.isViewingVault) ...[
                        Icon(
                          Icons.lock_rounded,
                          size: 18,
                          color: palette.amber,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          vm.isViewingVault ? 'Private Vault' : 'Saved Library',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${sourcePool.length} file(s) • ${_formatBytes(totalBytes)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            StudioIconAction(
              key: const ValueKey('library_vault_btn'),
              icon: vm.isViewingVault
                  ? Icons.lock_open_rounded
                  : Icons.lock_outline_rounded,
              tooltip: vm.isViewingVault ? 'Exit Private Vault' : 'Private Vault',
              size: 34,
              iconColor: vm.isViewingVault ? palette.amber : palette.textPrimary,
              onTap: () {
                if (vm.isViewingVault) {
                  vm.lockVault();
                } else {
                  _handleOpenPrivateVault(context, vm);
                }
              },
            ),
            const SizedBox(width: 6),
            if (hasAnyInCurrentSpace) ...[
              StudioIconAction(
                key: const ValueKey('library_view_mode_btn'),
                icon: vm.isLibraryGridView
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded,
                tooltip: vm.isLibraryGridView ? 'List View' : 'Grid View',
                size: 34,
                onTap: vm.toggleLibraryViewMode,
              ),
              const SizedBox(width: 6),
              StudioIconAction(
                key: const ValueKey('library_multiselect_btn'),
                icon: vm.isSelectionMode
                    ? Icons.checklist_rtl_rounded
                    : Icons.select_all_rounded,
                tooltip: 'Multi-Select',
                size: 34,
                iconColor:
                    vm.isSelectionMode ? palette.primary : palette.textPrimary,
                onTap: () => vm.toggleSelectionMode(),
              ),
              const SizedBox(width: 6),
            ],
            if (!vm.isViewingVault)
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: palette.surfaceElevated,
                  foregroundColor: palette.cyan,
                  side: BorderSide(color: palette.border),
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                ),
                onPressed: vm.openDownloadsFolder,
                icon: const Icon(Icons.folder_open_rounded, size: 15),
                label: const Text(
                  'Open Folder',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
                ),
              ),
          ],
        ),

        if (vm.isProcessingMediaTool && vm.mediaToolStatus != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.primary.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    vm.mediaToolStatus!,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        if (hasAnyInCurrentSpace) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    key: const ValueKey('library_search_field'),
                    controller: _librarySearchController,
                    onChanged: vm.setLibrarySearchQuery,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      hintText: 'Search title, @creator, caption...',
                      hintStyle: TextStyle(
                        fontSize: 12,
                        color: palette.textMuted,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 17,
                        color: palette.primary,
                      ),
                      suffixIcon: vm.librarySearchQuery.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: 'Clear Search',
                              onPressed: () {
                                _librarySearchController.clear();
                                vm.setLibrarySearchQuery('');
                              },
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: palette.textMuted,
                              ),
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                        borderSide: BorderSide(color: palette.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                        borderSide: BorderSide(color: palette.border),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<LibrarySortOrder>(
                key: const ValueKey('library_sort_btn'),
                tooltip: 'Sort Library',
                onSelected: vm.setLibrarySortOrder,
                itemBuilder: (_) => LibrarySortOrder.values
                    .map(
                      (s) => PopupMenuItem<LibrarySortOrder>(
                        value: s,
                        child: Row(
                          children: [
                            Icon(
                              vm.librarySortOrder == s
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                              size: 16,
                              color: palette.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(s.label),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: palette.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sort_rounded,
                        size: 16,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        vm.librarySortOrder.label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: LibraryMediaTypeFilter.values.map((f) {
                final selected = vm.libraryMediaTypeFilter == f;
                return _PlatformFilterPill(
                  label: f == LibraryMediaTypeFilter.favorites
                      ? '★ Favorites'
                      : f.label,
                  color: f == LibraryMediaTypeFilter.favorites
                      ? palette.amber
                      : palette.secondary,
                  selected: selected,
                  palette: palette,
                  onTap: () => vm.setLibraryMediaTypeFilter(f),
                );
              }).toList(),
            ),
          ),
        ],

        if (vm.isSelectionMode) ...[
          const SizedBox(height: 10),
          _buildSelectionBatchBar(context, vm, palette),
        ],

        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _PlatformFilterPill(
                label: 'All Platforms',
                color: palette.primary,
                selected: vm.libraryFilterPlatform == null,
                palette: palette,
                onTap: () => vm.setLibraryFilterPlatform(null),
              ),
              ...[
                MediaPlatform.youtube,
                MediaPlatform.instagram,
                MediaPlatform.whatsapp,
                MediaPlatform.facebook,
                MediaPlatform.twitterX,
                MediaPlatform.tiktok,
                MediaPlatform.reddit,
                MediaPlatform.threads,
                MediaPlatform.bluesky,
                MediaPlatform.pinterest,
                MediaPlatform.linkedin,
                MediaPlatform.dailymotion,
                MediaPlatform.directMedia,
              ].map((p) {
                return _PlatformFilterPill(
                  label: p.displayName,
                  color: Color(p.accentColorValue),
                  selected: vm.libraryFilterPlatform == p,
                  palette: palette,
                  onTap: () => vm.setLibraryFilterPlatform(p),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (records.isEmpty)
          hasAnyInCurrentSpace
              ? _buildNoSearchMatchesCard(vm, palette)
              : (vm.isViewingVault
                  ? _buildEmptyVaultCard(vm, palette)
                  : _buildEmptyLibraryCard(palette))
        else if (vm.isLibraryGridView)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 11,
              crossAxisSpacing: 11,
              childAspectRatio: 0.78,
            ),
            itemCount: records.length,
            itemBuilder: (ctx, idx) =>
                _buildSavedRecordGridCard(ctx, vm, records[idx], palette),
          )
        else ...[
          if (!vm.isSelectionMode && vm.librarySearchQuery.isEmpty) ...[
            _buildFeaturedSavedCard(context, vm, records.first, palette),
            const SizedBox(height: 12),
          ],
          ...records.map(
            (rec) => _buildSavedRecordTile(context, vm, rec, palette),
          ),
        ],
      ],
    );
  }

  Widget _buildFeaturedSavedCard(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord latest,
    StudioPalette palette,
  ) {
    final accent = Color(latest.platform.accentColorValue);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openSavedPreview(context, vm, latest),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    LocalMediaThumbnail(
                      key: ValueKey('featured_saved_thumb_${latest.id}'),
                      mediaFilePath: latest.filePath,
                      thumbnailUrlOrPath: latest.thumbnailUrl,
                      isVideo: latest.isVideo,
                      isImage: latest.isImage,
                      thumbnailLoader: vm.getVideoThumbnail,
                      placeholder: _HeroFallbackCanvas(accent: accent),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                      ),
                    ),
                    Positioned(
                      top: 9,
                      left: 9,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: palette.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'OFFLINE PLAYER',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.6),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.45),
                          ),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      latest.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${latest.qualityLabel} • ${latest.formattedSize}'
                      '${latest.savedToGallery ? " • Saved in Gallery" : ""}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: palette.emerald,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StudioIconAction(
                icon: Icons.share_rounded,
                tooltip: 'Share Latest File',
                size: 34,
                onTap: () => _promptAndShareRecord(context, vm, latest),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSavedRecordTile(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
    StudioPalette palette,
  ) {
    final accent = Color(rec.platform.accentColorValue);
    final isSelected = vm.selectedRecordIds.contains(rec.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: isSelected
            ? palette.primary.withValues(alpha: palette.isDark ? 0.16 : 0.09)
            : palette.surface,
        borderRadius: BorderRadius.circular(15),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('saved_record_tile_${rec.id}'),
          borderRadius: BorderRadius.circular(15),
          onTap: () {
            if (vm.isSelectionMode) {
              vm.toggleRecordSelection(rec.id);
            } else {
              _openSavedPreview(context, vm, rec);
            }
          },
          onLongPress: () => vm.toggleRecordSelection(rec.id),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: isSelected ? palette.primary : palette.border,
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 16, 11, 11),
                  child: Row(
                    children: [
                      if (vm.isSelectionMode) ...[
                        Icon(
                          isSelected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color:
                              isSelected ? palette.primary : palette.textMuted,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                      ],
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 50,
                          height: 50,
                          child: LocalMediaThumbnail(
                            key: ValueKey('saved_record_thumb_${rec.id}'),
                            mediaFilePath: rec.filePath,
                            thumbnailUrlOrPath: rec.thumbnailUrl,
                            isVideo: rec.isVideo,
                            isImage: rec.isImage,
                            thumbnailLoader: vm.getVideoThumbnail,
                            placeholder: _SavedRingBadge(
                              label: rec.container.toUpperCase(),
                              accent: accent,
                              palette: palette,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (rec.isFavorite) ...[
                                  Icon(
                                    Icons.star_rounded,
                                    size: 14,
                                    color: palette.amber,
                                  ),
                                  const SizedBox(width: 3),
                                ],
                                Expanded(
                                  child: Text(
                                    rec.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                      color: palette.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${rec.qualityLabel} • ${rec.formattedSize}'
                              '${rec.savedToGallery ? " • Gallery" : ""}',
                              key: ValueKey('saved_record_subtitle_${rec.id}'),
                              softWrap: true,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Play',
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _openSavedPreview(context, vm, rec),
                              icon: Icon(
                                Icons.play_circle_fill_rounded,
                                color: palette.primary,
                                size: 21,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Share',
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _promptAndShareRecord(context, vm, rec),
                              icon: Icon(
                                Icons.share_outlined,
                                size: 18,
                                color: palette.textPrimary,
                              ),
                            ),
                            IconButton(
                              key: ValueKey('saved_record_tools_${rec.id}'),
                              tooltip: 'Tools & Vault',
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _showSavedRecordToolsSheet(context, vm, rec),
                              icon: Icon(
                                Icons.more_vert_rounded,
                                size: 18,
                                color: palette.textMuted,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _confirmDeleteRecord(context, vm, rec),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                                color: palette.danger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    key: ValueKey('saved_record_platform_${rec.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(
                        alpha: palette.isDark ? 0.22 : 0.14,
                      ),
                      borderRadius: const BorderRadius.only(
                        topRight: Radius.circular(14),
                        bottomLeft: Radius.circular(10),
                      ),
                      border: Border(
                        left: BorderSide(
                          color: accent.withValues(alpha: 0.40),
                        ),
                        bottom: BorderSide(
                          color: accent.withValues(alpha: 0.40),
                        ),
                      ),
                    ),
                    child: Text(
                      rec.platform.displayName,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: accent,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyLibraryCard(StudioPalette palette) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              gradient: palette.primaryGradient,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.video_library_rounded,
              color: Colors.white,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'No Downloaded Files Yet',
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Share a video from YouTube, Instagram, Facebook, or X to SP Video Downloader, or paste a link in Detect & Download.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: palette.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => setState(() => _selectedTabIndex = 0),
            icon: const Icon(Icons.bolt_rounded, size: 18),
            label: const Text(
              'Go to Detect & Download',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  void _openSavedPreview(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) {
    final visible = vm.filteredSavedRecords;
    final idx = visible.indexWhere((r) => r.id == rec.id);
    showDialog<void>(
      context: context,
      builder: (_) => UniversalMediaPreviewDialog(
        record: rec,
        playlistRecords: visible.length > 1 ? visible : null,
        initialIndex: idx >= 0 ? idx : 0,
        onEnterPip: vm.enterPictureInPictureMode,
        onExtractAudio: (target) => _handleExtractAudio(context, vm, target),
        onShare: () => _promptAndShareRecord(context, vm, rec),
        onShareRecord: (target) => _promptAndShareRecord(context, vm, target),
      ),
    );
  }

  Widget _buildDownloadQueueCard(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    final queue = vm.downloadQueue;
    final hasFinished = queue.any(
      (t) =>
          t.status == QueuedTaskStatus.completed ||
          t.status == QueuedTaskStatus.failed ||
          t.status == QueuedTaskStatus.cancelled,
    );

    return Container(
      key: const ValueKey('download_queue_card'),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.queue_rounded, size: 18, color: palette.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Download Queue (${queue.length})',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (hasFinished)
                TextButton(
                  key: const ValueKey('queue_clear_finished_btn'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: vm.clearFinishedQueueTasks,
                  child: const Text(
                    'Clear Done',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ...queue.map((task) {
            final accent = Color(task.media.platform.accentColorValue);
            final isRunning = task.status == QueuedTaskStatus.downloading;
            final isPaused = task.status == QueuedTaskStatus.paused;
            final isQueued = task.status == QueuedTaskStatus.queued;
            final isFailed = task.status == QueuedTaskStatus.failed;
            final isDone = task.status == QueuedTaskStatus.completed;

            return Container(
              key: ValueKey('queue_item_${task.taskId}'),
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: palette.surfaceElevated,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: palette.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          task.media.platform.shortTag,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.media.title.isNotEmpty
                                  ? task.media.title
                                  : task.stream.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: palette.textPrimary,
                              ),
                            ),
                            Text(
                              '${task.stream.qualityLabel} • ${task.stageLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: isDone
                                    ? palette.emerald
                                    : (isFailed
                                        ? palette.danger
                                        : palette.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isRunning || isQueued)
                        IconButton(
                          key: ValueKey('queue_pause_${task.taskId}'),
                          tooltip: 'Pause',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => vm.pauseQueuedTask(task.taskId),
                          icon: Icon(
                            Icons.pause_circle_outline_rounded,
                            size: 19,
                            color: palette.amber,
                          ),
                        ),
                      if (isPaused || isFailed)
                        IconButton(
                          key: ValueKey('queue_resume_${task.taskId}'),
                          tooltip: 'Resume',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => vm.resumeQueuedTask(task.taskId),
                          icon: Icon(
                            Icons.play_circle_outline_rounded,
                            size: 19,
                            color: palette.emerald,
                          ),
                        ),
                      IconButton(
                        key: ValueKey('queue_remove_${task.taskId}'),
                        tooltip: 'Remove',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => vm.removeQueuedTask(task.taskId),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                  if (isRunning) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: task.fraction,
                        minHeight: 4,
                        color: accent,
                        backgroundColor: accent.withValues(alpha: 0.18),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildPlaylistBatchSection(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    ExtractedMediaDetails media,
    Color accent,
    StudioPalette palette,
  ) {
    final entries = media.playlistEntries;
    return Container(
      key: const ValueKey('playlist_batch_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.playlist_play_rounded, color: accent, size: 20),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${media.playlistTitle ?? "Playlist"} (${entries.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('playlist_queue_all_video_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: vm.isQueueingPlaylist
                      ? null
                      : () => vm.enqueuePlaylistEntries(entries),
                  icon: const Icon(Icons.video_collection_rounded, size: 15),
                  label: Text(
                    vm.isQueueingPlaylist ? 'Queueing...' : 'Queue All Videos',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('playlist_queue_all_audio_btn'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withValues(alpha: 0.5)),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: vm.isQueueingPlaylist
                      ? null
                      : () => vm.enqueuePlaylistEntries(
                            entries,
                            audioOnly: true,
                          ),
                  icon: const Icon(Icons.headphones_rounded, size: 15),
                  label: const Text(
                    'Queue All Audio',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (_, idx) {
                final item = entries[idx];
                return InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () {
                    _urlController.text = item.watchUrl;
                    vm.extractFromUrl(item.watchUrl);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: palette.border),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '${idx + 1}.',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                              Text(
                                '${item.author} • ${item.durationLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Queue Video',
                          visualDensity: VisualDensity.compact,
                          onPressed: vm.isQueueingPlaylist
                              ? null
                              : () => vm.enqueuePlaylistEntries([item]),
                          icon: Icon(
                            Icons.playlist_add_rounded,
                            size: 18,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentExtractionsSection(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    final items = vm.extractionHistory.take(6).toList();
    return Container(
      key: const ValueKey('recent_extractions_card'),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: palette.secondary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Recent Extractions (${vm.extractionHistory.length})',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('clear_history_btn'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: vm.clearExtractionHistory,
                child: Text(
                  'Clear',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: palette.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...items.map((entry) {
            final accent = Color(entry.platform.accentColorValue);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                key: ValueKey('history_item_${entry.id}'),
                borderRadius: BorderRadius.circular(11),
                onTap: () {
                  _urlController.text = entry.sourceUrl;
                  vm.extractFromUrl(entry.sourceUrl);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: palette.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          entry.platform.shortTag,
                          style: TextStyle(
                            color: accent,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                            Text(
                              '${entry.platform.displayName} • ${entry.streamCount} stream(s)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove from history',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            vm.removeExtractionHistoryItem(entry.sourceUrl),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildSelectionBatchBar(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    final count = vm.selectedRecordIds.length;
    return Container(
      key: const ValueKey('library_batch_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: palette.primary.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$count selected',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13,
                color: palette.textPrimary,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('batch_select_all_btn'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: vm.selectAllVisibleRecords,
            child: const Text(
              'All',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            key: const ValueKey('batch_share_btn'),
            tooltip: 'Share Selected',
            visualDensity: VisualDensity.compact,
            onPressed: count == 0 ? null : vm.shareSelectedRecords,
            icon: Icon(Icons.share_rounded, size: 18, color: palette.primary),
          ),
          IconButton(
            key: const ValueKey('batch_vault_btn'),
            tooltip: vm.isViewingVault ? 'Restore from Vault' : 'Move to Vault',
            visualDensity: VisualDensity.compact,
            onPressed: count == 0
                ? null
                : () async {
                    final toVault = !vm.isViewingVault;
                    final moved = await vm.moveSelectedRecordsVaultState(
                      toVault: toVault,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          toVault
                              ? 'Moved $moved file(s) to Private Vault.'
                              : 'Restored $moved file(s) to Saved Library.',
                        ),
                      ),
                    );
                  },
            icon: Icon(
              vm.isViewingVault
                  ? Icons.lock_open_rounded
                  : Icons.lock_outline_rounded,
              size: 18,
              color: palette.amber,
            ),
          ),
          IconButton(
            key: const ValueKey('batch_delete_btn'),
            tooltip: 'Delete Selected',
            visualDensity: VisualDensity.compact,
            onPressed: count == 0
                ? null
                : () async {
                    final removed = await vm.deleteSelectedRecords();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Deleted $removed file(s).')),
                    );
                  },
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: palette.danger,
            ),
          ),
          IconButton(
            key: const ValueKey('batch_cancel_btn'),
            tooltip: 'Exit Multi-Select',
            visualDensity: VisualDensity.compact,
            onPressed: () => vm.toggleSelectionMode(false),
            icon: Icon(Icons.close_rounded, size: 18, color: palette.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedRecordGridCard(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
    StudioPalette palette,
  ) {
    final accent = Color(rec.platform.accentColorValue);
    final isSelected = vm.selectedRecordIds.contains(rec.id);
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (vm.isSelectionMode) {
            vm.toggleRecordSelection(rec.id);
          } else {
            _openSavedPreview(context, vm, rec);
          }
        },
        onLongPress: () => vm.toggleRecordSelection(rec.id),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? palette.primary : palette.border,
              width: isSelected ? 1.6 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    LocalMediaThumbnail(
                      mediaFilePath: rec.filePath,
                      thumbnailUrlOrPath: rec.thumbnailUrl,
                      isVideo: rec.isVideo,
                      isImage: rec.isImage,
                      thumbnailLoader: vm.getVideoThumbnail,
                      placeholder: _HeroFallbackCanvas(accent: accent),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          rec.platform.shortTag,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                    if (rec.isFavorite)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          Icons.star_rounded,
                          size: 18,
                          color: palette.amber,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rec.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            rec.formattedSize,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () =>
                              _showSavedRecordToolsSheet(context, vm, rec),
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 18,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoSearchMatchesCard(
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        children: [
          Icon(Icons.search_off_rounded, size: 38, color: palette.textMuted),
          const SizedBox(height: 10),
          Text(
            'No Matching Saved Files',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Try clearing your search query or switching media/platform filters.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: palette.textMuted),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () {
              _librarySearchController.clear();
              vm.setLibrarySearchQuery('');
              vm.setLibraryFilterPlatform(null);
              vm.setLibraryMediaTypeFilter(LibraryMediaTypeFilter.all);
            },
            child: const Text('Reset Filters'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyVaultCard(
    UniversalDownloaderViewModel vm,
    StudioPalette palette,
  ) {
    return Container(
      key: const ValueKey('empty_vault_card'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.amber.withValues(alpha: 0.45)),
      ),
      child: Column(
        children: [
          Icon(Icons.lock_rounded, size: 40, color: palette.amber),
          const SizedBox(height: 12),
          Text(
            'Private Vault is Empty',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tap the ⋮ Tools menu on any saved video or photo to move it into your PIN-protected Private Vault.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: palette.textMuted),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: vm.lockVault,
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('Back to Saved Library'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleOpenPrivateVault(
    BuildContext context,
    UniversalDownloaderViewModel vm,
  ) async {
    setState(() => _selectedTabIndex = 1);
    if (!vm.hasVaultPin || vm.isVaultUnlocked) {
      vm.setViewingVault(true);
      return;
    }

    final unlocked = await showDialog<bool>(
      context: context,
      builder: (_) => _UnlockVaultDialog(viewModel: vm),
    );
    if (unlocked == true) {
      vm.setViewingVault(true);
    }
  }

  Future<void> _handleExtractAudio(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) async {
    final created = await vm.extractAudioFromVideoRecord(rec);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            created != null
                ? 'Extracted M4A audio (${created.formattedSize}) to Saved Library!'
                : 'Could not extract audio track from this video.',
          ),
        ),
      );
  }

  Future<void> _promptTrimVideoDialog(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) async {
    final palette = StudioPalette.of(context);
    var range = const RangeValues(0, 30);
    const maxSec = 180.0;

    final selected = await showDialog<RangeValues>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          key: const ValueKey('trim_video_dialog'),
          title: Text(
            'Lossless Video Trimmer',
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Select start & end timestamps (seconds) to cut without re-encoding:',
                style: TextStyle(fontSize: 12.5, color: palette.textMuted),
              ),
              const SizedBox(height: 14),
              RangeSlider(
                values: range,
                min: 0,
                max: maxSec,
                divisions: 180,
                labels: RangeLabels(
                  '${range.start.round()}s',
                  '${range.end.round()}s',
                ),
                onChanged: (next) {
                  if (next.end - next.start >= 1) {
                    setDialogState(() => range = next);
                  }
                },
              ),
              Text(
                'Start: ${range.start.round()}s  •  End: ${range.end.round()}s  (${(range.end - range.start).round()}s clip)',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: palette.primary,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              key: const ValueKey('confirm_trim_video_btn'),
              onPressed: () => Navigator.of(ctx).pop(range),
              icon: const Icon(Icons.content_cut_rounded, size: 16),
              label: const Text('Save Clip'),
            ),
          ],
        ),
      ),
    );

    if (selected == null) return;
    final trimmed = await vm.trimVideoRecord(
      rec,
      startMs: (selected.start * 1000).round(),
      endMs: (selected.end * 1000).round(),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          trimmed != null
              ? 'Saved trimmed clip (${trimmed.formattedSize})!'
              : 'Could not trim this video on current platform.',
        ),
      ),
    );
  }

  Future<void> _promptRenameRecordDialog(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) async {
    final nextTitle = await showDialog<String>(
      context: context,
      builder: (_) => _RenameSavedRecordDialog(initialTitle: rec.title),
    );
    if (nextTitle != null && nextTitle.trim().isNotEmpty) {
      await vm.renameSavedRecord(rec, nextTitle);
    }
  }

  void _showSavedRecordToolsSheet(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) {
    final palette = StudioPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                rec.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                key: const ValueKey('tool_favorite_tile'),
                dense: true,
                leading: Icon(
                  rec.isFavorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  color: palette.amber,
                ),
                title: Text(
                  rec.isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  vm.toggleFavorite(rec);
                },
              ),
              ListTile(
                key: const ValueKey('tool_rename_tile'),
                dense: true,
                leading: Icon(Icons.edit_rounded, color: palette.primary),
                title: const Text(
                  'Rename Title',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _promptRenameRecordDialog(context, vm, rec);
                },
              ),
              if (rec.isVideo) ...[
                ListTile(
                  key: const ValueKey('tool_extract_audio_tile'),
                  dense: true,
                  leading:
                      Icon(Icons.audiotrack_rounded, color: palette.secondary),
                  title: const Text(
                    'Extract Audio (Lossless M4A)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _handleExtractAudio(context, vm, rec);
                  },
                ),
                ListTile(
                  key: const ValueKey('tool_trim_video_tile'),
                  dense: true,
                  leading:
                      Icon(Icons.content_cut_rounded, color: palette.cyan),
                  title: const Text(
                    'Trim Video Clip',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _promptTrimVideoDialog(context, vm, rec);
                  },
                ),
                ListTile(
                  key: const ValueKey('tool_wa_split_tile'),
                  dense: true,
                  leading: const Icon(
                    Icons.call_split_rounded,
                    color: Color(0xFF25D366),
                  ),
                  title: const Text(
                    'Split into 30s WhatsApp Status Clips',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    final parts = await vm.splitVideoForWhatsApp(rec);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          parts.isNotEmpty
                              ? 'Created ${parts.length} WhatsApp 30s clip(s)!'
                              : 'Could not split video on current platform.',
                        ),
                      ),
                    );
                  },
                ),
              ],
              ListTile(
                key: const ValueKey('tool_vault_tile'),
                dense: true,
                leading: Icon(
                  rec.isVaulted
                      ? Icons.lock_open_rounded
                      : Icons.lock_outline_rounded,
                  color: palette.amber,
                ),
                title: Text(
                  rec.isVaulted
                      ? 'Restore from Private Vault'
                      : 'Move to Private Vault',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  final toVault = !rec.isVaulted;
                  await vm.moveRecordVaultState(rec, toVault: toVault);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        toVault
                            ? 'Moved "${rec.title}" to Private Vault.'
                            : 'Restored "${rec.title}" to Saved Library.',
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _promptAndShareRecord(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) async {
    final palette = StudioPalette.of(context);
    final captionText = rec.shareCaption;

    final includeCaption = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('share_caption_dialog'),
        title: Row(
          children: [
            Icon(
              Icons.share_rounded,
              color: palette.primary,
              size: 20,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                rec.isVideo ? 'Share Video' : 'Share Media',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Do you want to add the caption while sharing?',
              style: TextStyle(
                color: palette.textMuted,
                fontSize: 13.5,
                height: 1.35,
              ),
            ),
            if (captionText.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('share_caption_preview'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: palette.border),
                ),
                child: Text(
                  captionText,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('share_cancel_btn'),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            key: const ValueKey('share_without_caption_btn'),
            style: OutlinedButton.styleFrom(
              foregroundColor: palette.textPrimary,
              side: BorderSide(color: palette.border),
            ),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Without Caption'),
          ),
          FilledButton(
            key: const ValueKey('share_with_caption_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: palette.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add Caption'),
          ),
        ],
      ),
    );

    if (includeCaption != null) {
      await vm.shareRecord(rec, includeCaption: includeCaption);
    }
  }

  Future<void> _confirmDeleteRecord(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    SavedUniversalMediaRecord rec,
  ) async {
    final palette = StudioPalette.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete Saved File?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
          ),
        ),
        content: Text(
          'Remove "${rec.title}" from your Saved Library?',
          style: TextStyle(color: palette.textMuted, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await vm.deleteRecord(rec);
    }
  }

  Future<void> _showSharedVideoQualityPromptDialog(
    BuildContext context,
    UniversalDownloaderViewModel vm,
    ExtractedMediaDetails media,
  ) async {
    final highestStream = media.highestQualityStream;
    if (highestStream == null || _isSharePromptDialogOpen) {
      vm.clearPendingSharedPrompt();
      return;
    }

    _isSharePromptDialogOpen = true;
    vm.clearPendingSharedPrompt();

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => _SharedVideoQualityPromptDialog(
          viewModel: vm,
          media: media,
          highestStream: highestStream,
          onDownloadFinished: (success, stream) {
            if (!mounted) return;
            final palette = StudioPalette.of(context);
            final messenger = ScaffoldMessenger.of(context);
            messenger.hideCurrentSnackBar();
            if (success) {
              setState(() => _selectedTabIndex = 1);
              final msg = vm.statusMessage ??
                  'Downloaded ${stream.qualityLabel} successfully!';
              messenger.showSnackBar(
                SnackBar(
                  key: const ValueKey('shared_download_success_snackbar'),
                  backgroundColor: palette.emerald,
                  content: Text(msg),
                ),
              );
            } else {
              final err = vm.errorForStream(stream.id) ??
                  vm.errorMessage ??
                  'Download failed.';
              messenger.showSnackBar(
                SnackBar(
                  key: const ValueKey('shared_download_error_snackbar'),
                  backgroundColor: palette.danger,
                  content: Text(err),
                ),
              );
            }
          },
        ),
      );
    } finally {
      _isSharePromptDialogOpen = false;
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 KB';
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1.0) return '${gb.toStringAsFixed(2)} GB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
}

class _GradientActionButton extends StatelessWidget {
  const _GradientActionButton({
    required this.gradient,
    required this.isLoading,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final LinearGradient gradient;
  final bool isLoading;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.65 : 1.0,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: Ink(
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(13),
            boxShadow: [
              BoxShadow(
                color: gradient.colors.first.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isLoading)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  else
                    Icon(icon, size: 18, color: Colors.white),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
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
}

class _HeroFallbackCanvas extends StatelessWidget {
  const _HeroFallbackCanvas({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.65),
            const Color(0xFF1E1B4B),
            const Color(0xFF0F172A),
          ],
        ),
      ),
    );
  }
}

class _SavedRingBadge extends StatelessWidget {
  const _SavedRingBadge({
    required this.label,
    required this.accent,
    required this.palette,
  });

  final String label;
  final Color accent;
  final StudioPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        shape: BoxShape.circle,
        border: Border.all(color: accent, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: TextStyle(
          color: palette.textPrimary,
          fontWeight: FontWeight.w900,
          fontSize: 11,
        ),
      ),
    );
  }
}

class _PlatformFilterPill extends StatelessWidget {
  const _PlatformFilterPill({
    required this.label,
    required this.color,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final StudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? color.withValues(alpha: palette.isDark ? 0.24 : 0.14)
                : palette.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? color : palette.border,
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: selected ? color : palette.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 12.5,
        letterSpacing: 0.3,
        color: color,
      ),
    );
  }
}

class _InlineTileProgressBar extends StatelessWidget {
  const _InlineTileProgressBar({
    required this.tileId,
    required this.progress,
    required this.stageLabel,
    required this.accent,
    required this.palette,
    required this.onCancel,
  });

  final String tileId;
  final double? progress;
  final String stageLabel;
  final Color accent;
  final StudioPalette palette;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final pctLabel = progress != null
        ? '${(progress! * 100).clamp(0, 100).toStringAsFixed(0)}%'
        : '...';

    return Container(
      key: ValueKey('inline_progress_$tileId'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: palette.isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.38)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stageLabel.isNotEmpty ? stageLabel : 'Downloading...',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.emerald.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: palette.emerald.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  pctLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: palette.emerald,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: ValueKey('cancel_download_$tileId'),
                borderRadius: BorderRadius.circular(8),
                onTap: onCancel,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.danger.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: palette.danger.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: palette.danger,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              color: accent,
              backgroundColor: accent.withValues(alpha: 0.18),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.40)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

class _SharedVideoQualityPromptDialog extends StatefulWidget {
  const _SharedVideoQualityPromptDialog({
    required this.viewModel,
    required this.media,
    required this.highestStream,
    required this.onDownloadFinished,
  });

  final UniversalDownloaderViewModel viewModel;
  final ExtractedMediaDetails media;
  final MediaStreamOption highestStream;
  final void Function(bool success, MediaStreamOption stream) onDownloadFinished;

  @override
  State<_SharedVideoQualityPromptDialog> createState() =>
      _SharedVideoQualityPromptDialogState();
}

class _SharedVideoQualityPromptDialogState
    extends State<_SharedVideoQualityPromptDialog> {
  bool _showAllOptions = false;
  bool _isDownloading = false;

  Future<void> _startDownload(MediaStreamOption stream) async {
    if (_isDownloading || widget.viewModel.isBusyWithDownload) return;
    setState(() => _isDownloading = true);

    final ok = await widget.viewModel.downloadStream(stream);
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onDownloadFinished(ok, stream);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        final palette = StudioPalette.of(context);
        final media = widget.media;
        final highest = widget.highestStream;
        final accent = Color(media.platform.accentColorValue);
        final cleanTitle =
            UniversalExtractorService.sanitizeMetadataText(media.title);
        final activeDl = vm.activeDownload;

        return AlertDialog(
          key: const ValueKey('shared_video_quality_dialog'),
          titlePadding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
          contentPadding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
          actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          title: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Icon(
                  Icons.high_quality_rounded,
                  color: accent,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _showAllOptions
                          ? 'Choose Download Quality'
                          : 'Download in Highest Quality?',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      '${media.platform.displayName} • Shared Video Ready',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400, maxHeight: 390),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (cleanTitle.isNotEmpty) ...[
                    Text(
                      cleanTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_isDownloading) ...[
                    Container(
                      key: const ValueKey('shared_dialog_downloading_progress'),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: accent,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  activeDl?.stageLabel ??
                                      'Downloading ${highest.qualityLabel}...',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: activeDl?.fraction,
                              minHeight: 6,
                              color: accent,
                              backgroundColor: accent.withValues(alpha: 0.18),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else if (!_showAllOptions) ...[
                    Text(
                      'Do you want to download this video in the highest quality available?',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      key: const ValueKey('shared_dialog_highest_stream_card'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              highest.isAudio
                                  ? Icons.headphones_rounded
                                  : Icons.hd_rounded,
                              color: accent,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  highest.qualityLabel,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: palette.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${highest.label} • ${highest.formattedSize}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.25,
                                    fontWeight: FontWeight.w600,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Text(
                      'Select a quality or format below to download:',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ...media.streams.map(
                      (s) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            key: ValueKey('shared_dialog_option_${s.id}'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _startDownload(s),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: palette.border),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    s.isAudio
                                        ? Icons.headphones_rounded
                                        : (s.isImage
                                            ? Icons.image_outlined
                                            : Icons.videocam_rounded),
                                    size: 18,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 5,
                                          runSpacing: 3,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              s.qualityLabel,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w800,
                                                color: palette.textPrimary,
                                              ),
                                            ),
                                            if (s.sizeOnlyLabel != null)
                                              _MiniBadge(
                                                label: s.sizeOnlyLabel!,
                                                color: palette.cyan,
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${s.label} • ${s.formattedSize}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            height: 1.25,
                                            fontWeight: FontWeight.w600,
                                            color: palette.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: const Icon(
                                      Icons.download_rounded,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: _isDownloading
              ? [
                  TextButton(
                    key: const ValueKey('shared_dialog_cancel_dl_btn'),
                    onPressed: () {
                      vm.cancelActiveOperation();
                    },
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        color: palette.danger,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ]
              : _showAllOptions
                  ? [
                      TextButton(
                        key: const ValueKey('shared_dialog_close_btn'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'Close',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      ),
                    ]
                  : [
                      OutlinedButton(
                        key: const ValueKey('shared_dialog_no_btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: palette.textPrimary,
                          side: BorderSide(color: palette.border),
                        ),
                        onPressed: () {
                          setState(() => _showAllOptions = true);
                        },
                        child: const Text(
                          'No',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      FilledButton.icon(
                        key: const ValueKey('shared_dialog_yes_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => _startDownload(highest),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const Text(
                          'Yes, Download',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
        );
      },
    );
  }
}

class _UnlockVaultDialog extends StatefulWidget {
  const _UnlockVaultDialog({required this.viewModel});

  final UniversalDownloaderViewModel viewModel;

  @override
  State<_UnlockVaultDialog> createState() => _UnlockVaultDialogState();
}

class _UnlockVaultDialogState extends State<_UnlockVaultDialog> {
  final TextEditingController _pinCtrl = TextEditingController();
  String? _errorMsg;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return AlertDialog(
      key: const ValueKey('unlock_vault_dialog'),
      title: Row(
        children: [
          Icon(Icons.lock_rounded, color: palette.amber, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Unlock Private Vault',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('unlock_vault_pin_field'),
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Enter Vault PIN',
              errorText: _errorMsg,
              prefixIcon: const Icon(Icons.key_rounded),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('unlock_vault_confirm_btn'),
          onPressed: () {
            if (widget.viewModel.verifyAndUnlockVault(_pinCtrl.text)) {
              Navigator.of(context).pop(true);
            } else {
              setState(() => _errorMsg = 'Incorrect PIN');
            }
          },
          child: const Text('Unlock'),
        ),
      ],
    );
  }
}

class _RenameSavedRecordDialog extends StatefulWidget {
  const _RenameSavedRecordDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameSavedRecordDialog> createState() =>
      _RenameSavedRecordDialogState();
}

class _RenameSavedRecordDialogState extends State<_RenameSavedRecordDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('rename_record_dialog'),
      title: const Text('Rename Saved Media'),
      content: TextField(
        key: const ValueKey('rename_record_input'),
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Enter new title'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('rename_record_save_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
