import 'package:flutter/material.dart';

import '../../core/presentation/design_system/design_system.dart';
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

ThemeData viewerThemeFor(AppThemeMode mode) => switch (mode) {
      AppThemeMode.light => KansoTheme.light(),
      AppThemeMode.standardDark => KansoTheme.dark(isAmoled: false),
      AppThemeMode.amoledBlack => KansoTheme.dark(isAmoled: true),
    };

ThemeData viewerAccessibilityTheme(
  ThemeData base, {
  required bool largeTouchTargets,
  required bool highContrast,
}) =>
    KansoTheme.applyAccessibility(
      base,
      largeTouchTargets: largeTouchTargets,
      highContrast: highContrast,
    );
