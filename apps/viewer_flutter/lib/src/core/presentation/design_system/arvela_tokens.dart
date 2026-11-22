import 'package:flutter/material.dart';

import 'arvela_brand.dart';

/// Central Design System tokens for Arvela BIM.
///
/// Enterprise, serious, precision-grade CAD/BIM aesthetic:
/// - Crisp 1px hairline borders
/// - 4px/8px modular spacing grid
/// - Predictable corner radius hierarchy (4/6/8/12/16/999)
/// - Nordic Forest / Pine Teal primary with Architectural Slate neutrals
/// - Precision CAD blue/cyan for selection and drafting guides
abstract final class ArvelaColors {
  // Brand Primary (Cobalt Blue)
  static const Color primary = Color(0xFF1E40AF);
  static const Color primaryHover = Color(0xFF1E3A8A);
  static const Color primaryContainer = Color(0xFFDBEAFE);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryContainer = Color(0xFF172554);

  // Dark Mode Accent (Electric Sky / Cobalt Highlight)
  static const Color accentDark = Color(0xFF60A5FA);
  static const Color onAccentDark = Color(0xFF0F172A);

  // BIM & CAD Precision Accents
  static const Color bimSelect = Color(0xFF2563EB);
  static const Color bimSelectDark = Color(0xFF1D4ED8);
  static const Color bimSnap = Color(0xFF0284C7);
  static const Color bimSnapLight = Color(0xFFE0F2FE);
  static const Color bimBandStroke = Color(0xFF2563EB);
  static const Color bimBandFill = Color(0x332563EB);

  // 3D Gizmo Coordinate Axes
  static const Color axisX = Color(0xFFEF4444);
  static const Color axisY = Color(0xFF10B981);
  static const Color axisZ = Color(0xFF3B82F6);

  // Semantic Status Colors
  static const Color success = Color(0xFF0F766E);
  static const Color successContainer = Color(0xFFCCFBF1);
  static const Color onSuccessContainer = Color(0xFF115E59);

  // Cobalt / Architectural Pro Badge
  static const Color proBadgeContainer = Color(0xFFEFF6FF);
  static const Color proBadgeBorder = Color(0xFFBFDBFE);
  static const Color proBadge = Color(0xFF1D4ED8);

  static const Color warning = Color(0xFFD97706);
  static const Color warningContainer = Color(0xFFFEF3C7);
  static const Color onWarningContainer = Color(0xFF92400E);

  static const Color danger = Color(0xFFDC2626);
  static const Color dangerContainer = Color(0xFFFEE2E2);
  static const Color onDangerContainer = Color(0xFF991B1B);

  static const Color info = Color(0xFF0284C7);
  static const Color infoContainer = Color(0xFFE0F2FE);
  static const Color onInfoContainer = Color(0xFF075985);

  // Neutral Architectural Slate Ramp
  static const Color slate950 = Color(0xFF080C10);
  static const Color slate900 = Color(0xFF0F172A);
  static const Color slate800 = Color(0xFF1E293B);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate300 = Color(0xFFCBD5E1);
  static const Color slate200 = Color(0xFFE2E8F0);
  static const Color slate100 = Color(0xFFF1F5F9);
  static const Color slate50 = Color(0xFFF8FAFC);
  static const Color white = Color(0xFFFFFFFF);

  // Surfaces & Backgrounds (Architectural Slate)
  static const Color canvasLight = Color(0xFFF8FAFC);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceLightSubtle = Color(0xFFF1F5F9);

  static const Color surfaceDark = Color(0xFF0F172A);
  static const Color surfaceDarkContainer = Color(0xFF1E293B);
  static const Color surfaceAmoled = Color(0xFF000000);

  // Borders
  static const Color borderLight = Color(0xFFE2E8F0);
  static const Color borderLightSubtle = Color(0xFFF1F5F9);
  static const Color borderDark = Color(0xFF334155);
}

/// Strict 4px/8px modular spacing system.
abstract final class ArvelaSpacing {
  static const double none = 0.0;
  static const double xxs = 2.0;
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double base = 16.0;
  static const double lg = 20.0;
  static const double xl = 24.0;
  static const double xxl = 32.0;
  static const double section = 48.0;

  // EdgeInsets presets
  static const EdgeInsets zero = EdgeInsets.zero;
  static const EdgeInsets paddingXxs = EdgeInsets.all(xxs);
  static const EdgeInsets paddingXs = EdgeInsets.all(xs);
  static const EdgeInsets paddingSm = EdgeInsets.all(sm);
  static const EdgeInsets paddingMd = EdgeInsets.all(md);
  static const EdgeInsets paddingBase = EdgeInsets.all(base);
  static const EdgeInsets paddingLg = EdgeInsets.all(lg);
  static const EdgeInsets paddingXl = EdgeInsets.all(xl);
  static const EdgeInsets paddingXxl = EdgeInsets.all(xxl);

  // Horizontal presets
  static const EdgeInsets horizontalXs = EdgeInsets.symmetric(horizontal: xs);
  static const EdgeInsets horizontalSm = EdgeInsets.symmetric(horizontal: sm);
  static const EdgeInsets horizontalMd = EdgeInsets.symmetric(horizontal: md);
  static const EdgeInsets horizontalBase = EdgeInsets.symmetric(horizontal: base);
  static const EdgeInsets horizontalLg = EdgeInsets.symmetric(horizontal: lg);

