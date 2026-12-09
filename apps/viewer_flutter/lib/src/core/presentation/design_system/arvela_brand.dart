import 'package:flutter/material.dart';

export 'arvela_tokens.dart';

/// Single source of truth for the product name and display typography.
///
/// PRESENTATION: branding belongs to the design system, not project/domain
/// code. Other presentation modules consume this contract instead of defining
/// local product names, fonts or wordmark styling.
abstract final class ArvelaBrand {
  static const String name = 'Kanso';
  static const String japaneseMark = '簡素';
  static const String releaseVersion = 'v0.4.0';
  static const String projectName = 'Kanso Project';
  static const String displayFontFamily = 'ShipporiMincho';
  static const String bodyFontFamily = 'sans-serif';
  static const String monoFontFamily = 'monospace';
  static const List<String> fontFallback = <String>[
    'ShipporiMincho',
    'Georgia',
    'serif',
    'sans-serif',
  ];

  static ThemeData applyTypography(ThemeData theme) {
    final text = theme.textTheme.apply(fontFamily: bodyFontFamily);

    TextStyle? display(
      TextStyle? style,
      FontWeight weight, {
      double? letterSpacing,
    }) =>
        style?.copyWith(
          fontFamily: displayFontFamily,
          fontFamilyFallback: fontFallback,
          fontWeight: weight,
          letterSpacing: letterSpacing ?? -0.2,
        );

    return theme.copyWith(
      textTheme: text.copyWith(
        displayLarge: display(text.displayLarge, FontWeight.w700, letterSpacing: -0.5),
        displayMedium: display(text.displayMedium, FontWeight.w700, letterSpacing: -0.4),
        displaySmall: display(text.displaySmall, FontWeight.w600, letterSpacing: -0.3),
        headlineLarge: display(text.headlineLarge, FontWeight.w700, letterSpacing: -0.3),
        headlineMedium: display(text.headlineMedium, FontWeight.w600, letterSpacing: -0.2),
        headlineSmall: display(text.headlineSmall, FontWeight.w600, letterSpacing: -0.15),
        titleLarge: display(text.titleLarge, FontWeight.w700, letterSpacing: -0.15),
        titleMedium: display(text.titleMedium, FontWeight.w600, letterSpacing: -0.1),
        titleSmall: display(text.titleSmall, FontWeight.w600, letterSpacing: 0.0),
      ),
    );
  }
}

/// Official brand alias for the Tecton BIM Design System.
typedef TectonBrand = ArvelaBrand;
