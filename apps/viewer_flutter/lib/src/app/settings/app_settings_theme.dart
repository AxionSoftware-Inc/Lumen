import 'package:flutter/material.dart';

import '../../core/presentation/design_system/arvela_brand.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'app_settings_model.dart';

/// Material-specific labels/icons for the persisted theme enum.
extension AppThemeModeX on AppThemeMode {
  String get label => switch (this) {
        AppThemeMode.light => 'Light',
        AppThemeMode.standardDark => 'Standard dark',
        AppThemeMode.amoledBlack => 'AMOLED black',
      };

  String get description => switch (this) {
        AppThemeMode.light => 'Clean white Revit-style workspace',
        AppThemeMode.standardDark => 'Comfortable dark grey for everyday work',
        AppThemeMode.amoledBlack => 'Pure black surfaces for AMOLED screens',
      };

  IconData get icon => switch (this) {
        AppThemeMode.light => Icons.light_mode_outlined,
        AppThemeMode.standardDark => Icons.dark_mode_outlined,
        AppThemeMode.amoledBlack => Icons.contrast_outlined,
      };
}

/// Presentation labels plus the renderer adapter for the persisted viewport
/// preference. The settings model deliberately does not import Flutter or the
/// renderer's mixed viewport-types module.
extension AppViewportThemePresentationX on AppViewportTheme {
  String get label => switch (this) {
        AppViewportTheme.light => 'Light viewport',
        AppViewportTheme.standardDark => 'Standard dark viewport',
        AppViewportTheme.amoledBlack => 'AMOLED black viewport',
      };

  String get description => switch (this) {
        AppViewportTheme.light => 'White modelling canvas',
        AppViewportTheme.standardDark => 'Revit-style dark grey canvas',
        AppViewportTheme.amoledBlack => 'Pure black modelling canvas',
      };

  IconData get icon => switch (this) {
        AppViewportTheme.light => Icons.wb_sunny_outlined,
        AppViewportTheme.standardDark => Icons.view_in_ar_outlined,
        AppViewportTheme.amoledBlack => Icons.brightness_2_outlined,
      };

  RenderSceneViewportTheme get renderSceneTheme => switch (this) {
        AppViewportTheme.light => RenderSceneViewportTheme.light,
        AppViewportTheme.standardDark => RenderSceneViewportTheme.standardDark,
        AppViewportTheme.amoledBlack => RenderSceneViewportTheme.amoledBlack,
      };
}

ThemeData viewerThemeFor(AppThemeMode mode) {
  if (mode == AppThemeMode.light) {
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
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(ArvelaRadius.shapeSm),
        ),
      ),
    ));
  }

  final isAmoled = mode == AppThemeMode.amoledBlack;
  final surface = isAmoled ? ArvelaColors.surfaceAmoled : ArvelaColors.surfaceDark;
  final borderSide = BorderSide(
    color: isAmoled ? const Color(0xFF1F2428) : ArvelaColors.borderDark,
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
    surfaceContainerLow:
        isAmoled ? const Color(0xFF050505) : const Color(0xFF24292D),
    surfaceContainer:
        isAmoled ? const Color(0xFF080808) : ArvelaColors.surfaceDarkContainer,
    surfaceContainerHigh:
        isAmoled ? const Color(0xFF0D0D0D) : const Color(0xFF30373B),
    surfaceContainerHighest:
        isAmoled ? const Color(0xFF121212) : const Color(0xFF384045),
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
      focusedBorder: OutlineInputBorder(
        borderRadius: ArvelaRadius.borderMd,
        borderSide: BorderSide(color: ArvelaColors.accentDark, width: 1.6),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: ArvelaRadius.shapeMd,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(ArvelaRadius.shapeSm),
      ),
    ),
    splashFactory: InkRipple.splashFactory,
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
  ));
}

ThemeData viewerAccessibilityTheme(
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
