import 'package:flutter/material.dart';
import 'package:universal_video_downloader_mobile/domain/models/universal_media_models.dart';
import 'package:universal_video_downloader_mobile/ui/core/studio_theme.dart';
import 'package:universal_video_downloader_mobile/ui/view_models/universal_downloader_view_model.dart';

/// Displays the Studio Settings bottom sheet with automation, quality defaults,
/// Wi-Fi / gallery toggles, Private Vault PIN setup, appearance, and privacy guarantees.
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

  Future<void> _promptSetVaultPin(BuildContext context) async {
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => _SetVaultPinDialog(hasExistingPin: viewModel.hasVaultPin),
    );
    if (pin != null && pin.length >= 4) {
      viewModel.setVaultPin(pin);
    }
  }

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

                  // Automation & Network Card
                  _SettingsSectionCard(
                    palette: palette,
                    borderColor: palette.primary.withValues(alpha: 0.35),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SettingToggleRow(
                          switchKey:
                              const ValueKey('settings_switch_auto_download'),
                          palette: palette,
                          icon: Icons.bolt_rounded,
                          iconColor: palette.primary,
                          title: 'Auto-Download on Share',
                          subtitle:
                              'Instantly start saving your preferred quality when shared from YouTube, Instagram, Facebook, or X.',
                          value: viewModel.autoDownloadOnShare,
                          onChanged: viewModel.setAutoDownloadOnShare,
                        ),
                        const SizedBox(height: 10),
                        _SettingToggleRow(
                          switchKey:
                              const ValueKey('settings_switch_clipboard'),
                          palette: palette,
                          icon: Icons.content_paste_search_rounded,
                          iconColor: palette.secondary,
                          title: 'Auto-Detect Clipboard Links',
                          subtitle:
                              'Spot copied media URLs automatically when returning to SP Video Downloader.',
                          value: viewModel.autoDetectClipboard,
                          onChanged: viewModel.setAutoDetectClipboard,
                        ),
                        const SizedBox(height: 10),
                        _SettingToggleRow(
                          switchKey:
                              const ValueKey('settings_switch_auto_gallery'),
                          palette: palette,
                          icon: Icons.photo_library_rounded,
                          iconColor: palette.emerald,
                          title: 'Auto-Save to Device Gallery',
                          subtitle:
                              'Export downloaded MP4 videos & photos directly to your Gallery album.',
                          value: viewModel.autoSaveToGallery,
                          onChanged: viewModel.setAutoSaveToGallery,
                        ),
                        const SizedBox(height: 10),
                        _SettingToggleRow(
                          switchKey:
                              const ValueKey('settings_switch_wifi_only'),
                          palette: palette,
                          icon: Icons.wifi_rounded,
                          iconColor: palette.cyan,
                          title: 'Wi-Fi Only Downloads',
                          subtitle:
                              'Prevent large HD video downloads over metered mobile data.',
                          value: viewModel.wifiOnlyDownloads,
                          onChanged: viewModel.setWifiOnlyDownloads,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Default Auto-Download Quality Card
                  _SettingsSectionCard(
                    palette: palette,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Preferred 1-Tap & Batch Quality',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Used for 1-Tap Share Auto-Download and YouTube Playlist batch downloads.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: AutoDownloadQuality.values.map((q) {
                            final selected = viewModel.preferredQuality == q;
                            return ChoiceChip(
                              key: ValueKey('settings_quality_${q.name}'),
                              label: Text(
                                q.label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: selected
                                      ? palette.primary
                                      : palette.textPrimary,
                                ),
                              ),
                              selected: selected,
                              onSelected: (_) =>
                                  viewModel.setPreferredQuality(q),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Private Vault PIN Security Card
                  _SettingsSectionCard(
                    palette: palette,
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: palette.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.lock_rounded,
                            size: 19,
                            color: palette.amber,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Private Vault PIN Lock',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: palette.textPrimary,
                                ),
                              ),
                              Text(
                                viewModel.hasVaultPin
                                    ? 'PIN active • ${viewModel.vaultedRecordCount} file(s) protected'
                                    : 'No PIN set • Tap Set PIN to lock Vault',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (viewModel.hasVaultPin)
                          TextButton(
                            key: const ValueKey('settings_remove_pin_btn'),
                            onPressed: viewModel.removeVaultPin,
                            child: Text(
                              'Remove',
                              style: TextStyle(
                                color: palette.danger,
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        FilledButton.tonal(
                          key: const ValueKey('settings_set_pin_btn'),
                          onPressed: () => _promptSetVaultPin(context),
                          child: Text(
                            viewModel.hasVaultPin ? 'Change' : 'Set PIN',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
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
    this.switchKey,
    required this.palette,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Key? switchKey;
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
          Switch(key: switchKey, value: value, onChanged: onChanged),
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

class _SetVaultPinDialog extends StatefulWidget {
  const _SetVaultPinDialog({required this.hasExistingPin});

  final bool hasExistingPin;

  @override
  State<_SetVaultPinDialog> createState() => _SetVaultPinDialogState();
}

class _SetVaultPinDialogState extends State<_SetVaultPinDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return AlertDialog(
      key: const ValueKey('set_vault_pin_dialog'),
      title: Text(
        widget.hasExistingPin ? 'Change Vault PIN' : 'Set 4-Digit Vault PIN',
        style: TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w800,
          color: palette.textPrimary,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Protect your Private Vault folder with a 4-digit PIN. Vaulted videos are hidden from the public Gallery.',
            style: TextStyle(fontSize: 12.5, color: palette.textMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('vault_pin_input_field'),
            controller: _controller,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Enter 4-6 digit PIN',
              prefixIcon: Icon(Icons.lock_outline_rounded),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('save_vault_pin_btn'),
          onPressed: () {
            final val = _controller.text.trim();
            if (val.length >= 4) {
              Navigator.of(context).pop(val);
            }
          },
          child: const Text('Save PIN'),
        ),
      ],
    );
  }
}
