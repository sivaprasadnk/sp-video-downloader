import 'package:flutter/material.dart';

/// Color tokens for Dark Studio and Clean Light themes.
class StudioPalette {
  const StudioPalette({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.border,
    required this.primary,
    required this.secondary,
    required this.cyan,
    required this.emerald,
    required this.danger,
    required this.amber,
    required this.textPrimary,
    required this.textMuted,
  });

  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color border;
  final Color primary;
  final Color secondary;
  final Color cyan;
  final Color emerald;
  final Color danger;
  final Color amber;
  final Color textPrimary;
  final Color textMuted;

  static const StudioPalette dark = StudioPalette(
    isDark: true,
    canvas: Color(0xFF090D18),
    surface: Color(0xFF111827),
    surfaceElevated: Color(0xFF161F33),
    surfaceSubtle: Color(0xFF1B253B),
    border: Color(0xFF243047),
    primary: Color(0xFF6366F1),
    secondary: Color(0xFF8B5CF6),
    cyan: Color(0xFF38BDF8),
    emerald: Color(0xFF10B981),
    danger: Color(0xFFEF4444),
    amber: Color(0xFFF59E0B),
    textPrimary: Color(0xFFF8FAFC),
    textMuted: Color(0xFF94A3B8),
  );

  static const StudioPalette light = StudioPalette(
    isDark: false,
    canvas: Color(0xFFF4F6FB),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFF8FAFC),
    surfaceSubtle: Color(0xFFEFF3FA),
    border: Color(0xFFE2E8F0),
    primary: Color(0xFF4F46E5),
    secondary: Color(0xFF7C3AED),
    cyan: Color(0xFF0284C7),
    emerald: Color(0xFF059669),
    danger: Color(0xFFDC2626),
    amber: Color(0xFFD97706),
    textPrimary: Color(0xFF0F172A),
    textMuted: Color(0xFF64748B),
  );

  static StudioPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  LinearGradient get primaryGradient => LinearGradient(
        colors: [primary, secondary],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
}

/// Material 3 Theme definitions for SP Video Downloader.
class StudioTheme {
  StudioTheme._();

  static ThemeData get darkTheme => _buildTheme(StudioPalette.dark);

  static ThemeData get lightTheme => _buildTheme(StudioPalette.light);

  static ThemeData _buildTheme(StudioPalette palette) {
    final brightness = palette.isDark ? Brightness.dark : Brightness.light;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: palette.primary,
      brightness: brightness,
      primary: palette.primary,
      secondary: palette.secondary,
      surface: palette.surface,
      error: palette.danger,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Rajdhani',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.canvas,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.surface.withValues(alpha: 0.92),
        foregroundColor: palette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.surface,
        indicatorColor: palette.primary.withValues(
          alpha: palette.isDark ? 0.22 : 0.14,
        ),
        elevation: 0,
        height: 68,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: 'Rajdhani',
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? palette.primary : palette.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? palette.primary : palette.textMuted,
            size: 22,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceElevated,
        hintStyle: TextStyle(
          color: palette.textMuted.withValues(alpha: 0.8),
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.primary, width: 1.6),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            palette.isDark ? palette.surfaceElevated : const Color(0xFF0F172A),
        contentTextStyle: const TextStyle(
          fontFamily: 'Rajdhani',
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.border.withValues(alpha: 0.6)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: palette.border),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return palette.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.primary;
          return palette.surfaceSubtle;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return palette.border;
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surfaceElevated,
        selectedColor: palette.primary.withValues(alpha: 0.18),
        side: BorderSide(color: palette.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
    );
  }
}

/// Static ambient corner-glow backdrop matching the Dark Studio / Clean Light identity.
class StudioBackdrop extends StatelessWidget {
  const StudioBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(color: palette.canvas),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _StudioAmbientGlowPainter(palette: palette),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _StudioAmbientGlowPainter extends CustomPainter {
  const _StudioAmbientGlowPainter({required this.palette});

  final StudioPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final topLeftCenter = Offset(size.width * 0.12, size.height * 0.08);
    final bottomRightCenter = Offset(size.width * 0.88, size.height * 0.86);

    final topGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.primary.withValues(alpha: palette.isDark ? 0.16 : 0.08),
          palette.primary.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: topLeftCenter, radius: 260));
    canvas.drawCircle(topLeftCenter, 260, topGlow);

    final bottomGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.secondary.withValues(alpha: palette.isDark ? 0.14 : 0.07),
          palette.secondary.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: bottomRightCenter, radius: 280));
    canvas.drawCircle(bottomRightCenter, 280, bottomGlow);
  }

  @override
  bool shouldRepaint(covariant _StudioAmbientGlowPainter oldDelegate) {
    return oldDelegate.palette.isDark != palette.isDark;
  }
}

/// Gradient brand icon with asset image and crisp vector fallback.
class StudioBrandLogo extends StatelessWidget {
  const StudioBrandLogo({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.28);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFEF4444),
            Color(0xFFEC4899),
            Color(0xFF6366F1),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFEC4899).withValues(alpha: 0.28),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Image.asset(
          'assets/icons/app_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Icon(
            Icons.downloading_rounded,
            color: Colors.white,
            size: size * 0.56,
          ),
        ),
      ),
    );
  }
}

/// Compact 38x38 tonal icon button for AppBar and card header actions.
class StudioIconAction extends StatelessWidget {
  const StudioIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconColor,
    this.size = 38,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? iconColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: palette.border),
            ),
            child: Icon(
              icon,
              size: 19,
              color: iconColor ?? palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
