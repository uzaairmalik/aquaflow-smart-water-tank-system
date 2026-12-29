// lib/config/theme_config.dart
// Warm Porcelain Water Sanctuary Design System (Stitch UI 2.0)
// Serene, tactile, domestic utility aesthetic with high-precision hydrologic indicators.

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AquaFlowColors {
  // ── Warm Porcelain Canvas & Structural Neutrals
  static const Color background           = Color(0xFFF3FAFF); // Base Canvas / Warm Porcelain Bisque
  static const Color surface              = Color(0xFFF3FAFF);
  static const Color cardBackground       = Color(0xFFFFFFFF); // Pure Ceramic Glaze
  static const Color surfaceCard          = Color(0xFFFFFFFF);
  static const Color surfaceContainerLowest = Color(0xFFFFFFFF);
  static const Color surfaceContainerLow  = Color(0xFFE7F6FE); // Soft mist container fill
  static const Color surfaceContainer     = Color(0xFFE1F0F8);
  static const Color surfaceContainerHigh = Color(0xFFDBEBF3);
  static const Color surfaceContainerHighest = Color(0xFFD6E5ED); // Inactive tracks / dividers
  static const Color borderSubtle         = Color(0xFFE2E4DE); // 1px architectural delineation
  static const Color outline              = Color(0xFF707881);
  static const Color outlineVariant       = Color(0xFFBFC7D1);

  // ── Text & Typography Ink
  static const Color textPrimary          = Color(0xFF0F1D23); // Deep slate-green mineral ink
  static const Color onSurface            = Color(0xFF0F1D23);
  static const Color textSecondary        = Color(0xFF404850); // Softened slate
  static const Color onSurfaceVariant     = Color(0xFF404850);
  static const Color textMuted            = Color(0xFF707881); // Patina stone
  static const Color tertiary             = Color(0xFF5B5F5C);

  // ── Fluid & Utility Accents
  static const Color primary              = Color(0xFF006399); // Deep tide blue
  static const Color primaryContainer     = Color(0xFF3F97D8); // Fresh tide blue
  static const Color primaryTeal          = Color(0xFF3F97D8); // Compatibility alias
  static const Color primaryBlue          = Color(0xFF006399); // Compatibility alias
  static const Color primaryFixed         = Color(0xFFCDE5FF); // Water fill tint
  static const Color primaryFixedDim      = Color(0xFF94CCFF);

  // ── Sea Glass Reservoir Accents
  static const Color secondary            = Color(0xFF056A61); // Mineral reservoir teal
  static const Color secondaryContainer   = Color(0xFF9EEEE3); // Soft sea-glass tint
  static const Color onSecondaryContainer = Color(0xFF106F65);

  // ── System States & Tints
  static const Color safeGreen            = Color(0xFF3BA776); // Safe / Normal
  static const Color safeGreenTint        = Color(0xFFDFF2E8);
  static const Color warningOrange        = Color(0xFFE3A032); // Low reserve / caution
  static const Color warningOrangeTint    = Color(0xFFFBEFD6);
  static const Color dangerRed            = Color(0xFFD8524E); // Alert / High draw / Unsafe
  static const Color dangerRedTint        = Color(0xFFFAE3E1);
  static const Color error                = Color(0xFFBA1A1A); // Critical dry-run
  static const Color errorContainer       = Color(0xFFFFDAD6);
  static const Color onErrorContainer     = Color(0xFF93000A);

  static const Color pumpOnGreen          = Color(0xFF056A61);
  static const Color pumpOffRed           = Color(0xFFD8524E);

  // ── Chart Palette
  static const Color chartTds             = Color(0xFF3F97D8);
  static const Color chartTurbidity       = Color(0xFF056A61);
  static const Color chartLevel           = Color(0xFF3BA776);
  static const Color chartThreshold       = Color(0xFFBA1A1A);
  static const Color chartForecast        = Color(0xFF707881);

  // ── Compatibility
  static const Color surfaceColor         = Color(0xFFE1F0F8);
}

class AquaFlowTheme {
  static ThemeData get lightTheme {
    final baseTextTheme = GoogleFonts.dmSansTextTheme();
    final headlineTheme = GoogleFonts.bricolageGrotesqueTextTheme();

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: AquaFlowColors.background,
      cardColor: AquaFlowColors.surfaceCard,
      colorScheme: const ColorScheme.light(
        primary: AquaFlowColors.primary,
        primaryContainer: AquaFlowColors.primaryContainer,
        secondary: AquaFlowColors.secondary,
        secondaryContainer: AquaFlowColors.secondaryContainer,
        surface: AquaFlowColors.cardBackground,
        error: AquaFlowColors.error,
        errorContainer: AquaFlowColors.errorContainer,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: AquaFlowColors.textPrimary,
        onError: Colors.white,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AquaFlowColors.background.withValues(alpha: 0.92),
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: GoogleFonts.bricolageGrotesque(
          color: AquaFlowColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        iconTheme: const IconThemeData(color: AquaFlowColors.textPrimary),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: AquaFlowColors.surfaceCard,
        selectedItemColor: AquaFlowColors.primary,
        unselectedItemColor: AquaFlowColors.textMuted,
        type: BottomNavigationBarType.fixed,
        showSelectedLabels: true,
        showUnselectedLabels: true,
      ),
      textTheme: baseTextTheme.copyWith(
        displayLarge: headlineTheme.displayLarge?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontWeight: FontWeight.w600,
          letterSpacing: -1.0,
        ),
        headlineLarge: headlineTheme.headlineLarge?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 32,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.6,
        ),
        headlineMedium: headlineTheme.headlineMedium?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
        ),
        headlineSmall: headlineTheme.headlineSmall?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        titleLarge: baseTextTheme.titleLarge?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
        titleMedium: baseTextTheme.titleMedium?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: baseTextTheme.bodyLarge?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w400,
        ),
        bodyMedium: baseTextTheme.bodyMedium?.copyWith(
          color: AquaFlowColors.textSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
        bodySmall: baseTextTheme.bodySmall?.copyWith(
          color: AquaFlowColors.textMuted,
          fontSize: 13,
          fontWeight: FontWeight.w400,
        ),
        labelLarge: baseTextTheme.labelLarge?.copyWith(
          color: AquaFlowColors.textPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
        labelMedium: baseTextTheme.labelMedium?.copyWith(
          color: AquaFlowColors.textSecondary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        labelSmall: baseTextTheme.labelSmall?.copyWith(
          color: AquaFlowColors.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  // Alias for backward compatibility
  static ThemeData get darkTheme => lightTheme;
}
