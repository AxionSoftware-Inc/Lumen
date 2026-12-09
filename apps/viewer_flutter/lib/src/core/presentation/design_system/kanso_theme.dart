import 'package:flutter/material.dart';

import 'arvela_brand.dart';

/// Centralized theme builder for the Kanso (簡素) Design System.
///
/// All light, dark, AMOLED, and accessibility theme configurations derive from
/// [ArvelaColors], [ArvelaRadius], [ArvelaBorders], and [ArvelaBrand].
abstract final class KansoTheme {
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: ArvelaColors.primary,
      brightness: Brightness.light,
    ).copyWith(
      primary: ArvelaColors.primary,
      onPrimary: ArvelaColors.onPrimary,
      primaryContainer: ArvelaColors.primaryContainer,
      onPrimaryContainer: ArvelaColors.onPrimaryContainer,
      surface: ArvelaColors.surfaceLight,
      onSurface: ArvelaColors.slate900,
      onSurfaceVariant: ArvelaColors.slate600,
      surfaceContainerLowest: ArvelaColors.surfaceLight,
      surfaceContainerLow: ArvelaColors.surfaceLightSubtle,
      surfaceContainer: ArvelaColors.canvasLight,
      surfaceContainerHigh: ArvelaColors.slate100,
      surfaceContainerHighest: ArvelaColors.slate200,
      outline: ArvelaColors.borderLight,
      outlineVariant: ArvelaColors.borderLightSubtle,
    );

    return ArvelaBrand.applyTypography(ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: ArvelaColors.canvasLight,
      canvasColor: ArvelaColors.surfaceLight,
      splashFactory: InkRipple.splashFactory,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: ArvelaColors.surfaceLight,
        foregroundColor: ArvelaColors.slate900,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: ArvelaBrand.displayFontFamily,
          fontFamilyFallback: ArvelaBrand.fontFallback,
          color: ArvelaColors.slate900,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: ArvelaColors.borderLight,
        thickness: 1.0,
        space: 1.0,
      ),
      cardTheme: const CardThemeData(
        color: ArvelaColors.surfaceLight,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: ArvelaRadius.borderLg,
          side: ArvelaBorders.sideLight,
        ),
        margin: EdgeInsets.zero,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: ArvelaColors.surfaceLight,
        elevation: 4,
        shape: ArvelaRadius.shapeXl,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          side: ArvelaBorders.sideLight,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: ArvelaColors.surfaceLight,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: ArvelaBorders.sideLight,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: ArvelaBorders.sideLight,
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: BorderSide(color: ArvelaColors.primary, width: 1.6),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: ArvelaRadius.shapeMd,
      ),
      segmentedButtonTheme: const SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(ArvelaRadius.shapeSm),
        ),
      ),
    ));
  }

  static ThemeData dark({bool isAmoled = false}) {
    final surface =
        isAmoled ? ArvelaColors.surfaceAmoled : ArvelaColors.surfaceDark;
    final borderSide = BorderSide(
      color: isAmoled ? ArvelaColors.borderAmoled : ArvelaColors.borderDark,
      width: 1.0,
    );
    final scheme = ColorScheme.fromSeed(
      seedColor: ArvelaColors.accentDark,
      brightness: Brightness.dark,
    ).copyWith(
      primary: ArvelaColors.accentDark,
      onPrimary: ArvelaColors.onAccentDark,
      surface: surface,
      surfaceContainerLowest: surface,
      surfaceContainerLow: isAmoled
          ? ArvelaColors.surfaceAmoledLow
          : ArvelaColors.surfaceDarkLow,
      surfaceContainer: isAmoled
          ? ArvelaColors.surfaceAmoledContainer
          : ArvelaColors.surfaceDarkContainer,
      surfaceContainerHigh: isAmoled
          ? ArvelaColors.surfaceAmoledHigh
          : ArvelaColors.surfaceDarkHigh,
      surfaceContainerHighest: isAmoled
          ? ArvelaColors.surfaceAmoledHighest
          : ArvelaColors.surfaceDarkHighest,
      outline: borderSide.color,
    );

    return ArvelaBrand.applyTypography(ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: surface,
      canvasColor: surface,
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: ArvelaBrand.displayFontFamily,
          fontFamilyFallback: ArvelaBrand.fontFallback,
          color: scheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: borderSide.color,
        thickness: 1.0,
        space: 1.0,
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: ArvelaRadius.borderLg,
          side: borderSide,
        ),
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainer,
        elevation: 4,
        shape: ArvelaRadius.shapeXl,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          side: borderSide,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: ArvelaRadius.shapeMd,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: borderSide,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: borderSide,
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: ArvelaRadius.borderMd,
          borderSide: BorderSide(color: ArvelaColors.accentDark, width: 1.6),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: ArvelaRadius.shapeMd,
      ),
      segmentedButtonTheme: const SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(ArvelaRadius.shapeSm),
        ),
      ),
      splashFactory: InkRipple.splashFactory,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
    ));
  }

  static ThemeData applyAccessibility(
    ThemeData base, {
    required bool largeTouchTargets,
    required bool highContrast,
  }) {
    final theme = base.copyWith(
      materialTapTargetSize: largeTouchTargets
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      visualDensity:
          largeTouchTargets ? VisualDensity.standard : VisualDensity.compact,
    );
    if (!highContrast) return theme;
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        outline: theme.colorScheme.onSurface,
        outlineVariant: theme.colorScheme.onSurfaceVariant,
      ),
      dividerTheme: DividerThemeData(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.38),
        thickness: 1.25,
      ),
    );
  }
}
