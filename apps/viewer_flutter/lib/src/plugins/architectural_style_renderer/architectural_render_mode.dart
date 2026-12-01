import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Supported visual architectural rendering modes.
enum ArchitecturalRenderMode {
  /// Soft architectural plaster/clay finish with directional studio lighting,
  /// corner cavity shading, and sharp silhouette contours.
  clay,

  /// Clean architectural drafting/blueprint hidden-line mode.
  /// Monochrome paper background with high-contrast, crisp dark ink edges.
  hiddenLine,

  /// Shaded material/object colors enriched with crisp CAD feature edges,
  /// enhanced depth perception, and corner contact shading.
  shadedWithEdges,
}

extension ArchitecturalRenderModeX on ArchitecturalRenderMode {
  String get label => switch (this) {
        ArchitecturalRenderMode.clay => 'Clay Render',
        ArchitecturalRenderMode.hiddenLine => 'Chizma (Hidden Line)',
        ArchitecturalRenderMode.shadedWithEdges => 'Rangli Shaded',
      };

  String get shortLabel => switch (this) {
        ArchitecturalRenderMode.clay => 'Clay',
        ArchitecturalRenderMode.hiddenLine => 'Chizma',
        ArchitecturalRenderMode.shadedWithEdges => 'Shaded',
      };

  String get description => switch (this) {
        ArchitecturalRenderMode.clay =>
          'Gips va loy uslubidagi toza studiya renderi',
        ArchitecturalRenderMode.hiddenLine =>
          'Oq-qora chizma (CAD / Blueprint) uslubi',
        ArchitecturalRenderMode.shadedWithEdges =>
          'Material ranglari va aniq qirrali arxitektura modeli',
      };

  IconData get icon => switch (this) {
        ArchitecturalRenderMode.clay => Icons.architecture_outlined,
        ArchitecturalRenderMode.hiddenLine => Icons.draw_outlined,
        ArchitecturalRenderMode.shadedWithEdges => Icons.palette_outlined,
      };
}

/// Palette tones for [ArchitecturalRenderMode.clay].
enum ClayTone {
  warmPlaster,
  coolWhite,
  alabaster,
  graphite,
  blueprintCyan,
}

extension ClayToneX on ClayTone {
  String get label => switch (this) {
        ClayTone.warmPlaster => 'Issiq gips (Warm Plaster)',
        ClayTone.coolWhite => 'Muzdek oq (Cool White)',
        ClayTone.alabaster => 'Alebastr (Alabaster)',
        ClayTone.graphite => 'Grafit (Dark Graphite)',
        ClayTone.blueprintCyan => 'Moviy chizma (Blueprint)',
      };

  Color get baseSurfaceColor => switch (this) {
        ClayTone.warmPlaster => const Color(0xFFFBF8F2),
        ClayTone.coolWhite => const Color(0xFFFFFFFF),
        ClayTone.alabaster => const Color(0xFFF4F4EE),
        ClayTone.graphite => const Color(0xFF334155),
        ClayTone.blueprintCyan => const Color(0xFF132B5C),
      };

  Color get defaultEdgeColor => switch (this) {
        ClayTone.warmPlaster => const Color(0xFF334155),
        ClayTone.coolWhite => const Color(0xFF1E293B),
        ClayTone.alabaster => const Color(0xFF3F3F46),
        ClayTone.graphite => const Color(0xFFE2E8F0),
        ClayTone.blueprintCyan => const Color(0xFF93C5FD),
      };

  Color get defaultBackgroundColor => switch (this) {
        ClayTone.warmPlaster => const Color(0xFFE2E7ED),
        ClayTone.coolWhite => const Color(0xFFEDF2F7),
        ClayTone.alabaster => const Color(0xFFDFE3E8),
        ClayTone.graphite => const Color(0xFF0F172A),
        ClayTone.blueprintCyan => const Color(0xFF0C2146),
      };
}

