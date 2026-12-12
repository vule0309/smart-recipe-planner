import 'package:flutter/material.dart';

/// Material 3 light and dark theme definitions for Sổ Tay Món Ăn.
///
/// Uses a clean utility palette inspired by Apple/Things/Paprika:
/// - Primary: Slate Blue (`#2B5B84`) for primary actions, tabs, and focus
/// - Secondary: Muted Sage (`#2E7D5B`) for fresh/usable stock & sufficient items
/// - Tertiary: Warm Amber (`#B57614`) for expiring-soon & supplementary notices
/// - Cool-tinted neutral surfaces with flat bordered cards for 60fps rendering.
class AppTheme {
  const AppTheme._();

  static const Color _primarySeed = Color(0xFF2B5B84);
  static const Color _secondarySeed = Color(0xFF2E7D5B);
  static const Color _tertiarySeed = Color(0xFFB57614);

  static ThemeData light() {
    final base = ColorScheme.fromSeed(
      seedColor: _primarySeed,
      secondary: _secondarySeed,
      tertiary: _tertiarySeed,
      brightness: Brightness.light,
    );
    final colorScheme = base.copyWith(
      primary: const Color(0xFF2B5B84),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFD9E7F5),
      onPrimaryContainer: const Color(0xFF10314D),
      secondary: const Color(0xFF2E7D5B),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFD8EFE3),
      onSecondaryContainer: const Color(0xFF103D29),
      tertiary: const Color(0xFFA6660B),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFF9E6C8),
      onTertiaryContainer: const Color(0xFF472900),
      surface: const Color(0xFFF5F6F8),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFEEF1F5),
      surfaceContainer: const Color(0xFFE7EBF0),
      surfaceContainerHigh: const Color(0xFFDFE4EC),
      outlineVariant: const Color(0xFFD5DCE6),
    );
    return _buildTheme(colorScheme);
  }

  static ThemeData dark() {
    final base = ColorScheme.fromSeed(
      seedColor: _primarySeed,
      secondary: _secondarySeed,
      tertiary: _tertiarySeed,
      brightness: Brightness.dark,
    );
    final colorScheme = base.copyWith(
      primary: const Color(0xFF8DBBE6),
      onPrimary: const Color(0xFF0A2A45),
      primaryContainer: const Color(0xFF1E4466),
      onPrimaryContainer: const Color(0xFFD9E7F5),
      secondary: const Color(0xFF7DD0A8),
      onSecondary: const Color(0xFF0A3321),
      secondaryContainer: const Color(0xFF1C4B36),
      onSecondaryContainer: const Color(0xFFD8EFE3),
      tertiary: const Color(0xFFF0BC70),
      onTertiary: const Color(0xFF3E2200),
      tertiaryContainer: const Color(0xFF563810),
      onTertiaryContainer: const Color(0xFFF9E6C8),
      surface: const Color(0xFF101216),
      surfaceContainerLowest: const Color(0xFF0B0D10),
      surfaceContainerLow: const Color(0xFF181B20),
      surfaceContainer: const Color(0xFF1F232A),
      surfaceContainerHigh: const Color(0xFF272C34),
      outlineVariant: const Color(0xFF313844),
    );
    return _buildTheme(colorScheme);
  }

  static ThemeData _buildTheme(ColorScheme colorScheme) {
    final isDark = colorScheme.brightness == Brightness.dark;
    final cardBackground = isDark
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerLowest;
    final borderColor = colorScheme.outlineVariant.withValues(
      alpha: isDark ? 0.65 : 0.85,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: cardBackground,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor, width: 1),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBackground,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? colorScheme.surfaceContainer
            : colorScheme.surfaceContainerLow.withValues(alpha: 0.7),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: borderColor),
        selectedColor: colorScheme.primaryContainer,
        secondarySelectedColor: colorScheme.primaryContainer,
        labelStyle: TextStyle(color: colorScheme.onSurface),
        secondaryLabelStyle: TextStyle(
          color: colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        indicatorColor: colorScheme.primaryContainer,
      ),
      dividerTheme: DividerThemeData(color: borderColor, thickness: 1),
    );
  }
}
