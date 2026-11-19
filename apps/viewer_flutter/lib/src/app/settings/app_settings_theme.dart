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
    return ArvelaBrand.applyTypography(ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF1F5D4E),
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF3F6F4),
      splashFactory: InkRipple.splashFactory,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
    ));
  }

  final isAmoled = mode == AppThemeMode.amoledBlack;
  final surface = isAmoled ? Colors.black : const Color(0xFF202427);
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF55C7A7),
    brightness: Brightness.dark,
  ).copyWith(
    surface: surface,
    surfaceContainerLowest: surface,
    surfaceContainerLow:
        isAmoled ? const Color(0xFF050505) : const Color(0xFF24292D),
    surfaceContainer:
        isAmoled ? const Color(0xFF080808) : const Color(0xFF2A3034),
    surfaceContainerHigh:
        isAmoled ? const Color(0xFF0D0D0D) : const Color(0xFF30373B),
    surfaceContainerHighest:
        isAmoled ? const Color(0xFF121212) : const Color(0xFF384045),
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