/// Comprehensive, decoupled configuration for the architectural renderer.
@immutable
class ArchitecturalStyleOptions {
  const ArchitecturalStyleOptions({
    this.mode = ArchitecturalRenderMode.clay,
    this.clayTone = ClayTone.warmPlaster,
    this.showEdges = true,
    this.edgeColor,
    this.edgeWidth = 1.25,
    this.sketchyEdges = false,
    this.creaseAngleDegrees = 20.0,
    this.ambientOcclusionIntensity = 0.35,
    this.ambientLightIntensity = 0.40,
    this.directionalLightIntensity = 0.60,
    this.lightAzimuthDegrees = 135.0,
    this.lightElevationDegrees = 42.0,
    this.castShadows = true,
    this.groundShadows = true,
    this.shadowIntensity = 0.55,
    this.paperColor = const Color(0xFFFCFCFB),
    this.inkEdgeColor = const Color(0xFF0F172A),
    this.surfaceAlpha = 1.0,
  });

  /// The active rendering style.
  final ArchitecturalRenderMode mode;

  /// Palette applied when [mode] is [ArchitecturalRenderMode.clay].
  final ClayTone clayTone;

  /// Whether feature edges, silhouettes and creases are rendered.
  final bool showEdges;

  /// Explicit edge stroke color. If null, derived from mode or [clayTone].
  final Color? edgeColor;

  /// Stroke thickness for feature edges in logical screen pixels.
  final double edgeWidth;

  /// Whether feature edges are rendered with a hand-drawn / sketchy style.
  final bool sketchyEdges;

  /// Minimum angle between adjacent face normals to form a crease edge line.
  final double creaseAngleDegrees;

  /// Intensity of cavity / ambient contact darkening (0.0 to 1.0).
  final double ambientOcclusionIntensity;

  /// Intensity of ambient omnidirectional fill light (0.0 to 1.0).
  final double ambientLightIntensity;

  /// Intensity of directional sun/studio key light (0.0 to 1.0).
  final double directionalLightIntensity;

  /// Sun/key-light horizontal direction angle in degrees (0 to 360).
  final double lightAzimuthDegrees;

  /// Sun/key-light vertical elevation angle in degrees (0 to 90).
  final double lightElevationDegrees;

  /// Whether cast shadows (sun shadow) are rendered.
  final bool castShadows;

  /// Whether directional ground cast shadow is rendered onto the ground plane.
  final bool groundShadows;

  /// Intensity / opacity of shadows (0.0 to 1.0).
  final double shadowIntensity;

  /// Background and surface paper color for [ArchitecturalRenderMode.hiddenLine].
  final Color paperColor;

  /// Ink line color for [ArchitecturalRenderMode.hiddenLine].
  final Color inkEdgeColor;

  /// Global surface opacity (0.0 transparent, 1.0 fully solid).
  final double surfaceAlpha;

  /// Computes the normalized 3D directional light vector from azimuth and elevation.
  List<double> get normalizedLightVector {
    final az = lightAzimuthDegrees * (math.pi / 180.0);
    final el = lightElevationDegrees * (math.pi / 180.0);
    final x = math.cos(el) * math.sin(az);
    final y = math.cos(el) * math.cos(az);
    final z = math.sin(el);
    final len = math.sqrt(x * x + y * y + z * z);
    if (len <= 0.0001) return const <double>[0.35, -0.25, 0.9];
    return <double>[x / len, y / len, z / len];
  }

  /// Resolved active edge color based on current mode and options.
  Color get resolvedEdgeColor {
    if (edgeColor != null) return edgeColor!;
    return switch (mode) {
      ArchitecturalRenderMode.clay => clayTone.defaultEdgeColor,
      ArchitecturalRenderMode.hiddenLine => inkEdgeColor,
      ArchitecturalRenderMode.shadedWithEdges => const Color(0xFF1E293B),
    };
  }

  /// Resolved background canvas color for the current mode.
  Color get resolvedBackgroundColor {
    return switch (mode) {
      ArchitecturalRenderMode.clay => clayTone.defaultBackgroundColor,
      ArchitecturalRenderMode.hiddenLine => paperColor,
      ArchitecturalRenderMode.shadedWithEdges => const Color(0xFFF1F5F9),
    };
  }

  /// Preset for architectural clay rendering.
  static const ArchitecturalStyleOptions clayPreset =
      ArchitecturalStyleOptions(
    mode: ArchitecturalRenderMode.clay,
    clayTone: ClayTone.warmPlaster,
    showEdges: true,
    edgeWidth: 1.25,
    ambientOcclusionIntensity: 0.38,
  );

