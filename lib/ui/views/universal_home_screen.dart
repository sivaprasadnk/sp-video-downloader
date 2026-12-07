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
  image('Images');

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

        if (vm.currentMedia != null) ...[
          const SizedBox(height: 14),
          _buildExtractedMediaCard(context, vm, vm.currentMedia!, palette),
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
    final isAnotherDownloading =
        vm.activeDownloadStreamId != null && !isThisDownloading;
    final isThisSaved =
        vm.lastSavedStreamId == tileId && vm.lastSavedRecord != null;
    final streamError = vm.errorForStream(tileId);
    final hasStreamError = streamError != null && !isThisDownloading;

    final modeColor = stream.isAudio
        ? palette.secondary
        : (stream.isImage ? palette.amber : palette.emerald);
    final modeText = stream.isAudio
        ? 'Audio'
        : (stream.isImage ? 'Image' : 'Video + Audio');
    final upperQ = stream.qualityLabel.toUpperCase();
    final tierLabel = upperQ.contains('2160') || upperQ.contains('4K')
        ? '4K UHD'
        : (upperQ.contains('1080') || upperQ.contains('FULL HD')
            ? 'FULL HD'
            : (stream.isAudio
                ? 'HQ AUDIO'
                : (stream.isImage ? 'COVER' : 'HD')));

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
                                : (stream.isImage
                                    ? Icons.image_outlined
                                    : Icons.play_arrow_rounded),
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
                    else
                      Tooltip(
                        message: 'Save',
                        child: Material(
                          color: isAnotherDownloading
                              ? palette.surfaceSubtle
                              : accent,
                          borderRadius: BorderRadius.circular(11),
                          child: InkWell(
                            key: ValueKey('download_btn_$tileId'),
                            borderRadius: BorderRadius.circular(11),
                            onTap: isAnotherDownloading
                                ? null
                                : () => vm.downloadStream(stream),
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: Icon(
                                Icons.download_rounded,
                                size: 19,
                                color: isAnotherDownloading
                                    ? palette.textMuted
                                    : Colors.white,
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

    final filterEntries = <(_StreamFilterCategory, int)>[
      (_StreamFilterCategory.all, media.streams.length),
      if (media.videoStreams.isNotEmpty)
        (_StreamFilterCategory.video, media.videoStreams.length),
      if (media.audioStreams.isNotEmpty)
        (_StreamFilterCategory.audio, media.audioStreams.length),
      if (media.imageAndCoverStreams.isNotEmpty)
        (_StreamFilterCategory.image, media.imageAndCoverStreams.length),
    ];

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
    final totalBytes = vm.savedRecords.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Saved Library',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    '${vm.savedRecords.length} file(s) • ${_formatBytes(totalBytes)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: palette.surfaceElevated,
                foregroundColor: palette.cyan,
                side: BorderSide(color: palette.border),
              ),
              onPressed: vm.openDownloadsFolder,
              icon: const Icon(Icons.folder_open_rounded, size: 16),
              label: const Text(
                'Open Folder',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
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
          _buildEmptyLibraryCard(palette)
        else ...[
          _buildFeaturedSavedCard(context, vm, records.first, palette),
          const SizedBox(height: 12),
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(15),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () => _openSavedPreview(context, vm, rec),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: palette.border),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 15, 11, 11),
                  child: Row(
                    children: [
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
                            Text(
                              rec.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: palette.textPrimary,
                              ),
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
                      const SizedBox(width: 6),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Play',
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _openSavedPreview(context, vm, rec),
                              icon: Icon(
                                Icons.play_circle_fill_rounded,
                                color: palette.primary,
                                size: 22,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Share',
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _promptAndShareRecord(context, vm, rec),
                              icon: Icon(
                                Icons.share_outlined,
                                size: 19,
                                color: palette.textPrimary,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _confirmDeleteRecord(context, vm, rec),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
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
    showDialog<void>(
      context: context,
      builder: (_) => UniversalMediaPreviewDialog(
        record: rec,
        onShare: () => _promptAndShareRecord(context, vm, rec),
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
