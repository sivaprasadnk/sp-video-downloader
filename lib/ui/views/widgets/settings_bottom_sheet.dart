import 'package:flutter/material.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';

/// Displays the Studio Settings bottom sheet with automation, storage paths,
/// appearance selection, and on-device privacy guarantees.
Future<void> showStudioSettingsSheet(
  BuildContext context,
  UniversalDownloaderViewModel vm,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _StudioSettingsSheet(viewModel: vm),
  );
}

class _StudioSettingsSheet extends StatelessWidget {
  const _StudioSettingsSheet({required this.viewModel});

  final UniversalDownloaderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final palette = StudioPalette.of(context);
        final isDark = viewModel.isDarkMode;

        return SafeArea(
          top: false,
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.88,
            ),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(color: palette.border),
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                18,
                12,
                18,
                22 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.border,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: palette.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: palette.primary.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Icon(
                          Icons.tune_rounded,
                          size: 19,
                          color: palette.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Share-to-App & Detection Settings',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.emerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: palette.emerald.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          'ACTIVE',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: palette.emerald,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Close Settings',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Automation Card
                  _SettingsSectionCard(
                    palette: palette,
                    borderColor: palette.primary.withValues(alpha: 0.35),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SettingToggleRow(
                          palette: palette,
                          icon: Icons.bolt_rounded,
                          iconColor: palette.primary,
                          title: 'Auto-Download Best HD Video on Share',
                          subtitle:
                              'Instantly start saving top HD MP4 streams when shared from YouTube, Instagram, Facebook, or X.',
                          value: viewModel.autoDownloadOnShare,
                          onChanged: viewModel.setAutoDownloadOnShare,
                        ),
                        const SizedBox(height: 10),
                        _SettingToggleRow(
                          palette: palette,
                          icon: Icons.content_paste_search_rounded,
                          iconColor: palette.secondary,
                          title: 'Auto-Detect Clipboard Links',
                          subtitle:
                              'Spot copied media URLs automatically when returning to SP Video Downloader.',
                          value: viewModel.autoDetectClipboard,
                          onChanged: viewModel.setAutoDetectClipboard,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Storage & Gallery Export Paths Card
                  _SettingsSectionCard(
                    palette: palette,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Storage & Gallery Export Paths',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: viewModel.openDownloadsFolder,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                              ),
                              icon: Icon(
                                Icons.folder_open_rounded,
                                size: 16,
                                color: palette.cyan,
                              ),
                              label: Text(
                                'Open Folder',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: palette.cyan,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _PathInfoRow(
                          palette: palette,
                          label: 'Photos / Gallery Album',
                          value: 'SP Video Downloader',
                          valueColor: palette.cyan,
                        ),
                        const SizedBox(height: 8),
                        _PathInfoRow(
                          palette: palette,
                          label: 'Public Downloads Folder',
                          value: 'Download/SP Video Downloader',
                          valueColor: palette.emerald,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Appearance Card
                  _SettingsSectionCard(
                    palette: palette,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Material 3 Appearance',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _ThemeOptionTile(
                                key: const ValueKey('settings_theme_dark'),
                                palette: palette,
                                icon: Icons.dark_mode_rounded,
                                label: 'Dark Studio',
                                isSelected: isDark,
                                onTap: () {
                                  if (!isDark) viewModel.toggleTheme();
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ThemeOptionTile(
                                key: const ValueKey('settings_theme_light'),
                                palette: palette,
                                icon: Icons.light_mode_rounded,
                                label: 'Clean Light',
                                isSelected: !isDark,
                                onTap: () {
                                  if (isDark) viewModel.toggleTheme();
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 100% On-Device Privacy Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.emerald.withValues(
                        alpha: palette.isDark ? 0.10 : 0.08,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: palette.emerald.withValues(alpha: 0.40),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.verified_user_rounded,
                              size: 18,
                              color: palette.emerald,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '100% On-Device Privacy',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.emerald,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _PrivacyBullet(
                          palette: palette,
                          text: 'Zero advertisements and zero tracking SDKs',
                        ),
                        _PrivacyBullet(
                          palette: palette,
                          text: 'No user accounts, logins, or remote history',
                        ),
                        _PrivacyBullet(
                          palette: palette,
                          text:
                              'Custom deep link support: spvideosaver://download',
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: palette.emerald.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: palette.emerald.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            'Free • Ad-Free • Local Storage',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: palette.emerald,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({
    required this.palette,
    required this.child,
    this.borderColor,
  });

  final StudioPalette palette;
  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? palette.border),
      ),
      child: child,
    );
  }
}

class _SettingToggleRow extends StatelessWidget {
  const _SettingToggleRow({
    required this.palette,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final StudioPalette palette;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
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
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _PathInfoRow extends StatelessWidget {
  const _PathInfoRow({
    required this.palette,
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final StudioPalette palette;
  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    super.key,
    required this.palette,
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final StudioPalette palette;
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected
          ? palette.primary.withValues(alpha: palette.isDark ? 0.22 : 0.12)
          : palette.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? palette.primary : palette.border,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: isSelected ? palette.primary : palette.textMuted,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: isSelected ? palette.primary : palette.textPrimary,
                  ),
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 5),
                Icon(
                  Icons.check_circle_rounded,
                  size: 15,
                  color: palette.primary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyBullet extends StatelessWidget {
  const _PrivacyBullet({required this.palette, required this.text});

  final StudioPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '• ',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: palette.emerald,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: palette.textPrimary.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
