import 'package:flutter/material.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';

/// Studio navigation drawer housing workspace tabs, settings, downloads folder,
/// theme toggle, update checker, and pinned app version at the bottom.
class StudioNavigationDrawer extends StatelessWidget {
  const StudioNavigationDrawer({
    super.key,
    required this.viewModel,
    required this.selectedTabIndex,
    required this.onSelectTab,
    required this.onOpenSettings,
    required this.onCheckForUpdates,
    this.onOpenWhatsAppStatus,
    this.onOpenVault,
    this.onRateApp,
  });

  final UniversalDownloaderViewModel viewModel;
  final int selectedTabIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenSettings;
  final VoidCallback onCheckForUpdates;
  final VoidCallback? onOpenWhatsAppStatus;
  final VoidCallback? onOpenVault;
  final VoidCallback? onRateApp;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final isDark = viewModel.isDarkMode;

    return Drawer(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Gradient Studio Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.primary.withValues(alpha: isDark ? 0.22 : 0.12),
                    palette.secondary.withValues(alpha: isDark ? 0.14 : 0.08),
                    palette.surface,
                  ],
                ),
                border: Border(bottom: BorderSide(color: palette.border)),
              ),
              child: Row(
                children: [
                  const StudioBrandLogo(size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'SP Video Downloader',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Universal Media Saver • Share-to-App',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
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

            // Menu Items
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  _DrawerSectionHeader(title: 'WORKSPACE', palette: palette),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_detect_tile'),
                    palette: palette,
                    icon: Icons.bolt_rounded,
                    iconColor: palette.primary,
                    title: 'Detect & Download',
                    isSelected: selectedTabIndex == 0,
                    trailing: viewModel.pendingQueueCount > 0
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.primary,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${viewModel.pendingQueueCount} Q',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          )
                        : null,
                    onTap: () {
                      Navigator.of(context).pop();
                      onSelectTab(0);
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_library_tile'),
                    palette: palette,
                    icon: Icons.video_library_rounded,
                    iconColor: palette.secondary,
                    title: 'Saved Library',
                    isSelected:
                        selectedTabIndex == 1 && !viewModel.isViewingVault,
                    trailing: viewModel.savedRecords.isNotEmpty
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.danger,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${viewModel.savedRecords.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          )
                        : null,
                    onTap: () {
                      Navigator.of(context).pop();
                      viewModel.setViewingVault(false);
                      onSelectTab(1);
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_vault_tile'),
                    palette: palette,
                    icon: Icons.lock_rounded,
                    iconColor: palette.amber,
                    title: 'Private Vault',
                    subtitle: viewModel.hasVaultPin
                        ? 'PIN-locked hidden media folder'
                        : 'Hide downloads behind a 4-digit PIN',
                    isSelected:
                        selectedTabIndex == 1 && viewModel.isViewingVault,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (viewModel.vaultedRecordCount > 0) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.amber,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${viewModel.vaultedRecordCount}',
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: palette.textMuted,
                        ),
                      ],
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenVault?.call();
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_whatsapp_status_tile'),
                    palette: palette,
                    icon: Icons.chat_bubble_rounded,
                    iconColor: const Color(0xFF25D366),
                    title: 'Download WhatsApp Status',
                    subtitle: 'Save friends\' status photos & videos',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (viewModel.whatsappStatuses.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF25D366),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${viewModel.whatsappStatuses.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: palette.textMuted,
                        ),
                      ],
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenWhatsAppStatus?.call();
                    },
                  ),

                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(),
                  ),

                  _DrawerSectionHeader(
                    title: 'TOOLS & PREFERENCES',
                    palette: palette,
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_settings_tile'),
                    palette: palette,
                    icon: Icons.tune_rounded,
                    iconColor: palette.primary,
                    title: 'Share & Auto-Detect Settings',
                    subtitle: 'Quality, Wi-Fi only, Vault PIN & storage',
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenSettings();
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_folder_tile'),
                    palette: palette,
                    icon: Icons.folder_open_rounded,
                    iconColor: palette.cyan,
                    title: 'Open Device Downloads',
                    subtitle: 'Download/SP Video Downloader',
                    onTap: () {
                      Navigator.of(context).pop();
                      viewModel.openDownloadsFolder();
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_theme_tile'),
                    palette: palette,
                    icon: isDark
                        ? Icons.dark_mode_rounded
                        : Icons.light_mode_rounded,
                    iconColor: palette.amber,
                    title: 'Appearance',
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: palette.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        isDark ? 'Dark Studio' : 'Clean Light',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: palette.primary,
                        ),
                      ),
                    ),
                    onTap: viewModel.toggleTheme,
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_update_tile'),
                    palette: palette,
                    icon: Icons.system_update_alt_rounded,
                    iconColor: palette.emerald,
                    title: 'Check for Updates',
                    subtitle: viewModel.updateStatusMessage ??
                        'Check Google Play & Releases',
                    trailing: viewModel.isCheckingForUpdates
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: palette.emerald,
                            ),
                          )
                        : Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: palette.textMuted,
                          ),
                    onTap: () {
                      Navigator.of(context).pop();
                      onCheckForUpdates();
                    },
                  ),
                  const SizedBox(height: 6),
                  _DrawerMenuTile(
                    key: const ValueKey('drawer_rate_app_tile'),
                    palette: palette,
                    icon: Icons.star_rounded,
                    iconColor: palette.amber,
                    title: 'Rate App',
                    subtitle: 'Leave a review on Google Play',
                    trailing: Icon(
                      Icons.open_in_new_rounded,
                      size: 17,
                      color: palette.textMuted,
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      onRateApp?.call();
                    },
                  ),
                ],
                ),
              ),
            ),

            // Pinned Bottom Version Footer
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: palette.surfaceElevated,
                border: Border(top: BorderSide(color: palette.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'APP VERSION',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          key: const ValueKey('drawer_version_label'),
                          viewModel.appVersionInfo.displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerSectionHeader extends StatelessWidget {
  const _DrawerSectionHeader({required this.title, required this.palette});

  final String title;
  final StudioPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          color: palette.textMuted,
        ),
      ),
    );
  }
}

class _DrawerMenuTile extends StatelessWidget {
  const _DrawerMenuTile({
    super.key,
    required this.palette,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.isSelected = false,
  });

  final StudioPalette palette;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected
          ? palette.primary.withValues(alpha: palette.isDark ? 0.18 : 0.10)
          : palette.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected
                  ? palette.primary.withValues(alpha: 0.55)
                  : palette.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isSelected
                            ? palette.primary
                            : palette.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
