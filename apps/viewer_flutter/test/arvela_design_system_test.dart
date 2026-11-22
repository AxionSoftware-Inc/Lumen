import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_model.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_theme.dart';
import 'package:viewer_flutter/src/core/presentation/design_system/arvela_brand.dart';

void main() {
  group('Arvela Design System Tokens & Hierarchy', () {
    test('ArvelaColors brand & CAD precision contracts', () {
      expect(ArvelaColors.primary, const Color(0xFF1E40AF));
      expect(ArvelaColors.accentDark, const Color(0xFF60A5FA));
      expect(ArvelaColors.canvasLight, const Color(0xFFF8FAFC));
      expect(ArvelaColors.bimSelect, const Color(0xFF2563EB));
      expect(ArvelaColors.bimSnap, const Color(0xFF0284C7));
      expect(ArvelaColors.borderLight, const Color(0xFFE2E8F0));
      expect(ArvelaColors.borderDark, const Color(0xFF334155));
      expect(TectonBrand.name, 'Tecton');
      expect(TectonColors.primary, ArvelaColors.primary);
    });

    test('ArvelaSpacing follows modular 4px/8px grid scale', () {
      expect(ArvelaSpacing.none, 0.0);
      expect(ArvelaSpacing.xxs, 2.0);
      expect(ArvelaSpacing.xs, 4.0);
      expect(ArvelaSpacing.sm, 8.0);
      expect(ArvelaSpacing.md, 12.0);
      expect(ArvelaSpacing.base, 16.0);
      expect(ArvelaSpacing.lg, 20.0);
      expect(ArvelaSpacing.xl, 24.0);
      expect(ArvelaSpacing.xxl, 32.0);

      // Verify padding helpers
      expect(ArvelaSpacing.paddingSm, const EdgeInsets.all(8.0));
      expect(ArvelaSpacing.paddingMd, const EdgeInsets.all(12.0));
      expect(ArvelaSpacing.paddingBase, const EdgeInsets.all(16.0));
    });

    test('ArvelaRadius follows strict enterprise component hierarchy', () {
      expect(ArvelaRadius.none, 0.0);
      expect(ArvelaRadius.xs, 4.0);
      expect(ArvelaRadius.sm, 6.0);
      expect(ArvelaRadius.md, 8.0);
      expect(ArvelaRadius.lg, 12.0);
      expect(ArvelaRadius.xl, 16.0);
      expect(ArvelaRadius.full, 999.0);

      expect(ArvelaRadius.borderSm.topLeft.x, 6.0);
      expect(ArvelaRadius.borderMd.topLeft.x, 8.0);
      expect(ArvelaRadius.borderLg.topLeft.x, 12.0);
      expect(ArvelaRadius.borderXl.topLeft.x, 16.0);
    });

    test('viewerThemeFor applies unified Arvela Design System across all modes', () {
      for (final mode in AppThemeMode.values) {
        final theme = viewerThemeFor(mode);

        // All themes must use Material 3 and apply Arvela typography
        expect(theme.useMaterial3, isTrue);
        expect(theme.textTheme.titleLarge?.fontFamily, ArvelaBrand.displayFontFamily);

        // Divider must be 1.0px hairline
        expect(theme.dividerTheme.thickness, 1.0);

        // Card must have ArvelaRadius.borderLg and 0 elevation
        expect(theme.cardTheme.elevation, 0);
        expect(
          (theme.cardTheme.shape as RoundedRectangleBorder).borderRadius,
          ArvelaRadius.borderLg,
        );

        // Dialog must have ArvelaRadius.borderXl
        expect(
          (theme.dialogTheme.shape as RoundedRectangleBorder).borderRadius,
          ArvelaRadius.borderXl,
        );

        // Buttons must use ArvelaRadius.shapeMd
        expect(theme.filledButtonTheme.style?.shape?.resolve(<WidgetState>{}), ArvelaRadius.shapeMd);
        expect(theme.outlinedButtonTheme.style?.shape?.resolve(<WidgetState>{}), ArvelaRadius.shapeMd);
      }
    });

    test('Light theme has correct Cobalt Blue & Canvas background', () {
      final lightTheme = viewerThemeFor(AppThemeMode.light);
      expect(lightTheme.colorScheme.primary, ArvelaColors.primary);
      expect(lightTheme.scaffoldBackgroundColor, ArvelaColors.canvasLight);
      expect(lightTheme.colorScheme.surface, ArvelaColors.surfaceLight);
    });

    test('Dark and AMOLED themes use correct dark tokens', () {
      final darkTheme = viewerThemeFor(AppThemeMode.standardDark);
      expect(darkTheme.colorScheme.primary, ArvelaColors.accentDark);
      expect(darkTheme.scaffoldBackgroundColor, ArvelaColors.surfaceDark);

      final amoledTheme = viewerThemeFor(AppThemeMode.amoledBlack);
      expect(amoledTheme.scaffoldBackgroundColor, ArvelaColors.surfaceAmoled);
    });
  });
}
