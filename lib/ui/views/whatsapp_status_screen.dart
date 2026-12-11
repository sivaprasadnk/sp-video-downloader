import 'package:flutter/material.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';
import 'package:universal_video_downloader_mobile/ui/views/media_preview_dialog.dart';
import 'package:universal_video_downloader_mobile/ui/views/widgets/local_media_thumbnail.dart';

enum _WhatsAppStatusFilter {
  all('All Statuses'),
  videos('Videos'),
  photos('Photos');

  const _WhatsAppStatusFilter(this.label);
  final String label;
}

class WhatsAppStatusScreen extends StatefulWidget {
  const WhatsAppStatusScreen({
    super.key,
    required this.viewModel,
  });

  final UniversalDownloaderViewModel viewModel;

  @override
  State<WhatsAppStatusScreen> createState() => _WhatsAppStatusScreenState();
}

class _WhatsAppStatusScreenState extends State<WhatsAppStatusScreen>
    with WidgetsBindingObserver {
  _WhatsAppStatusFilter _selectedFilter = _WhatsAppStatusFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.viewModel.loadWhatsAppStatuses(
          autoRequestPermissionIfNeeded: true,
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      widget.viewModel.loadWhatsAppStatuses();
    }
  }

  List<WhatsAppStatusMediaItem> _filterItems(
    List<WhatsAppStatusMediaItem> all,
  ) {
    return switch (_selectedFilter) {
      _WhatsAppStatusFilter.all => all,
      _WhatsAppStatusFilter.videos => all.where((e) => e.isVideo).toList(),
      _WhatsAppStatusFilter.photos => all.where((e) => !e.isVideo).toList(),
    };
  }

  Future<void> _handleSaveStatus(WhatsAppStatusMediaItem item) async {
    try {
      final saved = await widget.viewModel.saveWhatsAppStatus(item);
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              saved.savedToGallery
                  ? 'Saved WhatsApp status to Gallery (${saved.formattedSize})'
                  : 'Saved WhatsApp status to Downloads (${saved.formattedSize})',
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Failed to save status: $e'),
          ),
        );
    }
  }

  // ignore: unused_element
  Future<void> _handleSaveAllVisible(
    List<WhatsAppStatusMediaItem> items,
  ) async {
    final unsaved = items
        .where((i) => !widget.viewModel.isWhatsAppStatusSaved(i))
        .toList();
    if (unsaved.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('All visible statuses are already saved.'),
          ),
        );
      return;
    }

    var savedCount = 0;
    for (final item in unsaved) {
      try {
        final rec = await widget.viewModel.saveWhatsAppStatus(item);
        if (rec != null) savedCount++;
      } catch (_) {}
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saved $savedCount WhatsApp status(es) to Gallery & Library.'),
        ),
      );
  }

  void _openPreview(
    WhatsAppStatusMediaItem item,
    List<WhatsAppStatusMediaItem> visibleList,
  ) {
    final idx = visibleList.indexWhere((e) => e.id == item.id);
    final playlist = visibleList.map((e) => e.toPreviewRecord()).toList();
    showDialog<void>(
      context: context,
      builder: (_) => UniversalMediaPreviewDialog(
        record: item.toPreviewRecord(),
        playlistRecords: playlist,
        initialIndex: idx >= 0 ? idx : 0,
        onEnterPip: widget.viewModel.enterPictureInPictureMode,
        onShareRecord: (rec) {
          final match = visibleList
              .where((w) => w.id == rec.id)
              .firstOrNull;
          if (match != null) {
            widget.viewModel.shareWhatsAppStatus(match);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        final palette = StudioPalette.of(context);
        final allItems = vm.whatsappStatuses;
        final filtered = _filterItems(allItems);
        final videoCount = allItems.where((e) => e.isVideo).length;
        final photoCount = allItems.length - videoCount;
        const waGreen = Color(0xFF25D366);

        return StudioBackdrop(
          child: Scaffold(
            key: const ValueKey('whatsapp_status_screen'),
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              titleSpacing: 4,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(height: 1, color: palette.border),
              ),
              title: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: waGreen.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: waGreen.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      Icons.chat_bubble_rounded,
                      color: waGreen,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Download WhatsApp Status',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: palette.textPrimary,
                          ),
                        ),
                        Text(
                          'Save viewed statuses from friends',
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
                ],
              ),
              actions: [
                // if (filtered.isNotEmpty)
                  // Padding(
                  //   padding: const EdgeInsets.only(right: 6),
                  //   child: StudioIconAction(
                  //     key: const ValueKey('wa_save_all_btn'),
                  //     icon: Icons.download_for_offline_rounded,
                  //     tooltip: 'Save All Visible Statuses',
                  //     size: 36,
                  //     iconColor: waGreen,
                  //     onTap: () => _handleSaveAllVisible(filtered),
                  //   ),
                  // ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: StudioIconAction(
                    key: const ValueKey('wa_refresh_btn'),
                    icon: Icons.refresh_rounded,
                    tooltip: 'Refresh Statuses',
                    size: 36,
                    onTap: () => vm.loadWhatsAppStatuses(),
                  ),
                ),
              ],
            ),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Info & Filter Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildInfoBanner(palette, waGreen, vm),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildFilterChip(
                              key: const ValueKey('wa_filter_all'),
                              filter: _WhatsAppStatusFilter.all,
                              count: allItems.length,
                              palette: palette,
                              accent: waGreen,
                            ),
                            const SizedBox(width: 8),
                            _buildFilterChip(
                              key: const ValueKey('wa_filter_videos'),
                              filter: _WhatsAppStatusFilter.videos,
                              count: videoCount,
                              palette: palette,
                              accent: waGreen,
                            ),
                            const SizedBox(width: 8),
                            _buildFilterChip(
                              key: const ValueKey('wa_filter_photos'),
                              filter: _WhatsAppStatusFilter.photos,
                              count: photoCount,
                              palette: palette,
                              accent: waGreen,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Content area
                Expanded(
                  child: (vm.isLoadingWhatsAppStatuses && allItems.isEmpty)
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: waGreen,
                          ),
                        )
                      : (!vm.hasWhatsAppStatusAccess && allItems.isEmpty)
                          ? _buildPermissionGrantCard(palette, waGreen, vm)
                          : filtered.isEmpty
                              ? _buildEmptyStatusesCard(palette, waGreen, vm)
                              : GridView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    6,
                                    16,
                                    24,
                                  ),
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 2,
                                    mainAxisSpacing: 12,
                                    crossAxisSpacing: 12,
                                    childAspectRatio: 0.75,
                                  ),
                                  itemCount: filtered.length,
                                  itemBuilder: (context, idx) {
                                    final item = filtered[idx];
                                    return _buildStatusGridCard(
                                      item: item,
                                      visibleList: filtered,
                                      vm: vm,
                                      palette: palette,
                                      accent: waGreen,
                                    );
                                  },
                                ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInfoBanner(
    StudioPalette palette,
    Color waGreen,
    UniversalDownloaderViewModel vm,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: waGreen.withValues(alpha: palette.isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: waGreen.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.tips_and_updates_rounded,
            size: 18,
            color: waGreen,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'View your friend\'s status in WhatsApp first, then tap Save here to download it permanently.',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required Key key,
    required _WhatsAppStatusFilter filter,
    required int count,
    required StudioPalette palette,
    required Color accent,
  }) {
    final isSelected = _selectedFilter == filter;
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => _selectedFilter = filter),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: palette.isDark ? 0.22 : 0.14)
              : palette.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isSelected ? accent : palette.border,
          ),
        ),
        child: Text(
          '${filter.label} ($count)',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: isSelected ? accent : palette.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildSurfaceCard({
    Key? key,
    required StudioPalette palette,
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(20),
  }) {
    return Container(
      key: key,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: child,
    );
  }

  Widget _buildPermissionGrantCard(
    StudioPalette palette,
    Color waGreen,
    UniversalDownloaderViewModel vm,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: _buildSurfaceCard(
        palette: palette,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: waGreen.withValues(alpha: 0.16),
                shape: BoxShape.circle,
                border: Border.all(color: waGreen.withValues(alpha: 0.45)),
              ),
              child: Icon(
                Icons.folder_special_rounded,
                size: 28,
                color: waGreen,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Allow WhatsApp Status Folder Access',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'To automatically list your friends\' viewed WhatsApp statuses, tap "Use this folder" once when prompted.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('wa_grant_access_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: waGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () =>
                    vm.requestWhatsAppStatusAccess(variant: 'auto'),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text(
                  'Grant WhatsApp Status Access',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('wa_grant_business_access_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: waGreen,
                  side: BorderSide(color: waGreen.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () =>
                    vm.requestWhatsAppStatusAccess(variant: 'business'),
                icon: const Icon(Icons.storefront_rounded, size: 18),
                label: const Text(
                  'WhatsApp Business Folder',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyStatusesCard(
    StudioPalette palette,
    Color waGreen,
    UniversalDownloaderViewModel vm,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: _buildSurfaceCard(
        palette: palette,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_outlined,
              size: 42,
              color: palette.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              'No Viewed WhatsApp Statuses Found',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Open WhatsApp and watch your friends\' status photos or videos first, then tap Refresh below.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: waGreen,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => vm.loadWhatsAppStatuses(),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text(
                    'Refresh Statuses',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      vm.requestWhatsAppStatusAccess(variant: 'auto'),
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text(
                    'Change Folder',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusGridCard({
    required WhatsAppStatusMediaItem item,
    required List<WhatsAppStatusMediaItem> visibleList,
    required UniversalDownloaderViewModel vm,
    required StudioPalette palette,
    required Color accent,
  }) {
    final isSaved = vm.isWhatsAppStatusSaved(item);
    final isSaving = vm.isSavingWhatsAppStatus(item.id);

    return _buildSurfaceCard(
      key: ValueKey('wa_status_card_${item.id}'),
      palette: palette,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Thumbnail / Preview trigger
          Expanded(
            child: InkWell(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
              onTap: () => _openPreview(item, visibleList),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(18),
                    ),
                    child: LocalMediaThumbnail(
                      key: ValueKey('wa_status_thumb_${item.id}'),
                      mediaFilePath: item.filePath,
                      thumbnailUrlOrPath: item.thumbnailPath,
                      isVideo: item.isVideo,
                      isImage: !item.isVideo,
                      thumbnailLoader: vm.getVideoThumbnail,
                      placeholder: _buildMediaPlaceholder(item, palette, accent),
                    ),
                  ),
                  // Top badges
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.68),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                item.isVideo
                                    ? Icons.videocam_rounded
                                    : Icons.image_rounded,
                                size: 13,
                                color: accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                item.isVideo ? 'VIDEO' : 'PHOTO',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isSaved)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'SAVED',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Center play/view icon
                  Center(
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Icon(
                        item.isVideo
                            ? Icons.play_arrow_rounded
                            : Icons.zoom_in_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                  // Bottom file size pill
                  Positioned(
                    bottom: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${item.formattedSize} • ${item.container}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Action Footer
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: FilledButton.icon(
                      key: ValueKey('wa_save_btn_${item.id}'),
                      style: FilledButton.styleFrom(
                        backgroundColor: isSaved
                            ? accent.withValues(alpha: 0.18)
                            : accent,
                        foregroundColor: isSaved ? accent : Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: isSaving ? null : () => _handleSaveStatus(item),
                      icon: isSaving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              isSaved
                                  ? Icons.check_circle_rounded
                                  : Icons.download_rounded,
                              size: 16,
                            ),
                      label: Text(
                        isSaved ? 'Saved' : 'Download',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                StudioIconAction(
                  key: ValueKey('wa_share_btn_${item.id}'),
                  icon: Icons.share_rounded,
                  tooltip: 'Share Status',
                  size: 34,
                  onTap: () => vm.shareWhatsAppStatus(item),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediaPlaceholder(
    WhatsAppStatusMediaItem item,
    StudioPalette palette,
    Color accent,
  ) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.24),
            palette.surfaceElevated,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          item.isVideo ? Icons.movie_creation_rounded : Icons.photo_rounded,
          size: 36,
          color: accent.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}
