import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

import 'app_palette.dart';

export 'app_palette.dart';

/// FamilySync design tokens: navy, white, soft green, neutral grey.
abstract final class AppColors {
  static const navy = Color(0xFF1B2A4A);
  static const softGreen = Color(0xFF5BB98C);
  static const grey = Color(0xFF8A94A6);
  static const surfaceLight = Color(0xFFF7F8FA);
}

abstract final class AppSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0;
}

abstract final class AppTheme {
  /// [dynamicScheme]: colours from the wallpaper (only used with
  /// [AppPalette.wallpaper]).
  static ThemeData light({AppPalette palette = AppPalette.navy, ColorScheme? dynamicScheme}) =>
      _build(Brightness.light, palette, dynamicScheme);
  static ThemeData dark({AppPalette palette = AppPalette.navy, ColorScheme? dynamicScheme}) =>
      _build(Brightness.dark, palette, dynamicScheme);

  static ColorScheme schemeFor(AppPalette palette, Brightness brightness, {ColorScheme? dynamicScheme}) {
    final isDark = brightness == Brightness.dark;
    if (palette == AppPalette.wallpaper && dynamicScheme != null) {
      return dynamicScheme.harmonized().copyWith(surface: isDark ? const Color(0xFF11151C) : Colors.white);
    }
    final p = palette == AppPalette.wallpaper ? AppPalette.navy : palette;
    final base = ColorScheme.fromSeed(seedColor: p.seed, brightness: brightness);
    final accent = ColorScheme.fromSeed(seedColor: p.accent, brightness: brightness);
    return base.copyWith(
      // The original navy look keeps its exact brand colours.
      primary: p == AppPalette.navy ? (isDark ? const Color(0xFFAFC6FF) : AppColors.navy) : (isDark ? null : p.seed),
      onPrimary: isDark ? null : Colors.white,
      secondary: isDark ? accent.primary : p.accent,
      onSecondary: isDark ? accent.onPrimary : Colors.white,
      secondaryContainer: accent.primaryContainer,
      onSecondaryContainer: accent.onPrimaryContainer,
      surface: isDark ? const Color(0xFF11151C) : Colors.white,
    );
  }

  static ThemeData _build(Brightness brightness, AppPalette palette, ColorScheme? dynamicScheme) {
    final isDark = brightness == Brightness.dark;
    final scheme = schemeFor(palette, brightness, dynamicScheme: dynamicScheme);

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      scaffoldBackgroundColor: isDark
          ? const Color(0xFF0B0E13)
          : Color.alphaBlend(scheme.primary.withValues(alpha: 0.03), AppColors.surfaceLight),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: isDark
            ? const Color(0xFF0B0E13)
            : Color.alphaBlend(scheme.primary.withValues(alpha: 0.03), AppColors.surfaceLight),
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? const Color(0xFF1A1F29) : Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          shape: shape,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: shape),
      ),
      navigationBarTheme: NavigationBarThemeData(
        indicatorColor: scheme.secondaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md)),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );
  }
}