  // Vertical presets
  static const EdgeInsets verticalXs = EdgeInsets.symmetric(vertical: xs);
  static const EdgeInsets verticalSm = EdgeInsets.symmetric(vertical: sm);
  static const EdgeInsets verticalMd = EdgeInsets.symmetric(vertical: md);
  static const EdgeInsets verticalBase = EdgeInsets.symmetric(vertical: base);
  static const EdgeInsets verticalLg = EdgeInsets.symmetric(vertical: lg);

  // Gap (SizedBox) presets
  static const SizedBox gapXxs = SizedBox(width: xxs, height: xxs);
  static const SizedBox gapXs = SizedBox(width: xs, height: xs);
  static const SizedBox gapSm = SizedBox(width: sm, height: sm);
  static const SizedBox gapMd = SizedBox(width: md, height: md);
  static const SizedBox gapBase = SizedBox(width: base, height: base);
  static const SizedBox gapLg = SizedBox(width: lg, height: lg);
  static const SizedBox gapXl = SizedBox(width: xl, height: xl);

  // Horizontal gap presets
  static const SizedBox hGapXxs = SizedBox(width: xxs);
  static const SizedBox hGapXs = SizedBox(width: xs);
  static const SizedBox hGapSm = SizedBox(width: sm);
  static const SizedBox hGapMd = SizedBox(width: md);
  static const SizedBox hGapBase = SizedBox(width: base);
  static const SizedBox hGapLg = SizedBox(width: lg);
  static const SizedBox hGapXl = SizedBox(width: xl);

  // Vertical gap presets
  static const SizedBox vGapXxs = SizedBox(height: xxs);
  static const SizedBox vGapXs = SizedBox(height: xs);
  static const SizedBox vGapSm = SizedBox(height: sm);
  static const SizedBox vGapMd = SizedBox(height: md);
  static const SizedBox vGapBase = SizedBox(height: base);
  static const SizedBox vGapLg = SizedBox(height: lg);
  static const SizedBox vGapXl = SizedBox(height: xl);
}

/// Unified corner radius scale.
abstract final class ArvelaRadius {
  static const double none = 0.0;
  static const double xs = 4.0;
  static const double sm = 6.0;
  static const double md = 8.0;
  static const double lg = 12.0;
  static const double xl = 16.0;
  static const double full = 999.0;

  // BorderRadius presets
  static const BorderRadius borderNone = BorderRadius.zero;
  static const BorderRadius borderXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius borderSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius borderMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius borderLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius borderXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius borderFull = BorderRadius.all(Radius.circular(full));

  // RoundedRectangleBorder shapes for cards and buttons
  static const RoundedRectangleBorder shapeXs =
      RoundedRectangleBorder(borderRadius: borderXs);
  static const RoundedRectangleBorder shapeSm =
      RoundedRectangleBorder(borderRadius: borderSm);
  static const RoundedRectangleBorder shapeMd =
      RoundedRectangleBorder(borderRadius: borderMd);
  static const RoundedRectangleBorder shapeLg =
      RoundedRectangleBorder(borderRadius: borderLg);
  static const RoundedRectangleBorder shapeXl =
      RoundedRectangleBorder(borderRadius: borderXl);
}

/// 1.0px hairline borders for enterprise CAD/BIM aesthetic.
abstract final class ArvelaBorders {
  static const BorderSide sideLight = BorderSide(
    color: ArvelaColors.borderLight,
    width: 1.0,
  );

  static const BorderSide sideDark = BorderSide(
    color: ArvelaColors.borderDark,
    width: 1.0,
  );

  static const BorderSide sideSelect = BorderSide(
    color: ArvelaColors.bimSelect,
    width: 1.5,
  );

  static const Border hairlineLight = Border.fromBorderSide(sideLight);

  static const Border hairlineDark = Border.fromBorderSide(sideDark);

  static const Border hairlineSelect = Border.fromBorderSide(sideSelect);
}

/// Subtle diffusions rather than heavy material shadows.
abstract final class ArvelaShadows {
  static const List<BoxShadow> subtle = <BoxShadow>[
    BoxShadow(
      color: Color(0x0A000000),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

  static const List<BoxShadow> elevated = <BoxShadow>[
    BoxShadow(
      color: Color(0x12000000),
      blurRadius: 14,
      offset: Offset(0, 4),
    ),
  ];

  static const List<BoxShadow> dialog = <BoxShadow>[
    BoxShadow(
      color: Color(0x1F000000),
      blurRadius: 24,
      offset: Offset(0, 8),
    ),
  ];
}

/// Monospace and precision numeric typography for dimensions and coordinates.
abstract final class ArvelaTypography {
  static const List<String> monoFallbacks = <String>[
    'JetBrains Mono',
    'Roboto Mono',
    'SF Mono',
    'Consolas',
    'monospace',
  ];

  static const TextStyle mono = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: monoFallbacks,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.2,
  );

  static const TextStyle dimensionBadge = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: monoFallbacks,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
  );
}

/// Tecton design system token aliases
typedef TectonColors = ArvelaColors;
typedef TectonSpacing = ArvelaSpacing;
typedef TectonRadius = ArvelaRadius;
typedef TectonBorders = ArvelaBorders;
typedef TectonShadows = ArvelaShadows;
typedef TectonTypography = ArvelaTypography;