  /// Preset for clean architectural hidden-line drafting.
  static const ArchitecturalStyleOptions hiddenLinePreset =
      ArchitecturalStyleOptions(
    mode: ArchitecturalRenderMode.hiddenLine,
    showEdges: true,
    edgeWidth: 1.35,
    paperColor: Color(0xFFFAFAFA),
    inkEdgeColor: Color(0xFF0F172A),
    ambientOcclusionIntensity: 0.12,
  );

  /// Preset for shaded materials with crisp CAD outlines.
  static const ArchitecturalStyleOptions shadedEdgesPreset =
      ArchitecturalStyleOptions(
    mode: ArchitecturalRenderMode.shadedWithEdges,
    showEdges: true,
    edgeWidth: 1.15,
    ambientOcclusionIntensity: 0.28,
  );

  ArchitecturalStyleOptions copyWith({
    ArchitecturalRenderMode? mode,
    ClayTone? clayTone,
    bool? showEdges,
    Color? edgeColor,
    double? edgeWidth,
    bool? sketchyEdges,
    double? creaseAngleDegrees,
    double? ambientOcclusionIntensity,
    double? ambientLightIntensity,
    double? directionalLightIntensity,
    double? lightAzimuthDegrees,
    double? lightElevationDegrees,
    bool? castShadows,
    bool? groundShadows,
    double? shadowIntensity,
    Color? paperColor,
    Color? inkEdgeColor,
    double? surfaceAlpha,
  }) {
    return ArchitecturalStyleOptions(
      mode: mode ?? this.mode,
      clayTone: clayTone ?? this.clayTone,
      showEdges: showEdges ?? this.showEdges,
      edgeColor: edgeColor ?? this.edgeColor,
      edgeWidth: edgeWidth ?? this.edgeWidth,
      sketchyEdges: sketchyEdges ?? this.sketchyEdges,
      creaseAngleDegrees: creaseAngleDegrees ?? this.creaseAngleDegrees,
      ambientOcclusionIntensity:
          ambientOcclusionIntensity ?? this.ambientOcclusionIntensity,
      ambientLightIntensity:
          ambientLightIntensity ?? this.ambientLightIntensity,
      directionalLightIntensity:
          directionalLightIntensity ?? this.directionalLightIntensity,
      lightAzimuthDegrees: lightAzimuthDegrees ?? this.lightAzimuthDegrees,
      lightElevationDegrees:
          lightElevationDegrees ?? this.lightElevationDegrees,
      castShadows: castShadows ?? this.castShadows,
      groundShadows: groundShadows ?? this.groundShadows,
      shadowIntensity: shadowIntensity ?? this.shadowIntensity,
      paperColor: paperColor ?? this.paperColor,
      inkEdgeColor: inkEdgeColor ?? this.inkEdgeColor,
      surfaceAlpha: surfaceAlpha ?? this.surfaceAlpha,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ArchitecturalStyleOptions &&
        other.mode == mode &&
        other.clayTone == clayTone &&
        other.showEdges == showEdges &&
        other.edgeColor == edgeColor &&
        other.edgeWidth == edgeWidth &&
        other.sketchyEdges == sketchyEdges &&
        other.creaseAngleDegrees == creaseAngleDegrees &&
        other.ambientOcclusionIntensity == ambientOcclusionIntensity &&
        other.ambientLightIntensity == ambientLightIntensity &&
        other.directionalLightIntensity == directionalLightIntensity &&
        other.lightAzimuthDegrees == lightAzimuthDegrees &&
        other.lightElevationDegrees == lightElevationDegrees &&
        other.castShadows == castShadows &&
        other.groundShadows == groundShadows &&
        other.shadowIntensity == shadowIntensity &&
        other.paperColor == paperColor &&
        other.inkEdgeColor == inkEdgeColor &&
        other.surfaceAlpha == surfaceAlpha;
  }

  @override
  int get hashCode => Object.hash(
        mode,
        clayTone,
        showEdges,
        edgeColor,
        edgeWidth,
        sketchyEdges,
        creaseAngleDegrees,
        ambientOcclusionIntensity,
        ambientLightIntensity,
        directionalLightIntensity,
        lightAzimuthDegrees,
        lightElevationDegrees,
        castShadows,
        groundShadows,
        shadowIntensity,
        paperColor,
        inkEdgeColor,
        surfaceAlpha,
      );
}
